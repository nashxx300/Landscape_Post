import LandscapeCore
import Foundation

/// Wie die Maske der gewählten Ebene im Bild erscheint.
public enum MaskDisplay: String, CaseIterable, Identifiable, Sendable {
    case image = "Bild"
    case overlay = "Maske rot"
    case mask = "Maske s/w"
    public var id: String { rawValue }
}

/// Wann die Maske von selbst erscheint.
public enum MaskAutoDisplay: String, CaseIterable, Identifiable, Sendable {
    /// Beim Maskieren (Pinsel, Verlauf, Radial, Farbbereich, Maske verfeinern) ein, beim Bedienen eines Reglers aus.
    case whileMasking
    /// Bei gewählter Ebene immer zu sehen.
    case always
    /// Nur von Hand (M oder Maskensymbol).
    case off
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .whileMasking: tr("Beim Maskieren")
        case .always: tr("Immer")
        case .off: tr("Nie (nur mit \(CommandID.toggleMask.keyText))")
        }
    }
}

/// Maskenanzeige in Entwickeln und Licht & Farbe: von Hand (M) oder von selbst. Von Hand eingeschaltet bleibt sie an,
/// auch beim Wechsel der Ebene, bis sie von Hand wieder ausgeschaltet wird. Beim Bedienen eines Reglers tritt sie nur
/// kurz zurück (`suspended`), damit die Änderung zu sehen ist.
public struct MaskVisibility: Equatable, Sendable {
    public private(set) var display = MaskDisplay.image
    /// Von Hand gewählte Ansicht; nil = nur die Automatik zeigt die Maske.
    public private(set) var held: MaskDisplay?
    public private(set) var auto: MaskAutoDisplay
    /// Gerade zurückgetreten, solange ein Regler bedient wird.
    public private(set) var suspended = false
    /// Was das Bild jetzt zeigt.
    public var shown: MaskDisplay { suspended ? .image : display }

    public init(auto: MaskAutoDisplay = .whileMasking) { self.auto = auto }

    /// Von Hand gewählt (Taste, Knopf, Auswahl in der Leiste).
    public mutating func choose(_ d: MaskDisplay) {
        display = d
        held = d == .image ? nil : d
        suspended = false
    }

    /// M: ein und aus.
    public mutating func toggle() { choose(display == .image ? .overlay : .image) }
    /// ⌥M: schwarz-weiß ein und aus.
    public mutating func toggleBlackWhite() { choose(display == .mask ? .image : .mask) }

    /// Andere Ebene gewählt; der Hintergrund (`layer` false) hat keine Maske. Auf einer Reparatur-Ebene (`repair`)
    /// erscheint sie nie von selbst: Dort zählt, ob die Stelle im Bild gut aussieht.
    public mutating func selected(layer: Bool, repair: Bool = false) {
        suspended = false
        if !layer { display = .image }
        else if let held { display = held }
        else if repair { display = .image }
        else if auto == .always { display = .overlay }
    }

    /// Maske wird gerade erstellt oder geändert (auf einer Reparatur-Ebene geht sie dabei nicht auf).
    public mutating func edited(repair: Bool = false) {
        suspended = false
        if !repair, auto != .off, display == .image { display = .overlay }
    }

    /// Ein Regler wird bedient: Was nur beim Maskieren von selbst erschien, verschwindet; sonst tritt die Maske zurück,
    /// bis `controlReleased` kommt.
    public mutating func controlUsed() {
        guard display != .image else { return }
        if auto == .whileMasking, held == nil { display = .image } else { suspended = true }
    }

    /// Regler losgelassen: Maske wieder zeigen.
    public mutating func controlReleased() { suspended = false }

    public mutating func setAuto(_ a: MaskAutoDisplay, layer: Bool, repair: Bool = false) {
        auto = a
        if a == .always, layer, !repair, held == nil { display = .overlay }
        if a == .off, held == nil { display = .image }
    }
}
