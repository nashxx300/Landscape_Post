import Foundation
import Observation
import PhotoSortCore

/// Filter und Sortierung des aktiven Tabs (Sterne, Etikett, Dateityp, Sortierung, Unterordner).
/// Reine Datenhaltung; die Anwendung auf die Fotoliste geschieht in `visiblePhotos(from:rating:)`.
@Observable @MainActor
public final class FilterState {
    public var starsFilter: Set<Int> = IngestSettings.allStars {
        didSet { if starsFilter != oldValue { notifyFilterChanged() } }
    }
    public var fileTypes: SessionImport.FileTypes = .all {
        didSet { if fileTypes != oldValue { notifyFilterChanged() } }
    }
    public var labelFilter: String? {
        didSet { if labelFilter != oldValue { notifyFilterChanged() } }
    }
    public var sortOrder: PhotoSortOrder = .date {
        didSet { if sortOrder != oldValue { notifyFilterChanged() } }
    }
    /// Suche nach Dateiname (Teiltreffer, Groß-/Kleinschreibung egal).
    public var searchText = "" {
        didSet { if searchText != oldValue { notifyFilterChanged() } }
    }
    /// In der Zeitleiste gewählter Tag oder Monat. Gilt nur für die geöffnete Quelle.
    public var period: DateInterval? {
        didSet { if period != oldValue { notifyFilterChanged() } }
    }
    private var searchQuery: String { searchText.trimmingCharacters(in: .whitespaces) }
    /// „Unterordner mit einlesen“ – ändert die Quelle, nicht die Sichtbarkeit; löst ein Neuladen aus.
    public var includeSubfolders = false {
        didSet { if includeSubfolders != oldValue { onSubfoldersChanged?() } }
    }

    /// Wird nach jeder Änderung von Sterne/Dateityp/Etikett/Sortierung gerufen (nicht beim stillen Setzen).
    @ObservationIgnored public var onFilterChanged: (() -> Void)?
    @ObservationIgnored public var onSubfoldersChanged: (() -> Void)?
    @ObservationIgnored private var silent = false

    public init() {}

    private func notifyFilterChanged() {
        guard !silent else { return }
        onFilterChanged?()
    }

    // MARK: Filterleiste (Bedienung)

    /// `true`, wenn Sterne, Dateityp, Etikett oder Suche vom Standard abweichen (Sortierung zählt nicht als Filter).
    public var isFiltered: Bool {
        starsFilter != IngestSettings.allStars || fileTypes != .all || labelFilter != nil || !searchQuery.isEmpty || period != nil
    }

    /// Andere Quelle geöffnet: Dort gibt es den Zeitraum meist nicht.
    func clearPeriodSilently() {
        silent = true
        period = nil
        silent = false
    }

    public func toggleStar(_ n: Int) {
        if starsFilter.contains(n) { starsFilter.remove(n) } else { starsFilter.insert(n) }
    }

    /// Etikettfilter: erneuter Klick auf das aktive Etikett hebt den Filter auf.
    public func toggleLabel(_ name: String) {
        labelFilter = (labelFilter == name) ? nil : name
    }

    /// Setzt Sterne, Dateityp, Etikett, Suche und Zeitraum zurück (Sortierung und Unterordner bleiben).
    public func resetFilters() {
        starsFilter = IngestSettings.allStars
        fileTypes = .all
        labelFilter = nil
        searchText = ""
        period = nil
    }

    /// Übernimmt den Zustand eines Tabs, ohne `onFilterChanged` auszulösen.
    public func apply(tab: BrowserTab) {
        silent = true
        starsFilter = tab.starsFilter
        fileTypes = tab.fileTypes
        labelFilter = tab.labelFilter
        searchText = tab.searchText
        sortOrder = tab.sortOrder
        silent = false
    }

    /// Filter + Sortierung auf eine Fotoliste anwenden (ohne `period`, das wendet `BrowserModel` an).
    public func visiblePhotos(from photos: [PhotoInfo], rating: (PhotoInfo) -> Rating) -> [PhotoInfo] {
        let query = searchQuery
        let filtered = photos.filter { p in
            guard fileTypes.accepts(p.url) else { return false }
            if !query.isEmpty, !p.fileName.localizedStandardContains(query) { return false }
            let r = rating(p)
            if let lf = labelFilter, r.label != lf { return false }
            if p.isVideo && r.stars == 0 && !starsFilter.isEmpty { return true }
            return starsFilter.contains(r.stars)
        }
        return Self.sorted(filtered, by: sortOrder)
    }

    nonisolated static func sorted(_ list: [PhotoInfo], by order: PhotoSortOrder) -> [PhotoInfo] {
        switch order {
        case .date:
            return list.sorted { a, b in
                let da = a.date ?? .distantPast
                let db = b.date ?? .distantPast
                if da != db { return da < db }
                return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
            }
        case .name:
            return list.sorted {
                $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
        case .folder:
            return list.sorted { a, b in
                let fa = a.url.deletingLastPathComponent().lastPathComponent
                let fb = b.url.deletingLastPathComponent().lastPathComponent
                if fa != fb { return fa.localizedStandardCompare(fb) == .orderedAscending }
                return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
            }
        }
    }
}
