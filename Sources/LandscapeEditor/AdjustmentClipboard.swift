import Foundation
import LandscapeCore

// Anpassungen von einem Bild auf andere übertragen: ⇧⌘C merkt die Einstellungen des offenen
// Bildes, ⇧⌘V wendet die angehakten Teile auf das offene bzw. die ausgewählten Bilder an. Kennt keine Oberfläche.

/// Teile der Bearbeitung, die sich einzeln übertragen lassen (Namen wie die Werkzeuge).
public enum ClipboardPart: String, CaseIterable, Identifiable, Sendable {
    case whiteBalance, exposure, presence, colorMixer, colorBalance, curve, levels, sharpen, optics, crop

    public var id: String { rawValue }

    /// Werkzeug, zu dem der Teil gehört (Titel und Symbol von dort).
    public var tool: ToolID {
        switch self {
        case .whiteBalance: .whiteBalance
        case .exposure: .exposure
        case .presence: .presence
        case .colorMixer: .colorMixer
        case .colorBalance: .colorBalance
        case .curve: .curve
        case .levels: .levels
        case .sharpen: .sharpen
        case .optics: .optics
        case .crop: .crop
        }
    }

    public var title: String { tool.definition.title }
    public var icon: String { tool.definition.icon }

    /// Was genau übertragen wird (ein Satz für den Tooltip).
    public var detail: String {
        switch self {
        case .whiteBalance: tr("Temperatur und Tönung.")
        case .exposure: tr("Belichtung, Kontrast, Lichter, Tiefen, Weiß und Schwarz.")
        case .presence: tr("Klarheit, Dunst entfernen, Dynamik und Sättigung.")
        case .colorMixer: tr("Farbton, Sättigung und Luminanz der acht Farbbereiche.")
        case .colorBalance: tr("Farbbalance des Hintergrunds in Tiefen, Mitteltönen und Lichtern.")
        case .curve: tr("Gradationskurve des Hintergrunds.")
        case .levels: tr("Tonwertkorrektur des Hintergrunds.")
        case .sharpen: tr("Betrag, Radius, Detail und Maskieren.")
        case .optics: tr("Objektivkorrektur, Rauschreduzierung und Vignette.")
        case .crop: tr("Ausschnitt und Drehung – passt nur bei gleichem Bildaufbau.")
        }
    }

    /// Wird beim Kopieren nur angehakt, wenn man es ausdrücklich will.
    public var optIn: Bool { self == .crop }

    /// Überträgt diesen Teil von `s` nach `d`.
    func transfer(from s: Project, to d: inout Project) {
        switch self {
        case .whiteBalance:
            d.develop.temperature = s.develop.temperature
            d.develop.tint = s.develop.tint
        case .exposure:
            d.develop.exposure = s.develop.exposure
            d.develop.contrast = s.develop.contrast
            d.develop.highlights = s.develop.highlights
            d.develop.shadows = s.develop.shadows
            d.develop.whites = s.develop.whites
            d.develop.blacks = s.develop.blacks
        case .presence:
            d.develop.clarity = s.develop.clarity
            d.develop.dehaze = s.develop.dehaze
            d.develop.vibrance = s.develop.vibrance
            d.develop.saturation = s.develop.saturation
        case .colorMixer:
            d.develop.hsl = s.develop.hsl
        case .colorBalance:
            d.backgroundLook.colorBalance = s.backgroundLook.colorBalance
        case .curve:
            d.backgroundLook.curves = s.backgroundLook.curves
        case .levels:
            d.backgroundLook.levels = s.backgroundLook.levels
        case .sharpen:
            d.develop.sharpen = s.develop.sharpen
        case .optics:
            d.develop.lensCorrection = s.develop.lensCorrection
            d.develop.noiseReduction = s.develop.noiseReduction
            d.develop.vignette = s.develop.vignette
        case .crop:
            d.crop = s.crop
        }
    }

    /// Weicht der Teil in `p` vom Ausgangszustand einer neuen Variante ab?
    func isChanged(in p: Project) -> Bool {
        var base = p
        base.develop = .standard
        base.backgroundLook.colorBalance = ColorBalance()
        base.backgroundLook.curves = Curves()
        base.backgroundLook.levels = Levels()
        base.crop = nil
        var x = base
        transfer(from: p, to: &x)
        return x != base
    }
}

extension Project {
    /// Wo die Ebenen des fertigen Bildes liegen: beim Einzelbild auf der Aufnahme (Entwickeln), sonst über dem
    /// Composite (Licht & Farbe).
    public var mainScope: EditScope {
        if workflow == .single, let id = layers.first?.frameID ?? frames.first?.id { return .frame(id) }
        return .composite
    }
}

/// Gemerkte Anpassungen eines Bildes und was davon angewendet wird.
public struct AdjustmentClipboard {
    /// Name der Variante, von der kopiert wurde.
    public let sourceName: String
    let source: Project
    /// Ebenen & Masken des Bildes (von unten nach oben), wie beim Kopieren.
    public let layers: [Adjustment]
    /// Gemalte Masken und Malebenen der Ebenen, als Kopie zum Zeitpunkt des Kopierens.
    let textures: [UUID: LightEngine.Snapshot]
    /// Teile, die beim Kopieren verändert waren.
    public let changed: Set<ClipboardPart>
    /// Angehakte Teile.
    public var parts: Set<ClipboardPart>
    /// Angehakte Ebenen (oberste Ebene; eine Gruppe nimmt ihren Inhalt mit).
    public var layerIDs: Set<UUID>

    public init(project p: Project, light: LightEngine) {
        sourceName = p.name
        source = p
        layers = p[edits: p.mainScope]
        var tex: [UUID: LightEngine.Snapshot] = [:]
        for a in layers where a.hasPaintMask || a.kind.hasPaint { tex[a.id] = light.snapshot(a.id) }
        textures = tex
        changed = Set(ClipboardPart.allCases.filter { $0.isChanged(in: p) })
        parts = []
        layerIDs = []
        autoSelect()
    }

    /// Ebenen, die einzeln angehakt werden (Gruppen samt Inhalt).
    public var topLevelLayers: [Adjustment] { layers.filter { $0.parent == nil } }

    /// Automatisch auswählen: alles Veränderte, ohne Zuschnitt und Reparaturen (die gehören
    /// zu genau diesem Bild).
    public mutating func autoSelect() {
        parts = changed.filter { !$0.optIn }
        layerIDs = Set(topLevelLayers.filter { $0.kind != .repair }.map(\.id))
    }

    public mutating func selectAll() {
        parts = Set(ClipboardPart.allCases)
        layerIDs = Set(topLevelLayers.map(\.id))
    }

    public mutating func selectNone() {
        parts = []
        layerIDs = []
    }

    /// Nichts angehakt.
    public var isEmpty: Bool { parts.isEmpty && layerIDs.isEmpty }

    /// Anzahl angehakter Einträge (Teile und Ebenen).
    public var count: Int { parts.count + layerIDs.count }

    /// Wendet die angehakten Teile an; Ebenen kommen mit neuen IDs oben auf die Ebenen des Bildes.
    /// Liefert alte → neue IDs der Ebenen (für die gemalten Masken).
    @discardableResult
    public func apply(to p: inout Project) -> [UUID: UUID] {
        for part in ClipboardPart.allCases where parts.contains(part) { part.transfer(from: source, to: &p) }
        let picked = Set(layerIDs.flatMap { [$0] + layers.descendants(of: $0) })
        guard !picked.isEmpty else { return [:] }
        var map: [UUID: UUID] = [:]
        for a in layers where picked.contains(a.id) { map[a.id] = UUID() }
        let added: [Adjustment] = layers.compactMap { a in
            guard let new = map[a.id] else { return nil }
            var c = a
            c.id = new
            c.parent = a.parent.flatMap { map[$0] }
            return c
        }
        p[edits: p.mainScope] += added
        return map
    }

    /// Setzt Kopien der gemalten Masken auf die übertragenen Ebenen.
    public func applyTextures(_ map: [UUID: UUID], to light: LightEngine) {
        for (old, new) in map { if let t = textures[old] { light.insertCopy(t, as: new) } }
    }

    /// Wendet die Anpassungen auf eine gespeicherte, nicht geöffnete Variante an (mit ihren gemalten Masken).
    public func apply(toPackage u: URL) throws {
        var p = try Project.load(from: u)
        let light = LightEngine()
        light.load(p.allAdjustments, from: u)
        let map = apply(to: &p)
        applyTextures(map, to: light)
        try p.save(to: u)
        if !map.isEmpty { try light.save(p.allAdjustments, to: u) }
    }
}

extension Document {
    /// Wendet die Anpassungen auf die offene Variante an (ein Schritt zum Rückgängigmachen).
    public func apply(_ clip: AdjustmentClipboard) {
        guard var p = project else { return }
        checkpoint()
        let map = clip.apply(to: &p)
        clip.applyTextures(map, to: light)
        project = p
        if !map.isEmpty { lightRevision += 1 }
    }
}
