import Foundation
import Observation
import PhotoSortCore

/// Zustand des Arbeitsbereichs Fotobuch (Konzept Kap. 12): Projektwahl, Einstellungen (Draft), Analyse im
/// Hintergrund, Ergebnis-Zwischenspeicher, Stufen-Verteilung, Tagesfilter und Stapel.
///
/// Anzeige-Regel: Liegt ein noch nicht übernommener Vorschlag vor (`pendingTiers`), zeigen die Bänder ihn;
/// sonst die Stufen-Sammlungen des gewählten Projekts. Drag & Drop wirkt auf den jeweils angezeigten Stand
/// (Sammlungen: über `RatingService`, Vorschlag: lokal) und ist in beiden Fällen mit ⌘Z rückgängig zu machen.
@Observable @MainActor
public final class PhotobookModel {
    /// Eingaben, von denen die (teure) Bildanalyse abhängt. Alles andere lässt sich ohne Neu-Analyse umverteilen.
    struct AnalysisKey: Equatable, Sendable {
        var folders: [String]
        var excluded: [String] = []
        var recursive: Bool
        var excludeVideos: Bool
        var skipTrashAndOutput: Bool
        var faces: Bool
        var featurePrint: Bool

        /// `true`, wenn die mit `self` erzeugten Datensätze für `needed` ausreichen.
        func covers(_ needed: AnalysisKey) -> Bool {
            folders == needed.folders && excluded == needed.excluded && recursive == needed.recursive && excludeVideos == needed.excludeVideos
                && skipTrashAndOutput == needed.skipTrashAndOutput
                && (faces || !needed.faces) && (featurePrint || !needed.featurePrint)
        }
    }

    typealias Scanner = @Sendable ([URL], Bool, Bool, Bool) async -> (urls: [URL], counts: [URL: Int])
    /// Fortschritt: fertig, gesamt, Cache-Treffer.
    typealias Analyzer = @Sendable ([URL], Bool, Bool, @escaping @Sendable (Int, Int, Int) -> Void) async -> [PhotoCurationRecord]

    @ObservationIgnored unowned let browser: BrowserModel

    // MARK: Projekt

    /// Gewähltes bestehendes Projekt (Gruppenname) – `nil` im Entwurf oder ohne Projekt.
    public internal(set) var selectedGroup: String?
    /// Neues Projekt wird gerade angelegt (noch keine Sammlungen).
    public internal(set) var isDrafting = false
    public var projectName = ""
    public private(set) var folders: [URL] = []
    /// Ausgeschlossene Ordner des Fotobuchs; beim Kalender stehen sie in `calendarDraft`.
    private(set) var photobookExcluded: [URL] = []
    /// Gefundene Fotos je Ordnerpfad mit Unterordnern, auch aus ausgeschlossenen Ordnern.
    private(set) var photobookFolderCounts: [String: Int] = [:]
    public var skipSessionTrashAndOutput = true
    @ObservationIgnored var baseOptions = CurationOptions()
    @ObservationIgnored private var suppressDraftChange = false
    /// Zuletzt von selbst gesetzte Zielgrößen eines neuen Projekts.
    @ObservationIgnored private var automaticTargets = PhotobookSettingsDraft.Targets.standard
    public var draft = PhotobookSettingsDraft() {
        didSet {
            guard !suppressDraftChange, !isCalendar, draft != oldValue else { return }
            // Unterordner/Videos ändern die Foto-Zahlen je Quelle.
            if draft.includeSubfolders != oldValue.includeSubfolders || draft.excludeVideos != oldValue.excludeVideos {
                rescanSources()
            }
            // Ohne offenen Vorschlag gilt ein neues Must-Have-Ziel sofort, auch für den geführten Durchgang.
            if draft.mustHaveTarget != oldValue.mustHaveTarget, pendingTiers == nil, let g = selectedGroup {
                browser.setMustHaveTarget(draft.mustHaveTarget, forGroup: g)
            }
            draftDidChange()
        }
    }
    /// Bestehendes Projekt gleichen Namens beim Anlegen ersetzen (Schalter erscheint nur bei Namensgleichheit).
    public var replaceExisting = false
    /// Vorschläge für „Sitzungen & Ordner …“ (Nachbar-Sitzungen, zuletzt geöffnete, Favoriten); im Hintergrund gesucht.
    public private(set) var suggestedFolders: [URL] = []
    /// Frühestes/spätestes EXIF-Aufnahmedatum und Zahl der Fotos ohne Datum der letzten Analyse.
    public private(set) var photoDateBounds: ClosedRange<Date>?
    public private(set) var photosWithoutDate = 0
    @ObservationIgnored private var sourceByName: [String: URL] = [:]
    public internal(set) var sourceCounts: [URL: Int] = [:]

    // MARK: Jahreskalender (Logik in `PhotobookModel+Calendar.swift`)

    /// Das geöffnete oder neue Projekt ist ein Jahreskalender. Gespeichert statt aus der Sammlung abgelesen: Auch wenn
    /// das Projekt gerade umbenannt oder gelöscht wird, darf die Fotobuch-Analyse nie anlaufen.
    public internal(set) var isCalendar = false
    /// Fenster „Sitzungen & Ordner“ des Kalenders; beim neuen Kalender als erster Schritt offen.
    var showsCalendarSources = false
    /// Rechte Spalte zeigt das gewählte Foto statt der Projekt-Einstellungen.
    var showsPhotoPanel = false
    public var calendarDraft = CalendarDraft(year: nil) {
        didSet { if !suppressCalendarChange, calendarDraft != oldValue { calendarDraftChanged(from: oldValue) } }
    }
    @ObservationIgnored var suppressCalendarChange = false
    /// Monatsfilter der Bänder (1…12), nach Aufnahmedatum.
    public var selectedMonth: Int?
    /// Gehört zu `pendingTiers`: Felder und Angaben zu den Fotos des Vorschlags.
    var pendingCalendar: CalendarPending?
    /// Letzte Suche dieses Projekts; gilt nur, solange die Einstellungen gleich sind.
    var calendarScan: (search: CalendarSearch, result: FinishedPhotoScanner.Result)?
    /// Grund, warum die letzte Suche nichts gebracht hat.
    public internal(set) var calendarNotice: String?
    var calendarProgressText: String?
    /// Im Hintergrund gelesen: Bewertungen, fehlende Dateien und nicht erreichbare Quellen.
    var calendarFiles = CalendarFileState()
    /// Eingaben der laufenden Suche.
    @ObservationIgnored var runningCalendarSearch: CalendarSearch?
    @ObservationIgnored var calendarFilesTask: Task<Void, Never>?
    /// Sammlungen des geöffneten Projekts; so findet es das Modell nach dem Umbenennen wieder.
    @ObservationIgnored var calendarCollectionIDs: Set<UUID> = []
    @ObservationIgnored var calendarScanner: CalendarScanner = { await PhotobookModel.scanCalendar($0, progress: $1) }

    // MARK: Ansicht

    public var selectedDay: Date?
    public var expandedTiers: Set<CurationTier> = [.mustHave, .nice]
    public var stacksCollapsed = false
    public var expandedStacks: Set<URL> = []

    // MARK: Analyse & Ergebnis

    public internal(set) var isAnalyzing = false
    /// Fotos/s, Restzeit und Cache-Treffer der laufenden Analyse (`nil` = keine Analyse).
    public private(set) var analysisProgress: AnalysisProgressInfo?
    /// Datensätze der letzten Analyse (Zwischenspeicher für schnelles Umverteilen).
    public private(set) var records: [PhotoCurationRecord] = []
    @ObservationIgnored private(set) var recordsKey: AnalysisKey?
    public private(set) var result: CurationResult?
    /// Tages-Schlüssel je Foto (für Tagesfilter und Tages-Streifen).
    public private(set) var dayKeys: [URL: String] = [:]
    /// Sterne aus den Datensätzen (Anzeige, solange das Raster keine eigene Bewertung kennt).
    public private(set) var recordStars: [URL: Int] = [:]
    /// Noch nicht als Sammlungen übernommener Vorschlag.
    public internal(set) var pendingTiers: [CurationTier: [URL]]?
    @ObservationIgnored var activityID: UUID?
    @ObservationIgnored var analysisTask: Task<Void, Never>?
    @ObservationIgnored var redistributeTask: Task<Void, Never>?
    @ObservationIgnored private var redistributeGeneration = 0
    /// Anzahl echter Bildanalysen (Tests prüfen, dass Umverteilen keine auslöst).
    @ObservationIgnored private(set) var analysisRuns = 0

    @ObservationIgnored var scanner: Scanner = { dirs, recursive, noVideos, skip in
        await Task.detached(priority: .userInitiated) {
            CurationModel.scanFolders(dirs, recursive: recursive, excludeVideos: noVideos, skipSessionTrashAndOutput: skip)
        }.value
    }
    @ObservationIgnored var analyzer: Analyzer = { urls, faces, featurePrint, progress in
        let work = Task.detached(priority: .userInitiated) {
            await PhotoAnalyzer.analyzeBatch(urls: urls, includeFaces: faces, includeFeaturePrint: featurePrint) { done, total, hits in
                progress(done, total, hits)
            }
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    init(browser: BrowserModel) {
        self.browser = browser
    }

    // MARK: - Abgeleitetes

    public var hasProject: Bool { selectedGroup != nil || isDrafting }
    public var projects: [String] { browser.collectionStore.groupNames }
    public var options: CurationOptions { draft.applying(to: baseOptions) }
    public var title: String {
        let n = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? (isCalendar ? L("Jahreskalender") : L("Fotobuch-Vorauswahl")) : n
    }

    /// Fortschritt der laufenden Analyse aus dem `ActivityCenter` (`nil` = keine Analyse).
    /// Zeile unter dem Fortschrittsbalken: „412 von 3.527 · 38 Fotos/s · noch ca. 1 Min 22 s · 120 aus dem Cache“.
    public var progressDetail: String? {
        guard isAnalyzing else { return nil }
        return isCalendar ? calendarProgressText : analysisProgress?.text
    }

    public var progress: Double? {
        guard isAnalyzing else { return nil }
        guard let id = activityID, let t = browser.activity.tasks.first(where: { $0.id == id }) else { return 0 }
        return t.progress ?? 0
    }

    var currentKey: AnalysisKey {
        AnalysisKey(
            folders: folders.map { $0.standardizedFileURL.path }.sorted(), excluded: photobookExcluded.map(\.path),
            recursive: draft.includeSubfolders, excludeVideos: draft.excludeVideos,
            skipTrashAndOutput: skipSessionTrashAndOutput,
            faces: draft.preferFaces, featurePrint: draft.clusterSimilarMotifs
        )
    }

    /// Die Datensätze reichen für die aktuellen Einstellungen (Umverteilen ohne Neu-Analyse möglich).
    public var canRedistributeWithoutAnalysis: Bool {
        !records.isEmpty && recordsKey?.covers(currentKey) == true
    }

    /// Aktuell gültige Stufen-Verteilung (Vorschlag oder Sammlungen des Projekts).
    public var tiers: [CurationTier: [URL]] {
        if let pendingTiers { return pendingTiers }
        guard let g = selectedGroup else { return Self.emptyTiers }
        var out = Self.emptyTiers
        for c in browser.collectionStore.collections(inGroup: g) {
            guard let t = c.tier else { continue }
            out[t] = c.items.map { URL(filePath: $0, directoryHint: .notDirectory) }
        }
        return out
    }

    static let emptyTiers: [CurationTier: [URL]] = [.mustHave: [], .nice: [], .additional: [], .rest: []]

    /// Tagesfilter und Stapel angewendet – das, was die Bänder zeigen.
    public func displayed(of tiers: [CurationTier: [URL]]) -> (tiers: [CurationTier: [URL]], hidden: [URL: Int]) {
        if isCalendar { return (calendarFiltered(tiers), [:]) }
        let filtered = PhotobookLogic.filter(tiers, day: selectedDay, dayKeys: dayKeys)
        guard stacksCollapsed, let clusters = result?.clustersByURL, !clusters.isEmpty else { return (filtered, [:]) }
        return PhotobookLogic.collapseStacks(filtered, clusters: clusters, expanded: expandedStacks)
    }

    public var dayEntries: [DayStripEntry] {
        guard let result else { return [] }
        return PhotobookLogic.dayEntries(
            breakdowns: result.dayBreakdowns,
            baseMustHave: result.urls(for: .mustHave),
            currentMustHave: tiers[.mustHave] ?? [],
            dayKeys: dayKeys
        )
    }

    public var targets: [CurationTier: Int] {
        isCalendar
            ? [.mustHave: calendarDraft.mustHaveTarget, .nice: calendarDraft.niceTarget, .additional: calendarDraft.additionalTarget]
            : [.mustHave: draft.mustHaveTarget, .nice: draft.niceTarget, .additional: draft.additionalTarget]
    }

    public var resultSummary: PhotobookResultSummary? { result.map(PhotobookResultSummary.init) }

    // MARK: Gesperrt-Gründe (für `help(_:disabledReason:)`)

    public var analyzeDisabledReason: String? {
        if isAnalyzing { return L("Die Analyse läuft bereits") }
        if folders.isEmpty { return L("Zuerst mindestens einen Quellordner hinzufügen") }
        return nil
    }

    public var nameCollides: Bool {
        title != selectedGroup && projects.contains(title)
    }

    public var createDisabledReason: String? {
        if isCalendar { return calendarCommitDisabledReason }
        if isAnalyzing { return L("Die Analyse läuft noch") }
        if nameCollides && !replaceExisting { return L("Ein anderes Projekt heißt schon so – anderen Namen wählen oder „Bestehendes Projekt ersetzen“ einschalten") }
        if pendingTiers == nil {
            return selectedGroup == nil ? Tip.Wizard.createDisabledNoAnalysis
                : L("Keine Änderung zu übernehmen – zuerst „Neu verteilen“")
        }
        if let key = recordsKey, key.excluded != currentKey.excluded { return L("Ausgeschlossene Ordner geändert – zuerst „Analysieren“") }
        return nil
    }

    // MARK: - Projekt wählen

    /// Neues Projekt: Ordner der aktiven Quelle vorschlagen, Standard-Einstellungen.
    public func startNewProject() {
        commitCalendarName()
        resetProjectState()
        isDrafting = true
        // Ohne die Spalte rechts fehlen Quellen und „Analysieren“.
        browser.showInspector = true
        folders = browser.curation.defaultSourceFolders()
        projectName = CurationEngine.suggestedProjectName(from: folders)
        setDraft(PhotobookSettingsDraft(options: baseOptions))
        automaticTargets = .standard
        refreshSources()
        rescanSources()
        loadSuggestedFolders()
    }

    /// Bestehendes Projekt öffnen (Bearbeiten-Modus wie im Assistenten): gespeicherte Ordner und Einstellungen,
    /// Analyse läuft im Hintergrund (Cache-Treffer sind schnell) und liefert Tage, Bündel und Kennzahlen.
    public func openProject(_ group: String) {
        // Ein noch offener neuer Name des Kalenders gilt; wird derselbe Kalender geöffnet, unter dem neuen Namen.
        let isSame = group == selectedGroup
        commitCalendarName()
        let group = isSame ? selectedGroup ?? group : group
        if browser.collectionStore.isCalendar(group: group) { openCalendar(group); return }
        guard browser.collectionStore.groupNames.contains(group) else { return }
        resetProjectState()
        selectedGroup = group
        projectName = group
        let saved = browser.collectionStore.settings(forGroup: group)
        var candidates: [URL] = []
        var seen = Set<String>()
        for c in browser.collectionStore.collections(inGroup: group) {
            for f in c.sourceFolders {
                let std = f.standardizedFileURL
                if seen.insert(std.path).inserted { candidates.append(std) }
            }
        }
        skipSessionTrashAndOutput = saved?.skipSessionTrashAndOutput ?? true
        baseOptions = saved?.options ?? CurationOptions()
        setDraft(PhotobookSettingsDraft(options: baseOptions))
        if let savedFolders = saved?.folderURLs {
            folders = savedFolders
            photobookExcluded = ProjectSources(sources: folders, excluded: (saved?.excludedFolders ?? []).map {
                URL(filePath: $0, directoryHint: .isDirectory)
            }).excludedURLs
            refreshSources()
            if !folders.isEmpty { analyze(adoptResult: false) }
        } else {
            // Ersatz aus den Sammlungen: Existenzprüfung im Hintergrund (Netzlaufwerke können hängen).
            refreshSources()
            Task { [weak self] in
                let existing = await Task.detached(priority: .userInitiated) {
                    candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
                }.value
                guard let self, self.selectedGroup == group, self.folders.isEmpty, !existing.isEmpty else { return }
                self.folders = existing
                self.refreshSources()
                self.analyze(adoptResult: false)
            }
        }
        loadSuggestedFolders()
    }

    public func closeProject() {
        commitCalendarName()
        resetProjectState()
    }

    func resetProjectState() {
        showsPhotoPanel = false
        cancelAnalysis()
        redistributeTask?.cancel()
        selectedGroup = nil
        isDrafting = false
        folders = []
        photobookExcluded = []
        photobookFolderCounts = [:]
        records = []
        recordsKey = nil
        result = nil
        dayKeys = [:]
        pendingTiers = nil
        selectedDay = nil
        expandedStacks = []
        sourceCounts = [:]
        baseOptions = CurationOptions()
        skipSessionTrashAndOutput = true
        replaceExisting = false
        photoDateBounds = nil
        photosWithoutDate = 0
        projectName = ""
        resetCalendarState()
    }

    private func setDraft(_ d: PhotobookSettingsDraft) {
        suppressDraftChange = true
        draft = d
        suppressDraftChange = false
    }

    /// Ziel wurde außerhalb des Assistenten geändert: nur die Zahl übernehmen, nicht neu verteilen.
    func adoptMustHaveTarget(_ n: Int, forGroup group: String) {
        guard selectedGroup == group, !isCalendar else { return }   // Kalender: siehe `collectionsDidChange`
        baseOptions.mustHaveCount = n
        var d = draft
        d.mustHaveTarget = n
        setDraft(d)
    }

    // MARK: - Quellen

    public func addSources(_ urls: [URL]) {
        if isCalendar { setCalendarSources(calendarDraft.sources.map(\.url) + urls); return }
        var seen = Set(folders.map { $0.standardizedFileURL.path })
        for u in urls.map(\.standardizedFileURL) where seen.insert(u.path).inserted { folders.append(u) }
        refreshSources()
        rescanSources()
    }

    /// „Sitzungen & Ordner …“: ersetzt die Quellen durch die Auswahl des Dialogs.
    public func setSources(_ urls: [URL]) {
        if isCalendar { setCalendarSources(urls); return }
        var seen = Set<String>()
        folders = urls.map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
        pruneExcluded()
        refreshSources()
        rescanSources()
    }

    /// „Leeren“: alle Quellordner entfernen (die Ordner selbst bleiben unverändert).
    public func removeAllSources() {
        if isCalendar { setCalendarSources([]); return }
        folders = []
        pruneExcluded()
        refreshSources()
    }

    /// Ohne Quelle hat ein ausgeschlossener Ordner keine Bedeutung mehr.
    private func pruneExcluded() { photobookExcluded = ProjectSources(sources: folders, excluded: photobookExcluded).excludedURLs }

    func setPhotobookExcluded(_ urls: [URL]) {
        photobookExcluded = urls
        rescanSources()
    }

    /// Sitzungs-Papierkorb und Output (nicht) mit einbeziehen; ändert die Foto-Zahlen und verlangt eine neue Analyse.
    public func setSkipSessionTrashAndOutput(_ skip: Bool) {
        guard !isCalendar, skip != skipSessionTrashAndOutput else { return }
        skipSessionTrashAndOutput = skip
        rescanSources()
    }

    /// Zielgrößen-Vorgabe (Kompakt, Fotobuch, Große Reise).
    public func applyTargets(must: Int, nice: Int, additional: Int) {
        if isCalendar {
            var d = calendarDraft
            (d.mustHaveTarget, d.niceTarget, d.additionalTarget) = (must, nice, additional)
            calendarDraft = d
            return
        }
        draft.mustHaveTarget = must
        draft.niceTarget = nice
        draft.additionalTarget = additional
    }

    /// Zeitraum auf das erste und letzte gefundene Aufnahmedatum setzen.
    public func useFullDateRange() {
        guard let b = photoDateBounds else { return }
        draft.dateRangeStart = b.lowerBound
        draft.dateRangeEnd = b.upperBound
    }

    func loadSuggestedFolders() {
        let initial = isCalendar ? calendarDraft.sources.map(\.url) : folders
        Task { [weak self] in
            guard let self else { return }
            let found = await self.browser.curation.loadSuggestedSessionFolders(initial: initial)
            self.suggestedFolders = found
        }
    }

    public func removeSource(named name: String) {
        guard let url = sourceByName[name] else { return }
        folders.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        pruneExcluded()
        refreshSources()
    }

    private func refreshSources() {
        var names: [String: URL] = [:]
        var sources: [PhotobookSettingsDraft.Source] = []
        for f in folders {
            var name = PhotobookLogic.sourceName(f)
            if names[name] != nil { name = f.path }
            names[name] = f
            sources.append(.init(name: name, photoCount: sourceCounts[f] ?? 0))
        }
        sourceByName = names
        suppressDraftChange = true
        draft.sources = sources
        suppressDraftChange = false
    }

    /// Zählt die Fotos je Quelle (Hintergrund, ohne Bildanalyse).
    private func rescanSources() {
        guard !isCalendar else { return }
        let dirs = folders, d = draft, skip = skipSessionTrashAndOutput, excluded = photobookExcluded.map(\.path)
        let scanner = self.scanner
        Task { [weak self] in
            let scan = await scanner(dirs, d.includeSubfolders, d.excludeVideos, skip)
            let found = await Self.without(excluded, in: scan)
            self?.adopt(found, folders: dirs, excluded: excluded)
        }
    }

    /// Suchergebnis ohne ausgeschlossene Ordner.
    struct SourceScan: Sendable {
        var urls: [URL]
        var counts: [URL: Int]
        var folderCounts: [String: Int]
    }

    /// Erst nach der Suche gefiltert: So kennt das Fenster „Sitzungen & Ordner“ auch die Zahlen ausgeschlossener Ordner.
    nonisolated static func without(_ excluded: [String], in scan: (urls: [URL], counts: [URL: Int])) async -> SourceScan {
        await Task.detached(priority: .userInitiated) {
            var out = SourceScan(urls: scan.urls, counts: scan.counts, folderCounts: ProjectSources.folderCounts(scan.urls.map(\.path)))
            guard !excluded.isEmpty else { return out }
            var dropped: [String] = []
            out.urls = scan.urls.filter { u in
                let path = u.path
                guard excluded.contains(where: { FinishedPhotoScanner.isInside(path, $0) }) else { return true }
                dropped.append(path)
                return false
            }
            for (dir, n) in scan.counts {
                let source = dir.standardizedFileURL.path
                out.counts[dir] = n - dropped.count { FinishedPhotoScanner.isInside($0, source) }
            }
            return out
        }.value
    }

    private func adopt(_ scan: SourceScan, folders dirs: [URL], excluded: [String]) {
        guard !isCalendar, folders == dirs, photobookExcluded.map(\.path) == excluded else { return }
        sourceCounts = scan.counts
        photobookFolderCounts = scan.folderCounts
        refreshSources()
        fitTargetsOfNewProject()
    }

    /// Neues Projekt: Zielgrößen folgen der Fotozahl, bis der Benutzer sie selbst ändert.
    private func fitTargetsOfNewProject() {
        guard isDrafting, selectedGroup == nil, draft.photoCount > 0, draft.targets == automaticTargets else { return }
        let fitting = PhotobookSettingsDraft.Targets.fitting(photoCount: draft.photoCount)
        automaticTargets = fitting
        suppressDraftChange = true
        draft.targets = fitting
        suppressDraftChange = false
    }

    // MARK: - Analyse

    /// Analysiert die Quellordner im Hintergrund (abbrechbar über `ActivityCenter`) und verteilt auf die Stufen.
    /// Sind die Datensätze für die aktuellen Einstellungen noch gültig, entfällt die Bildanalyse.
    /// `adoptResult: false` (Projekt öffnen): Ergebnis liefert nur Tage/Bündel/Kennzahlen, die Bänder zeigen weiter die Sammlungen.
    public func analyze(adoptResult: Bool = true) {
        if isCalendar { if adoptResult { searchCalendar() }; return }
        guard hasProject, !isAnalyzing, !folders.isEmpty else { return }
        redistributeTask?.cancel()
        let key = currentKey
        let reuse = canRedistributeWithoutAnalysis
        // Fehlt ein Laufwerk, fänden sich zu wenige Fotos, und die Übernahme würfe die übrigen aus dem Projekt.
        let incomplete = !reuse && !browser.offline.missingVolumes(for: folders).isEmpty
        if incomplete {
            if adoptResult {
                _ = browser.offline.requireVolumes(for: folders, L("Zum Verteilen braucht es alle Quellordner: Laufwerk anschließen oder die Quelle entfernen."))
            } else {
                loadStoredStars()
            }
            return
        }
        let dirs = folders, d = draft, skip = skipSessionTrashAndOutput, excluded = photobookExcluded.map(\.path)
        let scanner = self.scanner, analyzer = self.analyzer
        isAnalyzing = true
        analysisProgress = nil
        let id = browser.activity.begin(title: L("Fotobuch „\(title)“ analysieren"), progress: 0) { [weak self] in
            self?.cancelAnalysis(notifyActivity: false)
        }
        activityID = id
        let existing = records
        let activity = browser.activity
        analysisTask = Task { [weak self] in
            var recs = existing
            if !reuse {
                let scan = await Self.without(excluded, in: scanner(dirs, d.includeSubfolders, d.excludeVideos, skip))
                guard !Task.isCancelled else { return }
                let started = Date()
                recs = await analyzer(scan.urls, d.preferFaces, d.clusterSimilarMotifs) { done, total, hits in
                    guard total > 0 else { return }
                    let info = AnalysisProgressInfo(done: done, total: total, cacheHits: hits,
                                                    elapsed: Date().timeIntervalSince(started))
                    Task { @MainActor in
                        activity.update(id, progress: Double(done) / Double(total))
                        self?.analysisProgress = info
                    }
                }
                guard !Task.isCancelled else { return }
                self?.adopt(scan, folders: dirs, excluded: excluded)
                self?.analysisRuns += 1
            }
            guard let self else { return }
            let out = await Self.compute(records: recs, options: self.options)
            guard !Task.isCancelled else { return }
            if !reuse { self.records = recs; self.recordsKey = key }
            self.adoptDateBounds()
            self.finishAnalysis(out, adopt: adoptResult)
        }
    }

    /// Ohne Laufwerk: Sterne vom letzten Mal zeigen statt lauter unbewerteter Fotos.
    private func loadStoredStars() {
        let urls = tiers.values.flatMap { $0 }, group = selectedGroup, metadata = browser.offline.metadata
        analysisTask = Task { [weak self] in
            let stars = await Task.detached(priority: .userInitiated) {
                Dictionary(urls.compactMap { u in metadata.lookup(path: u.path)?.rating.map { (u, $0.stars) } }, uniquingKeysWith: { a, _ in a })
            }.value
            guard let self, !Task.isCancelled, self.selectedGroup == group else { return }
            self.recordStars = stars
        }
    }

    /// Laufwerk an- oder abgesteckt: Beim Öffnen übersprungene Analyse nachholen.
    func volumesDidChange() {
        guard selectedGroup != nil else { return }
        if isCalendar { loadCalendarFiles() } else if result == nil { analyze(adoptResult: false) }
    }

    /// Bricht die laufende Analyse ab.
    public func cancelAnalysis(notifyActivity: Bool = true) {
        analysisTask?.cancel()
        analysisTask = nil
        if isAnalyzing {
            isAnalyzing = false
            analysisProgress = nil
            calendarProgressText = nil
            runningCalendarSearch = nil
            if notifyActivity { browser.activity.finish(activityID) }
            activityID = nil
        }
    }

    struct Computed: Sendable {
        var result: CurationResult
        var dayKeys: [URL: String]
        var stars: [URL: Int]
    }

    private func finishAnalysis(_ c: Computed, adopt: Bool) {
        let out = (c.result, c.dayKeys)
        result = out.0
        dayKeys = out.1
        recordStars = c.stars
        if adopt { pendingTiers = out.0.tiers }
        isAnalyzing = false
        analysisProgress = nil
        browser.activity.finish(activityID)
        activityID = nil
        // Dieselben Zahlen wie in den Bändern: Ohne Übernahme gelten weiter die gespeicherten Stufen.
        let shown = tiers
        let n = { (t: CurationTier) in shown[t]?.count ?? 0 }
        browser.status = L("Fotobuch „\(title)“: \(n(.mustHave)) Must Have · \(n(.nice)) Nice · \(n(.additional)) Additional")
    }

    nonisolated static func compute(records: [PhotoCurationRecord], options: CurationOptions) async -> Computed {
        await Task.detached(priority: .userInitiated) {
            let r = CurationEngine.curate(records: records, options: options)
            var keys: [URL: String] = [:]
            var stars: [URL: Int] = [:]
            keys.reserveCapacity(records.count)
            for rec in records {
                keys[rec.url] = CurationEngine.dayKey(for: rec.date)
                stars[rec.url] = rec.userStars
            }
            return Computed(result: r, dayKeys: keys, stars: stars)
        }.value
    }

    /// Leeren Zeitraum mit dem EXIF-Bereich der Fotos vorbelegen (wie im Assistenten).
    private func adoptDateBounds() {
        let dated = records.lazy.filter(\.hasEXIFDate).compactMap(\.date)
        if let lo = dated.min(), let hi = dated.max() { photoDateBounds = lo...hi } else { photoDateBounds = nil }
        photosWithoutDate = records.reduce(0) { $0 + ($1.hasEXIFDate ? 0 : 1) }
        guard baseOptions.dateRangeStart == nil, baseOptions.dateRangeEnd == nil else { return }
        let dates = records.lazy.filter(\.hasEXIFDate).compactMap(\.date)
        guard let lo = dates.min(), let hi = dates.max() else { return }
        baseOptions.dateRangeStart = lo
        baseOptions.dateRangeEnd = hi
        suppressDraftChange = true
        draft.dateRangeStart = lo
        draft.dateRangeEnd = hi
        suppressDraftChange = false
    }

    // MARK: - Umverteilen (ohne Neu-Analyse)

    /// „Neu verteilen“: nutzt die gespeicherten Datensätze (Millisekunden); nur wenn sie nicht reichen, läuft die Analyse.
    public func redistribute() {
        guard hasProject else { return }
        if isCalendar { proposeCalendarAgain(); return }
        if canRedistributeWithoutAnalysis {
            scheduleRedistribute(adopt: true)
        } else {
            analyze()
        }
    }

    private func draftDidChange() {
        // Live-Umverteilen nur, solange ein Vorschlag angezeigt wird und keine neue Bildanalyse nötig ist.
        guard pendingTiers != nil, !isAnalyzing, canRedistributeWithoutAnalysis else { return }
        scheduleRedistribute(adopt: true)
    }

    private func scheduleRedistribute(adopt: Bool) {
        redistributeTask?.cancel()
        redistributeGeneration += 1
        let generation = redistributeGeneration
        let recs = records, opts = options
        redistributeTask = Task { [weak self] in
            let out = await Self.compute(records: recs, options: opts)
            guard let self, !Task.isCancelled, generation == self.redistributeGeneration else { return }
            self.result = out.result
            self.dayKeys = out.dayKeys
            self.recordStars = out.stars
            if adopt { self.pendingTiers = out.result.tiers }
        }
    }

    /// Wartet auf ein laufendes Umverteilen bzw. eine laufende Analyse (für Tests).
    func waitForWork() async {
        await analysisTask?.value
        await redistributeTask?.value
    }

    /// Verwirft den Vorschlag; die Bänder zeigen wieder die gespeicherten Sammlungen.
    public func discardPending() {
        guard selectedGroup != nil else { return }
        pendingTiers = nil
        guard isCalendar else { return }
        redistributeTask?.cancel()
        pendingCalendar = nil
        loadCalendarFiles()
    }

    // MARK: - Stufen ändern

    /// Verschiebt Fotos in eine Stufe (Drop auf ein Band, ⌥1–⌥4). Mit ⌘Z rückgängig.
    @discardableResult
    public func moveToTier(_ urls: [URL], _ tier: CurationTier) -> Int {
        guard !urls.isEmpty else { return 0 }
        if let pending = pendingTiers {
            let moving = Set(urls)
            var next = pending
            var movedURLs: [URL] = []
            for t in CurationTier.allCases where t != tier {
                guard let list = next[t] else { continue }
                movedURLs.append(contentsOf: list.filter { moving.contains($0) })
                next[t] = list.filter { !moving.contains($0) }
            }
            let moved = movedURLs.count
            guard moved > 0 else { return 0 }
            next[tier, default: []].append(contentsOf: movedURLs)
            var calendar = pendingCalendar
            calendar?.edited = true
            setPending(next, calendar: calendar, name: L("\(BrowserModel.fotos(moved)) nach „\(tier.title)“ verschieben"))
            browser.announce(L("→ \(moved) Foto(s) nach „\(tier.title)“ verschoben"), undoable: true)
            return moved
        }
        guard let g = selectedGroup else { return 0 }
        return browser.ratings.moveToTier(tier, urls: urls, inGroup: g)
    }

    /// Drop auf ein Band: bei zugeklappten Stapeln ziehen die verborgenen Stapel-Mitglieder mit.
    @discardableResult
    public func moveDisplayed(_ urls: [URL], _ tier: CurationTier) -> Int {
        guard stacksCollapsed, let clusters = result?.clustersByURL, !clusters.isEmpty else { return moveToTier(urls, tier) }
        let current = tiers
        var all = urls
        var seen = Set(urls)
        for u in urls {
            guard let cl = clusters[u],
                  let home = CurationTier.allCases.first(where: { current[$0]?.contains(u) == true }) else { continue }
            let inHome = Set(current[home] ?? [])
            for m in cl where inHome.contains(m) && seen.insert(m).inserted { all.append(m) }
        }
        return moveToTier(all, tier)
    }

    /// Stufe, in der ein Foto aktuell liegt.
    public func tier(of url: URL) -> CurationTier? {
        let current = tiers
        return CurationTier.allCases.first { current[$0]?.contains(url) == true }
    }

    /// Auswahl (sonst Fokus) in eine Stufe verschieben.
    public func moveSelection(to tier: CurationTier) {
        moveToTier(browser.selection.targets, tier)
    }

    /// ⌥↑ / ⌥↓: Auswahl je eine Stufe höher bzw. niedriger.
    public func shiftSelection(promote: Bool) {
        shift(browser.selection.targets, promote: promote)
    }

    /// Fotos je eine Stufe höher bzw. niedriger (Kontextmenü, ⌥↑ / ⌥↓).
    public func shift(_ urls: [URL], promote: Bool) {
        let current = tiers
        var groups: [CurationTier: [URL]] = [:]
        for u in urls {
            guard let from = CurationTier.allCases.first(where: { current[$0]?.contains(u) == true }),
                  let to = promote ? from.promoted : from.demoted else { continue }
            groups[to, default: []].append(u)
        }
        if groups.isEmpty { browser.status = promote ? L("Bereits in der höchsten Stufe (Must Have)") : L("Bereits in der niedrigsten Stufe (Rest)") }
        for (to, urls) in groups { moveDisplayed(urls, to) }
    }

    func setPending(_ new: [CurationTier: [URL]]?, calendar: CalendarPending? = nil, name: String) {
        let old = pendingTiers, oldCalendar = pendingCalendar
        pendingTiers = new
        pendingCalendar = calendar
        browser.registerUndo(name) { [weak self] _ in
            // Der Vorschlag eines Kalenders ist inzwischen übernommen, verworfen oder durch eine neue Suche ersetzt.
            guard let self, self.isCalendar == (oldCalendar != nil), self.pendingCalendar?.id == oldCalendar?.id else { return }
            self.setPending(old, calendar: oldCalendar, name: name)
        }
    }

    // MARK: - Sammlungen anlegen / aktualisieren

    /// „Sammlungen anlegen/aktualisieren“: übernimmt den angezeigten Vorschlag über `CurationModel`.
    public func commitCollections() {
        if isCalendar { commitCalendar(); return }
        guard createDisabledReason == nil, let tiers = pendingTiers else { return }
        let settings = CurationGroupSettings(folders: folders, options: options, skipSessionTrashAndOutput: skipSessionTrashAndOutput,
                                             excludedFolders: photobookExcluded)
        let created = browser.curation.createCollections(
            editingGroup: selectedGroup, projectName: title, tiers: tiers,
            replaceExisting: true, settings: settings, openMustHaveTab: false
        )
        if let created {
            selectedGroup = created
            projectName = created
            isDrafting = false
            pendingTiers = nil
            baseOptions = options
        }
    }
}
