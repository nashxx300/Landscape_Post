import Foundation
import PhotoSortCore

/// Was die Ausgabe eines Kalenderprojekts schreibt: nur fertige Dateien, nie die unbearbeitete Aufnahme.
struct CalendarExportPlan: Identifiable, Sendable {
    let id = UUID()
    var info: CalendarExportSheetInfo
    /// Belegte Felder mit fertiger Datei, in Kalenderreihenfolge.
    var fields: [CalendarExportItem]
    var nice: [CalendarExportItem]
    /// Quellordner des Projekts; dort darf das Ziel nicht liegen.
    var sources: [URL]

    /// `nil`, wenn die Gruppe kein Kalenderprojekt ist.
    init?(group: String, store: VirtualCollectionStore) {
        guard let settings = store.settings(forGroup: group), let cal = settings.calendar else { return nil }
        func items(_ tier: CurationTier) -> [String] { store.collections(inGroup: group).first { $0.tier == tier }?.items ?? [] }
        /// Nur die gezeigte Fassung zählt. Steht dort die Aufnahme, gibt es noch keine fertige Datei.
        func finished(_ path: String) -> FinishedVersion? { cal.photos[path]?.versions.first { $0.path == path } }
        func url(_ path: String) -> URL { URL(filePath: path, directoryHint: .notDirectory) }

        let must = items(.mustHave), niceItems = items(.nice)
        let slots = cal.slots(mustHave: must).sorted { $0.key < $1.key }
        fields = slots.flatMap { slot, paths in
            // Nummeriert wird nur, was auch ausgegeben wird: keine Lücken in den Dateinamen.
            paths.compactMap(finished).enumerated().map { CalendarExportItem(slot: slot, number: slot == 0 ? nil : $0 + 1, photo: $1) }
        }
        nice = niceItems.compactMap { finished($0).map { CalendarExportItem(slot: nil, photo: $0) } }
        sources = settings.folderURLs
        info = CalendarExportSheetInfo(
            title: group, paper: cal.paper,
            fields: slots.flatMap { slot, paths in
                paths.map { path in
                    let v = finished(path)
                    return .init(slot: slot, url: url(path), width: v?.width, height: v?.height)
                }
            },
            niceCount: nice.count, niceNotExported: niceItems.filter { finished($0) == nil }.map(url),
            unassignedCount: must.count - slots.map(\.value.count).reduce(0, +))
    }

    func items(includeNice: Bool) -> [CalendarExportItem] { fields + (includeNice ? nice : []) }

    /// Vorschlag außerhalb der Quellen, z. B. „Bilder/Jahreskalender 2027“. Dateizugriffe: nie auf dem Main-Thread aufrufen.
    nonisolated static func suggestedDestination(title: String, sources: [URL]) -> URL? {
        let searched = FinishedPhotoScanner.searchedFolders(for: sources)
        let fm = FileManager.default
        return [FileManager.SearchPathDirectory.picturesDirectory, .documentDirectory, .desktopDirectory].lazy
            .compactMap { fm.urls(for: $0, in: .userDomainMask).first }
            .map { $0.appendingPathComponent(NameTemplate.safe(title), isDirectory: true) }
            .first { !isInside($0, searched) }
    }

    /// Liegt das Ziel in einem durchsuchten Ordner? Dateizugriffe: nie auf dem Main-Thread aufrufen.
    nonisolated static func isSearched(_ destination: URL, sources: [URL]) -> Bool {
        isInside(destination, FinishedPhotoScanner.searchedFolders(for: sources))
    }

    nonisolated private static func isInside(_ url: URL, _ folders: [URL]) -> Bool {
        // Groß-/Kleinschreibung und Verknüpfungen dürfen die Prüfung nicht umgehen.
        func normal(_ u: URL) -> String { u.resolvingSymlinksInPath().standardizedFileURL.path.lowercased() + "/" }
        let path = normal(url)
        return folders.contains { path.hasPrefix(normal($0)) }
    }
}

extension BrowserModel {
    /// Kalenderprojekt, zu dem die gezeigten Fotos gehören: das geöffnete Projekt, sonst das der aktiven Stufen-Sammlung.
    var isShowingCalendar: Bool {
        if workspace == .photobook, photobook.hasProject { return photobook.isCalendar }
        return activeCalendarCollectionGroup != nil
    }

    var activeCalendarCollectionGroup: String? {
        guard case .collection(let id) = activeSource, let g = collectionStore.collection(id: id)?.groupName,
              collectionStore.isCalendar(group: g) else { return nil }
        return g
    }

    /// Öffnet „Kalender ausgeben“ für das gezeigte Kalenderprojekt.
    func exportShownCalendar() {
        if workspace == .photobook, photobook.isCalendar {
            if let reason = photobook.calendarExportDisabledReason { announce(reason); return }
            if let g = photobook.selectedGroup { exportCalendar(g) }
        } else if let g = activeCalendarCollectionGroup {
            exportCalendar(g)
        }
    }

    /// Öffnet „Kalender ausgeben“ für ein gespeichertes Projekt ohne offenen Vorschlag.
    func exportCalendar(_ group: String) {
        if photobook.selectedGroup == group, let reason = photobook.calendarExportDisabledReason { announce(reason); return }
        let must = collectionStore.collections(inGroup: group).first { $0.tier == .mustHave }?.urls ?? []
        guard offline.requireVolumes(for: must, L("Ausgeben braucht die Originale.")) else { return }
        curation.calendarExport = CalendarExportPlan(group: group, store: collectionStore)
    }
}
