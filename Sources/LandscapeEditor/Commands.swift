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
    // Sessions und Dateien (Menüleiste)
    case newSession, openSession, manageSessions, openFolder, duplicateVariant, renameVariant
    case cullCard, cullFolder, importPhotos, moveToSelects, moveToTrash, newAlbum, newSmartAlbum, revealExport, reloadLibrary
    case selectNone, invertSelection
    // Fenster und Stationen (Menüleiste)
    case station1, station2, station3, station4, station5
    case toggleLeftDock, toggleRightDock, toggleFilmstrip, showHelp, showShortcuts
    // Export
    case exportNow, exportAs
    // Sichten (Tasten in der Galerie und im Einzelbild)
    case stars0, stars1, stars2, stars3, stars4, stars5, reject
    case labelRed, labelYellow, labelGreen, labelBlue
    case loupeZoom, toggleInfo, thumbsLarger, thumbsSmaller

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
        case .newSession: tr("Neue Session …")
        case .openSession: tr("Session öffnen …")
        case .manageSessions: tr("Sessions verwalten …")
        case .openFolder: tr("Ordner öffnen …")
        case .duplicateVariant: tr("Variante duplizieren")
        case .renameVariant: tr("Variante umbenennen …")
        case .cullCard: tr("Karte sichten …")
        case .cullFolder: tr("Ordner sichten …")
        case .importPhotos: tr("Importieren …")
        case .moveToSelects: tr("Nach „Beste“ verschieben")
        case .moveToTrash: tr("In den Session-Papierkorb")
        case .newAlbum: tr("Neues Album …")
        case .newSmartAlbum: tr("Neues intelligentes Album …")
        case .revealExport: tr("Export im Finder zeigen")
        case .reloadLibrary: tr("Neu laden")
        case .selectNone: tr("Auswahl aufheben")
        case .invertSelection: tr("Auswahl umkehren")
        case .station1, .station2, .station3, .station4, .station5: tr("\(stationNumber!). Station")
        case .toggleLeftDock: tr("Linke Spalte")
        case .toggleRightDock: tr("Rechte Spalte")
        case .toggleFilmstrip: tr("Filmstreifen (Session-Bilder)")
        case .showHelp: tr("Landscape Post-Hilfe")
        case .showShortcuts: tr("Tastenbelegung")
        case .exportNow: tr("Mit aktivem Rezept exportieren")
        case .exportAs: tr("Exportieren unter … (Sichern-Dialog)")
        case .stars0: tr("Ohne Sterne")
        case .stars1: tr("1 Stern")
        case .stars2, .stars3, .stars4, .stars5: tr("\(stars!) Sterne")
        case .reject: tr("Als abgelehnt markieren")
        case .labelRed, .labelYellow, .labelGreen, .labelBlue: tr("Farbe \(loc(photoLabel!))")
        case .loupeZoom: tr("Im Einzelbild zwischen Einpassen und 100 % wechseln")
        case .toggleInfo: tr("Seitenleiste / Info-Spalte ein- oder ausblenden")
        case .thumbsLarger: tr("Vorschaubilder größer")
        case .thumbsSmaller: tr("Vorschaubilder kleiner")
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
        case .toolWhiteBalancePipette: "thermometer.sun"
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
        case .newSession: "plus.rectangle.on.folder"
        case .openSession, .manageSessions: "tray.full"
        case .openFolder: "folder"
        case .duplicateVariant: "plus.square.on.square"
        case .renameVariant: "pencil"
        case .cullCard: "sdcard"
        case .cullFolder: "folder.badge.questionmark"
        case .importPhotos: "square.and.arrow.down"
        case .moveToSelects: "checkmark.rectangle.stack"
        case .moveToTrash: "trash"
        case .newAlbum: "rectangle.stack.badge.plus"
        case .newSmartAlbum: "gearshape"
        case .revealExport: "folder"
        case .reloadLibrary: "arrow.clockwise"
        case .selectNone: "circle.dashed"
        case .invertSelection: "circle.lefthalf.filled"
        case .station1, .station2, .station3, .station4, .station5: "\(stationNumber!).circle"
        case .toggleLeftDock: "sidebar.left"
        case .toggleRightDock: "sidebar.right"
        case .toggleFilmstrip: "film"
        case .showHelp: "questionmark.circle"
        case .showShortcuts: "keyboard"
        case .exportNow, .exportAs: "square.and.arrow.up"
        case .stars0: "star.slash"
        case .stars1, .stars2, .stars3, .stars4, .stars5: "star"
        case .reject: "xmark.circle"
        case .labelRed, .labelYellow, .labelGreen, .labelBlue: "circle.fill"
        case .loupeZoom: "1.magnifyingglass"
        case .toggleInfo: "info.circle"
        case .thumbsLarger: "plus.circle"
        case .thumbsSmaller: "minus.circle"
        }
    }

    /// Geltende Tastenkürzel: die eigenen (`ShortcutStore`), sonst die Vorgabe.
    public var shortcuts: [KeyShortcut] { ShortcutStore.shared.shortcuts(self) }

    /// Vorgabe. Kürzel mit ⌘ stehen in der Menüleiste; einzelne Tasten wirken, wenn das Bild den Fokus hat.
    public var defaultShortcuts: [KeyShortcut] {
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
        case .toggleSource: [KeyShortcut("s")]
        case .toggleAlign: [KeyShortcut("a")]
        // Wie die Farbetiketten in Sichten: 6 Rot, 7 Gelb, 8 Grün.
        case .statusRejected: [KeyShortcut("6")]
        case .statusInProgress: [KeyShortcut("7")]
        case .statusDone: [KeyShortcut("8")]
        // Wie in Sichten: G Galerie, nochmal G zurück zum Bild.
        case .toggleGallery: [KeyShortcut("g")]
        case .copyAdjustments: [KeyShortcut("c", [.command, .shift])]
        case .applyAdjustments: [KeyShortcut("v", [.command, .shift])]
        case .newSession: [KeyShortcut("n", .command)]
        case .openSession: [KeyShortcut("o", [.command, .option])]
        case .manageSessions: [KeyShortcut("0", [.command, .shift])]
        case .openFolder: [KeyShortcut("o", [.command, .shift])]
        case .duplicateVariant: [KeyShortcut("d", .command)]
        case .cullCard: [KeyShortcut("k", [.command, .shift])]
        case .importPhotos: [KeyShortcut("i", [.command, .shift])]
        case .moveToSelects: [KeyShortcut("j", .command)]
        case .moveToTrash: [KeyShortcut(KeyShortcut.delete, .command)]
        case .newAlbum: [KeyShortcut("n", [.command, .shift])]
        case .newSmartAlbum: [KeyShortcut("n", [.command, .option])]
        case .revealExport: [KeyShortcut("r", [.command, .shift])]
        case .reloadLibrary: [KeyShortcut("r", .command)]
        case .selectNone: [KeyShortcut("a", [.command, .shift])]
        case .invertSelection: [KeyShortcut("a", [.command, .option])]
        case .station1, .station2, .station3, .station4, .station5: [KeyShortcut("\(stationNumber!)", .command)]
        case .toggleLeftDock: [KeyShortcut("l", [.command, .option])]
        case .toggleRightDock: [KeyShortcut("r", [.command, .option])]
        case .toggleFilmstrip: [KeyShortcut("b", [.command, .shift])]
        case .showHelp: [KeyShortcut("?", .command)]
        case .showShortcuts: [KeyShortcut("/", .command)]
        case .exportNow: [KeyShortcut("e", .command)]
        case .exportAs: [KeyShortcut("e", [.command, .shift])]
        case .stars0, .stars1, .stars2, .stars3, .stars4, .stars5: [KeyShortcut("\(stars!)")]
        case .reject: [KeyShortcut("x")]
        case .labelRed: [KeyShortcut("6")]
        case .labelYellow: [KeyShortcut("7")]
        case .labelGreen: [KeyShortcut("8")]
        case .labelBlue: [KeyShortcut("9")]
        case .loupeZoom: [KeyShortcut("z")]
        case .toggleInfo: [KeyShortcut("i")]
        case .thumbsLarger: [KeyShortcut("+"), KeyShortcut("=")]
        case .thumbsSmaller: [KeyShortcut("-"), KeyShortcut("−")]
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

    /// Sterne eines Bewertungsbefehls in Sichten.
    public var stars: Int? { [CommandID.stars0, .stars1, .stars2, .stars3, .stars4, .stars5].firstIndex(of: self) }

    /// Farbetikett eines Bewertungsbefehls in Sichten (Namen wie `Rating.labels`).
    public var photoLabel: String? {
        switch self {
        case .labelRed: "Rot"
        case .labelYellow: "Gelb"
        case .labelGreen: "Grün"
        case .labelBlue: "Blau"
        default: nil
        }
    }

    /// Platz im Menü „Station“ (1 = die erste des Ablaufs).
    public var stationNumber: Int? { Self.stationCommands.firstIndex(of: self).map { $0 + 1 } }
    public static let stationCommands: [CommandID] = [.station1, .station2, .station3, .station4, .station5]

    /// Erstes Kürzel (für Menü und Tooltip).
    public var shortcut: KeyShortcut? { shortcuts.first }

    /// Kürzel als Text in Hinweisen, z. B. „⇧⌘V“; ohne Taste der Name des Befehls in Anführungszeichen.
    public var keyText: String { shortcut?.display ?? tr("„\(title)“") }

    /// Kürzel in Klammern zum Anhängen an einen Namen: „ (Q)“, ohne Taste leer.
    public var hint: String { shortcut.map { " (\($0.display))" } ?? "" }

    /// Tooltip für Knöpfe: Name, dahinter das Kürzel, z. B. „In neue Gruppe (⌘G)“.
    public var tooltip: String { title + hint }

    /// Befehle zu einer Taste (mehrere möglich: X heißt in Sichten „Ablehnen“, sonst „Farbe tauschen“).
    public static func matching(_ key: String, _ modifiers: KeyShortcut.Modifiers) -> [CommandID] {
        matching(key, typed: key, modifiers)
    }

    /// Dasselbe mit dem getippten Zeichen (`KeyShortcut.candidates`), auf Wunsch nur für eine Station.
    public static func matching(_ key: String, base: String? = nil, typed: String, _ modifiers: KeyShortcut.Modifiers,
                                in station: StationID? = nil) -> [CommandID] {
        ShortcutStore.shared.matching(KeyShortcut.candidates(key: key, base: base ?? key, typed: typed, modifiers), in: station)
    }

    /// Befehle der Ebenenliste (Menü „Ebene“).
    public static let layerMenu: [[CommandID]] = [
        [.newEmptyLayer, .newFilledLayer, .newRepairLayer, .newGroup],
        [.groupLayer, .ungroupLayer],
        [.duplicateLayer, .duplicateLayerInverted, .deleteLayer],
        [.layerUp, .layerDown, .selectBackground],
    ]
}

// MARK: - Wo eine Taste wirkt

extension CommandID {
    /// Gruppen der Tastenübersicht. Jeder Befehl steht in genau einer.
    public static var groups: [(title: String, commands: [CommandID])] {
        [
            (tr("Werkzeuge im Bild"), [.toolHand, .toolBrush, .toolErase, .swapColor, .brushSmaller, .brushLarger, .toolRepair,
                                       .toolSelect, .toolLinear, .toolRadial, .toolPipette, .toolWhiteBalancePipette,
                                       .toolCrop, .toolStraighten]),
            (tr("Ansicht"), [.toggleBefore, .toggleSplit, .toggleMask, .toggleMaskBlackWhite, .toggleClipping, .toggleMaskOverlay,
                             .toggleDifference, .toggleSource, .toggleAlign, .toggleGallery, .loupeZoom, .toggleInfo,
                             .thumbsLarger, .thumbsSmaller, .toggleFilmstrip, .toggleLeftDock, .toggleRightDock]),
            (tr("Bewerten"), [.stars1, .stars2, .stars3, .stars4, .stars5, .stars0, .reject,
                              .labelRed, .labelYellow, .labelGreen, .labelBlue]),
            (tr("Status beim Bearbeiten"), [.statusDone, .statusInProgress, .statusRejected]),
            (tr("Ebenen"), layerMenu.flatMap { $0 } + [.newSkyLayer, .newNonSkyLayer, .newSubjectLayer, .newBackgroundLayer]),
            (tr("Bearbeiten"), [.undo, .redo, .copyAdjustments, .applyAdjustments, .selectNone, .invertSelection]),
            (tr("Stationen"), stationCommands),
            (tr("Sessions und Dateien"), [.newSession, .openSession, .manageSessions, .openFolder, .duplicateVariant, .renameVariant,
                                          .cullCard, .cullFolder, .importPhotos, .moveToSelects, .moveToTrash, .newAlbum,
                                          .newSmartAlbum, .revealExport, .reloadLibrary, .exportNow, .exportAs]),
            (tr("Hilfe"), [.showShortcuts, .showHelp]),
        ]
    }

    /// Rückgängig und Wiederholen heißen in jedem Programm gleich.
    public var isFixed: Bool { self == .undo || self == .redo }

    /// Stationen, in denen der Befehl wirkt.
    public var stations: Set<StationID> {
        switch self {
        case .toolBrush, .toolErase, .toolHand, .brushSmaller, .brushLarger, .swapColor, .toggleBefore,
             .toggleMask, .toggleMaskBlackWhite: [.develop, .combine, .light]
        case .statusDone, .statusInProgress, .statusRejected: [.develop, .combine, .light, .export]
        case .toolLinear, .toolRadial, .toolPipette, .toolWhiteBalancePipette, .toolSelect, .toolRepair, .toolCrop, .toolStraighten,
             .toggleSplit, .toggleClipping,
             .newEmptyLayer, .newFilledLayer, .newRepairLayer, .newGroup, .newSkyLayer, .newNonSkyLayer, .newSubjectLayer,
             .newBackgroundLayer, .groupLayer, .ungroupLayer, .duplicateLayer, .duplicateLayerInverted, .deleteLayer,
             .layerUp, .layerDown, .selectBackground, .toggleFilmstrip: [.develop, .light]
        case .toggleMaskOverlay, .toggleDifference, .toggleSource, .toggleAlign: [.combine]
        case .toggleGallery, .thumbsLarger, .thumbsSmaller: [.library, .develop, .light]
        case .stars0, .stars1, .stars2, .stars3, .stars4, .stars5, .reject, .labelRed, .labelYellow, .labelGreen, .labelBlue,
             .loupeZoom, .toggleInfo, .moveToSelects, .moveToTrash, .selectNone, .invertSelection: [.library]
        case .exportNow, .exportAs: [.export]
        // Sichten hat eigene Spalten (Taste I).
        case .toggleLeftDock, .toggleRightDock: [.develop, .combine, .light, .export]
        default: Set(StationID.allCases)
        }
    }

    /// Befehl der Ebenen: im Menü und direkt im Bild auslösbar.
    private var isLayerCommand: Bool {
        Self.layerMenu.contains { $0.contains(self) }
    }

    /// Wirkt direkt im Bild bzw. in der Galerie, ohne Menüleiste.
    private var actsInImage: Bool {
        Self.imageCommands.contains(self)
    }

    private static let imageCommands: Set<CommandID> = [
        .toolHand, .toolBrush, .toolErase, .toolLinear, .toolRadial, .toolPipette, .toolWhiteBalancePipette, .toolSelect, .toolRepair,
        .toolCrop, .toolStraighten, .brushSmaller, .brushLarger, .swapColor, .toggleMask, .toggleMaskBlackWhite, .toggleBefore,
        .toggleSplit, .toggleClipping, .toggleMaskOverlay, .toggleDifference, .toggleSource, .toggleAlign,
        .statusDone, .statusInProgress, .statusRejected, .toggleGallery,
        .newSkyLayer, .newNonSkyLayer, .newSubjectLayer, .newBackgroundLayer,
        .stars0, .stars1, .stars2, .stars3, .stars4, .stars5, .reject, .labelRed, .labelYellow, .labelGreen, .labelBlue,
        .loupeZoom, .toggleInfo, .thumbsLarger, .thumbsSmaller,
    ]

    /// Reiner Menübefehl: nur mit ⌘.
    public var needsCommandKey: Bool { !actsInImage && !isLayerCommand }
    /// Darf ⌘ enthalten (steht in der Menüleiste).
    public var allowsCommandKey: Bool { !actsInImage }

    /// Würden sich zwei Befehle diese Taste streitig machen? Mit ⌘ gilt sie überall, sonst nur in gemeinsamen Stationen.
    public func clashes(with o: CommandID, on s: KeyShortcut) -> Bool {
        self != o && (s.modifiers.contains(.command) || !stations.isDisjoint(with: o.stations))
    }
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
