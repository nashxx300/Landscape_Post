import Foundation
import PhotoSortCore

/// Quellen und ausgeschlossene Ordner eines Projekts, so wie sie das Fenster „Sitzungen & Ordner“ bearbeitet (reine Logik).
struct ProjectSources: Equatable, Sendable {
    private(set) var sources: [URL] = []
    /// Ausgeschlossene Ordner (Pfade) innerhalb der Quellen; nie ein Ordner und zugleich sein Unterordner.
    private(set) var excluded: [String] = []

    init(sources: [URL], excluded: [URL]) {
        add(sources)
        self.excluded = Self.normalized(excluded.map { $0.standardizedFileURL.path }, in: self.sources)
    }

    /// Ohne doppelte Einträge, ohne Unterordner ausgeschlossener Ordner und ohne Ordner außerhalb der Quellen.
    static func normalized(_ paths: [String], in sources: [URL]) -> [String] {
        let all = Set(paths)
        return all.filter { p in
            sources.contains { FinishedPhotoScanner.isInside(p, $0.standardizedFileURL.path) }
                && !all.contains { p != $0 && FinishedPhotoScanner.isInside(p, $0) }
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var excludedURLs: [URL] { excluded.map { URL(filePath: $0, directoryHint: .isDirectory) } }

    func isSource(_ url: URL) -> Bool { sources.contains { $0.path == url.standardizedFileURL.path } }
    func isExcluded(_ path: String) -> Bool { excluded.contains { FinishedPhotoScanner.isInside(path, $0) } }
    /// Liegt schon in einer Quelle (oder ist eine).
    func covers(_ url: URL) -> Bool { sources.contains { FinishedPhotoScanner.isInside(url.standardizedFileURL.path, $0.path) } }

    /// Ausgeschlossene Ordner unterhalb von `path`.
    func excludedBelow(_ path: String) -> [String] {
        excluded.filter { $0 != path && FinishedPhotoScanner.isInside($0, path) }
    }

    /// Fotos, die aus diesem Ordner ins Projekt kommen; `counts` nennt die gefundenen Fotos je Ordner mit Unterordnern.
    func includedCount(_ path: String, counts: [String: Int]) -> Int? {
        counts[path].map { n in max(0, n - excludedBelow(path).reduce(0) { $0 + (counts[$1] ?? 0) }) }
    }

    mutating func add(_ urls: [URL]) {
        for u in urls.map(\.standardizedFileURL) where !isSource(u) {
            sources.append(u)
            excluded.removeAll { $0 == u.path }
        }
    }

    /// Quellen verlassen die Liste, Unterordner werden ausgeschlossen.
    mutating func remove(_ urls: Set<URL>) {
        let paths = Set(urls.map { $0.standardizedFileURL.path })
        let below = paths.filter { p in !sources.contains { $0.path == p } }
        sources.removeAll { paths.contains($0.path) }
        excluded = Self.normalized(excluded + below, in: sources)
    }

    mutating func removeAll() { sources = []; excluded = [] }

    mutating func setExcluded(_ path: String, _ on: Bool) {
        excluded = Self.normalized(on ? excluded + [path] : excluded.filter { $0 != path }, in: sources)
    }

    mutating func includeAll() { excluded = [] }

    /// Fotos je Ordner, mit Unterordnern.
    static func folderCounts(_ paths: [String]) -> [String: Int] {
        // Erst je Ordner sammeln: Viele Fotos liegen im selben.
        let direct = paths.reduce(into: [String: Int]()) { $0[($1 as NSString).deletingLastPathComponent, default: 0] += 1 }
        return direct.reduce(into: [:]) { out, entry in
            var dir = entry.key
            while dir.count > 1 {
                out[dir, default: 0] += entry.value
                dir = (dir as NSString).deletingLastPathComponent
            }
        }
    }
}

// Für Fotobuch und Jahreskalender gleich.
extension PhotobookModel {
    var projectSources: ProjectSources {
        isCalendar ? ProjectSources(sources: calendarDraft.sources.map(\.url), excluded: calendarDraft.excluded)
            : ProjectSources(sources: folders, excluded: photobookExcluded)
    }

    /// Übernimmt die Auswahl des Fensters „Sitzungen & Ordner“.
    func applySources(_ s: ProjectSources) {
        if s.sources.map(\.path) != projectSources.sources.map(\.path) { setSources(s.sources) }
        setExcludedFolders(s.excludedURLs)
    }

    /// Schließt Ordner aus bzw. nimmt sie wieder auf. Wirkt mit der nächsten Suche bzw. Analyse.
    func setExcludedFolders(_ urls: [URL]) {
        let old = projectSources
        let new = ProjectSources(sources: old.sources, excluded: urls)
        guard new.excluded != old.excluded else { return }
        if isCalendar {
            calendarDraft.excluded = new.excludedURLs
            browser.announce(selectedGroup == nil ? L("Ausgeschlossene Ordner geändert, gilt ab der nächsten Suche")
                             : L("Ausgeschlossene Ordner geändert, gilt nach „Aktualisieren“"))
        } else {
            setPhotobookExcluded(new.excludedURLs)
            browser.announce(L("Ausgeschlossene Ordner geändert, gilt nach „Analysieren“"))
        }
    }

    /// Sitzung bzw. Ordner eines Fotos zum Ausschließen; `nil`, wenn es direkt in einem Quellordner liegt.
    func excludableFolder(of url: URL) -> URL? {
        let roles: Set<String> = ["output", "ausgabe", "capture", "aufnahmen", "selects", "auswahl"]
        let own = url.deletingLastPathComponent().path
        let parts = own.split(separator: "/").map(String.init)
        let end = parts.firstIndex { roles.contains($0.lowercased()) } ?? parts.count
        let session = "/" + parts[..<end].joined(separator: "/")
        let sources = projectSources.sources.map(\.path)
        // Muss unter einer Quelle liegen. Eine ganze Quelle entfernt man rechts in der Liste.
        func isBelowSource(_ p: String) -> Bool { sources.contains { p != $0 && FinishedPhotoScanner.isInside(p, $0) } }
        // Beim Fotobuch ist meist die Sitzung selbst die Quelle, dann zählt der Ordner des Fotos.
        let path = isBelowSource(session) || isCalendar ? session : own
        return isBelowSource(path) ? URL(filePath: path, directoryHint: .isDirectory) : nil
    }

    /// Gefundene Fotos je Ordner (mit Unterordnern) aus der letzten Suche bzw. dem Projekt.
    var folderCounts: [String: Int] {
        guard isCalendar else { return photobookFolderCounts }
        return ProjectSources.folderCounts(calendarScan?.result.photos.compactMap(\.displayPath) ?? tiers.values.flatMap { $0 }.map(\.path))
    }
}
