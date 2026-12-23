import PhotoSortCore

/// Ansicht innerhalb des Arbeitsbereichs „Sichten“ (Spez. Kap. 7).
public enum BrowserViewMode: String, CaseIterable, Identifiable, Sendable {
    case grid, loupe, compare, survey

    public var id: String { rawValue }

    public var keyView: KeyView {
        switch self {
        case .grid: .raster
        case .loupe: .lupe
        case .compare: .vergleich
        case .survey: .uebersicht
        }
    }

    public var title: String {
        switch self {
        case .grid: L("Raster")
        case .loupe: L("Lupe")
        case .compare: L("Vergleich")
        case .survey: L("Übersicht")
        }
    }

    public var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .loupe: "photo"
        case .compare: "rectangle.split.2x1"
        case .survey: "square.grid.3x2"
        }
    }

    /// Aktion, die in diese Ansicht wechselt.
    public var action: ShortcutAction {
        switch self {
        case .grid: .viewGrid
        case .loupe: .viewLoupe
        case .compare: .viewCompare
        case .survey: .viewOverview
        }
    }
}
