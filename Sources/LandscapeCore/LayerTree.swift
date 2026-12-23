import Foundation

/// Ebenen mit Gruppen als Baum. Gespeichert wird eine flache Liste (unten → oben); jede Ebene kennt ihre
/// Gruppe (`parent`). Geschwister wirken in Listenreihenfolge, eine Gruppe an ihrer eigenen Stelle – wo ihre
/// Ebenen in der Liste stehen, spielt dafür keine Rolle.
public indirect enum LayerNode: Sendable {
    case layer(Adjustment)
    case group(Adjustment, [LayerNode])

    public var adjustment: Adjustment {
        switch self { case .layer(let a), .group(let a, _): a }
    }

    /// Diese Ebene und alle darin (Gruppe zuerst).
    public var all: [Adjustment] {
        switch self {
        case .layer(let a): [a]
        case .group(let g, let kids): [g] + kids.flatMap(\.all)
        }
    }

    public func contains(_ id: UUID) -> Bool { all.contains { $0.id == id } }
}

extension Array where Element == Adjustment {
    /// Gruppen-IDs, die es in der Liste gibt.
    private var groupIDs: Set<UUID> { Set(filter { $0.kind == .group }.map(\.id)) }

    /// Gruppe einer Ebene; verwaiste Verweise (Gruppe gelöscht) zählen als oberste Ebene.
    public func parentOf(_ a: Adjustment) -> UUID? {
        guard let p = a.parent, p != a.id, groupIDs.contains(p) else { return nil }
        return p
    }

    /// Baum der Ebenen (unten → oben). Zyklen werden aufgebrochen.
    public var tree: [LayerNode] {
        var byParent: [UUID?: [Adjustment]] = [:]
        for a in self { byParent[parentOf(a), default: []].append(a) }
        var seen = Set<UUID>()
        func build(_ p: UUID?) -> [LayerNode] {
            (byParent[p] ?? []).compactMap { a in
                guard seen.insert(a.id).inserted else { return nil }
                return a.kind == .group ? .group(a, build(a.id)) : .layer(a)
            }
        }
        return build(nil)
    }

    /// Tiefe in der Gruppenhierarchie (0 = oberste Ebene).
    public func depth(of id: UUID) -> Int {
        var d = 0
        var cur = first { $0.id == id }
        var guardCount = 0
        while let c = cur, let p = parentOf(c), guardCount < count {
            d += 1; guardCount += 1
            cur = first { $0.id == p }
        }
        return d
    }

    /// IDs aller Ebenen in einer Gruppe, auch in Untergruppen.
    public func descendants(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var queue = [id]
        while let g = queue.popLast() {
            for a in self where parentOf(a) == g && !out.contains(a.id) {
                out.append(a.id)
                if a.kind == .group { queue.append(a.id) }
            }
        }
        return out
    }

    /// Liegt die Ebene (auch indirekt) in einer zugeklappten Gruppe?
    public func isHidden(_ a: Adjustment) -> Bool {
        var p = parentOf(a)
        var n = 0
        while let g = p, let ga = first(where: { $0.id == g }), n < count {
            if ga.collapsed { return true }
            p = parentOf(ga); n += 1
        }
        return false
    }

    /// Reihenfolge der Anzeige: oben zuerst, Ebenen einer Gruppe direkt unter ihr (eingerückt).
    public var displayOrder: [Adjustment] {
        func walk(_ nodes: [LayerNode]) -> [Adjustment] {
            nodes.reversed().flatMap { n -> [Adjustment] in
                switch n {
                case .layer(let a): [a]
                case .group(let g, let kids): [g] + walk(kids)
                }
            }
        }
        return walk(tree)
    }

    // MARK: Bearbeiten

    /// Ebene innerhalb ihrer Gruppe um einen Platz nach oben (+1) oder unten (−1) schieben.
    @discardableResult
    public mutating func moveWithinGroup(_ id: UUID, by d: Int) -> Bool {
        guard let i = firstIndex(where: { $0.id == id }) else { return false }
        let p = parentOf(self[i])
        let siblings = indices.filter { parentOf(self[$0]) == p }
        guard let k = siblings.firstIndex(of: i), siblings.indices.contains(k + d) else { return false }
        swapAt(i, siblings[k + d])
        return true
    }

    /// Neue Gruppe an der Stelle der Ebene, die Ebene kommt hinein. Gibt die Gruppe zurück.
    @discardableResult
    public mutating func group(_ id: UUID, name: String) -> Adjustment? {
        guard let i = firstIndex(where: { $0.id == id }) else { return nil }
        var g = Adjustment(kind: .group)
        g.name = name
        g.parent = parentOf(self[i])
        self[i].parent = g.id
        insert(g, at: i + 1)
        return g
    }

    /// Leere Gruppe über der Ebene `above` (in derselben Gruppe), sonst ganz oben.
    @discardableResult
    public mutating func addGroup(name: String, above id: UUID?) -> Adjustment {
        var g = Adjustment(kind: .group)
        g.name = name
        if let id, let i = firstIndex(where: { $0.id == id }) {
            g.parent = self[i].kind == .group ? self[i].id : parentOf(self[i])
            insert(g, at: i + 1)
        } else {
            append(g)
        }
        return g
    }

    /// Gruppe auflösen: ihre Ebenen rücken an ihre Stelle, in ihrer Reihenfolge.
    public mutating func ungroup(_ id: UUID) {
        guard let gi = firstIndex(where: { $0.id == id }), self[gi].kind == .group else { return }
        let outer = parentOf(self[gi])
        var kids = filter { parentOf($0) == id }
        for k in kids.indices { kids[k].parent = outer }
        let kidIDs = Set(kids.map(\.id))
        var rest = filter { !kidIDs.contains($0.id) }
        let at = rest.firstIndex { $0.id == id }!
        rest.replaceSubrange(at...at, with: kids)
        self = rest
    }

    /// Ebene aus ihrer Gruppe nehmen: Sie landet direkt über der Gruppe.
    public mutating func moveOutOfGroup(_ id: UUID) {
        guard let i = firstIndex(where: { $0.id == id }), let p = parentOf(self[i]),
              let g = first(where: { $0.id == p }) else { return }
        var a = remove(at: i)
        a.parent = parentOf(g)
        let gi = firstIndex { $0.id == p }!
        insert(a, at: gi + 1)
    }

    /// Ebene als oberste in eine Gruppe legen.
    public mutating func moveIntoGroup(_ id: UUID, group gid: UUID) {
        guard id != gid, !descendants(of: id).contains(gid), let i = firstIndex(where: { $0.id == id }),
              contains(where: { $0.id == gid && $0.kind == .group }) else { return }
        var a = remove(at: i)
        a.parent = gid
        // Hinter die bisher oberste Ebene der Gruppe bzw. direkt unter die Gruppe.
        let last = lastIndex { parentOf($0) == gid } ?? (firstIndex { $0.id == gid }! - 1)
        insert(a, at: last + 1)
    }

    /// Ebene löschen; eine Gruppe samt Inhalt.
    public mutating func removeWithContents(_ id: UUID) {
        let gone = Set([id] + descendants(of: id))
        removeAll { gone.contains($0.id) }
    }

    /// Ebene duplizieren (Gruppe samt Inhalt, mit neuen IDs). Die Kopie liegt direkt über dem Original.
    /// Gibt die Zuordnung alt → neu zurück (für die gemalten Masken).
    public mutating func duplicateWithContents(_ id: UUID, invert: Bool) -> [UUID: UUID] {
        guard let i = firstIndex(where: { $0.id == id }) else { return [:] }
        let ids = [id] + descendants(of: id)
        var map: [UUID: UUID] = [:]
        for old in ids { map[old] = UUID() }
        let top = self[i].duplicate(invert: invert)
        map[id] = top.id
        var copies: [Adjustment] = []
        for a in self where ids.contains(a.id) && a.id != id {
            var c = a
            c.id = map[a.id]!
            c.parent = a.parent.flatMap { map[$0] } ?? a.parent
            copies.append(c)
        }
        var t = top
        t.parent = parentOf(self[i])
        insert(contentsOf: copies + [t], at: i + 1)
        return map
    }
}
