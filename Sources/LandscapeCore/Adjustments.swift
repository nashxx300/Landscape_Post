import Foundation

/// Füllmethoden in der üblichen Reihenfolge. Gerechnet wird
/// im Gamma-Raum.
public enum LayerBlend: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal
    case darken, multiply, colorBurn, linearBurn, darkerColor
    case lighten, screen, colorDodge, linearDodge, lighterColor
    case overlay, softLight, hardLight, vividLight, linearLight, pinLight, hardMix
    case difference, exclusion, subtract, divide
    case hue, saturation, color, luminosity
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .normal: tr("Normal")
        case .darken: tr("Abdunkeln")
        case .multiply: tr("Multiplizieren")
        case .colorBurn: tr("Farbig nachbelichten")
        case .linearBurn: tr("Linear nachbelichten")
        case .darkerColor: tr("Dunklere Farbe")
        case .lighten: tr("Aufhellen")
        case .screen: tr("Negativ multiplizieren")
        case .colorDodge: tr("Farbig abwedeln")
        case .linearDodge: tr("Linear abwedeln (Addieren)")
        case .lighterColor: tr("Hellere Farbe")
        case .overlay: tr("Ineinanderkopieren")
        case .softLight: tr("Weiches Licht")
        case .hardLight: tr("Hartes Licht")
        case .vividLight: tr("Strahlendes Licht")
        case .linearLight: tr("Lineares Licht")
        case .pinLight: tr("Lichtpunkt")
        case .hardMix: tr("Hart mischen")
        case .difference: tr("Differenz")
        case .exclusion: tr("Ausschluss")
        case .subtract: tr("Subtrahieren")
        case .divide: tr("Dividieren")
        case .hue: tr("Farbton")
        case .saturation: tr("Sättigung")
        case .color: tr("Farbe")
        case .luminosity: tr("Luminanz")
        }
    }
    /// Abschnitte im Menü.
    public static let sections: [[LayerBlend]] = [
        [.normal],
        [.darken, .multiply, .colorBurn, .linearBurn, .darkerColor],
        [.lighten, .screen, .colorDodge, .linearDodge, .lighterColor],
        [.overlay, .softLight, .hardLight, .vividLight, .linearLight, .pinLight, .hardMix],
        [.difference, .exclusion, .subtract, .divide],
        [.hue, .saturation, .color, .luminosity],
    ]
    /// Nummer im Shader (`blendGamma`); die ersten zehn sind seit Phase 2 fest.
    var gpu: Int32 {
        switch self {
        case .normal: 0
        case .multiply: 1
        case .screen: 2
        case .overlay: 3
        case .softLight: 4
        case .color: 5
        case .luminosity: 6
        case .difference: 7
        case .lighten: 8
        case .darken: 9
        case .colorBurn: 10
        case .linearBurn: 11
        case .darkerColor: 12
        case .colorDodge: 13
        case .linearDodge: 14
        case .lighterColor: 15
        case .hardLight: 16
        case .vividLight: 17
        case .linearLight: 18
        case .pinLight: 19
        case .hardMix: 20
        case .exclusion: 21
        case .subtract: 22
        case .divide: 23
        case .hue: 24
        case .saturation: 25
        }
    }
}

/// „Mischen wenn Grau“: je vier Werte 0…255 (Schwarz links/rechts, Weiß links/rechts). Liegen die
/// beiden Hälften eines Reglers auseinander (Alt-Ziehen), wird weich übergeblendet.
/// Es gibt die Regler für Grau und zusätzlich je Kanal (Rot, Grün, Blau); alle wirken zusammen.
public struct BlendIf: Codable, Equatable, Sendable {
    public static let open: [Double] = [0, 0, 255, 255]
    public static let channels = [tr("Grau"), tr("Rot"), tr("Grün"), tr("Blau")]
    public var thisLayer: [Double] = open
    public var underlying: [Double] = open
    /// Rot, Grün, Blau.
    public var thisRGB: [[Double]] = [open, open, open]
    public var underRGB: [[Double]] = [open, open, open]
    public init() {}
    public var isDefault: Bool { self == BlendIf() }

    /// Regler eines Kanals (0 = Grau, 1…3 = R, G, B).
    public subscript(this channel: Int) -> [Double] {
        get { channel == 0 ? thisLayer : thisRGB[channel - 1] }
        set { if channel == 0 { thisLayer = newValue } else { thisRGB[channel - 1] = newValue } }
    }
    public subscript(under channel: Int) -> [Double] {
        get { channel == 0 ? underlying : underRGB[channel - 1] }
        set { if channel == 0 { underlying = newValue } else { underRGB[channel - 1] = newValue } }
    }
    /// Kanal mit verstellten Reglern.
    public func isSet(_ channel: Int) -> Bool { self[this: channel] != Self.open || self[under: channel] != Self.open }

    enum CodingKeys: String, CodingKey { case thisLayer, underlying, thisRGB, underRGB }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thisLayer = try c.value(.thisLayer, thisLayer); underlying = try c.value(.underlying, underlying)
        thisRGB = try c.value(.thisRGB, thisRGB); underRGB = try c.value(.underRGB, underRGB)
    }
}

public enum MaskShape: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Ganzes Bild.
    case full
    /// Radialfilter: Ellipse, drehbar, weiche Kante.
    case radial
    /// Verlaufsfilter: volle Wirkung am Start, keine am Ende.
    case linear
    /// Nur gemalt (Maske beginnt schwarz).
    case brush
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .full: tr("Ganzes Bild")
        case .radial: tr("Radial")
        case .linear: tr("Verlauf")
        case .brush: tr("Pinsel")
        }
    }
    var gpu: Int32 { Int32(Self.allCases.firstIndex(of: self)!) }
}

/// Maske einer Einstellungsebene = Form × gemalte Maske (optional umgekehrt) × Luminanz- × Farbbereich.
/// Koordinaten normiert (0…1, oben links); Radien in Bildbreiten.
public struct AdjustMask: Codable, Equatable, Sendable {
    public var shape = MaskShape.full
    public var centerX = 0.5, centerY = 0.5
    public var radiusX = 0.3, radiusY = 0.2
    /// Drehung der Ellipse in Grad.
    public var angle = 0.0
    /// Weiche Kante 0…100.
    public var feather = 60.0
    public var startX = 0.5, startY = 0.0, endX = 0.5, endY = 0.5
    /// Form umgekehrt, vor Himmel, Motiv und Bereichen. Das Menü schaltet über `Adjustment.setInverted`.
    public var invert = false
    /// Form samt Himmel, Motiv und Bereichen umgekehrt: „Umkehren“ einer Himmelsebene ist alles außer Himmel.
    public var invertRanges = false
    /// Gemaltes gilt für die fertige Maske: Sonst ließe sich außerhalb eines umgekehrten Radials (z. B. Vignette)
    /// nichts wegradieren. Gesetzt beim ersten Strich (`beginPaintMask`), ältere Projekte bleiben gleich.
    public var paintLast = false
    /// Das Ergebnis samt Gemaltem umgekehrt (nach dem Malen auf „Umkehren“ geschaltet).
    public var invertPainted = false
    /// Luminanzbereich (0…100) des darunterliegenden Bildes, mit Glättung.
    public var lumEnabled = false
    public var lumLow = 0.0, lumHigh = 40.0, lumSmooth = 15.0
    /// Farbbereich: Farbton in Grad, Breite in Grad.
    public var hueEnabled = false
    public var hue = 30.0, hueWidth = 40.0
    /// Tiefenmaske: Luminanzmaske, für Tiefen umgekehrt, mit Schwarz- und Weißpunkt (0…255)
    /// zusammengezogen, sodass nur die dunklen Felsen übrig bleiben.
    public var depthEnabled = false
    public var depthShadows = true
    public var depthBlack = 165.0, depthWhite = 225.0
    /// Tiefe vom KI-Modell statt aus der Helligkeit; `depthShadows` heißt dann „Nähe“ (sonst Ferne).
    public var depthAI = false
    /// Himmel automatisch („Himmel auswählen“); `skyInvert` = alles außer Himmel.
    public var skyEnabled = false
    public var skyInvert = false
    /// Hauptmotiv (Tier) automatisch freigestellt; `subjectInvert` = Hintergrund, also alles außer dem Motiv.
    /// Ohne erkanntes Motiv wirkt die Ebene nirgends, auch nicht die Hintergrund-Ebene.
    public var subjectEnabled = false
    public var subjectInvert = false
    /// Luminanz-/Farbbereich abziehen statt schneiden (Maske „Subtrahieren“).
    public var lumSubtract = false
    public var hueSubtract = false
    /// Dichte 0…100: bei 50 % wird Schwarz zu 50 % Grau.
    public var density = 100.0
    public init() {}

    /// Die Maske hängt am Bild: Himmel, Motiv, Luminanz, Tiefe oder Farbe.
    public var hasRange: Bool { skyEnabled || subjectEnabled || lumEnabled || depthEnabled || hueEnabled }
    /// Zustand des Schalters „Umkehren“.
    public var isInverted: Bool { (invert != invertRanges) != invertPainted }
}

/// Regler der lokalen Entwicklung, −100…100, Belichtung in Blenden.
public struct LocalSettings: Codable, Equatable, Sendable {
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var clarity = 0.0
    public var dehaze = 0.0
    public var vibrance = 0.0
    public var saturation = 0.0
    /// Farbmischer der Ebene (wirkt nur innerhalb der Maske).
    public var hsl = DevelopSettings.HSL()
    /// Schärfen nur in der Maske, zusätzlich zur Schärfung der Entwicklung.
    public var sharpen = DevelopSettings.Sharpen()
    /// Entrauschen nur in der Maske, 0…100: Helligkeit und Farbe.
    public var noise = 0.0
    public var colorNoise = 0.0
    public init() {}
    public var isZero: Bool { self == LocalSettings() }
    /// Nur Entrauschen: Dann läuft die übrige Entwicklung nicht mit.
    var isDenoiseOnly: Bool {
        var l = self
        l.noise = 0; l.colorNoise = 0
        return l.isZero
    }

    private enum CodingKeys: String, CodingKey {
        case exposure, contrast, highlights, shadows, whites, blacks, temperature, tint
        case clarity, dehaze, vibrance, saturation, hsl, sharpen, noise, colorNoise
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.value(.exposure, exposure)
        contrast = try c.value(.contrast, contrast)
        highlights = try c.value(.highlights, highlights)
        shadows = try c.value(.shadows, shadows)
        whites = try c.value(.whites, whites)
        blacks = try c.value(.blacks, blacks)
        temperature = try c.value(.temperature, temperature)
        tint = try c.value(.tint, tint)
        clarity = try c.value(.clarity, clarity)
        dehaze = try c.value(.dehaze, dehaze)
        vibrance = try c.value(.vibrance, vibrance)
        saturation = try c.value(.saturation, saturation)
        hsl = try c.value(.hsl, hsl)
        sharpen = try c.value(.sharpen, sharpen)
        noise = try c.value(.noise, noise)
        colorNoise = try c.value(.colorNoise, colorNoise)
    }
}

/// Farbbalance (Tiefen/Mitteltöne/Lichter), je Cyan–Rot, Magenta–Grün, Gelb–Blau, −100…100.
public struct ColorBalance: Codable, Equatable, Sendable {
    public var shadows: [Double] = [0, 0, 0]
    public var midtones: [Double] = [0, 0, 0]
    public var highlights: [Double] = [0, 0, 0]
    public var preserveLuminosity = true
    public init() {}
    public var isZero: Bool { (shadows + midtones + highlights).allSatisfy { $0 == 0 } }

    /// Komplementärkontrast: Tiefen kühl, Lichter warm.
    public static var complementary: ColorBalance {
        var c = ColorBalance()
        c.shadows = [-8, 0, 10]
        c.highlights = [8, 0, -10]
        return c
    }
}

/// Gradationskurven: Stützpunkte (x, y) in 0…1, je Kanal.
public struct Curves: Codable, Equatable, Sendable {
    public static let channels = ["RGB", tr("Rot"), tr("Grün"), tr("Blau")]
    public var points: [[[Double]]] = Array(repeating: [[0, 0], [1, 1]], count: 4)
    public init() {}
}

/// Tonwertkorrektur (0…255).
public struct Levels: Codable, Equatable, Sendable {
    public var inBlack = 0.0, inWhite = 255.0, gamma = 1.0, outBlack = 0.0, outWhite = 255.0
    public init() {}
    public var isIdentity: Bool { self == Levels() }
}

/// Glow / Falschlicht: mehrere weiche Kreise wachsender Größe um den hellsten Punkt
/// (klassisch: vier Ebenen „Weiches Licht“, Pinsel 300 → 1000 → größer, jeweils ein Klick).
public struct Glow: Codable, Equatable, Sendable {
    public var centerX = 0.5, centerY = 0.4
    /// Größe des kleinsten Kreises in Bildbreiten.
    public var size = 0.08
    /// Faktor von Kreis zu Kreis.
    public var spread = 2.5
    public var count = 4
    /// Farbe, linear.
    public var color: [Double] = [1.0, 0.78, 0.5]
    public init() {}
}

/// Ein Strich des Reparaturpinsels: Punkte (normiert), Radius in Pixeln voller Auflösung,
/// Quellversatz (normiert), automatisch gesucht.
public struct RepairStroke: Codable, Equatable, Sendable {
    public var points: [[Double]]
    public var radius: Double
    public var offset: [Double] = [0, 0]
    /// Wie die Quelle eingesetzt wird; fehlt in älteren Projekten = Reparieren.
    public var mode: RepairMode?
    /// Optionale Objekt-Maske (8-Bit Graustufen PNG), z. B. aus SAM2-Objektauswahl.
    public var maskData: Data?
    /// Variante für „Nächster Versuch“ bei Entfernen (Inhalt).
    public var variant: Int?
    /// Zusätzliche Masken-Erweiterung in Pixeln (Nachjustieren).
    public var expand: Double?
    /// Füllplan für „Entfernen (Inhalt)“; fehlt in Projekten bis Version 0.5.1, die sehen weiter aus wie bisher.
    public var fill: RepairFill?
    public init(points: [[Double]], radius: Double, maskData: Data? = nil) {
        self.points = points
        self.radius = radius
        self.maskData = maskData
    }
}

/// Reparieren (Helligkeit/Farbe an den Rand angleichen), Kopierstempel (auch mit „Abdunkeln“/„Aufhellen“)
/// oder inhaltssensitives Entfernen ohne Quellversatz.
public enum RepairMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case heal, clone, darken, lighten, inpaint
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .heal: tr("Reparieren")
        case .clone: tr("Stempel")
        case .darken: tr("Stempel: Abdunkeln")
        case .lighten: tr("Stempel: Aufhellen")
        case .inpaint: tr("Entfernen (Inhalt)")
        }
    }
    var gpu: Int32 { Int32(Self.allCases.firstIndex(of: self)!) }
}

/// Farbton/Sättigung (Kanal „Standard“): Farbton −180…180°, Sättigung und Helligkeit −100…100.
/// „Färben“ tönt das Bild einfarbig (Farbton 0…360°, Sättigung 0…100).
public struct HueSat: Codable, Equatable, Sendable {
    public var hue = 0.0, saturation = 0.0, lightness = 0.0
    public var colorize = false
    public init() {}
}

/// Schwarzweiß: Anteil jeder Farbe an der Helligkeit in Prozent, −200…300.
public struct BlackWhite: Codable, Equatable, Sendable {
    public static let names = [tr("Rottöne"), tr("Gelbtöne"), tr("Grüntöne"), tr("Cyantöne"), tr("Blautöne"), tr("Magentatöne")]
    /// Rot, Gelb, Grün, Cyan, Blau, Magenta.
    public var weights: [Double] = [40, 60, 40, 60, 20, 80]
    public init() {}
    /// Mitgelieferte Vorgaben.
    public static let presets: [(String, [Double])] = [
        (tr("Standard"), [40, 60, 40, 60, 20, 80]),
        (tr("Hoher Kontrast Blau"), [-30, -30, 50, 50, 200, 50]),
        (tr("Rotfilter"), [120, 110, -10, -50, -50, 120]),
        (tr("Gelbfilter"), [120, 110, 40, -30, -50, 70]),
        (tr("Infrarot"), [-40, 235, 144, -68, -3, -107]),
        (tr("Dunkler"), [10, 0, -15, -70, -50, 0]),
    ]
}

/// Verlaufsumsetzung: Helligkeit → Farbe, mit Tiefen-, Mitten- und Lichterfarbe (linear).
public struct GradientMap: Codable, Equatable, Sendable {
    public var colors: [[Double]] = GradientMap.presets[1].1
    /// Lage der Mittenfarbe 5…95 %.
    public var midpoint = 50.0
    public var reverse = false
    public init() {}
    public static let presets: [(String, [[Double]])] = [
        (tr("Schwarzweiß"), [[0, 0, 0], [0.214, 0.214, 0.214], [1, 1, 1]]),
        (tr("Teal & Orange"), [[0.0, 0.035, 0.06], [0.2, 0.19, 0.17], [1.0, 0.7, 0.4]]),
        (tr("Warm"), [[0.03, 0.01, 0.0], [0.33, 0.18, 0.08], [1.0, 0.93, 0.78]]),
        (tr("Kühl"), [[0.0, 0.01, 0.04], [0.14, 0.2, 0.3], [0.85, 0.95, 1.0]]),
        (tr("Abendrot"), [[0.03, 0.0, 0.05], [0.6, 0.15, 0.1], [1.0, 0.85, 0.45]]),
    ]
}

/// Maske verfeinern: Tonwertkorrektur auf der Maske, Dichte, Auswahl verkleinern/erweitern.
public struct MaskAdjust: Codable, Equatable, Sendable {
    /// Schwarz-/Weißpunkt 0…255.
    public var black = 0.0, white = 255.0
    /// Dichte 0…100: bei 50 % wird Schwarz zu 50 % Grau.
    public var density = 100.0
    /// Pixel (volle Auflösung): positiv = verkleinern, negativ = erweitern.
    public var choke = 0.0
    /// Weiche Kante in Pixeln (volle Auflösung).
    public var feather = 0.0
    public init() {}
    public var isIdentity: Bool { self == MaskAdjust() }
}

/// Lokale Verformung als grobes Verschiebungsgitter in normierten Basiskoordinaten (Anteil der Breite/Höhe).
public struct LocalWarp: Codable, Equatable, Sendable {
    public var cols: Int, rows: Int
    public var dx: [Float], dy: [Float]
    public init(cols: Int, rows: Int, dx: [Float], dy: [Float]) { self.cols = cols; self.rows = rows; self.dx = dx; self.dy = dy }
    /// Größte Verschiebung in Pixeln eines Bildes der Größe w×h.
    public func maxShift(width w: Double, height h: Double) -> Double {
        zip(dx, dy).map { (Double($0) * w * Double($0) * w + Double($1) * h * Double($1) * h).squareRoot() }.max() ?? 0
    }
}

/// `local` = Anpassungsebene: trägt alle Regler (Belichtung, Farbbalance, Kurve, Tonwerte).
/// `colorBalance`, `curves`, `levels` gibt es nur noch in älteren Varianten; sie werden beim Laden zu `local`.
/// Die übrigen sind Spezialebenen mit eigenem Inhalt.
public enum AdjustmentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case local, colorBalance, curves, levels, dodgeBurn, glow, vignette, skyGradient, depthMask, stars, repair
    case skyBackground, starReduce
    /// Ebenengruppe: wirkt mit eigener Maske, Deckkraft und Füllmethode auf das Ergebnis
    /// ihrer Ebenen.
    case group
    case hueSat, blackWhite, gradientMap, solidColor
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .local: tr("Anpassungsebene")
        case .colorBalance: tr("Farbbalance")
        case .curves: tr("Gradationskurven")
        case .levels: tr("Tonwertkorrektur")
        case .dodgeBurn: tr("Dodge & Burn")
        case .glow: tr("Glow")
        case .vignette: tr("Vignette")
        case .skyGradient: tr("Himmelsverlauf")
        case .depthMask: tr("Tiefenmaske")
        case .stars: tr("Sterne entrauschen")
        case .repair: tr("Reparatur")
        case .skyBackground: tr("Lichtverschmutzung")
        case .starReduce: tr("Sterne verkleinern")
        case .group: tr("Gruppe")
        case .hueSat: tr("Farbton/Sättigung")
        case .blackWhite: tr("Schwarzweiß")
        case .gradientMap: tr("Verlaufsumsetzung")
        case .solidColor: tr("Farbfläche")
        }
    }
    public var symbol: String {
        switch self {
        case .local: "slider.horizontal.3"
        case .colorBalance: "circle.lefthalf.filled"
        case .curves: "point.topleft.down.to.point.bottomright.curvepath"
        case .levels: "chart.bar"
        case .dodgeBurn: "paintbrush"
        case .glow: "sun.max"
        case .vignette: "circle.dashed"
        case .skyGradient: "rectangle.tophalf.filled"
        case .depthMask: "mountain.2"
        case .stars: "sparkles"
        case .repair: "bandage"
        case .skyBackground: "lightbulb.slash"
        case .starReduce: "smallcircle.filled.circle"
        case .group: "folder"
        case .hueSat: "drop.halffull"
        case .blackWhite: "circle.righthalf.filled"
        case .gradientMap: "rectangle.lefthalf.inset.filled"
        case .solidColor: "square.fill"
        }
    }
    /// Ebene mit gemalten Farbpixeln (statt nur Maske).
    public var hasPaint: Bool { self == .dodgeBurn }
    /// Spezialebene mit eigenem Inhalt (keine Anpassungsebene).
    public var isSpecial: Bool { ![.local, .colorBalance, .curves, .levels].contains(self) }
    /// Spezialebenen für das Menü „+“.
    public static let specials: [AdjustmentKind] = [.dodgeBurn, .glow, .vignette, .skyGradient, .depthMask, .stars,
                                                          .skyBackground, .starReduce]
    /// Einstellungs- und Füllebenen, die über die Regler der Anpassungsebene hinausgehen.
    public static let creative: [AdjustmentKind] = [.hueSat, .blackWhite, .gradientMap, .solidColor]
}

/// Ein Baustein in Station 4: Einstellungs- oder Füllebene über dem Composite, mit Deckkraft,
/// Füllmethode, Maske und Blend If. Alles parametrisch und jederzeit änderbar.
public struct Adjustment: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: AdjustmentKind
    public var name: String
    public var visible = true
    public var opacity = 1.0
    public var blend = LayerBlend.normal
    public var blendIf = BlendIf()
    public var mask = AdjustMask()
    /// Gemalte Maske vorhanden (liegt im Paket unter `light/<id>.mask`).
    public var hasPaintMask = false
    public var local = LocalSettings()
    public var colorBalance = ColorBalance()
    public var curves = Curves()
    public var levels = Levels()
    public var glow = Glow()
    /// Füllfarbe (Vignette, Himmelsverlauf), linear.
    public var fillColor: [Double] = [0, 0, 0]
    public var repairs: [RepairStroke] = []
    public var stars = StarNoise()
    public var skyBackground = SkyBackground()
    public var starReduce = StarReduce()
    /// Gruppe, in der die Ebene liegt (nil = oberste Ebene). Die Reihenfolge innerhalb der Gruppe ist die
    /// Reihenfolge in der Liste; die Gruppe selbst wirkt an ihrer eigenen Stelle.
    public var parent: UUID?
    /// Gruppe in der Ebenenliste zugeklappt.
    public var collapsed = false
    public var hueSat = HueSat()
    public var blackWhite = BlackWhite()
    public var gradientMap = GradientMap()
    /// Gruppe eines angewendeten Looks (`Look.id`); nil bei allen anderen Ebenen.
    public var lookID: String?

    public init(kind: AdjustmentKind) {
        self.kind = kind
        name = kind.title
        switch kind {
        case .local:
            mask.shape = .radial
        case .colorBalance:
            colorBalance = .complementary
        case .curves, .levels:
            break
        case .dodgeBurn:
            blend = .overlay
        case .glow:
            blend = .softLight
            opacity = 0.7
        case .vignette:
            blend = .softLight
            opacity = 0.6
            mask.shape = .radial
            mask.radiusX = 0.55; mask.radiusY = 0.4
            mask.feather = 90
            mask.invert = true
            // Dunkle Bereiche nicht noch dunkler machen (geteilter Regler).
            blendIf.underlying = [0, 90, 255, 255]
        case .skyGradient:
            blend = .softLight
            mask.shape = .linear
            mask.startX = 0.5; mask.startY = 0; mask.endX = 0.5; mask.endY = 0.45
        case .depthMask:
            // Klassisch: Ebene „Weiches Licht“, weißer Pinsel 10 % in die Felsen, Deckkraft der Ebene 70 %.
            blend = .softLight
            opacity = 0.35
            fillColor = [1, 1, 1]
            mask.depthEnabled = true
        case .stars:
            // Nur im Himmel (klassisch: Himmel auswählen, Ebenenmaske anwenden).
            mask.skyEnabled = true
        case .skyBackground, .starReduce:
            // Nur im Himmel: Vordergrund und Lichter am Boden bleiben unberührt.
            mask.skyEnabled = true
        case .repair, .group, .hueSat, .blackWhite:
            break
        case .gradientMap:
            // Farbtönung wie Teal & Orange: auf Weiches Licht, halb deckend.
            blend = .softLight
            opacity = 0.5
        case .solidColor:
            blend = .softLight
            opacity = 0.4
            fillColor = [1.0, 0.55, 0.2]
        }
    }

    /// Neue Anpassungsebene: gefüllt (Maske weiß, wirkt aufs ganze Bild) oder leer (erst malen).
    public static func layer(filled: Bool, name: String) -> Adjustment {
        var a = Adjustment(kind: .local)
        a.name = name
        a.mask.shape = filled ? .full : .brush
        return a
    }

    /// Anpassungen des Hintergrunds, die erst auf das Composite wirken (Farbbalance, Kurve, Tonwerte).
    public static func backgroundLook() -> Adjustment {
        var a = Adjustment(kind: .local)
        a.name = tr("Hintergrund")
        a.mask.shape = .full
        return a
    }

    /// Ändert nichts am Bild (Anpassungsebene mit Nullwerten).
    public var isNeutral: Bool {
        !kind.isSpecial && local.isZero && colorBalance.isZero && curves.isIdentity && levels.isIdentity
    }

    /// Lokale Einstellungen zurücksetzen (Maske bleibt).
    public mutating func resetSettings() {
        let fresh = Adjustment(kind: kind)
        hueSat = fresh.hueSat
        blackWhite = fresh.blackWhite
        gradientMap = fresh.gradientMap
        local = fresh.local
        colorBalance = ColorBalance()
        curves = fresh.curves
        levels = fresh.levels
        glow.size = fresh.glow.size; glow.spread = fresh.glow.spread; glow.count = fresh.glow.count
    }

    /// „Umkehren“: das genaue Gegenteil der sichtbaren Maske, noch einmal geschaltet wieder die alte.
    public mutating func setInverted(_ on: Bool) {
        guard on != mask.isInverted else { return }
        if hasPaintMask && mask.paintLast { mask.invertPainted.toggle() }
        else if mask.invertRanges { mask.invertRanges = false }
        else if mask.invert { mask.invert = false }
        else if mask.hasRange { mask.invertRanges = true }
        else { mask.invert = true }
    }

    /// Nach einer Änderung an der Maske: War die Ebene umgekehrt und damit leer (volle Fläche), bliebe auch ein neu
    /// gewählter Himmel oder Bereich leer. Dann gilt nur noch die neue Auswahl.
    public mutating func dropEmptyInvert(before old: AdjustMask) {
        guard !old.hasRange, mask.hasRange, mask.shape == .full, !hasPaintMask, mask.invert else { return }
        mask.invert = false
    }

    /// Vor dem ersten Strich in die gemalte Maske.
    public mutating func beginPaintMask() {
        guard !hasPaintMask else { return }
        foldPaintedInvert()
        hasPaintMask = true
        // Nur gemalt: Das Gemalte ist die Form selbst.
        mask.paintLast = mask.shape != .brush
        if mask.shape == .full, mask.invert, !mask.hasRange {
            // Umgekehrte volle Fläche ist leer; auch darauf soll man malen können.
            mask.invert = false
            mask.invertPainted = true
        }
    }

    /// Gemalte Maske weg, die Form bleibt, wie sie ist.
    public mutating func removePaintMask() {
        hasPaintMask = false
        mask.paintLast = false
        foldPaintedInvert()
    }

    private mutating func foldPaintedInvert() {
        guard mask.invertPainted else { return }
        mask.invertPainted = false
        if mask.hasRange { mask.invertRanges.toggle() } else { mask.invert.toggle() }
    }

    /// Form „Nur gemalt“.
    public mutating func usePaintedShape() {
        mask.shape = .brush
        // Gemalt wurde auf die umgekehrte Form; ohne Form zählt nur noch das Gemalte.
        if hasPaintMask && mask.paintLast { mask.invert = false }
    }

    /// Die gemalte Maske wirkt umgekehrt: Malen muss dann Schwarz auftragen, Radieren Weiß.
    public var paintMaskFlipped: Bool { mask.paintLast ? mask.invertPainted : mask.isInverted }

    /// Der erste Strich mit dem Pinsel bliebe ohne Wirkung: Die Maske ist nicht gemalt, Malen kann sie nicht erweitern.
    public var paintingAddsNothing: Bool {
        guard !kind.hasPaint, !hasPaintMask, mask.shape != .brush else { return false }
        var a = self
        a.beginPaintMask()
        return !a.paintMaskFlipped
    }

    /// Kopie mit neuer ID (Maske duplizieren); `invert` kehrt die Maske um.
    public func duplicate(invert: Bool) -> Adjustment {
        var c = self
        c.id = UUID()
        c.name = name + (invert ? tr(" (umgekehrt)") : tr(" Kopie"))
        if invert { c.setInverted(!mask.isInverted) }
        return c
    }
}

// MARK: - Kurven

extension Curves {
    /// Monotone kubische Interpolation (Fritsch–Carlson): keine Überschwinger wie bei Spline-Kurven.
    public static func evaluate(_ pts: [[Double]], at x: Double) -> Double {
        let p = pts.sorted { $0[0] < $1[0] }
        guard p.count >= 2 else { return x }
        if x <= p[0][0] { return p[0][1] }
        if x >= p[p.count - 1][0] { return p[p.count - 1][1] }
        let n = p.count
        var d = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { d[i] = (p[i + 1][1] - p[i][1]) / max(p[i + 1][0] - p[i][0], 1e-6) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]; m[n - 1] = d[n - 2]
        for i in 1..<(n - 1) { m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2 }
        for i in 0..<(n - 1) where d[i] != 0 {
            let a = m[i] / d[i], b = m[i + 1] / d[i]
            let s = a * a + b * b
            if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] }
        }
        var k = 0
        while k < n - 2 && x > p[k + 1][0] { k += 1 }
        let h = p[k + 1][0] - p[k][0], t = (x - p[k][0]) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * p[k][1] + (t3 - 2 * t2 + t) * h * m[k]
            + (-2 * t3 + 3 * t2) * p[k + 1][1] + (t3 - t2) * h * m[k + 1]
    }

    /// Tabelle mit `n` Werten je Kanal (RGB, R, G, B).
    public func lut(_ n: Int = 1024) -> [[Float]] {
        points.map { pts in (0..<n).map { Float(Self.evaluate(pts, at: Double($0) / Double(n - 1))) } }
    }
}

extension Levels {
    /// Als Kurve (RGB-Kanal), damit Kurven und Tonwertkorrektur denselben Kernel nutzen.
    public func lut(_ n: Int = 1024) -> [[Float]] {
        let rgb = (0..<n).map { i -> Float in
            let x = Double(i) / Double(n - 1) * 255
            var v = min(max((x - inBlack) / max(inWhite - inBlack, 1), 0), 1)
            v = pow(v, 1 / max(gamma, 0.01))
            return Float((outBlack + v * (outWhite - outBlack)) / 255)
        }
        let id = (0..<n).map { Float($0) / Float(n - 1) }
        return [rgb, id, id, id]
    }
}

// MARK: - Laden mit Vorgabewerten

/// Fehlende Schlüssel (ältere Projektdateien, neue Regler) bekommen ihren Vorgabewert.
extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) throws -> T { try decodeIfPresent(T.self, forKey: key) ?? fallback }
}

extension Adjustment {
    enum CodingKeys: String, CodingKey {
        case id, kind, name, visible, opacity, blend, blendIf, mask, hasPaintMask, local, colorBalance, curves, levels
        case glow, fillColor, repairs, stars, skyBackground, starReduce
        case parent, collapsed, hueSat, blackWhite, gradientMap, lookID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(AdjustmentKind.self, forKey: .kind))
        id = try c.value(.id, id)
        name = try c.value(.name, name)
        visible = try c.value(.visible, visible)
        opacity = try c.value(.opacity, opacity)
        blend = try c.value(.blend, blend)
        blendIf = try c.value(.blendIf, blendIf)
        mask = try c.value(.mask, mask)
        hasPaintMask = try c.value(.hasPaintMask, hasPaintMask)
        local = try c.value(.local, local)
        colorBalance = try c.value(.colorBalance, colorBalance)
        curves = try c.value(.curves, curves)
        levels = try c.value(.levels, levels)
        glow = try c.value(.glow, glow)
        fillColor = try c.value(.fillColor, fillColor)
        repairs = try c.value(.repairs, repairs)
        stars = try c.value(.stars, stars)
        skyBackground = try c.value(.skyBackground, skyBackground)
        starReduce = try c.value(.starReduce, starReduce)
        parent = try c.value(.parent, parent)
        collapsed = try c.value(.collapsed, collapsed)
        hueSat = try c.value(.hueSat, hueSat)
        blackWhite = try c.value(.blackWhite, blackWhite)
        gradientMap = try c.value(.gradientMap, gradientMap)
        lookID = try c.decodeIfPresent(String.self, forKey: .lookID)
        // Frühere Einzel-Bausteine sind jetzt Anpassungsebenen mit allen Reglern.
        if [.colorBalance, .curves, .levels].contains(kind) { kind = .local }
        sanitize()
    }
}

extension AdjustMask {
    /// Schwarz- und Weißpunkt für die KI-Tiefe: weicher Übergang um die Mitte.
    public static let aiDepthRange = (80.0, 180.0)

    /// Tiefenmaske aus dem KI-Modell: Vordergrund (`near`) oder Hintergrund.
    public mutating func useAIDepth(near: Bool) {
        depthEnabled = true
        depthAI = true
        depthShadows = near
        (depthBlack, depthWhite) = Self.aiDepthRange
    }

    enum CodingKeys: String, CodingKey {
        case shape, centerX, centerY, radiusX, radiusY, angle, feather, startX, startY, endX, endY
        case invert, invertRanges, paintLast, invertPainted
        case lumEnabled, lumLow, lumHigh, lumSmooth, hueEnabled, hue, hueWidth
        case depthEnabled, depthShadows, depthBlack, depthWhite, depthAI, skyEnabled, skyInvert, lumSubtract, hueSubtract
        case subjectEnabled, subjectInvert
        case density
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        shape = try c.value(.shape, shape)
        centerX = try c.value(.centerX, centerX); centerY = try c.value(.centerY, centerY)
        radiusX = try c.value(.radiusX, radiusX); radiusY = try c.value(.radiusY, radiusY)
        angle = try c.value(.angle, angle); feather = try c.value(.feather, feather)
        startX = try c.value(.startX, startX); startY = try c.value(.startY, startY)
        endX = try c.value(.endX, endX); endY = try c.value(.endY, endY)
        invert = try c.value(.invert, invert); invertRanges = try c.value(.invertRanges, invertRanges)
        paintLast = try c.value(.paintLast, paintLast); invertPainted = try c.value(.invertPainted, invertPainted)
        lumEnabled = try c.value(.lumEnabled, lumEnabled)
        lumLow = try c.value(.lumLow, lumLow); lumHigh = try c.value(.lumHigh, lumHigh); lumSmooth = try c.value(.lumSmooth, lumSmooth)
        hueEnabled = try c.value(.hueEnabled, hueEnabled); hue = try c.value(.hue, hue); hueWidth = try c.value(.hueWidth, hueWidth)
        depthEnabled = try c.value(.depthEnabled, depthEnabled); depthShadows = try c.value(.depthShadows, depthShadows)
        depthBlack = try c.value(.depthBlack, depthBlack); depthWhite = try c.value(.depthWhite, depthWhite)
        depthAI = try c.value(.depthAI, depthAI)
        skyEnabled = try c.value(.skyEnabled, skyEnabled); skyInvert = try c.value(.skyInvert, skyInvert)
        subjectEnabled = try c.value(.subjectEnabled, subjectEnabled); subjectInvert = try c.value(.subjectInvert, subjectInvert)
        lumSubtract = try c.value(.lumSubtract, lumSubtract); hueSubtract = try c.value(.hueSubtract, hueSubtract)
        density = try c.value(.density, density)
    }
}
