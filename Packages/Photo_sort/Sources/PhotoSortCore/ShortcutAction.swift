import Foundation

/// Tastennamen für Sondertasten (Kürzel-Schlüssel in `RatingShortcut.key`).
public enum KeyToken {
    public static let space = "space"
    public static let left = "left"
    public static let right = "right"
    public static let up = "up"
    public static let down = "down"
    public static let delete = "delete"
    public static let `return` = "return"
    public static let escape = "escape"
    public static let tab = "tab"

    /// Vereinheitlicht ein Zeichen (z. B. " ") auf den Tastennamen.
    public static func normalize(_ key: String) -> String {
        let lower = key.lowercased()
        return lower == " " ? space : lower
    }

    static func display(_ key: String) -> String {
        switch key {
        case space: "␣"
        case left: "←"
        case right: "→"
        case up: "↑"
        case down: "↓"
        case delete: "⌫"
        case `return`: "⏎"
        case escape: "⎋"
        case tab: "⇥"
        default: key.uppercased()
        }
    }
}

/// Arbeitsbereich (⌘1–⌘3).
public enum KeyWorkspace: String, CaseIterable, Codable, Sendable {
    case importieren, sichten, fotobuch
}

/// Ansicht innerhalb des Arbeitsbereichs „Sichten“.
public enum KeyView: String, CaseIterable, Codable, Sendable {
    case raster, lupe, vergleich, uebersicht
}

/// Kategorie für die Gruppierung in den Einstellungen.
public enum ShortcutCategory: String, CaseIterable, Identifiable, Sendable {
    case bewertung, etikett, stufe, ansicht, navigation, organisation

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bewertung: L("Bewertung")
        case .etikett: L("Etikett")
        case .stufe: L("Stufe")
        case .ansicht: L("Ansicht")
        case .navigation: L("Navigation")
        case .organisation: L("Organisation")
        }
    }
}

/// Wo eine Aktion gilt. Zwei Aktionen mit demselben Kürzel kollidieren nur, wenn sich ihre Geltungsbereiche überlappen.
public struct ActionScope: Equatable, Sendable {
    public enum Requirement: Sendable { case none, collection, photobook }

    public var workspaces: Set<KeyWorkspace>
    public var views: Set<KeyView>
    public var requirement: Requirement
    /// Wirkt auch, während ein Textfeld den Fokus hat (nur Befehle mit ⌘, die kein Textbearbeiten sind).
    public var worksInTextField: Bool

    /// Überall gültig, aber nicht in Textfeldern.
    public static let everywhere = ActionScope(
        workspaces: Set(KeyWorkspace.allCases), views: Set(KeyView.allCases),
        requirement: .none, worksInTextField: false
    )
    /// Überall gültig, auch bei fokussiertem Textfeld.
    public static let global = ActionScope(
        workspaces: Set(KeyWorkspace.allCases), views: Set(KeyView.allCases),
        requirement: .none, worksInTextField: true
    )
    /// Sichten und Fotobuch (alles außer Import).
    public static func browsing(
        views: Set<KeyView> = Set(KeyView.allCases), requirement: Requirement = .none
    ) -> ActionScope {
        ActionScope(workspaces: [.sichten, .fotobuch], views: views, requirement: requirement, worksInTextField: false)
    }

    public func overlaps(_ other: ActionScope) -> Bool {
        !workspaces.isDisjoint(with: other.workspaces) && !views.isDisjoint(with: other.views)
    }

    public func applies(to context: KeyContext) -> Bool {
        guard workspaces.contains(context.workspace), views.contains(context.view) else { return false }
        if context.isTextFieldFocused && !worksInTextField { return false }
        switch requirement {
        case .none: return true
        case .collection: return context.isCollection || context.isPhotobookCollection
        case .photobook: return context.isPhotobookCollection
        }
    }
}

/// Alle belegbaren Aktionen (Tastatur-Soll, UI-Spezifikation Kap. 8).
public enum ShortcutAction: String, Codable, CaseIterable, Identifiable, Sendable {
    // Bewertung
    case stars1, stars2, stars3, stars4, stars5, stars0, reject
    // Etiketten
    case labelRed, labelYellow, labelGreen, labelBlue, labelPurple, labelNone
    // Stufen im Vorauswahl-Projekt
    case tierMustHave, tierNice, tierAdditional, tierRest
    case tierPromote, tierDemote, swapCompareTiers
    // Organisation
    case toggleTargetCollection, removeFromCollection, trashSelection, moveToSelects
    // Ansicht
    case viewGrid, viewLoupe, viewCompare, viewOverview
    case promoteCandidate, removeFromSurvey, adoptSurvey
    case toggleLoupe, closeLoupe
    case toggleFilmstrip, toggleInfo, toggleBeforeAfter, cycleDensity, toggleStacks
    case toggleZoom, zoomIn, zoomOut, zoomReset
    // Navigation
    case previousPhoto, nextPhoto
    case workspaceImport, workspaceBrowse, workspacePhotobook
    case openInLandscapePost, toggleSidebar, toggleInspector, toggleBothSidebars
    case undo, redo

    public var id: String { rawValue }

    public var isColorAction: Bool { labelValue != nil }

    public var title: String {
        switch self {
        case .stars1: L("1 Stern")
        case .stars2: L("2 Sterne")
        case .stars3: L("3 Sterne")
        case .stars4: L("4 Sterne")
        case .stars5: L("5 Sterne")
        case .stars0: L("Ohne Bewertung (0)")
        case .reject: L("Ablehnen")
        case .labelRed: L("Farbetikett Rot")
        case .labelYellow: L("Farbetikett Gelb")
        case .labelGreen: L("Farbetikett Grün")
        case .labelBlue: L("Farbetikett Blau")
        case .labelPurple: L("Farbetikett Lila")
        case .labelNone: L("Farbetikett entfernen")
        case .tierMustHave: L("In „Must Have“ verschieben")
        case .tierNice: L("In „Nice“ verschieben")
        case .tierAdditional: L("In „Additional“ verschieben")
        case .tierRest: L("In „Rest“ verschieben")
        case .tierPromote: L("Eine Stufe höher")
        case .tierDemote: L("Eine Stufe tiefer")
        case .swapCompareTiers: L("Stufen von A und B tauschen")
        case .toggleTargetCollection: L("Zur Zielsammlung hinzufügen/entfernen")
        case .removeFromCollection: L("Aus Sammlung entfernen")
        case .trashSelection: L("In den Papierkorb")
        case .moveToSelects: L("Nach „Selects“ verschieben")
        case .viewGrid: L("Raster")
        case .viewLoupe: L("Lupe")
        case .viewCompare: L("Vergleich")
        case .viewOverview: L("Übersicht")
        case .promoteCandidate: L("Kandidat zum fixierten Bild machen")
        case .removeFromSurvey: L("Aus der Übersicht entfernen")
        case .adoptSurvey: L("Übersicht in die Auswahl übernehmen")
        case .toggleLoupe: L("Raster/Lupe umschalten")
        case .closeLoupe: L("Ansicht schließen (zurück ins Raster)")
        case .toggleFilmstrip: L("Filmstreifen")
        case .toggleBeforeAfter: L("Vorher/Nachher (Original zeigen)")
        case .toggleInfo: L("Info-Einblendung")
        case .cycleDensity: L("Info-Dichte")
        case .toggleStacks: L("Stapel auf/zu")
        case .toggleZoom: L("Einpassen ↔ 100 %")
        case .zoomIn: L("Vergrößern")
        case .zoomOut: L("Verkleinern")
        case .zoomReset: L("Zoom zurücksetzen")
        case .previousPhoto: L("Vorheriges Foto")
        case .nextPhoto: L("Nächstes Foto")
        case .workspaceImport: L("Arbeitsbereich Import")
        case .workspaceBrowse: L("Arbeitsbereich Sichten")
        case .workspacePhotobook: L("Arbeitsbereich Fotobuch & Kalender")
        case .openInLandscapePost: L("In Landscape Post öffnen")
        case .toggleSidebar: L("Seitenleiste ein/aus")
        case .toggleInspector: L("Inspektor ein/aus")
        case .toggleBothSidebars: L("Beide Seitenleisten ein/aus")
        case .undo: L("Rückgängig")
        case .redo: L("Wiederholen")
        }
    }

    public var category: ShortcutCategory {
        switch self {
        case .stars0, .stars1, .stars2, .stars3, .stars4, .stars5, .reject: .bewertung
        case .labelRed, .labelYellow, .labelGreen, .labelBlue, .labelPurple, .labelNone: .etikett
        case .tierMustHave, .tierNice, .tierAdditional, .tierRest, .tierPromote, .tierDemote, .swapCompareTiers: .stufe
        case .toggleTargetCollection, .removeFromCollection, .trashSelection, .moveToSelects: .organisation
        case .viewGrid, .viewLoupe, .viewCompare, .viewOverview, .promoteCandidate, .removeFromSurvey, .adoptSurvey,
             .toggleLoupe, .closeLoupe,
             .toggleFilmstrip, .toggleInfo, .toggleBeforeAfter, .cycleDensity, .toggleStacks,
             .toggleZoom, .zoomIn, .zoomOut, .zoomReset: .ansicht
        case .previousPhoto, .nextPhoto, .workspaceImport, .workspaceBrowse, .workspacePhotobook,
             .openInLandscapePost, .toggleSidebar, .toggleInspector, .toggleBothSidebars, .undo, .redo: .navigation
        }
    }

    /// Geltungsbereich (Spez. Kap. 8, Spalte „Kontext“).
    public var scope: ActionScope {
        switch self {
        case .stars0, .stars1, .stars2, .stars3, .stars4, .stars5, .reject,
             .labelRed, .labelYellow, .labelGreen, .labelBlue, .labelPurple, .labelNone,
             .toggleTargetCollection, .trashSelection, .moveToSelects,
             .toggleLoupe, .previousPhoto, .nextPhoto, .viewGrid, .viewLoupe,
             .viewCompare, .viewOverview:
            return .browsing()
        case .tierMustHave, .tierNice, .tierAdditional, .tierRest, .tierPromote, .tierDemote:
            return .browsing(requirement: .photobook)
        case .swapCompareTiers:
            // Vergleich, sowie Raster im Arbeitsbereich Fotobuch (zwei ausgewählte Fotos).
            return .browsing(views: [.vergleich, .raster], requirement: .photobook)
        case .promoteCandidate:
            return .browsing(views: [.vergleich])
        case .removeFromSurvey, .adoptSurvey:
            return .browsing(views: [.uebersicht])
        case .removeFromCollection:
            // In Vergleich/Übersicht bewusst nicht: ⌫ entfernt dort höchstens aus der Übersicht.
            return .browsing(views: [.raster, .lupe], requirement: .collection)
        case .closeLoupe:
            return .browsing(views: [.lupe, .vergleich, .uebersicht])
        case .toggleInfo, .toggleBeforeAfter, .zoomIn, .zoomOut, .zoomReset:
            return .browsing(views: [.lupe])
        case .toggleFilmstrip, .toggleZoom:
            return .browsing(views: [.lupe, .vergleich])
        case .cycleDensity, .toggleStacks:
            return .browsing(views: [.raster])
        case .workspaceImport, .workspaceBrowse, .workspacePhotobook,
             .openInLandscapePost, .toggleSidebar, .toggleInspector:
            return .global
        case .toggleBothSidebars, .undo, .redo:
            return .everywhere
        }
    }

    /// Zielstufe einer Projekt-Aktion, sonst `nil`.
    public var tierValue: CurationTier? {
        switch self {
        case .tierMustHave: .mustHave
        case .tierNice: .nice
        case .tierAdditional: .additional
        case .tierRest: .rest
        default: nil
        }
    }

    public var starValue: Int? {
        switch self {
        case .stars0: 0
        case .stars1: 1
        case .stars2: 2
        case .stars3: 3
        case .stars4: 4
        case .stars5: 5
        case .reject: -1
        default: nil
        }
    }

    /// Gibt `Optional<String?>` zurück: `.some("Rot")` setzt Rot, `.some(nil)` entfernt Farbe, `nil` = keine Farbaktion.
    public var labelValue: String?? {
        switch self {
        case .labelRed: .some("Rot")
        case .labelYellow: .some("Gelb")
        case .labelGreen: .some("Grün")
        case .labelBlue: .some("Blau")
        case .labelPurple: .some("Lila")
        case .labelNone: .some(nil)
        default: nil
        }
    }

    public static var starActions: [ShortcutAction] {
        [.stars5, .stars4, .stars3, .stars2, .stars1, .stars0, .reject]
    }

    public static var colorActions: [ShortcutAction] {
        [.labelRed, .labelYellow, .labelGreen, .labelBlue, .labelPurple, .labelNone]
    }

    public static var tierActions: [ShortcutAction] {
        [.tierMustHave, .tierNice, .tierAdditional, .tierRest]
    }

    public static func actions(in category: ShortcutCategory) -> [ShortcutAction] {
        allCases.filter { $0.category == category }
    }

    /// Standardbelegung der Stufen-Aktionen (⌥1–⌥4, ⌥↑/⌥↓) für alle Presets.
    public static var defaultTierBindings: [ShortcutAction: RatingShortcut] {
        [
            .tierMustHave: RatingShortcut(key: "1", option: true),
            .tierNice: RatingShortcut(key: "2", option: true),
            .tierAdditional: RatingShortcut(key: "3", option: true),
            .tierRest: RatingShortcut(key: "4", option: true),
            .tierPromote: RatingShortcut(key: KeyToken.up, option: true),
            .tierDemote: RatingShortcut(key: KeyToken.down, option: true),
        ]
    }

    /// Presetunabhängige Standardbelegung aller übrigen Aktionen (ohne Sterne/Etiketten/Zielsammlung).
    public static var defaultCommonBindings: [ShortcutAction: RatingShortcut] {
        [
            .swapCompareTiers: RatingShortcut(key: KeyToken.return, option: true),
            .promoteCandidate: RatingShortcut(key: KeyToken.return),
            .removeFromSurvey: RatingShortcut(key: KeyToken.delete),
            .adoptSurvey: RatingShortcut(key: KeyToken.return),
            .removeFromCollection: RatingShortcut(key: KeyToken.delete),
            .trashSelection: RatingShortcut(key: KeyToken.delete, command: true),
            .moveToSelects: RatingShortcut(key: "j", command: true),
            .viewGrid: RatingShortcut(key: "g"),
            .viewLoupe: RatingShortcut(key: "e"),
            .viewCompare: RatingShortcut(key: "c"),
            .viewOverview: RatingShortcut(key: "n"),
            .toggleLoupe: RatingShortcut(key: KeyToken.space),
            .closeLoupe: RatingShortcut(key: KeyToken.escape),
            .toggleFilmstrip: RatingShortcut(key: "f"),
            .toggleBeforeAfter: RatingShortcut(key: "<"),
            .toggleInfo: RatingShortcut(key: "i"),
            .cycleDensity: RatingShortcut(key: "j"),
            .toggleStacks: RatingShortcut(key: "s"),
            .toggleZoom: RatingShortcut(key: "z"),
            .zoomIn: RatingShortcut(key: "+", command: true),
            .zoomOut: RatingShortcut(key: "-", command: true),
            .zoomReset: RatingShortcut(key: "0", command: true),
            .previousPhoto: RatingShortcut(key: KeyToken.left),
            .nextPhoto: RatingShortcut(key: KeyToken.right),
            .workspaceImport: RatingShortcut(key: "1", command: true),
            .workspaceBrowse: RatingShortcut(key: "2", command: true),
            .workspacePhotobook: RatingShortcut(key: "3", command: true),
            .openInLandscapePost: RatingShortcut(key: "e", command: true),
            .toggleSidebar: RatingShortcut(key: "s", option: true, command: true),
            .toggleInspector: RatingShortcut(key: "i", option: true, command: true),
            .toggleBothSidebars: RatingShortcut(key: KeyToken.tab),
            .undo: RatingShortcut(key: "z", command: true),
            .redo: RatingShortcut(key: "z", shift: true, command: true),
        ]
    }
}

/// Kompatibilität: früherer Name der Aktionsliste.
public typealias RatingAction = ShortcutAction
