import Foundation

/// Entwicklungseinstellungen einer Serie. Regler von −100…100.
public struct DevelopSettings: Codable, Equatable, Sendable {
    /// Weißabgleich in Kelvin / Tönung; nil = wie aufgenommen.
    public var temperature: Double?
    public var tint: Double?
    public var exposure = 0.0
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public var clarity = 0.0
    public var dehaze = 0.0
    public var vibrance = 0.0
    public var saturation = 0.0
    public var hsl = HSL()
    public var sharpen = Sharpen()
    /// Objektivkorrektur (Verzeichnung, CA) über CIRAWFilter.
    public var lensCorrection = true
    /// Rauschreduzierung von CIRAWFilter, 0…100; nil = Apples Vorgabe für die ISO-Stufe.
    public var noiseReduction: Double?
    /// Vignette nach der Profilkorrektur: negativ = Ränder dunkler (Profilvignette teilweise zurück).
    public var vignette = 0.0
    /// Rechenart der Entwicklung. Fehlt der Schlüssel in der Datei (nil), rechnet die Variante wie früher (1).
    /// 2 = Regler ab 0.5.7, 3 = Farben um die Sonne, Tiefen, Himmels- und Motivmaske ab 0.5.8,
    /// 4 = Himmelsmaske mit Tiefenmodell ab 0.5.9.
    public static let currentProcess = 4
    public var process: Int? = DevelopSettings.currentProcess
    /// Rechnet noch mit den ursprünglichen Reglern (Rechenart 1).
    public var isLegacy: Bool { (process ?? 1) < 2 }

    public init() {}

    public struct HSL: Codable, Equatable, Sendable {
        public static let bands = [tr("Rot"), tr("Orange"), tr("Gelb"), tr("Grün"), tr("Aqua"), tr("Blau"), tr("Lila"), tr("Magenta")]
        public var hue = [Double](repeating: 0, count: 8)
        public var saturation = [Double](repeating: 0, count: 8)
        public var luminance = [Double](repeating: 0, count: 8)
        public init() {}
    }

    public struct Sharpen: Codable, Equatable, Sendable {
        public var amount = 0.0
        public var radius = 1.0
        public var detail = 25.0
        /// 0 = überall schärfen, 100 = nur an starken Kanten (Himmel bleibt ungeschärft).
        public var masking = 0.0
        public init() {}
    }

    /// Bewährte Standardwerte:
    /// ausgewogene Lichter-/Tiefenzeichnung, feiner Kontrast, natürliche Klarheit ohne künstliche HSL-Blau-Abdunkelung.
    public static var standard: DevelopSettings {
        var d = DevelopSettings()
        d.contrast = 6
        d.highlights = -18
        d.shadows = 14
        d.blacks = -4
        d.clarity = 8
        d.vibrance = 6
        d.sharpen = Sharpen()
        d.sharpen.amount = 45
        d.sharpen.radius = 0.9
        d.sharpen.detail = 30
        d.sharpen.masking = 40
        return d
    }

    /// Vorgabe: knackiger Mitteltonkontrast, gezeichnete Lichter und Tiefen.
    public static var crispContrast: DevelopSettings {
        var d = DevelopSettings.standard
        d.contrast = 12
        d.highlights = -30
        d.shadows = 18
        d.whites = 6
        d.blacks = -8
        d.clarity = 12
        d.vibrance = 8
        return d
    }

    /// Vorgabe: offene Tiefen, Dunstentfernung und Mikrokontrast.
    public static var openShadows: DevelopSettings {
        var d = DevelopSettings.standard
        d.contrast = 8
        d.highlights = -40
        d.shadows = 28
        d.whites = 8
        d.blacks = -10
        d.clarity = 18
        d.dehaze = 14
        d.vibrance = 10
        return d
    }

    /// Startpunkt für die Milchstraße: Weißabgleich der Kamera mit etwas Magenta gegen den Grünstich (eine feste
    /// Temperatur machte Aufnahmen mit 3000–3600 K orange), aufhellen, Tiefen und Schwarz senken, damit sich die
    /// Milchstraße vom Himmel abhebt, Klarheit und Dunst für ihre Struktur, kaum schärfen (nur Kanten, der Himmel
    /// bleibt glatt).
    public static var milkyWay: DevelopSettings {
        var d = DevelopSettings()
        d.tint = 7
        d.exposure = 0.7
        d.contrast = 15
        d.highlights = -30
        d.shadows = -25
        d.whites = 20
        d.blacks = -25
        d.clarity = 35
        d.dehaze = 30
        d.vibrance = 8
        d.sharpen.amount = 25
        d.sharpen.radius = 1.0
        d.sharpen.detail = 25
        d.sharpen.masking = 70
        return d
    }
}

/// Abweichungen einer einzelnen Aufnahme von der Serienentwicklung („Angleichen“). Look-Werte
/// (Klarheit, Dunst, Schärfe, Optik) gibt es hier bewusst nicht – sie sind serienweit gekoppelt.
public struct FrameAdjust: Codable, Equatable, Sendable {
    public var exposure = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public init() {}
    public var isZero: Bool { self == FrameAdjust() }

    enum CodingKeys: String, CodingKey { case exposure, highlights, shadows, whites, blacks }
    /// Ältere Projektdateien kennen Weiß und Schwarz noch nicht.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.value(.exposure, 0.0); highlights = try c.value(.highlights, 0.0); shadows = try c.value(.shadows, 0.0)
        whites = try c.value(.whites, 0.0); blacks = try c.value(.blacks, 0.0)
    }
}

/// Einstellungen für Time-Blend (Day-to-Night) und Time-Slice (Zeitscheiben).
public struct TimeBlendConfig: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Identifiable, Sendable {
        case smoothGradient
        case verticalSlices
        case diagonalSlices
        case horizontalSlices
        case radialSlices

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .smoothGradient: tr("Fließender Verlauf")
            case .verticalSlices: tr("Vertikale Streifen")
            case .diagonalSlices: tr("Diagonale Streifen")
            case .horizontalSlices: tr("Horizontale Streifen")
            case .radialSlices: tr("Radiale Scheiben")
            }
        }

        public var symbol: String {
            switch self {
            case .smoothGradient: "slider.horizontal.below.rectangle"
            case .verticalSlices: "rectangle.split.3x1"
            case .diagonalSlices: "skew"
            case .horizontalSlices: "rectangle.split.1x2"
            case .radialSlices: "circle.pie.fill"
            }
        }
    }

    public var style: Style = .smoothGradient
    /// Richtungswinkel in Grad (0° = links nach rechts, 90° = oben nach unten)
    public var angleDegrees: Double = 0.0
    /// Weichheit des Verlaufs (0 = hart, 100 = maximal weich)
    public var feather: Double = 60.0
    /// Trennfuge / Spaltbreite bei Streifen in Pixeln
    public var gapWidth: Double = 0.0
    /// Automatische Nachtlichter / Fenster-Intensität (0…100)
    public var nightLightsIntensity: Double = 0.0
    /// Chronologische Richtung umkehren (z. B. Nacht nach Tag statt Tag nach Nacht)
    public var reverseOrder: Bool = false

    public init(style: Style = .smoothGradient,
                angleDegrees: Double = 0.0,
                feather: Double = 60.0,
                gapWidth: Double = 0.0,
                nightLightsIntensity: Double = 0.0,
                reverseOrder: Bool = false) {
        self.style = style
        self.angleDegrees = angleDegrees
        self.feather = feather
        self.gapWidth = gapWidth
        self.nightLightsIntensity = nightLightsIntensity
        self.reverseOrder = reverseOrder
    }
}

/// Ablauf einer Variante: bestimmt, welche Stationen es gibt. Später kommt Makro (Fokusreihe) dazu.
public enum Workflow: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Landschaft: Sichten → Entwickeln → Kombinieren → Licht & Farbe → Export.
    case landscape
    /// Einzelbild: Sichten → Entwickeln → Export; das „Composite“ ist die Aufnahme selbst.
    case single
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .landscape: tr("Landschaft")
        case .single: tr("Einzelbild")
        }
    }
    public var symbol: String {
        switch self {
        case .landscape: "mountain.2"
        case .single: "photo"
        }
    }
}

/// Wo Ebenen & Masken wirken: über dem Composite (Licht & Farbe) oder auf einer Aufnahme (Entwickeln).
public enum EditScope: Hashable, Sendable {
    case composite
    case frame(UUID)
}

public struct Frame: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var info: PhotoInfo
    public var role: Role
    public var adjust = FrameAdjust()
    /// Ebenen & Masken dieser Aufnahme (Entwickeln), von unten nach oben. Sie wirken vor dem Kombinieren.
    public var adjustments: [Adjustment] = []
    /// Rolle vor „Nicht verwenden“ – wird beim Wieder-Verwenden zurückgegeben.
    public var lastRole: Role?

    public init(info: PhotoInfo, role: Role) {
        self.info = info
        self.role = role
    }

    enum CodingKeys: String, CodingKey { case id, info, role, adjust, adjustments, lastRole }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        info = try c.decode(PhotoInfo.self, forKey: .info)
        role = try c.decode(Role.self, forKey: .role)
        adjust = try c.decodeIfPresent(FrameAdjust.self, forKey: .adjust) ?? FrameAdjust()
        adjustments = try c.decodeIfPresent([Adjustment].self, forKey: .adjustments) ?? []
        lastRole = try c.decodeIfPresent(Role.self, forKey: .lastRole)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(info, forKey: .info)
        try c.encode(role, forKey: .role)
        try c.encode(adjust, forKey: .adjust)
        if !adjustments.isEmpty { try c.encode(adjustments, forKey: .adjustments) }
        try c.encodeIfPresent(lastRole, forKey: .lastRole)
    }

    public var url: URL { info.url }
}

extension Project {
    /// Aufnahme verwenden oder nicht (Kombinieren, Filmstreifen). Beim Wieder-Verwenden gilt die frühere Rolle,
    /// sonst nach Belichtung: deutlich anders als die Basis → Belichtung (Himmel), sonst Fokusschritt.
    public mutating func setUsed(_ id: UUID, _ used: Bool) {
        guard let i = frames.firstIndex(where: { $0.id == id }), frames[i].role != .base else { return }
        if used {
            guard frames[i].role == .unused else { return }
            frames[i].role = frames[i].lastRole ?? suggestedRole(for: frames[i].info)
        } else {
            guard frames[i].role != .unused else { return }
            frames[i].lastRole = frames[i].role
            frames[i].role = .unused
        }
    }

    /// Rolle für eine hinzugenommene Aufnahme (Vergleich der Belichtung mit der Basis).
    public func suggestedRole(for info: PhotoInfo) -> Role {
        guard let b = frames.first(where: { $0.role == .base })?.info.exposureValue, let e = info.exposureValue else { return .focus }
        return abs(e - b) >= 0.6 ? .exposure : .focus
    }

    /// Aufnahmen hinzufügen (schon enthaltene werden übersprungen). Liefert die Zahl der neuen.
    @discardableResult
    public mutating func addFrames(_ infos: [PhotoInfo]) -> Int {
        let have = Set(frames.map { $0.url.standardizedFileURL })
        var n = 0
        for info in infos where !have.contains(info.url.standardizedFileURL) {
            frames.append(Frame(info: info, role: suggestedRole(for: info)))
            n += 1
        }
        return n
    }
}

/// Ein Projekt = ein fertiges Bild: Serie, Rollen, Entwicklung, später Ebenen und Masken.
/// Gespeichert als Paket-Ordner `NAME.landscape` mit `project.json`; die RAWs bleiben unverändert.
public struct Project: Codable, Equatable, Sendable {
    public var version = 1
    public var name: String
    public var frames: [Frame]
    public var develop = DevelopSettings.standard
    /// Ebenenstapel von unten nach oben (Station 3). Leer = noch nicht aufgebaut.
    public var layers: [Layer] = []
    /// Zuschnitt in normierten Koordinaten (0…1, Ursprung oben links); nil = ganzes Bild.
    public var crop: CropRect?
    /// Bausteine von Station 4 („Licht & Farbe“) über dem Composite, von unten nach oben.
    public var adjustments: [Adjustment] = []
    /// Farbbalance, Kurve und Tonwerte des Hintergrunds (wirken auf das Composite unter allen Ebenen).
    public var backgroundLook = Adjustment.backgroundLook()
    /// Einstellungen für Time-Blend (Day-to-Night) und Time-Slice (Zeitscheiben).
    public var timeBlend = TimeBlendConfig()

    /// Was in Licht & Farbe auf das Composite gerechnet wird: Hintergrund-Look, dann die Ebenen.
    public var lightStack: [Adjustment] { stamped((backgroundLook.isNeutral ? [] : [backgroundLook]) + adjustments) }

    /// Rechnet mit einer früheren Rechenart und lässt sich umstellen.
    public var usesOlderProcess: Bool { (develop.process ?? 1) < DevelopSettings.currentProcess }

    /// Umstellen änderte nur die Himmelsmaske (0.5.8, Rechenart 3).
    public var onlySkyIsOlder: Bool { develop.process == 3 && usesOlderProcess }

    /// Umstellen kann das Bild ändern: Aus Rechenart 3 nur mit Himmelsebenen oder kombinierten Aufnahmen.
    public var gainsFromCurrentProcess: Bool {
        guard onlySkyIsOlder else { return usesOlderProcess }
        return layers.count > 1 || allAdjustments.contains { $0.mask.skyEnabled }
    }

    /// Die Ausgangsbilder sind RAW (Lichterreserve): entscheidet die Basis, sonst die erste genutzte Aufnahme.
    public var hasReserve: Bool {
        let f = frames.first { $0.role == .base } ?? frames.first { $0.role != .unused }
        return f.map { ImageLoader.rawExtensions.contains($0.url.pathExtension.lowercased()) } ?? false
    }

    /// Ebenen zum Rechnen mit Rechenart und Reserve versehen (nur zum Rendern, nie ins Projekt zurückschreiben).
    public func stamped(_ list: [Adjustment]) -> [Adjustment] {
        list.stamped(process: develop.process ?? 1, reserve: hasReserve)
    }

    /// Ablauf (Landschaft, Einzelbild); ältere Varianten mit nur einer Aufnahme gelten als Einzelbild.
    public var workflow = Workflow.landscape

    enum CodingKeys: String, CodingKey { case version, name, workflow, frames, develop, layers, crop, adjustments, backgroundLook, timeBlend, relativePaths }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decode(String.self, forKey: .name)
        frames = try c.decode([Frame].self, forKey: .frames)
        develop = try c.decode(DevelopSettings.self, forKey: .develop)
        layers = try c.decodeIfPresent([Layer].self, forKey: .layers) ?? []
        crop = try c.decodeIfPresent(CropRect.self, forKey: .crop)
        adjustments = try c.decodeIfPresent([Adjustment].self, forKey: .adjustments) ?? []
        backgroundLook = try c.decodeIfPresent(Adjustment.self, forKey: .backgroundLook) ?? .backgroundLook()
        timeBlend = try c.decodeIfPresent(TimeBlendConfig.self, forKey: .timeBlend) ?? TimeBlendConfig()
        relativePaths = try c.decodeIfPresent([String].self, forKey: .relativePaths)
        workflow = try c.decodeIfPresent(Workflow.self, forKey: .workflow) ?? (frames.count == 1 ? .single : .landscape)
        try sanitize()
        if workflow == .single { ensureSingleLayer() }
    }

    /// Einzelbild: eine Ebene mit der Basisaufnahme, damit Zuschnitt, Export und Licht & Farbe wie gewohnt arbeiten.
    public mutating func ensureSingleLayer() {
        guard layers.isEmpty, let f = frames.first(where: { $0.role == .base }) ?? frames.first else { return }
        layers = [Layer(frameID: f.id)]
    }

    public func frame(_ id: UUID) -> Frame? { frames.first { $0.id == id } }

    /// Ebenenliste, an der gerade gearbeitet wird: über dem Composite oder auf einer einzelnen Aufnahme.
    public subscript(edits scope: EditScope) -> [Adjustment] {
        get {
            switch scope {
            case .composite: adjustments
            case .frame(let id): frames.first { $0.id == id }?.adjustments ?? []
            }
        }
        set {
            switch scope {
            case .composite: adjustments = newValue
            case .frame(let id): if let i = frames.firstIndex(where: { $0.id == id }) { frames[i].adjustments = newValue }
            }
        }
    }

    /// Alle Ebenen (Composite und Aufnahmen), z. B. um ihre gemalten Masken zu speichern.
    public var allAdjustments: [Adjustment] { adjustments + frames.flatMap(\.adjustments) }

    public init(name: String, frames: [Frame]) {
        self.name = name
        self.frames = frames
    }

    public init(series: Series, name: String? = nil) {
        let frames = zip(series.photos, series.roles).map { Frame(info: $0, role: $1) }
        let n = name ?? series.photos.first.map { $0.url.deletingPathExtension().lastPathComponent } ?? tr("Variante")
        self.init(name: n, frames: frames)
    }

    public var focusFrames: [Frame] { frames.filter { $0.role.isFocusMember } }

    // MARK: Speichern und Laden

    public static let fileExtension = "landscape"
    static let manifestName = "project.json"

    public func save(to package: URL) throws {
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        var copy = self
        // Pfade zusätzlich relativ zum Paket speichern, damit Projekt + RAW-Ordner verschiebbar bleiben.
        copy.relativePaths = frames.map { Self.relativePath(from: package.deletingLastPathComponent(), to: $0.url) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try ForeignFiles.write(enc.encode(copy), to: package.appendingPathComponent(Self.manifestName))
    }

    public static func load(from package: URL) throws -> Project {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var p = try dec.decode(Project.self, from: Data(contentsOf: package.appendingPathComponent(manifestName)))
        // Fehlt eine RAW am gespeicherten Ort, über den relativen Pfad suchen.
        if let rel = p.relativePaths, rel.count == p.frames.count {
            let base = package.deletingLastPathComponent()
            for i in p.frames.indices where !FileManager.default.fileExists(atPath: p.frames[i].url.path) {
                let alt = base.appendingPathComponent(rel[i]).standardizedFileURL
                if FileManager.default.fileExists(atPath: alt.path) { p.frames[i].info.url = alt }
            }
        }
        p.relativePaths = nil
        return p
    }

    var relativePaths: [String]?

    static func relativePath(from base: URL, to file: URL) -> String {
        let b = base.standardizedFileURL.pathComponents, f = file.standardizedFileURL.pathComponents
        var i = 0
        while i < min(b.count, f.count) && b[i] == f[i] { i += 1 }
        return (Array(repeating: "..", count: b.count - i) + f[i...]).joined(separator: "/")
    }
}

public struct CropRect: Codable, Equatable, Sendable {
    public var x, y, width, height: Double
    /// Drehung des Bildes in Grad um die Mitte des Zuschnitts, positiv = im Uhrzeigersinn (Horizont gerade).
    public var angle: Double?
    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }
    public var rotation: Double { angle ?? 0 }
    public var centerX: Double { x + width / 2 }
    public var centerY: Double { y + height / 2 }

    /// Liegt der (gedrehte) Zuschnitt ganz in einem Bild ohne leere Ränder (W × H Pixel)? `scale` vergrößert bzw.
    /// verkleinert ihn um seine Mitte. Für Einzelbilder; mit ausgerichteten Ebenen prüft `CompositeEngine.cropIsValid`.
    public func liesInside(width W: Double, height H: Double, scale s: Double = 1) -> Bool {
        let th = rotation * .pi / 180
        let w = width * W * s, h = height * H * s, cx = centerX * W, cy = centerY * H
        let eps = 1e-6 * max(W, H)
        for (u, v) in [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)] {
            let dx = u * w, dy = v * h
            let x = cx + cos(th) * dx + sin(th) * dy, y = cy - sin(th) * dx + cos(th) * dy
            if x < -eps || y < -eps || x > W + eps || y > H + eps { return false }
        }
        return true
    }

    /// Um die Mitte so weit verkleinert, dass er ins Bild passt; `grow`: so groß wie möglich (nach dem Drehen).
    public func fitted(width W: Double, height H: Double, grow: Bool = false) -> CropRect {
        if !grow && liesInside(width: W, height: H) { return self }
        var lo = 0.0, hi = grow ? 1 / max(width, height) * 1.5 : 1.0
        for _ in 0..<24 { let m = (lo + hi) / 2; if liesInside(width: W, height: H, scale: m) { lo = m } else { hi = m } }
        var r = self
        r.width = width * lo; r.height = height * lo
        r.x = centerX - r.width / 2; r.y = centerY - r.height / 2
        return r
    }

    /// In der gedrehten Anzeige (dort steht der Rahmen gerade) um (dx, dy) Pixel eines Bildes W × H verschoben,
    /// y nach unten. Geht das nicht ganz, gleitet der Rahmen am Rand des gültigen Bereichs entlang: jede Richtung
    /// für sich so weit wie möglich. Gilt für Ziehen mit der Maus und die Pfeiltasten.
    public func moved(dx: Double, dy: Double, width W: Double, height H: Double, isValid: (CropRect) -> Bool) -> CropRect {
        let t = rotation * .pi / 180
        func at(_ tx: Double, _ ty: Double) -> CropRect {
            let ex = dx * tx, ey = dy * ty
            var r = self
            r.x += (cos(t) * ex + sin(t) * ey) / W
            r.y += (-sin(t) * ex + cos(t) * ey) / H
            return r
        }
        if isValid(at(1, 1)) || !isValid(at(0, 0)) { return at(1, 1) }
        func bisect(_ ok: (Double) -> Bool) -> Double {
            var lo = 0.0, hi = 1.0
            for _ in 0..<14 { let m = (lo + hi) / 2; if ok(m) { lo = m } else { hi = m } }
            return lo
        }
        let tx = isValid(at(1, 0)) ? 1 : bisect { isValid(at($0, 0)) }
        let ty = isValid(at(tx, 1)) ? 1 : bisect { isValid(at(tx, $0)) }
        return at(tx, ty)
    }

    /// Größter mittiger Zuschnitt mit Seitenverhältnis `aspect` (Breite/Höhe in Pixeln) in einem Bild mit `baseAspect`.
    public static func centered(aspect: Double, baseAspect: Double) -> CropRect {
        let k = aspect / baseAspect, w = min(1, k), h = min(1, 1 / k)
        return CropRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }
}

extension DevelopSettings {
    /// Setzt einen Regler über seinen Namen (CLI, Tests): z. B. "shadows", "sharpen.amount", "hsl.lum.5".
    public mutating func set(_ key: String, _ v: Double) throws {
        let parts = key.split(separator: ".").map(String.init)
        switch parts[0] {
        case "temperature": temperature = v
        case "tint": tint = v
        case "exposure": exposure = v
        case "contrast": contrast = v
        case "highlights": highlights = v
        case "shadows": shadows = v
        case "whites": whites = v
        case "blacks": blacks = v
        case "clarity": clarity = v
        case "dehaze": dehaze = v
        case "vibrance": vibrance = v
        case "saturation": saturation = v
        case "vignette": vignette = v
        case "nr": noiseReduction = v
        case "process": process = v.isFinite ? Int(min(max(v, 1), Double(Self.currentProcess))) : process
        case "lens": lensCorrection = v != 0
        case "sharpen" where parts.count == 2:
            switch parts[1] {
            case "amount": sharpen.amount = v
            case "radius": sharpen.radius = v
            case "detail": sharpen.detail = v
            case "masking": sharpen.masking = v
            default: throw LPError.message(tr("Unbekannter Regler \(key)"))
            }
        case "hsl" where parts.count == 3:
            guard let i = Int(parts[2]), (0..<8).contains(i) else { throw LPError.message(tr("Band 0…7")) }
            switch parts[1] {
            case "hue": hsl.hue[i] = v
            case "sat": hsl.saturation[i] = v
            case "lum": hsl.luminance[i] = v
            default: throw LPError.message(tr("Unbekannter Regler \(key)"))
            }
        default: throw LPError.message(tr("Unbekannter Regler \(key)"))
        }
    }
}
