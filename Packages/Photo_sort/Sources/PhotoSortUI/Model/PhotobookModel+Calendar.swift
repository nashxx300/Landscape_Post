import Foundation
import PhotoSortCore
import os

// Projektart „Jahreskalender“ im Arbeitsbereich Fotobuch (docs/Konzept-Jahreskalender.md). Stufen, Auswahl, Lupe und
// Durchsehen laufen über dieselben Wege wie beim Fotobuch; eigen sind Suche, Vorschlag, Felder und Aktualisieren.

/// Eingaben der Suche. Ändern sie sich, gilt ein älteres Ergebnis nicht mehr.
struct CalendarSearch: Equatable, Sendable {
    var folders: [URL]
    var allFinished: Set<String>
    var includeMarked: Bool
    var year: Int?
    var excluded: Set<String> = []
}

/// Fortschritt: geprüfte und alle Fotos.
typealias CalendarScanner = @Sendable (CalendarSearch, @escaping @Sendable (Int, Int) -> Void) async -> FinishedPhotoScanner.Result

/// Inhalt eines gespeicherten Kalenderprojekts, ohne Name und Einstellungen.
struct CalendarState: Equatable, Sendable {
    var tiers: [CurationTier: [String]] = [:]
    var assigned: [String: Int] = [:]
    var photos: [String: CalendarPhoto] = [:]

    init?(group: String, in store: VirtualCollectionStore) {
        guard let cal = store.settings(forGroup: group)?.calendar else { return nil }
        for c in store.collections(inGroup: group) {
            if let t = c.tier { tiers[t] = c.items }
        }
        assigned = cal.assignedSlots
        photos = cal.photos
    }
}

/// Fotos für einen Vorschlag.
struct CalendarCandidates: Sendable {
    /// Der gezeigte Pfad ist jeweils `displayPath`.
    var photos: [FinishedPhoto]
    /// Im Projekt, aber nicht Teil der Suche (anderes Jahr, Quelle entfernt, von Hand dazugelegt): kommen in den Rest.
    var others: [String] = []
    /// Angaben für die Projekteinstellungen, auch zu Fotos, die der Nutzer aus dem Projekt entfernt hat.
    var infos: [String: CalendarPhoto]
}

/// Offener Vorschlag: was zu `pendingTiers` dazugehört.
struct CalendarPending: Sendable {
    let id = UUID()
    /// Wie `CalendarSettings.assignedSlots`: Titelbild und von Hand umgelegte Fotos.
    var assigned: [String: Int]
    var candidates: CalendarCandidates
    var records: [PhotoCurationRecord]
    var search: CalendarSearch
    /// Stand des gespeicherten Projekts, aus dem der Vorschlag entstand; `nil` beim neuen Projekt.
    var base: CalendarState?
    /// Von Hand geändert: Neue Zielgrößen verteilen dann nicht mehr von selbst neu.
    var edited = false
}

/// Was nur in den Dateien steht; im Hintergrund gelesen.
struct CalendarFileState: Sendable {
    var paths: Set<String> = []
    /// Bewertung der gezeigten Datei selbst (nur Sidecar) und der Aufnahme.
    var own: [String: Rating] = [:]
    var original: [String: Rating] = [:]
    var missing: Set<String> = []
    var unreachable: [URL] = []
}

extension VirtualCollectionStore {
    /// ⌘Z macht Verschiebungen rückgängig, nicht spätere Einstellungen (Jahr, Format, Quellen, Zielgrößen).
    /// Ein Projekt wird an seinen Sammlungen erkannt, auch wenn es umbenannt wurde.
    mutating func keepCalendarOptions(of current: VirtualCollectionStore) {
        let groupOfID = Dictionary(current.collections.map { ($0.id, $0.groupName ?? "") }, uniquingKeysWith: { a, _ in a })
        for g in groupNames where isCalendar(group: g) {
            guard let name = collections(inGroup: g).lazy.compactMap({ groupOfID[$0.id] }).first,
                  let now = current.settings(forGroup: name), let cal = now.calendar,
                  var s = settings(forGroup: g) else { continue }
            s.folders = now.folders
            s.options = now.options
            s.calendar?.year = cal.year
            s.calendar?.paper = cal.paper
            s.calendar?.includeMarked = cal.includeMarked
            s.calendar?.allFinishedFolders = cal.allFinishedFolders
            s.calendar?.excludedFolders = cal.excludedFolders
            setSettings(s, forGroup: g)
        }
    }

    /// Einzeln gelöschte Stufen wieder anlegen. Sonst gäbe es z. B. keinen Rest für neue Fotos.
    mutating func restoreMissingTiers(inGroup group: String) {
        for tier in CurationTier.allCases where !collections.contains(where: { $0.groupName == group && $0.tier == tier }) {
            collections.append(VirtualCollection(name: "\(group) – \(tier.title)", groupName: group, tier: tier))
        }
    }
}

extension PhotobookModel {
    // MARK: - Stand

    private var calendarSettings: CalendarSettings? {
        selectedGroup.flatMap { browser.collectionStore.settings(forGroup: $0)?.calendar }
    }

    var calendarPhotos: [String: CalendarPhoto] { pendingCalendar?.candidates.infos ?? calendarSettings?.photos ?? [:] }

    private var calendarAssigned: [String: Int] { pendingCalendar?.assigned ?? calendarSettings?.assignedSlots ?? [:] }

    /// Fotos je Feld (0 = Titel, 1…12 = Monat), nach Aufnahmezeit. Alles in Must Have gehört zu seinem Monat.
    public var calendarSlots: [Int: [URL]] {
        guard isCalendar else { return [:] }
        let must = Dictionary((tiers[.mustHave] ?? []).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return CalendarSettings.slots(mustHave: must.keys, assigned: calendarAssigned, photos: calendarPhotos)
            .mapValues { $0.compactMap { must[$0] } }
    }

    /// Feld eines Fotos, das nicht aus dem Aufnahmedatum folgt: Titel oder von Hand gewählter Monat.
    func assignedSlot(of url: URL) -> Int? {
        (tiers[.mustHave] ?? []).contains(url) ? calendarAssigned[url.path] : nil
    }

    private var calendarTitlePath: String? { calendarAssigned.first { $0.value == 0 }?.key }

    var calendarSearch: CalendarSearch {
        CalendarSearch(folders: calendarDraft.sources.map(\.url),
                       allFinished: Set(calendarDraft.sources.filter(\.allFinished).map { $0.url.standardizedFileURL.path }),
                       includeMarked: calendarDraft.includeMarked, year: calendarDraft.year,
                       excluded: Set(calendarDraft.excluded.map(\.path)))
    }

    private var calendarOptions: CurationOptions {
        var o = baseOptions
        o.mustHaveCount = calendarDraft.mustHaveTarget
        o.niceCount = calendarDraft.niceTarget
        o.additionalCount = calendarDraft.additionalTarget
        return o
    }

    /// Monat je Foto für Filter und Zahlen: von Hand gewählt, sonst der Aufnahme; 0 = ohne Datum.
    private func calendarMonth(_ tiers: [CurationTier: [URL]]) -> (URL) -> Int {
        let photos = calendarPhotos, must = Set((tiers[.mustHave] ?? []).map(\.path))
        let moved = calendarAssigned.filter { $0.value > 0 && must.contains($0.key) }
        return { moved[$0.path] ?? photos[$0.path]?.month ?? 0 }
    }

    func calendarFiltered(_ tiers: [CurationTier: [URL]]) -> [CurationTier: [URL]] {
        guard let month = selectedMonth else { return tiers }
        let of = calendarMonth(tiers)
        return tiers.mapValues { $0.filter { of($0) == month } }
    }

    /// Fotos je Monat über alle Stufen; 0 = ohne Datum.
    func calendarCounts(_ tiers: [CurationTier: [URL]]) -> [Int: Int] {
        let of = calendarMonth(tiers)
        return tiers.values.reduce(into: [:]) { out, urls in
            for u in urls { out[of(u), default: 0] += 1 }
        }
    }

    /// Hinweise an der Zelle. Von Hand dazugelegte Dateien kennt das Projekt nicht als fertig.
    func calendarNotes(_ url: URL, photos: [String: CalendarPhoto]) -> [CalendarCellNoteKind] {
        photos[url.path].map {
            CalendarCellNoteKind.notes(for: $0, path: url.path, paper: calendarDraft.paper, fullPage: calendarTitlePath == url.path)
        } ?? [.notExported]
    }

    /// Sterne und Etikett für die Anzeige: von der Aufnahme, außer die gezeigte Datei hat eigene.
    func calendarRating(_ url: URL, photos: [String: CalendarPhoto]) -> Rating {
        let own = browser.ratingsByURL[url] ?? calendarFiles.own[url.path] ?? Rating()
        let original = photos[url.path]?.originalPath.map { URL(filePath: $0, directoryHint: .notDirectory) }
        var r = original.flatMap { browser.ratingsByURL[$0] } ?? calendarFiles.original[url.path] ?? own
        if own.stars != 0 { r.stars = own.stars }
        if own.label != nil { r.label = own.label }
        return r
    }

    /// Aufnahmen zu den gezeigten Fotos, z. B. für Landscape Post; ohne Aufnahme die Datei selbst.
    func calendarOriginals(_ urls: [URL]) -> [URL] {
        let photos = calendarPhotos
        return urls.map { u in photos[u.path]?.originalPath.map { URL(filePath: $0, directoryHint: .notDirectory) } ?? u }
    }

    // MARK: - Projekt

    /// Neuer Jahreskalender: Fotos dieses Jahres für den Kalender des nächsten. Vorgeschlagen ist die offene Sitzung;
    /// welche Sitzungen und Ordner durchsucht werden, wählt der Nutzer gleich im Fenster „Sitzungen & Ordner“.
    public func startNewCalendar() {
        commitCalendarName()
        resetProjectState()
        isDrafting = true
        isCalendar = true
        browser.showInspector = true
        let year = Calendar.current.component(.year, from: .now)
        setCalendarDraft(CalendarDraft(projectName: Self.calendarName(year: year), year: year,
                                       sources: Self.sources([browser.session?.root].compactMap { $0 }, keeping: [])))
        loadSuggestedFolders()
        showsCalendarSources = true
    }

    static func calendarName(year: Int?) -> String {
        L("Jahreskalender \((year ?? Calendar.current.component(.year, from: .now)) + 1)")
    }

    func openCalendar(_ group: String) {
        resetProjectState()
        guard let saved = browser.collectionStore.settings(forGroup: group) else { return }
        isCalendar = true
        selectedGroup = group
        baseOptions = saved.options
        setCalendarDraft(Self.draft(saved, name: group))
        adoptCalendarCollections()
        sourceCounts = storedSourceCounts()
        loadCalendarFiles()
        loadSuggestedFolders()
    }

    func resetCalendarState() {
        isCalendar = false
        showsCalendarSources = false
        setCalendarDraft(CalendarDraft(year: nil))
        selectedMonth = nil
        pendingCalendar = nil
        calendarScan = nil
        calendarNotice = nil
        calendarFilesTask?.cancel()
        calendarFiles = CalendarFileState()
        calendarCollectionIDs = []
    }

    private func setCalendarDraft(_ d: CalendarDraft) {
        suppressCalendarChange = true
        calendarDraft = d
        suppressCalendarChange = false
        projectName = d.projectName
    }

    private static func draft(_ s: CurationGroupSettings, name: String) -> CalendarDraft {
        let finished = Set(s.calendar?.allFinishedFolders ?? [])
        return CalendarDraft(
            projectName: name, year: s.calendar?.year, paper: s.calendar?.paper ?? .a3Landscape,
            sources: s.folderURLs.map { .init(url: $0, allFinished: finished.contains($0.path)) },
            includeMarked: s.calendar?.includeMarked ?? true,
            mustHaveTarget: s.options.mustHaveCount, niceTarget: s.options.niceCount, additionalTarget: s.options.additionalCount,
            excluded: (s.calendar?.excludedFolders ?? []).map { URL(filePath: $0, directoryHint: .isDirectory) })
    }

    private static func sources(_ urls: [URL], keeping old: [CalendarDraft.Source]) -> [CalendarDraft.Source] {
        var seen = Set<String>()
        // Immer gleich gebildete URLs, sonst passen die Zahlen je Quelle nach dem Speichern nicht mehr.
        return urls.map { URL(filePath: $0.standardizedFileURL.path, directoryHint: .isDirectory).standardizedFileURL }
            .filter { seen.insert($0.path).inserted }
            .map { u in old.first { $0.url == u } ?? .init(url: u) }
    }

    func setCalendarSources(_ urls: [URL]) {
        var d = calendarDraft
        d.sources = Self.sources(urls, keeping: d.sources)
        d.excluded = ProjectSources(sources: d.sources.map(\.url), excluded: d.excluded).excludedURLs
        calendarDraft = d
    }

    func calendarDraftChanged(from old: CalendarDraft) {
        guard isCalendar else { return }
        var d = calendarDraft
        if isDrafting, d.year != old.year, d.projectName == Self.calendarName(year: old.year) {
            d.projectName = Self.calendarName(year: d.year)
        }
        setCalendarDraft(d)
        if calendarScan.map({ $0.search != calendarSearch }) ?? false { calendarNotice = nil }
        cancelOutdatedSearch()
        // Beim gespeicherten Projekt gelten Einstellungen sofort; der Name erst nach der Eingabe (`commitCalendarName`).
        saveCalendarOptions()
        let redistributes = d.mustHaveTarget != old.mustHaveTarget || d.niceTarget != old.niceTarget
            || d.additionalTarget != old.additionalTarget || d.paper != old.paper
        if redistributes, let p = pendingCalendar, !p.edited { redistributeCalendar(undoName: nil) }
    }

    private func saveCalendarOptions() {
        guard let g = selectedGroup, let old = browser.collectionStore.settings(forGroup: g), old.calendar != nil else { return }
        var s = old
        let search = calendarSearch
        s.folders = search.folders.map { $0.standardizedFileURL.path }
        s.options = calendarOptions
        s.calendar?.year = search.year
        s.calendar?.paper = calendarDraft.paper
        s.calendar?.includeMarked = search.includeMarked
        s.calendar?.allFinishedFolders = s.folders.filter(search.allFinished.contains)
        s.calendar?.excludedFolders = search.excluded.isEmpty ? nil : search.excluded.sorted()
        guard s != old else { return }
        baseOptions = s.options
        var store = browser.collectionStore
        store.setSettings(s, forGroup: g)
        browser.saveCollections(store)
    }

    /// Übernimmt den eingegebenen Namen eines gespeicherten Kalenders. Ein leerer oder vergebener Name bleibt ohne Wirkung.
    public func commitCalendarName() {
        guard isCalendar, let g = selectedGroup else { return }
        let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != g, !projects.contains(name) else { return }
        browser.renameCollectionGroup(g, to: name)   // `collectionsDidChange` zieht `selectedGroup` nach
    }

    private func adoptCalendarCollections() {
        calendarCollectionIDs = Set(selectedGroup.map { browser.collectionStore.collections(inGroup: $0).map(\.id) } ?? [])
    }

    /// Die Sammlungen wurden geändert (auch außerhalb des Arbeitsbereichs oder mit ⌘Z): Name und Einstellungen nachziehen.
    func collectionsDidChange() {
        guard isCalendar, let group = selectedGroup else { return }
        let store = browser.collectionStore
        guard let name = store.collections.first(where: { calendarCollectionIDs.contains($0.id) })?.groupName else {
            // Gelöscht, oder ⌘Z hat das ersetzte Projekt gleichen Namens zurückgeholt.
            if store.isCalendar(group: group) { openCalendar(group) } else { resetProjectState() }
            return
        }
        guard let saved = store.settings(forGroup: name), saved.calendar != nil else { resetProjectState(); return }
        selectedGroup = name
        adoptCalendarCollections()
        baseOptions = saved.options
        let d = Self.draft(saved, name: name == group ? calendarDraft.projectName : name)
        if d != calendarDraft { setCalendarDraft(d) }
        cancelOutdatedSearch()
        if let cal = saved.calendar, pendingCalendar == nil, Set(cal.photos.keys) != calendarFiles.paths { loadCalendarFiles() }
    }

    // MARK: - Gesperrt-Gründe

    var calendarSearchDisabledReason: String? {
        if isAnalyzing { return Tip.Calendar.searching }
        return calendarDraft.sources.isEmpty ? Tip.Calendar.needSource : nil
    }

    /// „Sammlungen anlegen“ bzw. „Vorschlag übernehmen“.
    var calendarCommitDisabledReason: String? {
        if isAnalyzing { return Tip.Calendar.searching }
        guard let p = pendingCalendar, pendingTiers != nil else { return Tip.Calendar.needSearch }
        if selectedGroup == nil, nameCollides, !replaceExisting { return Tip.Calendar.nameTaken }
        if p.search != calendarSearch { return Tip.Calendar.searchOutdated }
        if let g = selectedGroup, CalendarState(group: g, in: browser.collectionStore) != p.base { return Tip.Calendar.projectChanged }
        return nil
    }

    var calendarRefreshDisabledReason: String? {
        calendarSearchDisabledReason ?? (pendingTiers == nil ? nil : Tip.Photobook.reviewPending)
    }

    var calendarExportDisabledReason: String? {
        if selectedGroup == nil { return Tip.Calendar.exportNeedsProject }
        return pendingTiers == nil ? nil : Tip.Photobook.reviewPending
    }

    // MARK: - Suchen

    nonisolated static func scanCalendar(_ s: CalendarSearch, progress: @escaping @Sendable (Int, Int) -> Void) async -> FinishedPhotoScanner.Result {
        // Die Suche prüft den Abbruch auf eigenen Threads; `Task.isCancelled` gilt dort nicht.
        let stop = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                FinishedPhotoScanner.scan(folders: s.folders, allFinishedFolders: s.allFinished, excludedFolders: s.excluded, includeMarked: s.includeMarked,
                                          year: s.year, isCancelled: { stop.withLock { $0 } }, progress: progress)
            }.value
        } onCancel: { stop.withLock { $0 = true } }
    }

    /// „Fotos suchen“ bzw. „Neu vorschlagen“: sucht, analysiert und zeigt einen Vorschlag. Gespeichert wird noch nichts.
    public func searchCalendar() {
        runCalendarSearch(title: L("Kalender „\(title)“: Fotos suchen"), scanShare: 0.5) { model, scan, search in
            await model.propose(scan, search: search)
        }
    }

    /// „Aktualisieren“: sucht neu und ergänzt das gespeicherte Projekt, ohne eine Entscheidung zu ändern.
    public func refreshCalendar() {
        guard selectedGroup != nil, calendarRefreshDisabledReason == nil else { return }
        runCalendarSearch(title: L("Kalender „\(title)“ aktualisieren"), scanShare: 1) { model, scan, _ in
            // Ohne `await`: Zwischen dem Lesen und dem Speichern des Projekts kann sich nichts ändern.
            model.applyRefresh(scan)
        }
    }

    private func runCalendarSearch(title: String, scanShare: Double,
                                   then: @escaping @MainActor (PhotobookModel, FinishedPhotoScanner.Result, CalendarSearch) async -> Void) {
        guard isCalendar, calendarSearchDisabledReason == nil else { return }
        redistributeTask?.cancel()
        let search = calendarSearch
        let scanner = calendarScanner
        isAnalyzing = true
        runningCalendarSearch = search
        calendarProgressText = L("Ordner werden gelesen")
        let id = browser.activity.begin(title: title, progress: 0) { [weak self] in self?.cancelAnalysis(notifyActivity: false) }
        activityID = id
        analysisTask = Task { [weak self] in
            let scan = await scanner(search) { done, total in
                Task { @MainActor in
                    self?.calendarProgress(id, done: done, total: total, from: 0, share: scanShare, what: L("geprüft"))
                }
            }
            // Abgebrochen oder Projekt gewechselt: alles bleibt, wie es war.
            guard !Task.isCancelled, let self else { return }
            if !scan.photos.isEmpty { await then(self, scan, search) }
            guard !Task.isCancelled else { return }
            self.calendarScan = (search, scan)
            self.calendarNotice = scan.photos.isEmpty ? CalendarUIText.nothingFound(scan, year: search.year) : nil
            if scan.photos.isEmpty, self.isDrafting { self.pendingTiers = nil; self.pendingCalendar = nil }
            self.sourceCounts = scan.counts
            self.isAnalyzing = false
            self.calendarProgressText = nil
            self.runningCalendarSearch = nil
            self.browser.activity.finish(id)
            self.activityID = nil
            self.loadCalendarFiles()
        }
    }

    private func calendarProgress(_ id: UUID, done: Int, total: Int, from: Double, share: Double, what: String) {
        guard activityID == id, total > 0 else { return }
        // Die Meldungen kommen von mehreren Threads und können sich überholen.
        let value = from + share * Double(done) / Double(total)
        guard value >= (progress ?? 0) else { return }
        browser.activity.update(id, progress: value)
        calendarProgressText = L("\(done.formatted()) von \(total.formatted()) Fotos \(what)")
    }

    /// Quellen, Jahr oder Merkmale geändert: Das Ergebnis der laufenden Suche würde nicht mehr passen.
    private func cancelOutdatedSearch() {
        guard isAnalyzing, let running = runningCalendarSearch, running != calendarSearch else { return }
        cancelAnalysis()
        browser.announce(L("Suche abgebrochen, weil sich die Einstellungen geändert haben"))
    }

    private func propose(_ scan: FinishedPhotoScanner.Result, search: CalendarSearch) async {
        let id = activityID
        let first = candidates(scan)
        let options = calendarOptions
        let records = await analyzer(first.photos.compactMap(\.displayURL), options.preferFaces, options.clusterSimilarMotifs) { [weak self] done, total, _ in
            Task { @MainActor in
                guard let self, let id else { return }
                self.calendarProgress(id, done: done, total: total, from: 0.5, share: 0.5, what: L("analysiert"))
            }
        }
        guard !Task.isCancelled else { return }
        // Das Projekt kann sich während der Analyse geändert haben; Zielgrößen und Format ebenso.
        while true {
            let base = selectedGroup.flatMap { CalendarState(group: $0, in: browser.collectionStore) }
            let d = calendarDraft
            let c = candidates(scan)
            let out = await Self.distribute(c, records: records, options: calendarOptions, paper: d.paper)
            guard !Task.isCancelled else { return }
            guard base == selectedGroup.flatMap({ CalendarState(group: $0, in: browser.collectionStore) }), d == calendarDraft else { continue }
            pendingTiers = out.tiers
            pendingCalendar = CalendarPending(assigned: Self.assigned(out), candidates: c, records: records, search: search, base: base)
            browser.status = L("Kalender „\(title)“: \(BrowserModel.fotos(out.tiers.values.map(\.count).reduce(0, +))) gefunden, ")
                + L("\(out.tiers[.mustHave]?.count ?? 0) davon im Kalender")
            return
        }
    }

    /// Der Vorschlag legt Fotos nur in ihren Aufnahmemonat; gemerkt wird also nur das Titelbild.
    private static func assigned(_ p: CalendarProposal) -> [String: Int] {
        (p.slots[0]?.first).map { [$0: 0] } ?? [:]
    }

    nonisolated static func distribute(_ c: CalendarCandidates, records: [PhotoCurationRecord], options: CurationOptions,
                                       paper: CalendarPaper) async -> CalendarProposal {
        await Task.detached(priority: .userInitiated) {
            var out = CalendarEngine.propose(photos: c.photos, records: records, options: options, paper: paper)
            out.tiers[.rest, default: []] += c.others.map { URL(filePath: $0, directoryHint: .notDirectory) }
            return out
        }.value
    }

    private func candidates(_ scan: FinishedPhotoScanner.Result) -> CalendarCandidates {
        guard let g = selectedGroup, let state = CalendarState(group: g, in: browser.collectionStore), let cal = calendarSettings else {
            return CalendarCandidates(photos: scan.photos, infos: Dictionary(
                scan.photos.compactMap { p in p.displayPath.map { ($0, CalendarPhoto(p)) } }, uniquingKeysWith: { a, _ in a }))
        }
        return Self.candidates(scan, state: state, settings: cal)
    }

    /// Fotos eines bestehenden Projekts für einen neuen Vorschlag. Entfernte Fotos bleiben weg, gewählte Fassungen stehen.
    nonisolated static func candidates(_ scan: FinishedPhotoScanner.Result, state: CalendarState, settings: CalendarSettings) -> CalendarCandidates {
        let merged = CalendarRefresh.merge(scan: scan.photos, tiers: state.tiers, settings: settings)
        let found = Dictionary(scan.photos.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var out = CalendarCandidates(photos: [], infos: merged.settings.photos)
        for path in CurationTier.allCases.flatMap({ merged.tiers[$0] ?? [] }) {
            // Ist nur das Laufwerk nicht da, nimmt das Foto weiter am Vorschlag teil.
            guard let info = merged.settings.photos[path],
                  found[info.key] != nil || scan.unreachableFolders.contains(where: { path.hasPrefix($0.path + "/") }) else {
                out.others.append(path)
                continue
            }
            var p = FinishedPhoto(key: info.key, originalPath: info.originalPath, versions: info.versions, date: info.date,
                                  hasEXIFDate: info.date != nil, stars: found[info.key]?.stars ?? 0)
            p.show(path)
            if p.displayPath == path { out.photos.append(p) } else { out.others.append(path) }
        }
        return out
    }

    /// „Neu vorschlagen“: beim neuen Projekt mit den gefundenen Fotos, sonst mit einer neuen Suche.
    func proposeCalendarAgain() {
        if let p = pendingCalendar, p.search == calendarSearch, isDrafting {
            redistributeCalendar(undoName: L("Neu vorschlagen"))
        } else {
            searchCalendar()
        }
    }

    /// Verteilt die Fotos des offenen Vorschlags neu, ohne Suche.
    private func redistributeCalendar(undoName: String?) {
        guard let p = pendingCalendar else { return }
        redistributeTask?.cancel()
        let options = calendarOptions, paper = calendarDraft.paper
        redistributeTask = Task { [weak self] in
            let out = await Self.distribute(p.candidates, records: p.records, options: options, paper: paper)
            guard let self, !Task.isCancelled, var now = self.pendingCalendar, now.id == p.id, undoName != nil || !now.edited else { return }
            now.assigned = Self.assigned(out)
            now.edited = false
            if let undoName {
                self.setPending(out.tiers, calendar: now, name: undoName)
            } else {
                self.pendingTiers = out.tiers
                self.pendingCalendar = now
            }
        }
    }

    // MARK: - Speichern

    func commitCalendar() {
        guard calendarCommitDisabledReason == nil, let p = pendingCalendar, let tiers = pendingTiers else { return }
        redistributeTask?.cancel()
        let must = Set((tiers[.mustHave] ?? []).map(\.path))
        let assigned = p.assigned.filter { must.contains($0.key) }
        if let g = selectedGroup {
            pendingTiers = nil
            pendingCalendar = nil
            browser.ratings.changeCalendar(g, name: L("Vorschlag übernehmen"), message: L("Vorschlag für „\(g)“ übernommen")) { store in
                store.restoreMissingTiers(inGroup: g)
                for i in store.collections.indices where store.collections[i].groupName == g {
                    if let t = store.collections[i].tier { store.collections[i].items = (tiers[t] ?? []).map(\.path) }
                }
                store.groupReview?[g] = nil
                guard var s = store.settings(forGroup: g) else { return }
                s.calendar?.assignedSlots = assigned
                s.calendar?.photos = p.candidates.infos
                store.setSettings(s, forGroup: g)
            }
            return
        }
        let d = calendarDraft
        let settings = CurationGroupSettings(
            folders: p.search.folders, options: calendarOptions,
            calendar: CalendarSettings(year: d.year, paper: d.paper, includeMarked: d.includeMarked,
                                       allFinishedFolders: p.search.allFinished.sorted(), assignedSlots: assigned, photos: p.candidates.infos,
                                       excludedFolders: p.search.excluded.sorted()))
        // Wird ein vorhandenes Projekt ersetzt, holt ⌘Z es zurück.
        guard let created = browser.curation.createCollections(
            editingGroup: nameCollides ? title : nil, projectName: title, tiers: tiers,
            replaceExisting: true, settings: settings, openMustHaveTab: false) else { return }
        isDrafting = false
        replaceExisting = false
        pendingTiers = nil
        pendingCalendar = nil
        selectedGroup = created
        baseOptions = settings.options
        setCalendarDraft(Self.draft(settings, name: created))
        adoptCalendarCollections()
    }

    private func applyRefresh(_ scan: FinishedPhotoScanner.Result) {
        guard let g = selectedGroup else { return }
        let previous = browser.collectionStore
        var store = previous
        store.restoreMissingTiers(inGroup: g)
        guard let state = CalendarState(group: g, in: store), let cal = store.settings(forGroup: g)?.calendar else { return }
        let o = CalendarRefresh.merge(scan: scan.photos, tiers: state.tiers, settings: cal)
        let message = CalendarUIText.refreshed(o, unreachable: scan.unreachableFolders)
        if o.tiers == state.tiers {
            // Nur Angaben zu den Fotos (z. B. „neu“ entfällt): kein eigener Schritt für ⌘Z.
            store.applyCalendarRefresh(o, inGroup: g)
            if store != previous { browser.saveCollections(store) }
            browser.announce(message)
        } else {
            browser.ratings.changeCalendar(g, name: L("Kalender aktualisieren"), message: message) { s in
                s.restoreMissingTiers(inGroup: g)
                s.applyCalendarRefresh(o, inGroup: g)
            }
        }
    }

    // MARK: - Felder und Fassungen

    /// Legt ein Foto des Projekts auf ein Feld und nach Must Have, als ein Schritt für ⌘Z. Ein Monat nimmt mehrere Fotos auf.
    @discardableResult
    public func assign(_ dropped: URL, toSlot slot: Int) -> Bool {
        guard isCalendar, CalendarSlot.all.contains(slot) else { return false }
        let path = dropped.standardizedFileURL.path
        guard let url = tiers.values.lazy.flatMap({ $0 }).first(where: { $0.path == path }) else {
            browser.announce(L("„\(dropped.lastPathComponent)“ gehört nicht zu diesem Kalender. Es lassen sich nur Fotos aus den Stufen ablegen."))
            return false
        }
        guard calendarSlots[slot]?.contains(url) != true else { return false }
        let field = CalendarSlot.names[slot]
        let name = L("Auf „\(field)“ legen"), message = L("„\(url.lastPathComponent)“ auf „\(field)“ gelegt")
        if var tiers = pendingTiers, var p = pendingCalendar {
            if !(tiers[.mustHave] ?? []).contains(url) {
                for t in tiers.keys { tiers[t]?.removeAll { $0 == url } }
                tiers[.mustHave, default: []].append(url)
            }
            CalendarSettings.assign(url.path, to: slot, in: &p.assigned, photos: p.candidates.infos)
            p.edited = true
            setPending(tiers, calendar: p, name: name)
            browser.announce(message, undoable: true)
            return true
        }
        guard let g = selectedGroup else { return false }
        return browser.ratings.changeCalendar(g, name: name, message: message) {
            $0.restoreMissingTiers(inGroup: g)
            $0.setCalendarSlot(slot, for: url, inGroup: g)
        }
    }

    /// Nimmt ein Foto vom Titel bzw. aus dem von Hand gewählten Monat. Es bleibt in Must Have und liegt wieder in seinem Aufnahmemonat.
    public func resetSlot(_ url: URL) {
        guard let slot = assignedSlot(of: url) else { return }
        let month = calendarPhotos[url.path]?.month ?? 0
        let name = L("Von „\(CalendarSlot.names[slot])“ nehmen")
        let message = L("„\(url.lastPathComponent)“") + " " + (month > 0 ? L("liegt wieder im \(CalendarSlot.names[month])") : L("hat kein Datum und jetzt keinen Monat"))
        if var p = pendingCalendar {
            CalendarSettings.assign(url.path, to: nil, in: &p.assigned, photos: p.candidates.infos)
            p.edited = true
            setPending(pendingTiers, calendar: p, name: name)
            browser.announce(message, undoable: true)
        } else if let g = selectedGroup {
            browser.ratings.changeCalendar(g, name: name, message: message) { $0.setCalendarSlot(nil, for: url, inGroup: g) }
        }
    }

    /// Zeigt eine andere Fassung desselben Fotos; „Aktualisieren“ lässt sie stehen.
    public func chooseVersion(_ version: FinishedVersion, of url: URL) {
        let new = version.url, photos = calendarPhotos
        guard isCalendar, new != url, let photo = photos[url.path], photo.versions.contains(version) else { return }
        guard photos[new.path] == nil, tier(of: new) == nil else {
            browser.announce(L("Diese Fassung liegt schon als eigenes Foto im Kalender"))
            return
        }
        let name = L("Fassung wählen"), message = L("Fassung gewählt: \(new.lastPathComponent), \(version.width) × \(version.height) px")
        if let tiers = pendingTiers, var p = pendingCalendar {
            if let slot = p.assigned.removeValue(forKey: url.path) { p.assigned[new.path] = slot }
            p.candidates.infos[url.path] = nil
            p.candidates.infos[new.path] = photo
            p.candidates.infos[new.path]?.versionPinned = true
            if let i = p.candidates.photos.firstIndex(where: { $0.displayPath == url.path }) { p.candidates.photos[i].show(new.path) }
            p.candidates.others = p.candidates.others.map { $0 == url.path ? new.path : $0 }
            // Dasselbe Bild: Die Analyse gilt weiter, falls neu verteilt wird.
            if let r = p.records.first(where: { $0.url.path == url.path }) {
                p.records.append(PhotoCurationRecord(url: new, date: r.date, camera: r.camera, isRAW: false, userStars: r.userStars,
                                                     metrics: r.metrics, hasEXIFDate: r.hasEXIFDate))
            }
            p.edited = true
            setPending(tiers.mapValues { $0.map { $0 == url ? new : $0 } }, calendar: p, name: name)
            browser.announce(message, undoable: true)
        } else if let g = selectedGroup {
            browser.ratings.changeCalendar(g, name: name, message: message) { $0.chooseCalendarVersion(of: url, version: version, inGroup: g) }
        }
        loadCalendarFiles()
        // Die Auswahl hängt am Pfad.
        let s = browser.selection
        s.order = s.order.map { $0 == url ? new : $0 }
        if s.selection.remove(url) != nil { s.selection.insert(new) }
        if s.focus == url { s.focus = new }
        if s.anchor == url { s.anchor = new }
    }

    // MARK: - Inspektor

    var calendarInspectorInfo: CalendarInspectorInfo {
        let year = Calendar.current.component(.year, from: .now)
        let current = calendarScan.flatMap { $0.search == calendarSearch ? $0.result : nil }
        return CalendarInspectorInfo(
            isExistingProject: selectedGroup != nil, nameWarning: nameCollides ? L("Ein anderes Projekt heißt schon so.") : nil,
            availableYears: Array((year - 9)...year), sourceCounts: sourceCounts,
            unreachableSources: Set(calendarFiles.unreachable), isSearching: isAnalyzing, progressText: calendarProgressText,
            findings: findings(current), hints: calendarHints, hasProposal: pendingTiers != nil)
    }

    private func findings(_ scan: FinishedPhotoScanner.Result?) -> CalendarInspectorFindings? {
        if let scan {
            return .init(finished: scan.finishedFiles, markedOnly: scan.markedOnly, otherYears: scan.outsideYear,
                         undated: scan.photos.filter { !$0.hasEXIFDate }.count)
        }
        guard selectedGroup != nil else { return nil }
        let photos = Array(calendarPhotos.values)
        return .init(finished: photos.map(\.versions.count).reduce(0, +), markedOnly: photos.filter(\.needsExport).count,
                     undated: photos.filter { $0.date == nil }.count)
    }

    /// Druckgröße und Ausgabe zählen nur für Must Have, also für das, was in den Kalender kommt.
    private var calendarHints: [CalendarInspectorHint] {
        let tiers = self.tiers
        var out: [CalendarInspectorHint] = []
        if tiers.values.contains(where: { !$0.isEmpty }) {
            let slots = calendarSlots
            func months(_ matches: (Int) -> Bool) -> [Int] { (1...12).filter { matches(slots[$0]?.count ?? 0) } }
            let range = CalendarSlot.photosPerMonth
            let empty = months { $0 == 0 }, few = months { $0 > 0 && $0 < range.lowerBound }, many = months { $0 > range.upperBound }
            if !empty.isEmpty { out.append(.emptyMonths(empty)) }
            if !few.isEmpty { out.append(.fewPhotos(few)) }
            if !many.isEmpty { out.append(.manyPhotos(many)) }
            let small = hintPhotos(.tooSmall(0, calendarDraft.paper)).count, open = hintPhotos(.notExported(0)).count
            let new = hintPhotos(.newPhotos(0)).count, missing = hintPhotos(.missingFiles(0)).count
            if small > 0 { out.append(.tooSmall(small, calendarDraft.paper)) }
            if open > 0 { out.append(.notExported(open)) }
            if missing > 0 { out.append(.missingFiles(missing)) }
            if new > 0 { out.append(.newPhotos(new)) }
        }
        if !calendarFiles.unreachable.isEmpty { out.append(.unreachableFolders(calendarFiles.unreachable)) }
        return out
    }

    private func hintPhotos(_ hint: CalendarInspectorHint) -> [URL] {
        let photos = calendarPhotos, tiers = self.tiers
        let must = tiers[.mustHave] ?? []
        return switch hint {
        case .tooSmall:
            must.filter { calendarNotes($0, photos: photos).contains { if case .tooSmall = $0 { true } else { false } } }
        case .notExported: must.filter { calendarNotes($0, photos: photos).contains(.notExported) }
        case .newPhotos: (tiers[.rest] ?? []).filter { photos[$0.path]?.isNew == true }
        case .missingFiles: CurationTier.allCases.flatMap { tiers[$0] ?? [] }.filter { calendarFiles.missing.contains($0.path) }
        case .emptyMonths, .fewPhotos, .manyPhotos, .unreachableFolders: []
        }
    }

    /// Klick auf einen Hinweis: betroffene Fotos auswählen bzw. den ersten betroffenen Monat mit Fotos zeigen.
    func hintAction(_ hint: CalendarInspectorHint) -> (() -> Void)? {
        let affected: [Int]? = switch hint {
        case .emptyMonths(let m), .fewPhotos(let m), .manyPhotos(let m): m
        default: nil
        }
        if let months = affected {
            let counts = calendarCounts(tiers)
            guard let m = months.first(where: { counts[$0, default: 0] > 0 }) else { return nil }
            return { [weak self] in
                self?.selectedMonth = m
                self?.expandedTiers = Set(CurationTier.allCases)
            }
        }
        if case .unreachableFolders = hint { return nil }
        return { [weak self] in
            guard let self else { return }
            let urls = self.hintPhotos(hint)
            guard let first = urls.first else { return }
            self.selectedMonth = nil
            self.expandedTiers.formUnion(urls.compactMap { self.tier(of: $0) })
            self.browser.selection.selection = Set(urls)
            self.browser.selection.focus = first
            self.browser.selection.anchor = first
            self.browser.status = L("\(BrowserModel.fotos(urls.count)) ausgewählt")
        }
    }

    private func storedSourceCounts() -> [URL: Int] {
        let photos = calendarPhotos, shown = tiers.values.flatMap { $0 }.map(\.path)
        return Dictionary(uniqueKeysWithValues: calendarDraft.sources.map { s in
            let prefix = s.url.path + "/"
            return (s.url, shown.filter { path in
                path.hasPrefix(prefix) || photos[path]?.originalPath?.hasPrefix(prefix) == true
                    || photos[path]?.versions.contains { $0.path.hasPrefix(prefix) } == true
            }.count)
        })
    }

    // MARK: - Dateien im Hintergrund

    /// Liest Bewertungen und prüft, ob Fotos und Quellen da sind.
    func loadCalendarFiles() {
        calendarFilesTask?.cancel()
        guard isCalendar else { return }
        let photos = calendarPhotos, shown = tiers.values.flatMap { $0 }.map(\.path)
        let folders = calendarDraft.sources.map(\.url)
        calendarFilesTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) { () -> CalendarFileState? in
                var s = CalendarFileState(paths: Set(photos.keys))
                s.unreachable = folders.filter { !FileManager.default.isReadableFile(atPath: $0.path) }
                for path in shown {
                    if Task.isCancelled { return nil }
                    let url = URL(filePath: path, directoryHint: .notDirectory)
                    if !FileManager.default.fileExists(atPath: path) { s.missing.insert(path) }
                    s.own[path] = Library.rating(for: Library.placeholder(for: url))
                    if let original = photos[path]?.originalPath {
                        s.original[path] = Library.rating(for: Library.placeholder(for: URL(filePath: original, directoryHint: .notDirectory)))
                    } else if let info = PhotoInfo.read(url) {
                        // Ohne Aufnahme zählt die in der fertigen Datei eingebettete Bewertung.
                        s.original[path] = Library.rating(for: info)
                    }
                }
                return s
            }
            let state = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, let state, !Task.isCancelled else { return }
            self.calendarFiles = state
        }
    }
}

private extension FinishedPhoto {
    var displayURL: URL? { displayPath.map { URL(filePath: $0, directoryHint: .notDirectory) } }

    /// Stellt die gezeigte Fassung nach vorn.
    mutating func show(_ path: String) {
        guard let i = versions.firstIndex(where: { $0.path == path }) else { return }
        versions.insert(versions.remove(at: i), at: 0)
    }
}

extension BrowserModel {
    /// In Landscape Post gehört die Aufnahme, nicht die fertige Datei, die der Kalender zeigt.
    func landscapePostURLs(for urls: [URL]) -> [URL] {
        workspace == .photobook && photobook.isCalendar ? photobook.calendarOriginals(urls) : urls
    }
}
