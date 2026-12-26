import LandscapeCore
import Foundation

/// Was ein Tastendruck in der Station Sichten auslöst. Die Ansicht kommt aus Photo_sort, die Belegung der
/// Befehle aus `ShortcutStore`: eigene Befehle gehen vor, alles Übrige behält die Belegung aus Photo_sort.
public enum SichtenKey: Equatable, Sendable {
    /// Aktion der eingebetteten Ansicht.
    case run(ShortcutAction)
    case label(String)
    case thumbs(Double)
    /// ⌫: auf der Karte bzw. ohne Session mit Rückfrage löschen.
    case deleteFromSource
    /// ⌫ in der Session.
    case moveToTrash
    /// Belegung aus Photo_sort.
    case standard
    case ignore

    /// Sondertasten ohne Zusatztaste.
    public enum Special: Sendable { case space, enter, escape, delete }

    public struct Context: Sendable {
        public var view: KeyView
        public var zoomed: Bool
        public var hasCard: Bool
        public var hasSession: Bool
        public var showingTrash: Bool
        public var isCollection: Bool
        public var autoAdvance: Bool
        /// Sterne, die alle Ziel-Aufnahmen haben (nil = verschieden).
        public var commonStars: Int?

        public init(view: KeyView = .raster, zoomed: Bool = false, hasCard: Bool = false, hasSession: Bool = true,
                    showingTrash: Bool = false, isCollection: Bool = false, autoAdvance: Bool = true,
                    commonStars: Int? = nil) {
            self.view = view; self.zoomed = zoomed; self.hasCard = hasCard; self.hasSession = hasSession
            self.showingTrash = showingTrash; self.isCollection = isCollection; self.autoAdvance = autoAdvance
            self.commonStars = commonStars
        }
    }

    /// Aktionen, für die es einen eigenen Befehl gibt: Ist dessen Taste umbelegt, wirkt die alte nicht mehr.
    private static let governed: Set<ShortcutAction> = [
        .stars0, .stars1, .stars2, .stars3, .stars4, .stars5, .reject, .labelRed, .labelYellow, .labelGreen, .labelBlue,
        .toggleZoom, .toggleInfo, .viewGrid,
    ]

    /// Befehl, dessen Taste die Menüs der eingebetteten Ansicht statt der Werksbelegung nennen; `nil` = keiner.
    public static func hintCommand(_ action: ShortcutAction) -> CommandID? {
        switch action {
        case .stars0: .stars0
        case .stars1: .stars1
        case .stars2: .stars2
        case .stars3: .stars3
        case .stars4: .stars4
        case .stars5: .stars5
        case .reject: .reject
        case .labelRed: .labelRed
        case .labelYellow: .labelYellow
        case .labelGreen: .labelGreen
        case .labelBlue: .labelBlue
        case .toggleZoom: .loupeZoom
        case .toggleInfo: .toggleInfo
        case .viewGrid: .toggleGallery
        case .moveToSelects: .moveToSelects
        case .trashSelection: .moveToTrash
        default: nil
        }
    }

    /// - Parameters:
    ///   - commands: Befehle der Station Sichten auf dieser Taste.
    ///   - special: Sondertaste ohne Zusatztaste.
    ///   - fallback: Aktion, die Photo_sort dieser Taste ab Werk gibt.
    public static func route(commands: [CommandID], special: Special?, fallback: ShortcutAction?,
                             context c: Context) -> SichtenKey {
        for command in commands {
            if let stars = command.stars {
                let reset = stars != 0 && !c.autoAdvance && c.commonStars == stars
                let actions: [ShortcutAction] = [.stars0, .stars1, .stars2, .stars3, .stars4, .stars5]
                return .run(actions[reset ? 0 : stars])
            }
            switch command {
            case .reject: return .run(.reject)
            case .labelRed, .labelYellow, .labelGreen, .labelBlue:
                // Auf der Karte gibt es nur Sterne.
                return c.hasCard ? .ignore : .label(command.photoLabel!)
            case .toggleInfo: return .run(c.view == .lupe ? .toggleInspector : .toggleSidebar)
            case .loupeZoom: return c.view == .raster ? .ignore : .run(.toggleZoom)
            case .toggleGallery: return .run(c.view == .raster ? .viewLoupe : .viewGrid)
            case .thumbsLarger where c.view == .raster: return .thumbs(1.25)
            case .thumbsSmaller where c.view == .raster: return .thumbs(0.8)
            default: continue
            }
        }
        switch special {
        case .space where c.view == .raster || c.view == .lupe: return .run(.toggleLoupe)
        // ⏎ wie die Leertaste; geöffnet wird mit dem Doppelklick.
        case .enter where c.view == .raster || c.view == .lupe: return .run(.toggleLoupe)
        case .escape where c.view == .lupe && c.zoomed: return .run(.zoomReset)
        case .delete where c.view == .raster || c.view == .lupe:
            if c.hasCard || !c.hasSession { return .deleteFromSource }
            if c.isCollection { return .standard }
            return c.showingTrash ? .ignore : .moveToTrash
        default: break
        }
        if let fallback, governed.contains(fallback) { return .ignore }
        return .standard
    }
}
