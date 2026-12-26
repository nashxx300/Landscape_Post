import Foundation

// Looks: ablegbare Bearbeitungsrezepte. Ein Look ist ein Satz Ebenen, der als Gruppe über die eigene Bearbeitung
// gelegt wird. Die Deckkraft der Gruppe ist seine Stärke; die Entwicklung darunter bleibt unberührt, und ein anderer
// Look ersetzt nur die Gruppe. Himmel und Tier werden in jedem Bild neu erkannt; Gemaltes gehört zu genau einem Bild und
// kommt nicht mit. („Rezept“ heißt in der App schon das Export-Rezept.)

public enum LookCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case landscape, wildlife, own
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .landscape: tr("Landschaft")
        case .wildlife: tr("Wildlife")
        case .own: tr("Eigene")
        }
    }
}

public struct Look: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: LookCategory
    /// Wofür er gedacht ist (Tooltip).
    public var info: String
    /// Vorgeschlagene Stärke 0…1.
    public var strength: Double
    /// Ebenen von unten nach oben, ohne gemalte Masken.
    public var layers: [Adjustment]

    public init(id: String = UUID().uuidString, name: String, category: LookCategory = .own, info: String = "",
                strength: Double = 1, layers: [Adjustment]) {
        self.id = id; self.name = name; self.category = category; self.info = info
        self.strength = strength; self.layers = layers
    }

    /// Braucht ein erkanntes Tier oder Motiv.
    public var needsSubject: Bool { layers.contains { $0.mask.subjectEnabled } }
    public var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }

    /// Look aus den Ebenen eines Bildes. `background` = Farbbalance, Kurve und Tonwerte des Hintergrunds. Lässt weg,
    /// was nur zu diesem Bild gehört, und meldet die Namen dieser Ebenen; nil, wenn nichts übrig bleibt.
    public static func from(_ list: [Adjustment], background: Adjustment? = nil, name: String) -> (look: Look, skipped: [String])? {
        var skipped: [String] = []
        var kept: [Adjustment] = []
        for a in list {
            // Nur gemalt, Malebene oder Reparatur: Ohne das Gemalte bliebe nichts Sinnvolles übrig.
            if a.kind.hasPaint || a.kind == .repair || (a.kind != .group && a.mask.shape == .brush) || a.hasPaintMask {
                skipped.append(a.name)
                continue
            }
            kept.append(a)
        }
        // Ebenen einer weggelassenen Gruppe gehören mit weg, sonst wirkten sie plötzlich überall.
        var gone = Set(list.map(\.id)).subtracting(kept.map(\.id))
        while let k = kept.firstIndex(where: { a in a.parent.map { gone.contains($0) } ?? false }) {
            gone.insert(kept[k].id)
            skipped.append(kept[k].name)
            kept.remove(at: k)
        }
        // Gruppen ohne Inhalt.
        while let k = kept.firstIndex(where: { g in g.kind == .group && !kept.contains { $0.parent == g.id } }) { kept.remove(at: k) }
        for i in kept.indices { kept[i].lookID = nil }
        if var b = background, !b.isNeutral {
            b.id = UUID()
            b.name = tr("Grundton")
            kept.insert(b, at: 0)
        }
        guard !kept.isEmpty else { return nil }
        return (Look(name: name, layers: kept), skipped)
    }
}

extension Array where Element == Adjustment {
    /// Gruppe des angewendeten Looks (nur auf oberster Ebene).
    public var lookGroup: Adjustment? { first { $0.kind == .group && $0.lookID != nil } }

    /// Look anwenden: ersetzt den bisherigen an seiner Stelle, sonst kommt er obenauf. Mit `strength` nil gilt die
    /// Vorgabe des Looks. Liefert die Gruppe.
    @discardableResult
    public mutating func applyLook(_ look: Look, strength: Double? = nil) -> Adjustment {
        var g = Adjustment(kind: .group)
        g.name = tr("Look: ") + look.name
        g.lookID = look.id
        g.opacity = Swift.min(Swift.max(strength ?? look.strength, 0), 1)
        g.collapsed = true
        var map: [UUID: UUID] = [:]
        for a in look.layers { map[a.id] = UUID() }
        let content = look.layers.map { a -> Adjustment in
            var c = a
            c.id = map[a.id]!
            c.parent = a.parent.flatMap { map[$0] } ?? g.id
            return c
        }
        var at = endIndex
        if let old = lookGroup {
            let gone = Set([old.id] + descendants(of: old.id))
            let i = firstIndex { $0.id == old.id }!
            at = self[..<i].filter { !gone.contains($0.id) }.count
            removeWithContents(old.id)
        }
        insert(contentsOf: content + [g], at: at)
        return g
    }

    public mutating func removeLook() {
        if let g = lookGroup { removeWithContents(g.id) }
    }
}

// MARK: - Mitgelieferte Looks

extension Look {
    /// Zurückhaltende Startpunkte, an echten Aufnahmen abgestimmt (`lp-cli look-test`).
    public static let builtIns: [Look] = [goldenLight, softMist, dramaticSky, calmForest, silkyWater,
                                        naturalWildlife, lowKeyWildlife, birdInSky]

    private static func layer(_ name: String, _ change: (inout Adjustment) -> Void) -> Adjustment {
        var a = Adjustment.layer(filled: true, name: name)
        change(&a)
        return a
    }

    private static func sky(_ name: String, _ change: (inout Adjustment) -> Void) -> Adjustment {
        layer(name) { $0.mask.skyEnabled = true; change(&$0) }
    }

    private static func ground(_ name: String, _ change: (inout Adjustment) -> Void) -> Adjustment {
        layer(name) { $0.mask.skyEnabled = true; $0.mask.skyInvert = true; change(&$0) }
    }

    private static func subject(_ name: String, _ change: (inout Adjustment) -> Void) -> Adjustment {
        layer(name) { $0.mask.subjectEnabled = true; change(&$0) }
    }

    /// Alles außer dem Tier.
    private static func background(_ name: String, _ change: (inout Adjustment) -> Void) -> Adjustment {
        layer(name) { $0.mask.subjectEnabled = true; $0.mask.subjectInvert = true; change(&$0) }
    }

    /// Weicher Verlauf von unten (`from` 1) oder oben (`from` 0) bis zur Höhe `to`. Besser als die Himmelsmaske, wo es
    /// nicht auf die Kante ankommt: An Schleierwolken und Dunst reißt deren Erkennung ab und hinterließe eine Kante.
    private static func gradient(_ name: String, from: Double, to: Double, _ change: (inout Adjustment) -> Void) -> Adjustment {
        layer(name) {
            $0.mask.shape = .linear
            $0.mask.startX = 0.5; $0.mask.startY = from; $0.mask.endX = 0.5; $0.mask.endY = to
            change(&$0)
        }
    }

    // Farbbänder: Rot, Orange, Gelb, Grün, Aqua, Blau, Lila, Magenta.

    static let goldenLight = Look(
        id: "golden-light", name: tr("Goldenes Licht"), category: .landscape,
        info: tr("Tief stehende Sonne: Orange und Gelb leuchten, Blau und Weiß bleiben, Tiefen offen und kühl."),
        strength: 0.8, layers: [
            layer(tr("Licht und Tiefe")) {
                $0.local.highlights = -15; $0.local.shadows = 35; $0.local.whites = 8
                $0.local.clarity = -6; $0.local.vibrance = 14; $0.local.temperature = 4
                // Wärme über die Farbbänder statt über die Lichter: Weiß und Blau bekommen keinen Gelbstich.
                $0.local.hsl.saturation[1] = 18; $0.local.hsl.saturation[2] = 8; $0.local.hsl.luminance[1] = 6
                $0.colorBalance.shadows = [-4, 0, 6]
            },
            // Nur die mittleren Helligkeiten: Sonne und helle Wolkenkanten bleiben hell statt gelb.
            layer(tr("Warme Lichter")) {
                $0.mask.lumEnabled = true
                $0.mask.lumLow = 25; $0.mask.lumHigh = 75; $0.mask.lumSmooth = 30
                $0.local.temperature = 12
            },
            gradient(tr("Vordergrund öffnen"), from: 1, to: 0.5) { $0.local.exposure = 0.4 },
        ])

    static let softMist = Look(
        id: "soft-mist", name: tr("Sanfter Nebel"), category: .landscape,
        info: tr("Nebel und Dunst: Stimmung erhalten statt wegrechnen, weiche Kontraste, zarte Farben."),
        strength: 0.8, layers: [
            layer(tr("Weiches Licht")) {
                $0.local.clarity = -22; $0.local.dehaze = -4
                $0.local.highlights = -10; $0.local.whites = 6; $0.local.shadows = 10
                $0.local.vibrance = 14
                $0.colorBalance.shadows = [-3, 0, 5]
                $0.colorBalance.highlights = [8, 0, -8]
            },
            gradient(tr("Himmel zart"), from: 0, to: 0.5) { $0.local.exposure = -0.2; $0.local.saturation = 8 },
        ])

    static let dramaticSky = Look(
        id: "dramatic-sky", name: tr("Dramatischer Himmel"), category: .landscape,
        info: tr("Gewitter und Wolken: Himmel plastischer, Boden leicht geöffnet."),
        strength: 0.8, layers: [
            // Zeichnung aus Klarheit und Weiß; wenig Dunst und Abdunkeln, damit ein dunkler Himmel nicht absäuft.
            sky(tr("Himmel")) {
                $0.local.exposure = -0.1; $0.local.contrast = 25; $0.local.highlights = -18; $0.local.whites = 25
                $0.local.shadows = 15; $0.local.clarity = 55; $0.local.dehaze = 6; $0.local.vibrance = 20
            },
            ground(tr("Boden")) { $0.local.exposure = 0.55; $0.local.shadows = 40; $0.local.vibrance = 14 },
        ])

    static let calmForest = Look(
        id: "calm-forest", name: tr("Ruhiger Wald"), category: .landscape,
        info: tr("Wald und Wiesen: grelles Grün gedämpft und wärmer, Lichtflecken gebändigt, Tiefen offen."),
        strength: 0.85, layers: [
            layer(tr("Grün und Licht")) {
                $0.local.exposure = 0.2; $0.local.highlights = -30; $0.local.shadows = 28; $0.local.clarity = -5
                $0.local.temperature = 14
                $0.local.hsl.hue[2] = -8; $0.local.hsl.hue[3] = -22
                $0.local.hsl.saturation[3] = -25; $0.local.hsl.saturation[5] = -35
            },
            gradient(tr("Vordergrund ruhiger"), from: 1, to: 0.75) { $0.local.exposure = -0.2 },
        ])

    static let silkyWater = Look(
        id: "silky-water", name: tr("Wasserfall"), category: .landscape,
        info: tr("Bach und Wasserfall im Schatten: Blaustich im Wasser zurückgenommen, Moos lebendig, Lichter gezeichnet."),
        strength: 0.85, layers: [
            layer(tr("Wasser und Moos")) {
                $0.local.exposure = 0.2; $0.local.contrast = 8; $0.local.highlights = -18; $0.local.whites = 10
                $0.local.shadows = 24; $0.local.temperature = 8
                $0.local.hsl.saturation[4] = -35; $0.local.hsl.saturation[5] = -40
                $0.local.hsl.saturation[3] = 12; $0.local.hsl.luminance[3] = 12
            },
            gradient(tr("Vordergrund ruhiger"), from: 1, to: 0.75) { $0.local.exposure = -0.25 },
        ])

    /// Hintergrund entrauschen …
    private static func quiet(_ a: inout Adjustment) { a.local.noise = 40; a.local.colorNoise = 50 }
    /// … und nur das Tier nachschärfen, an Kanten statt im Rauschen.
    private static func crisp(_ a: inout Adjustment) {
        a.local.sharpen.amount = 40; a.local.sharpen.radius = 1; a.local.sharpen.detail = 20; a.local.sharpen.masking = 30
        a.local.colorNoise = 30
    }

    static let naturalWildlife = Look(
        id: "natural-wildlife", name: tr("Wildlife natürlich"), category: .wildlife,
        info: tr("Das Tier trägt das Bild: Gefieder oder Fell geöffnet und klarer, Hintergrund weicher, etwas dunkler und ruhiger in der Farbe."),
        strength: 0.85, layers: [
            background(tr("Hintergrund ruhig")) {
                $0.local.exposure = -0.3; $0.local.highlights = -25; $0.local.clarity = -25; $0.local.saturation = -14
                quiet(&$0)
            },
            subject(tr("Tier")) {
                $0.local.exposure = 0.25; $0.local.shadows = 28; $0.local.clarity = 14; $0.local.vibrance = 12
                crisp(&$0)
            },
        ])

    static let lowKeyWildlife = Look(
        id: "low-key-wildlife", name: tr("Wildlife Low Key"), category: .wildlife,
        info: tr("Tier vor dunklem Hintergrund. Wirkt am besten, wenn der Hintergrund schon dunkel ist oder weit weg liegt."),
        strength: 0.85, layers: [
            background(tr("Hintergrund dunkel")) {
                $0.local.exposure = -1.5; $0.local.highlights = -45; $0.local.clarity = -25; $0.local.saturation = -30
                quiet(&$0)
            },
            subject(tr("Tier")) {
                $0.local.exposure = 0.15; $0.local.contrast = 8; $0.local.shadows = 15; $0.local.clarity = 14
                crisp(&$0)
            },
        ])

    static let birdInSky = Look(
        id: "bird-in-sky", name: tr("Vogel vor Himmel"), category: .wildlife,
        info: tr("Tier vor freiem Himmel: Gefieder geöffnet und klarer, Himmel ruhig."),
        strength: 0.85, layers: [
            background(tr("Himmel ruhig")) {
                $0.local.exposure = -0.08; $0.local.clarity = -10; $0.local.vibrance = 6
                quiet(&$0)
            },
            subject(tr("Gefieder")) {
                $0.local.exposure = 0.3; $0.local.shadows = 38; $0.local.clarity = 14; $0.local.vibrance = 14
                crisp(&$0)
            },
        ])
}

// MARK: - Ablage

/// Eigene Looks unter Application Support/Landscape Post/Looks.json. Die mitgelieferten stehen im Programm.
public struct LookLibrary: Codable, Equatable, Sendable {
    public var own: [Look] = []

    public init(own: [Look] = []) { self.own = own }

    public var all: [Look] { Look.builtIns + own }
    public func look(_ id: String?) -> Look? { all.first { $0.id == id } }

    /// Freier Name („Abend“, „Abend 2“ …).
    public func freeName(_ n: String) -> String {
        let taken = Set(all.map(\.name))
        guard taken.contains(n) else { return n }
        var i = 2
        while taken.contains("\(n) \(i)") { i += 1 }
        return "\(n) \(i)"
    }

    public mutating func add(_ look: Look) {
        var l = look
        l.name = freeName(l.name)
        l.category = .own
        own.append(l)
    }

    public mutating func rename(_ id: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = own.firstIndex(where: { $0.id == id }), own[i].name != n else { return }
        own[i].name = freeName(n)
    }

    public mutating func delete(_ id: String) { own.removeAll { $0.id == id } }

    public static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/Looks.json")
    }

    /// Ohne Datei leer; eine unlesbare Datei wirft, damit sie nicht still überschrieben wird.
    public static func load(from url: URL = fileURL) throws -> LookLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else { return LookLibrary() }
        return try JSONDecoder().decode(LookLibrary.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
