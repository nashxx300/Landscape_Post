import Foundation
import LandscapeCore

/// Worauf ein Regler wirkt: den Hintergrund (Entwicklung der Serie bzw. Hintergrund-Look), eine Ebene in
/// Ebenen & Masken oder eine einzelne Aufnahme (Abweichung nur für diese Aufnahme).
public enum ParamTarget: Equatable, Sendable {
    case background
    case layer(UUID)
    case frame(UUID)
}

/// Jeder Regler der Bearbeitung, unabhängig davon, wo er in der Oberfläche steht.
public enum ParamID: Hashable, Sendable {
    // Weißabgleich, Belichtung, Präsenz – Hintergrund und Anpassungsebenen
    case temperature, tint
    case exposure, contrast, highlights, shadows, whites, blacks
    case clarity, dehaze, vibrance, saturation
    /// Farbbalance: Bereich (0 Tiefen, 1 Mitteltöne, 2 Lichter), Kanal (0 Cyan–Rot, 1 Magenta–Grün, 2 Gelb–Blau).
    case balance(range: Int, channel: Int)
    /// Tonwerte.
    case levelsInBlack, levelsGamma, levelsInWhite, levelsOutBlack, levelsOutWhite
    /// Farbmischer: Modus (0 Farbton, 1 Sättigung, 2 Luminanz), Farbband 0…7.
    case hsl(mode: Int, band: Int)
    case sharpenAmount, sharpenRadius, sharpenDetail, sharpenMasking
    /// Hintergrund: Rauschreduzierung des RAW-Konverters; Ebene: Entrauschen in der Maske.
    case noiseReduction
    // Nur Ebenen
    case colorNoise
    // Nur Hintergrund
    case vignette
    // Nur eine Aufnahme
    case frameExposure, frameHighlights, frameShadows, frameWhites, frameBlacks

    /// Regler im Panel „Belichtung“.
    public static let exposureGroup: [ParamID] = [.exposure, .contrast, .highlights, .shadows, .whites, .blacks]
    public static let presenceGroup: [ParamID] = [.clarity, .dehaze, .vibrance, .saturation]
    public static let levelsGroup: [ParamID] = [.levelsInBlack, .levelsGamma, .levelsInWhite, .levelsOutBlack, .levelsOutWhite]
    public static let sharpenGroup: [ParamID] = [.sharpenAmount, .sharpenRadius, .sharpenDetail, .sharpenMasking]
    public static let frameGroup: [ParamID] = [.frameExposure, .frameHighlights, .frameShadows, .frameWhites, .frameBlacks]
    public static func hslGroup(_ mode: Int) -> [ParamID] { (0..<8).map { .hsl(mode: mode, band: $0) } }
    public static func balanceGroup(_ range: Int) -> [ParamID] { (0..<3).map { .balance(range: range, channel: $0) } }

    /// Gibt es den Regler auch auf Anpassungsebenen?
    public var onLayers: Bool {
        switch self {
        case .vignette, .frameExposure, .frameHighlights, .frameShadows, .frameWhites, .frameBlacks: false
        default: true
        }
    }
}

/// Beschreibung eines Reglers: alles, was eine Oberfläche braucht, um ihn darzustellen.
public struct ParamDescriptor: Sendable {
    public let id: ParamID
    public let title: String
    public let range: ClosedRange<Double>
    public let step: Double
    /// printf-Format des angezeigten Werts.
    public let format: String
    /// Startwert: dorthin setzen Doppelklick und „Zurücksetzen“, Abweichung davon gilt als geändert. Auf Ebenen der
    /// neutrale Wert, auf dem Hintergrund der Wert einer frischen Variante (`DevelopSettings.standard`).
    public let defaultValue: Double
    /// Erklärung in einem Satz (Tooltip); nil = nur der Name.
    public let help: String?
    /// Regler arbeitet logarithmisch (Gamma): die Oberfläche zeigt `log(Wert)` auf der Spur.
    public let logarithmic: Bool

    init(_ id: ParamID, _ title: String, _ range: ClosedRange<Double> = -100...100, step: Double = 1,
         format: String = "%+.0f", default d: Double = 0, log: Bool = false, help: String? = nil) {
        self.id = id; self.title = title; self.range = range; self.step = step; self.format = format
        self.defaultValue = d; self.logarithmic = log; self.help = help
    }

    /// Derselbe Regler mit anderem Startwert.
    func starting(at v: Double) -> ParamDescriptor {
        ParamDescriptor(id, title, range, step: step, format: format, default: v, log: logarithmic, help: help)
    }
}

extension ParamID {
    /// Gibt es den Regler auf dem Hintergrund?
    public var onBackground: Bool { self != .colorNoise }

    /// Beschreibung des Reglers für dieses Ziel (Weißabgleich: Kelvin auf dem Hintergrund, relativ auf Ebenen).
    public func descriptor(on target: ParamTarget = .background) -> ParamDescriptor {
        let d = neutralDescriptor(on: target)
        // Eine neue Variante beginnt nicht bei null: Die Entwicklung startet mit den Standardwerten.
        guard target == .background, let kp = Project.developPath(self) else { return d }
        return d.starting(at: DevelopSettings.standard[keyPath: kp])
    }

    private func neutralDescriptor(on target: ParamTarget) -> ParamDescriptor {
        let bg = target == .background
        switch self {
        case .temperature:
            // Logarithmisch: Der Schritt von 3000 auf 4000 K ändert die Farbe so stark wie der von 6000 auf 8000 K.
            return bg ? ParamDescriptor(self, tr("Temperatur"), 2000...12000, step: 50, format: "%.0f K", default: 5500, log: true,
                                        help: tr("Bildfarbe kühler (blau) oder wärmer (gelb)."))
                      : ParamDescriptor(self, tr("Temperatur"), help: tr("Bildfarbe kühler (blau) oder wärmer (gelb)."))
        case .tint:
            return ParamDescriptor(self, tr("Tönung"), bg ? -150...150 : -100...100, help: tr("Gleicht einen Grün- oder Magentastich aus."))
        case .exposure:
            return ParamDescriptor(self, tr("Belichtung"), -5...5, step: 0.05, format: "%+.2f", help: tr("Gesamthelligkeit in Blendenstufen."))
        case .contrast: return ParamDescriptor(self, tr("Kontrast"), help: tr("Abstand zwischen hellen und dunklen Tönen."))
        case .highlights: return ParamDescriptor(self, tr("Lichter"), help: tr("Zieht helle Töne herunter und holt Zeichnung aus der Reserve der RAW-Datei, Weiß bleibt weiß; Plus hellt auf."))
        case .shadows: return ParamDescriptor(self, tr("Tiefen"), help: tr("Hellt dunkle Bereiche auf oder dunkelt sie ab; tiefstes Schwarz ändert sich weniger, die Lichter bleiben."))
        case .whites: return ParamDescriptor(self, tr("Weiß"), help: tr("Verschiebt nur den hellsten Punkt: mehr Brillanz oder Schutz vor ausgefressenen Stellen."))
        case .blacks: return ParamDescriptor(self, tr("Schwarz"), help: tr("Verschiebt nur den dunkelsten Punkt: tieferes Schwarz oder mehr Zeichnung darin."))
        case .clarity: return ParamDescriptor(self, tr("Klarheit"), help: tr("Kontrast in den Mitteltönen: Strukturen in Fels und Wolken treten hervor."))
        case .dehaze: return ParamDescriptor(self, tr("Dunst entfernen"), help: tr("Löst Schleier in Ferne und Nebel und gibt flauen Bildern Tiefe; negativ macht das Bild duftiger."))
        case .vibrance: return ParamDescriptor(self, tr("Dynamik"), help: tr("Sättigt blasse Farben stärker als kräftige und schont Hauttöne; mit Sättigung zusammen gilt eine weiche Grenze."))
        case .saturation: return ParamDescriptor(self, tr("Sättigung"), help: tr("Sättigt alle Farben gleichmäßig; mit Dynamik zusammen gilt eine weiche Grenze."))
        case .balance(_, let c):
            let names = [tr("Cyan – Rot"), tr("Magenta – Grün"), tr("Gelb – Blau")]
            let ends = [(tr("Cyan"), tr("Rot")), (tr("Magenta"), tr("Grün")), (tr("Gelb"), tr("Blau"))][c]
            return ParamDescriptor(self, names[c], help: tr("Verschiebt den gewählten Tonbereich zu \(ends.0) oder \(ends.1)."))
        case .levelsInBlack:
            return ParamDescriptor(self, tr("Schwarz ein"), 0...254, format: "%.0f", help: tr("Tonwert, der zu Schwarz wird – alles darunter wird abgeschnitten."))
        case .levelsGamma:
            return ParamDescriptor(self, tr("Gamma"), 0.1...9.99, step: 0, format: "%.2f", default: 1, log: true,
                                   help: tr("Helligkeit der Mitteltöne, ohne Schwarz und Weiß zu verschieben."))
        case .levelsInWhite:
            return ParamDescriptor(self, tr("Weiß ein"), 1...255, format: "%.0f", default: 255, help: tr("Tonwert, der zu Weiß wird – alles darüber wird abgeschnitten."))
        case .levelsOutBlack:
            return ParamDescriptor(self, tr("Schwarz aus"), 0...255, format: "%.0f", help: tr("Hebt das Schwarz an: matte, ausgeblichene Schatten."))
        case .levelsOutWhite:
            return ParamDescriptor(self, tr("Weiß aus"), 0...255, format: "%.0f", default: 255, help: tr("Senkt das Weiß ab: gedämpfte Lichter."))
        case .hsl(let mode, let band):
            let name = DevelopSettings.HSL.bands[band]
            let help = [tr("Verschiebt den Farbton der \(name)töne zu den Nachbarfarben."),
                        tr("Macht die \(name)töne kräftiger oder blasser."),
                        tr("Hellt die \(name)töne auf oder dunkelt sie ab.")][mode]
            return ParamDescriptor(self, name, help: help)
        case .sharpenAmount: return ParamDescriptor(self, tr("Betrag"), 0...150, help: tr("Stärke der Schärfung."))
        case .sharpenRadius:
            return ParamDescriptor(self, tr("Radius"), 0.5...3, step: 0.1, format: "%.1f", default: 1,
                                   help: tr("Breite der Kanten, die geschärft werden, bis 3 Pixel. Für Landschaft meist 0,8–1,2."))
        case .sharpenDetail:
            return ParamDescriptor(self, tr("Detail"), 0...100, default: 25, help: tr("Niedrig lässt Rauschen und feinste Struktur weitgehend aus, hoch schärft alles mit."))
        case .sharpenMasking:
            return ParamDescriptor(self, tr("Maskieren"), 0...100, help: tr("Ab 0 nimmt die Schärfung ruhige Flächen wie Himmel allmählich aus, bei 100 bleiben nur die Kanten."))
        case .vignette: return ParamDescriptor(self, tr("Vignette"), help: tr("Ränder abdunkeln (negativ) oder aufhellen (positiv)."))
        case .noiseReduction:
            return ParamDescriptor(self, tr("Rauschreduzierung"), 0...100, default: bg ? 50 : 0,
                                   help: tr("Glättet Helligkeitsrauschen; zu viel lässt feine Details verschwinden."))
        case .colorNoise:
            return ParamDescriptor(self, tr("Farbrauschen"), 0...100, help: tr("Entfernt bunte Flecken in dunklen Flächen; die Zeichnung bleibt."))
        case .frameExposure:
            return ParamDescriptor(self, tr("Belichtung"), -5...5, step: 0.05, format: "%+.2f", help: tr("Helligkeit nur dieser Aufnahme in Blendenstufen."))
        case .frameHighlights: return ParamDescriptor(self, tr("Lichter"), help: tr("Lichter nur dieser Aufnahme."))
        case .frameShadows: return ParamDescriptor(self, tr("Tiefen"), help: tr("Tiefen nur dieser Aufnahme."))
        case .frameWhites: return ParamDescriptor(self, tr("Weiß"), help: tr("Weißpunkt nur dieser Aufnahme."))
        case .frameBlacks: return ParamDescriptor(self, tr("Schwarz"), help: tr("Schwarzpunkt nur dieser Aufnahme."))
        }
    }
}

// MARK: - Lesen und Schreiben

extension Project {
    /// Wert eines Reglers; nil = nicht gesetzt (Weißabgleich wie aufgenommen) oder auf diesem Ziel nicht vorhanden.
    public func value(_ p: ParamID, on t: ParamTarget, scope: EditScope) -> Double? {
        switch t {
        case .background:
            if let kp = Self.developPath(p) { return develop[keyPath: kp] }
            switch p {
            case .temperature: return develop.temperature
            case .tint: return develop.tint
            case .noiseReduction: return develop.noiseReduction
            default: return Self.lookPath(p).map { backgroundLook[keyPath: $0] }
            }
        case .layer(let id):
            guard p.onLayers, let a = self[edits: scope].first(where: { $0.id == id }) else { return nil }
            if let kp = Self.localPath(p) { return a.local[keyPath: kp] }
            return Self.lookPath(p).map { a[keyPath: $0] }
        case .frame(let id):
            guard let f = frames.first(where: { $0.id == id }) else { return nil }
            switch p {
            case .frameExposure: return f.adjust.exposure
            case .frameHighlights: return f.adjust.highlights
            case .frameShadows: return f.adjust.shadows
            case .frameWhites: return f.adjust.whites
            case .frameBlacks: return f.adjust.blacks
            default: return nil
            }
        }
    }

    /// Setzt einen Regler (auf den Bereich begrenzt). nil = Weißabgleich bzw. Rauschen wieder „wie aufgenommen“.
    public mutating func setValue(_ p: ParamID, _ v: Double?, on t: ParamTarget, scope: EditScope) {
        let d = p.descriptor(on: t)
        let v = v.map { min(max($0, d.range.lowerBound), d.range.upperBound) }
        switch t {
        case .background:
            if let kp = Self.developPath(p) { develop[keyPath: kp] = v ?? d.defaultValue; return }
            switch p {
            case .temperature: develop.temperature = v
            case .tint: develop.tint = v
            case .noiseReduction: develop.noiseReduction = v
            default: if let kp = Self.lookPath(p) { backgroundLook[keyPath: kp] = v ?? d.defaultValue }
            }
        case .layer(let id):
            guard p.onLayers, let i = self[edits: scope].firstIndex(where: { $0.id == id }) else { return }
            if let kp = Self.localPath(p) { self[edits: scope][i].local[keyPath: kp] = v ?? d.defaultValue }
            else if let kp = Self.lookPath(p) { self[edits: scope][i][keyPath: kp] = v ?? d.defaultValue }
        case .frame(let id):
            guard let i = frames.firstIndex(where: { $0.id == id }) else { return }
            switch p {
            case .frameExposure: frames[i].adjust.exposure = v ?? 0
            case .frameHighlights: frames[i].adjust.highlights = v ?? 0
            case .frameShadows: frames[i].adjust.shadows = v ?? 0
            case .frameWhites: frames[i].adjust.whites = v ?? 0
            case .frameBlacks: frames[i].adjust.blacks = v ?? 0
            default: break
            }
        }
    }

    /// Zurück auf den Startwert (Weißabgleich und Rauschen: wie aufgenommen).
    public mutating func resetValue(_ p: ParamID, on t: ParamTarget, scope: EditScope) {
        let optional: Set<ParamID> = [.temperature, .tint, .noiseReduction]
        setValue(p, t == .background && optional.contains(p) ? nil : p.descriptor(on: t).defaultValue, on: t, scope: scope)
    }

    // Pfade: Entwicklung (Hintergrund), lokale Regler (Ebene), Look (Farbbalance, Tonwerte auf beiden).

    static func developPath(_ p: ParamID) -> WritableKeyPath<DevelopSettings, Double>? {
        p == .vignette ? \.vignette : tonePath(p)
    }

    static func localPath(_ p: ParamID) -> WritableKeyPath<LocalSettings, Double>? {
        switch p {
        case .temperature: \.temperature
        case .tint: \.tint
        case .noiseReduction: \.noise
        case .colorNoise: \.colorNoise
        default: tonePath(p)
        }
    }

    /// Die Regler, die Entwicklung und Ebene unter gleichem Namen führen.
    private static func tonePath<T: ToneControls>(_ p: ParamID) -> WritableKeyPath<T, Double>? {
        switch p {
        case .exposure: \.exposure
        case .contrast: \.contrast
        case .highlights: \.highlights
        case .shadows: \.shadows
        case .whites: \.whites
        case .blacks: \.blacks
        case .clarity: \.clarity
        case .dehaze: \.dehaze
        case .vibrance: \.vibrance
        case .saturation: \.saturation
        case .hsl(0, let b): \.hsl.hue[b]
        case .hsl(1, let b): \.hsl.saturation[b]
        case .hsl(_, let b): \.hsl.luminance[b]
        case .sharpenAmount: \.sharpen.amount
        case .sharpenRadius: \.sharpen.radius
        case .sharpenDetail: \.sharpen.detail
        case .sharpenMasking: \.sharpen.masking
        default: nil
        }
    }

    static func lookPath(_ p: ParamID) -> WritableKeyPath<Adjustment, Double>? {
        switch p {
        case .balance(0, let c): \.colorBalance.shadows[c]
        case .balance(1, let c): \.colorBalance.midtones[c]
        case .balance(_, let c): \.colorBalance.highlights[c]
        case .levelsInBlack: \.levels.inBlack
        case .levelsGamma: \.levels.gamma
        case .levelsInWhite: \.levels.inWhite
        case .levelsOutBlack: \.levels.outBlack
        case .levelsOutWhite: \.levels.outWhite
        default: nil
        }
    }
}

private protocol ToneControls {
    var exposure: Double { get set }
    var contrast: Double { get set }
    var highlights: Double { get set }
    var shadows: Double { get set }
    var whites: Double { get set }
    var blacks: Double { get set }
    var clarity: Double { get set }
    var dehaze: Double { get set }
    var vibrance: Double { get set }
    var saturation: Double { get set }
    var hsl: DevelopSettings.HSL { get set }
    var sharpen: DevelopSettings.Sharpen { get set }
}

extension DevelopSettings: ToneControls {}
extension LocalSettings: ToneControls {}

// MARK: - Im Editor

extension LayerEditor {
    /// Ziel der Regler: gewählte Ebene, sonst der Hintergrund.
    public var paramTarget: ParamTarget { selected.map { .layer($0) } ?? .background }

    public func value(_ p: ParamID, on t: ParamTarget? = nil) -> Double? {
        doc.project?.value(p, on: t ?? paramTarget, scope: scope)
    }

    /// Setzt einen Wert ohne Rückgängig-Punkt (beim Ziehen; den Punkt setzt `beginEdit`).
    public func set(_ p: ParamID, _ v: Double?, on t: ParamTarget? = nil) {
        doc.project?.setValue(p, v, on: t ?? paramTarget, scope: scope)
    }

    /// Zurück auf den Startwert, ohne Rückgängig-Punkt (Doppelklick; den Punkt setzt `beginEdit`).
    public func clear(_ p: ParamID, on t: ParamTarget? = nil) {
        doc.project?.resetValue(p, on: t ?? paramTarget, scope: scope)
    }

    /// Ein Regler wird angefasst: ein Rückgängig-Punkt für das ganze Ziehen.
    public func beginEdit() { doc.checkpoint() }

    /// Setzt mehrere Regler zurück (Knopf im Panel-Kopf), mit Rückgängig-Punkt.
    public func reset(_ ps: [ParamID], on t: ParamTarget? = nil) {
        guard doc.project != nil else { return }
        doc.checkpoint()
        for p in ps { doc.project!.resetValue(p, on: t ?? paramTarget, scope: scope) }
    }
}
