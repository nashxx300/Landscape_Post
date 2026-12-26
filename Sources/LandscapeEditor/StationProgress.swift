import LandscapeCore

/// Stand einer Station für das Zeichen in der Stationsleiste. „Erledigt“ heißt nur: hier wurde etwas bearbeitet –
/// ob das Ergebnis stimmt, weiß die App nicht.
public enum StationProgress: Equatable, Sendable {
    case open, done, attention

    /// `exported`: Stand des Projekts beim letzten Export in dieser Sitzung (nil = noch nicht exportiert).
    public static func of(_ station: StationID, in p: Project, exported: Project? = nil) -> StationProgress {
        switch station {
        case .library:
            return .open
        case .develop:
            var edited = !p.develop.sameValues(as: .standard) || p.frames.contains { !$0.adjust.isZero || !$0.adjustments.isEmpty }
            // Einzelbild: Ebenen & Masken und der Zuschnitt gehören hier zu Entwickeln.
            if p.workflow == .single { edited = edited || hasLook(p) || p.crop != nil }
            return edited ? .done : .open
        case .combine:
            if !p.layers.isEmpty { return .done }
            return p.workflow == .landscape && p.frames.count > 1 ? .attention : .open
        case .light:
            return hasLook(p) ? .done : .open
        case .export:
            // Nach dem Export geändert: wieder offen.
            return exported == p ? .done : .open
        }
    }

    private static func hasLook(_ p: Project) -> Bool { !p.adjustments.isEmpty || !p.backgroundLook.isNeutral }
}
