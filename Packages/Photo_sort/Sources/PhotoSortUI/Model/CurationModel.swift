import Foundation
import Observation
import PhotoSortCore

/// Zustand rund um den Fotobuch-Export und das Anlegen/Aktualisieren der Stufen-Sammlungen eines Fotobuch-Projekts.
/// Der Assistent selbst ist der Arbeitsbereich Fotobuch (`PhotobookModel`); hier liegen nur die gemeinsamen Hilfen
/// (Ordner-Vorschläge, Foto-Scan, Sammlungen anlegen).
@Observable @MainActor
public final class CurationModel {
    public struct ExportPayload: Identifiable {
        public let id = UUID()
        public let title: String
        public let urls: [URL]
    }

    public var photobookExportPayload: ExportPayload?
    /// Offener Dialog „Kalender ausgeben“.
    var calendarExport: CalendarExportPlan?

    @ObservationIgnored private unowned let browser: BrowserModel

    init(browser: BrowserModel) {
        self.browser = browser
    }

    public func exportPhotobook(title: String, urls: [URL]) {
        photobookExportPayload = ExportPayload(title: title, urls: urls)
    }

    /// Vorgeschlagene Quellordner: Ordner der aktiven Quelle und aller Tabs, sonst die aktuelle Sitzung.
    func defaultSourceFolders() -> [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        if let active = browser.activeSource?.folderURLs {
            for u in active where seen.insert(u.standardizedFileURL.path).inserted {
                out.append(u.standardizedFileURL)
            }
        }
        for t in browser.tabs {
            for u in t.source?.folderURLs ?? [] where seen.insert(u.standardizedFileURL.path).inserted {
                out.append(u.standardizedFileURL)
            }
        }
        if out.isEmpty, let s = browser.session {
            out.append(s.root.standardizedFileURL)
        }
        return out
    }

    /// Weitere Sitzungsordner in der Umgebung als Vorschlag (Nachbar-Sitzungen, zuletzt geöffnete, Favoriten).
    /// Greift auf das Dateisystem zu – nie auf dem Main-Thread aufrufen (siehe `loadSuggestedSessionFolders`).
    nonisolated static func suggestedSessionFolders(
        sessionRoot: URL?, initial: [URL], recents: [URL], favorites: [URL], known: [URL] = []
    ) -> [URL] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [URL] = []

        func appendIfDir(_ url: URL) {
            let std = url.standardizedFileURL
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue,
               seen.insert(std.path).inserted {
                out.append(std)
            }
        }

        // 1. Nachbarordner neben der aktiven Sitzung (z. B. Reise-058, Reise-059, Reise-060 …)
        let parentBase: URL? = sessionRoot?.deletingLastPathComponent() ?? initial.first?.deletingLastPathComponent()
        if let parent = parentBase,
           let siblings = try? fm.contentsOfDirectory(
               at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
           ) {
            let sorted = siblings.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            for dir in sorted {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let low = dir.lastPathComponent.lowercased()
                if low == "trash" || low == "output" || low == "captureone" { continue }
                appendIfDir(dir)
            }
        }
        // 2. Zuletzt geöffnete Sitzungen und Sitzungsfavoriten
        for r in recents { appendIfDir(r) }
        for f in favorites { appendIfDir(f) }
        // 3. Offene Ordner und Ordner anderer Projekte: Auch ohne Sitzung gibt es so etwas zur Auswahl.
        for k in known { appendIfDir(k) }
        return out
    }

    /// Sitzungsordner-Vorschläge im Hintergrund suchen.
    func loadSuggestedSessionFolders(initial: [URL]) async -> [URL] {
        let root = browser.session?.root
        let recents = browser.recentSessions
        let favorites = browser.session?.favoriteURLs ?? []
        let store = browser.collectionStore
        let known = defaultSourceFolders() + store.groupNames.flatMap { store.settings(forGroup: $0)?.folderURLs ?? [] }
        return await Task.detached(priority: .userInitiated) {
            Self.suggestedSessionFolders(sessionRoot: root, initial: initial, recents: recents, favorites: favorites, known: known)
        }.value
    }

    // MARK: - Foto-Scan und Sammlungen

    /// Liest die Fotos der Quellordner (mit Unterordnern, ohne Videos, ohne Papierkorb/Output – je nach Optionen).
    /// Dateizugriffe: nie auf dem Main-Thread aufrufen.
    nonisolated static func scanFolders(
        _ dirs: [URL], recursive: Bool, excludeVideos: Bool, skipSessionTrashAndOutput: Bool
    ) -> (urls: [URL], counts: [URL: Int]) {
        var seen = Set<String>()
        var found: [URL] = []
        var counts: [URL: Int] = [:]
        let fm = FileManager.default
        for d in dirs {
            let rawFiles: [URL]
            if recursive {
                rawFiles = Session.imagesRecursive(in: d)
            } else {
                let entries = (try? fm.contentsOfDirectory(
                    at: d,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                rawFiles = entries.filter { MediaTypes.allMediaExtensions.contains($0.pathExtension.lowercased()) }
            }

            let relPrefix = d.standardizedFileURL.path + "/"
            var folderCount = 0
            for f in rawFiles {
                if excludeVideos && MediaTypes.isVideo(f) { continue }
                let std = f.standardizedFileURL
                if skipSessionTrashAndOutput && std.path.hasPrefix(relPrefix) {
                    let rel = String(std.path.dropFirst(relPrefix.count))
                    let comps = rel.split(separator: "/").map { $0.lowercased() }
                    if comps.contains("trash") || comps.contains("output") || comps.contains("captureone") {
                        continue
                    }
                }
                folderCount += 1
                if seen.insert(std.path).inserted {
                    found.append(std)
                }
            }
            counts[d] = folderCount
        }
        return (found, counts)
    }

    /// Legt die Stufen-Sammlungen eines Projekts an bzw. ersetzt ein bearbeitetes Projekt (`editingGroup`).
    /// Wird vom Arbeitsbereich Fotobuch genutzt (ohne neuen Tab).
    /// Gibt den (bereinigten) Gruppennamen zurück.
    @discardableResult
    public func createCollections(
        editingGroup: String?,
        projectName: String,
        tiers: [CurationTier: [URL]],
        replaceExisting: Bool,
        settings: CurationGroupSettings,
        openMustHaveTab: Bool
    ) -> String? {
        let previous = browser.collectionStore
        var store = browser.collectionStore
        // Beim Bearbeiten das alte Projekt (ggf. unter altem Namen) vollständig ersetzen.
        let wasOffline = editingGroup.map { store.isOffline(group: $0) } ?? false
        if let old = editingGroup {
            store.deleteGroup(old)
        }
        let created = store.createCurationGroup(
            name: projectName,
            tiers: tiers,
            replaceExisting: replaceExisting
        )
        let group = created.first?.groupName
        if let group {
            store.setSettings(settings, forGroup: group)
            if wasOffline { store.setOffline(true, group: group) }
        }
        if editingGroup != nil {
            browser.registerCollectionsUndo(previous: previous, name: L("Projekt „\(projectName)“ aktualisieren"))
        }
        // Offene Tabs der alten Stufen schließt `saveCollections` automatisch.
        browser.saveCollections(store)
        if openMustHaveTab, let mustHave = created.first(where: { $0.tier == .mustHave }) {
            browser.openInNewTab(.collection(mustHave.id))
        }
        let m = tiers[.mustHave]?.count ?? 0
        let n = tiers[.nice]?.count ?? 0
        let a = tiers[.additional]?.count ?? 0
        let r = tiers[.rest]?.count ?? 0
        let verb = editingGroup != nil ? L("aktualisiert") : L("angelegt")
        browser.status = L("Projekt „\(projectName)“ \(verb): \(m) Must Have · \(n) Nice · \(a) Additional · \(r) Rest")
        return group
    }
}
