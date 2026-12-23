import CoreGraphics
import Foundation
import LandscapeCore
import Observation

/// Ebenen & Masken ohne Oberfläche: welche Ebene gewählt ist, worauf die Ebenen wirken (Composite oder eine
/// Aufnahme) und alle Befehle, die die Ebenenliste ändern. Jeder Befehl setzt selbst den Rückgängig-Punkt.
@MainActor @Observable
public final class LayerEditor {
    public let doc: Document

    /// Worauf die Ebenen wirken: Composite (Licht & Farbe) oder die gewählte Aufnahme (Entwickeln).
    public var scope = EditScope.composite
    /// Gewählte Ebene, nil = Hintergrund.
    public var selected: UUID? {
        didSet { if selected != oldValue { onSelect(selected) } }
    }
    /// Läuft nach jedem Wechsel der Auswahl (die Oberfläche passt z. B. die Maskenansicht an).
    @ObservationIgnored public var onSelect: (UUID?) -> Void = { _ in }

    public init(_ doc: Document) { self.doc = doc }

    /// Ebenen im aktuellen Bereich (unten → oben).
    public var layers: [Adjustment] { doc.project?[edits: scope] ?? [] }
    public var index: Int? { selected.flatMap { id in layers.firstIndex { $0.id == id } } }
    public var current: Adjustment? { index.map { layers[$0] } }

    /// Rückgängig-Punkt, dann die Liste ändern.
    private func edit(_ change: (inout [Adjustment]) -> Void) {
        guard doc.project != nil else { return }
        doc.checkpoint()
        change(&doc.project![edits: scope])
    }

    /// Nächster freier Name („Ebene 3“, „Gruppe 2“).
    public func nextName(_ stem: String = tr("Ebene")) -> String {
        let names = Set(layers.map(\.name))
        var n = 1
        while names.contains("\(stem) \(n)") { n += 1 }
        return "\(stem) \(n)"
    }

    // MARK: Hinzufügen

    /// Fügt über der gewählten Ebene ein (sonst ganz oben) und wählt sie. Ist eine Gruppe gewählt, kommt die
    /// Ebene als oberste hinein, sonst in dieselbe Gruppe wie die gewählte.
    public func insert(_ a: Adjustment) {
        var a = a
        let cur = current, i = index
        edit { list in
            if let cur, let i {
                if cur.kind == .group {
                    a.parent = cur.id
                    list.append(a)
                    list.moveIntoGroup(a.id, group: cur.id)
                    if let g = list.firstIndex(where: { $0.id == cur.id }) { list[g].collapsed = false }
                } else {
                    a.parent = list.parentOf(cur)
                    list.insert(a, at: i + 1)
                }
            } else {
                list.append(a)
            }
        }
        if doc.project != nil { selected = a.id }
    }

    /// Neue Anpassungsebene: leer (erst malen) oder gefüllt (wirkt aufs ganze Bild).
    public func addLayer(filled: Bool) {
        insert(.layer(filled: filled, name: nextName()))
    }

    /// Neue gefüllte Ebene mit Himmelsmaske.
    public func addSkyLayer(invert: Bool) {
        var a = Adjustment.layer(filled: true, name: invert ? tr("Ohne Himmel") : tr("Himmel"))
        a.mask.skyEnabled = true
        a.mask.skyInvert = invert
        insert(a)
    }

    /// Neue gefüllte Ebene auf dem erkannten Tier (Hauptmotiv) oder auf allem außer ihm.
    public func addSubjectLayer(invert: Bool) {
        var a = Adjustment.layer(filled: true, name: invert ? tr("Hintergrund") : tr("Motiv"))
        a.mask.subjectEnabled = true
        a.mask.subjectInvert = invert
        insert(a)
    }

    /// Spezial- oder Einstellungsebene; Glow startet am hellsten Punkt, wenn er bekannt ist.
    public func addSpecial(_ kind: AdjustmentKind, brightest: CGPoint? = nil) {
        var a = Adjustment(kind: kind)
        if kind == .glow, let c = brightest {
            a.glow.centerX = c.x; a.glow.centerY = c.y
        }
        insert(a)
    }

    // MARK: Gruppen

    /// Gewählte Ebene in eine neue Gruppe legen (⌘G).
    public func groupSelected() {
        guard let id = selected else { return }
        var g: Adjustment?
        let name = nextName(tr("Gruppe"))
        edit { g = $0.group(id, name: name) }
        if let g { selected = g.id }
    }

    /// Neue leere Gruppe über der gewählten Ebene.
    public func addGroup() {
        var g: Adjustment?
        let name = nextName(tr("Gruppe")), above = selected
        edit { g = $0.addGroup(name: name, above: above) }
        if let g { selected = g.id }
    }

    /// Gruppe auflösen (⇧⌘G); auf einer Ebene: aus ihrer Gruppe nehmen.
    public func ungroupSelected() {
        guard let a = current else { return }
        let list = layers
        if a.kind == .group {
            let top = list.filter { list.parentOf($0) == a.id }.last?.id
            edit { $0.ungroup(a.id) }
            selected = top
        } else if list.parentOf(a) != nil {
            edit { $0.moveOutOfGroup(a.id) }
        }
    }

    public func moveIntoGroup(_ gid: UUID) {
        guard let id = selected else { return }
        edit { list in
            list.moveIntoGroup(id, group: gid)
            if let g = list.firstIndex(where: { $0.id == gid }) { list[g].collapsed = false }
        }
    }

    /// Gruppe auf- oder zuklappen (kein Rückgängig-Schritt). Liegt die Auswahl dann verborgen, wird die Gruppe gewählt.
    public func toggleCollapsed(_ id: UUID) {
        guard let i = layers.firstIndex(where: { $0.id == id }) else { return }
        doc.project![edits: scope][i].collapsed.toggle()
        let list = layers
        if let s = selected, let a = list.first(where: { $0.id == s }), list.isHidden(a) { selected = id }
    }

    // MARK: Ändern

    /// Dupliziert die gewählte Ebene, eine Gruppe samt Inhalt (mit gemalten Masken).
    public func duplicate(invert: Bool) {
        guard let id = selected else { return }
        var map: [UUID: UUID] = [:]
        edit { map = $0.duplicateWithContents(id, invert: invert) }
        for (old, new) in map { doc.light.duplicateTextures(from: old, to: new) }
        if let c = map[id] { selected = c }
    }

    /// Löscht die gewählte Ebene, eine Gruppe samt Inhalt; danach ist die Ebene darunter gewählt.
    public func delete() {
        guard let id = selected else { return }
        let list = layers
        let order = list.displayOrder.filter { !list.isHidden($0) }
        let gone = Set([id] + list.descendants(of: id))
        let pos = order.firstIndex { $0.id == id } ?? 0
        let next = order[pos...].first { !gone.contains($0.id) } ?? order[..<pos].last { !gone.contains($0.id) }
        edit { $0.removeWithContents(id) }
        selected = next?.id
    }

    /// Innerhalb der Gruppe nach vorne (+1) bzw. hinten (−1).
    public func move(by d: Int) {
        guard let id = selected else { return }
        var list = layers
        guard list.moveWithinGroup(id, by: d) else { return }
        edit { $0 = list }
    }

    /// Vor einem Strich in die gemalte Maske: Rückgängig-Schritt; beim ersten Strich beginnt sie frisch.
    func beginPainting(_ i: Int) {
        let a = layers[i]
        guard !a.kind.hasPaint, !a.hasPaintMask else { doc.checkpointLight(a.id); return }
        doc.checkpointProjectAndLight(a.id)
        doc.light.resetPaintMask(a.id)
        doc.project?[edits: scope][i].beginPaintMask()
    }

    /// Ebene (oder eine Gruppe um sie) ist ausgeschaltet: Regler und Pinsel ändern dann nichts am Bild.
    public func isOff(_ a: Adjustment) -> Bool {
        let list = layers
        return !a.visible || list.contains { $0.kind == .group && !$0.visible && list.descendants(of: $0.id).contains(a.id) }
    }

    /// Gemalte Maske der gewählten Ebene ganz füllen bzw. leeren.
    public func fillPaintMask(white: Bool) {
        guard let i = index else { return }
        let a = layers[i]
        doc.checkpointProjectAndLight(a.id)
        doc.project?[edits: scope][i].beginPaintMask()
        doc.light.fillPaintMask(a, white: white != layers[i].paintMaskFlipped)
        doc.lightRevision += 1
    }
}
