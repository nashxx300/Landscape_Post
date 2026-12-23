import LandscapeCore
import Foundation

/// Tastenkürzel ohne AppKit/SwiftUI: Taste (Zeichen wie auf der Tastatur, klein) und Sondertasten.
public struct KeyShortcut: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let option = Modifiers(rawValue: 4)
        public static let control = Modifiers(rawValue: 8)
    }
    public let key: String
    public let modifiers: Modifiers
    /// Pfeiltasten.
    public static let up = "↑", down = "↓"
    public init(_ key: String, _ modifiers: Modifiers = []) { self.key = key; self.modifiers = modifiers }

    /// Anzeige wie im Mac-Menü, z. B. „⇧⌘G“.
    public var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + key.uppercased()
    }
}

/// Alles, was man in der Bearbeitung auslösen kann – unabhängig davon, ob über Menü, Knopf, Kontextmenü oder Taste.
public enum CommandID: String, CaseIterable, Sendable {
    // Verlauf
    case undo, redo
    // Ebenen & Masken
    case newEmptyLayer, newFilledLayer, newRepairLayer, newGroup, newSkyLayer, newNonSkyLayer
    case newSubjectLayer, newBackgroundLayer
    case groupLayer, ungroupLayer, duplicateLayer, duplicateLayerInverted, deleteLayer, layerUp, layerDown
    case selectBackground
    // Werkzeuge im Bild (Ebenen & Masken)
    case toolHand, toolBrush, toolErase, toolLinear, toolRadial, toolPipette, toolWhiteBalancePipette, toolSelect, toolRepair
    // Zuschnitt (wirkt auf das fertige Bild)
    case toolCrop, toolStraighten
    case brushSmaller, brushLarger, swapColor
    // Ansicht
    case toggleMask, toggleMaskBlackWhite, toggleBefore, toggleSplit, toggleClipping
    // Nur Kombinieren
    case toggleMaskOverlay, toggleDifference, toggleSource, toggleAlign
    // Status des bearbeiteten Bilds (Farbetikett seiner Aufnahmen)
    case statusDone, statusInProgress, statusRejected
    // Galerie der Session-Bilder über der Bildfläche
    case toggleGallery
    // Anpassungen von einem Bild auf andere übertragen
    case copyAdjustments, applyAdjustments

    /// Name in Menü und Tooltip.
    public var title: String {
        switch self {
        case .undo: tr("Rückgängig")
        case .redo: tr("Wiederholen")
        case .newEmptyLayer: tr("Neue leere Anpassungsebene")
        case .newFilledLayer: tr("Neue gefüllte Anpassungsebene")
        case .newRepairLayer: tr("Neue Reparaturebene")
        case .newGroup: tr("Neue Gruppe")
        case .newSkyLayer: tr("Himmel")
        case .newNonSkyLayer: tr("Alles außer Himmel")
        case .newSubjectLayer: tr("Tier / Motiv")
        case .newBackgroundLayer: tr("Hintergrund (alles außer Motiv)")
        case .groupLayer: tr("In neue Gruppe")
        case .ungroupLayer: tr("Gruppe auflösen")
        case .duplicateLayer: tr("Duplizieren")
        case .duplicateLayerInverted: tr("Duplizieren und Maske umkehren")
        case .deleteLayer: tr("Ebene löschen")
        case .layerUp: tr("Nach vorne")
        case .layerDown: tr("Nach hinten")
        case .selectBackground: tr("Hintergrund wählen")
        case .toolHand: tr("Hand")
        case .toolBrush: tr("Maske malen")
        case .toolErase: tr("Maske radieren")
        case .toolLinear: tr("Verlauf")
        case .toolRadial: tr("Radial")
        case .toolPipette: tr("Farbbereich")
        case .toolWhiteBalancePipette: tr("Weißabgleich-Pipette")
        case .toolSelect: tr("Objekt auswählen")
        case .toolRepair: tr("Reparieren")
        case .toolCrop: tr("Zuschnitt")
        case .toolStraighten: tr("Gerade ausrichten")
        case .brushSmaller: tr("Pinsel kleiner")
        case .brushLarger: tr("Pinsel größer")
        case .swapColor: tr("Farbe tauschen")
        case .toggleMask: tr("Maske anzeigen")
        case .toggleMaskBlackWhite: tr("Maske schwarz-weiß")
        case .toggleBefore: "Vorher/Nachher"
        case .toggleSplit: tr("Vorher/Nachher mit Schieber")
        case .toggleClipping: tr("Clipping anzeigen")
        case .toggleMaskOverlay: tr("Maske als Overlay")
        case .toggleDifference: tr("Differenz zur Ebene darunter")
        case .toggleSource: tr("Aufnahme allein")
        case .toggleAlign: tr("Ausrichten prüfen")
        case .statusDone: tr("Fertig")
        case .statusInProgress: tr("In Bearbeitung")
        case .statusRejected: tr("Ausgeschieden")
        case .toggleGallery: tr("Galerie")
        case .copyAdjustments: tr("Anpassungen kopieren")
        case .applyAdjustments: tr("Anpassungen anwenden")
        }
    }

    /// SF-Symbol für Knöpfe.
    public var symbol: String {
        switch self {
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .newEmptyLayer: "square.dashed"
        case .newFilledLayer: "square.fill"
        case .newRepairLayer: "bandage"
        case .newGroup: "folder"
        case .newSkyLayer: "cloud.sun"
        case .newNonSkyLayer: "mountain.2"
        case .newSubjectLayer: "bird"
        case .newBackgroundLayer: "bird.circle"
        case .groupLayer: "folder.badge.plus"
        case .ungroupLayer: "folder.badge.minus"
        case .duplicateLayer: "plus.square.on.square"
        case .duplicateLayerInverted: "square.on.square.intersection.dashed"
        case .deleteLayer: "minus"
        case .layerUp: "arrow.up"
        case .layerDown: "arrow.down"
        case .selectBackground: "photo"
        case .toolHand: "hand.raised"
        case .toolBrush: "paintbrush.pointed"
        case .toolErase: "eraser"
        case .toolLinear: "rectangle.tophalf.inset.filled"
        case .toolRadial: "circle.dashed"
        case .toolPipette: "eyedropper"
        case .toolWhiteBalancePipette: "eyedropper.halffull"
        case .toolSelect: "wand.and.sparkles"
        case .toolRepair: "bandage"
        case .toolCrop: "crop"
        case .toolStraighten: "level"
        case .brushSmaller: "minus.circle"
        case .brushLarger: "plus.circle"
        case .swapColor: "arrow.left.arrow.right"
        case .toggleMask, .toggleMaskBlackWhite: "theatermasks"
        case .toggleBefore: "rectangle.lefthalf.inset.filled"
        case .toggleSplit: "rectangle.split.2x1"
        case .toggleClipping: "exclamationmark.triangle"
        case .toggleMaskOverlay: "theatermasks"
        case .toggleDifference: "square.on.square.dashed"
        case .toggleSource: "eye"
        case .toggleAlign: "scope"
        case .statusDone, .statusInProgress, .statusRejected: "circle.fill"
        case .toggleGallery: "square.grid.3x3"
        case .copyAdjustments: "arrow.up.doc.on.clipboard"
        case .applyAdjustments: "arrow.down.doc"
        }
    }

    /// Tastenkürzel. Kürzel mit ⌘ stehen in der Menüleiste; einzelne Tasten wirken, wenn das Bild den Fokus hat.
    public var shortcuts: [KeyShortcut] {
        switch self {
        case .undo: [KeyShortcut("z", .command)]
        case .redo: [KeyShortcut("z", [.command, .shift])]
        case .groupLayer: [KeyShortcut("g", .command)]
        case .ungroupLayer: [KeyShortcut("g", [.command, .shift])]
        case .layerUp: [KeyShortcut(KeyShortcut.up, [.command, .option])]
        case .layerDown: [KeyShortcut(KeyShortcut.down, [.command, .option])]
        case .toolHand: [KeyShortcut("h")]
        case .toolBrush: [KeyShortcut("b")]
        case .toolErase: [KeyShortcut("e")]
        case .toolLinear: [KeyShortcut("l")]
        case .toolRadial: [KeyShortcut("t"), KeyShortcut("f")]
        case .toolPipette: [KeyShortcut("i")]
        case .toolWhiteBalancePipette: []
        case .toolSelect: [KeyShortcut("w")]
        case .toolRepair: [KeyShortcut("q")]
        case .toolCrop: [KeyShortcut("c")]
        case .toolStraighten: [KeyShortcut("r")]
        case .brushSmaller: [KeyShortcut("[")]
        case .brushLarger: [KeyShortcut("]")]
        case .swapColor: [KeyShortcut("x")]
        case .toggleMask: [KeyShortcut("m")]
        case .toggleMaskBlackWhite: [KeyShortcut("m", .option)]
        case .toggleBefore: [KeyShortcut("y")]
        case .toggleSplit: [KeyShortcut("y", .option)]
        case .toggleClipping: [KeyShortcut("j")]
        case .toggleMaskOverlay: [KeyShortcut("\\")]
        case .toggleDifference: [KeyShortcut("d")]
        case .toggleSource: [KeyShortcut("q")]
        case .toggleAlign: [KeyShortcut("a")]
        // Wie die Farbetiketten in Sichten: 6 Rot, 7 Gelb, 8 Grün.
        case .statusRejected: [KeyShortcut("6")]
        case .statusInProgress: [KeyShortcut("7")]
        case .statusDone: [KeyShortcut("8")]
        // Wie in Sichten: G Galerie, nochmal G zurück zum Bild.
        case .toggleGallery: [KeyShortcut("g")]
        case .copyAdjustments: [KeyShortcut("c", [.command, .shift])]
        case .applyAdjustments: [KeyShortcut("v", [.command, .shift])]
        default: []
        }
    }

    /// Farbetikett eines Status-Befehls (Namen wie `Rating.labels`).
    public var statusLabel: String? {
        switch self {
        case .statusDone: "Grün"
        case .statusInProgress: "Gelb"
        case .statusRejected: "Rot"
        default: nil
        }
    }

    /// Status-Befehle in der Reihenfolge der Werkzeugleiste.
    public static let status: [CommandID] = [.statusDone, .statusInProgress, .statusRejected]

    /// Erstes Kürzel (für Menü und Tooltip).
    public var shortcut: KeyShortcut? { shortcuts.first }

    /// Tooltip für Knöpfe: Name, dahinter das Kürzel, z. B. „In neue Gruppe (⌘G)“.
    public var tooltip: String { shortcut.map { "\(title) (\($0.display))" } ?? title }

    /// Befehle zu einer Taste (mehrere möglich: Q ist in Kombinieren „Aufnahme allein“, sonst „Reparieren“).
    public static func matching(_ key: String, _ modifiers: KeyShortcut.Modifiers) -> [CommandID] {
        let k = KeyShortcut(key.lowercased(), modifiers)
        return allCases.filter { $0.shortcuts.contains(k) }
    }

    /// Dasselbe mit dem getippten Zeichen: Auf deutschen Tastaturen entstehen „[“, „]“ und „\\“ erst mit ⌥ (⌥5, ⌥6,
    /// ⇧⌥7); die Taste allein wäre „5“, und die Pinselgröße bliebe stehen.
    public static func matching(_ key: String, typed: String, _ modifiers: KeyShortcut.Modifiers) -> [CommandID] {
        let direct = matching(key, modifiers)
        guard direct.isEmpty, modifiers.contains(.option), ["[", "]", "\\"].contains(typed) else { return direct }
        return matching(typed, modifiers.subtracting([.option, .shift]))
    }

    /// Befehle der Ebenenliste (Menü „Ebene“).
    public static let layerMenu: [[CommandID]] = [
        [.newEmptyLayer, .newFilledLayer, .newRepairLayer, .newGroup],
        [.groupLayer, .ungroupLayer],
        [.duplicateLayer, .duplicateLayerInverted, .deleteLayer],
        [.layerUp, .layerDown, .selectBackground],
    ]
}

// MARK: - Ausführen

extension LayerEditor {
    /// Name des Befehls für die gewählte Ebene (z. B. „Aus Gruppe nehmen“ statt „Gruppe auflösen“).
    public func title(_ c: CommandID) -> String {
        switch c {
        case .ungroupLayer where current.map { $0.kind != .group } ?? false: tr("Aus Gruppe nehmen")
        case .deleteLayer where current?.kind == .group: tr("Gruppe mit Inhalt löschen")
        default: c.title
        }
    }

    /// Ist der Befehl jetzt möglich? (Werkzeug- und Ansichtsbefehle entscheidet die Oberfläche.)
    public func canPerform(_ c: CommandID) -> Bool {
        guard doc.project != nil else { return false }
        let list = layers
        switch c {
        case .undo: return doc.canUndo
        case .redo: return doc.canRedo
        case .newEmptyLayer, .newFilledLayer, .newRepairLayer, .newGroup, .newSkyLayer, .newNonSkyLayer,
             .newSubjectLayer, .newBackgroundLayer: return true
        case .groupLayer, .duplicateLayer, .duplicateLayerInverted, .deleteLayer: return current != nil
        case .ungroupLayer:
            guard let a = current else { return false }
            return a.kind == .group || list.parentOf(a) != nil
        case .layerUp, .layerDown:
            guard let id = selected else { return false }
            var l = list
            return l.moveWithinGroup(id, by: c == .layerUp ? 1 : -1)
        case .selectBackground: return selected != nil
        default: return false
        }
    }

    /// Führt Ebenen- und Verlaufsbefehle aus; liefert false, wenn der Befehl nicht hierher gehört.
    @discardableResult
    public func perform(_ c: CommandID) -> Bool {
        switch c {
        case .undo: doc.undo()
        case .redo: doc.redo()
        case .newEmptyLayer: addLayer(filled: false)
        case .newFilledLayer: addLayer(filled: true)
        case .newRepairLayer: addSpecial(.repair)
        case .newGroup: addGroup()
        case .newSkyLayer: addSkyLayer(invert: false)
        case .newNonSkyLayer: addSkyLayer(invert: true)
        case .newSubjectLayer: addSubjectLayer(invert: false)
        case .newBackgroundLayer: addSubjectLayer(invert: true)
        case .groupLayer: groupSelected()
        case .ungroupLayer: ungroupSelected()
        case .duplicateLayer: duplicate(invert: false)
        case .duplicateLayerInverted: duplicate(invert: true)
        case .deleteLayer: delete()
        case .layerUp: move(by: 1)
        case .layerDown: move(by: -1)
        case .selectBackground: selected = nil
        default: return false
        }
        return true
    }
}
