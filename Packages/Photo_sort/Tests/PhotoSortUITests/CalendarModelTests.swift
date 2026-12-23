import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Projektart „Jahreskalender“: Suche, Vorschlag, Felder, Aktualisieren und Ausgabe, mit Attrappen statt Dateien.
@MainActor
final class CalendarModelTests: XCTestCase {
    private let root = URL(filePath: "/tmp/photosort-kalender-test", directoryHint: .isDirectory)
    private var um: UndoManager!
    /// Das Modell hält den Browser nicht fest.
    private var browser: BrowserModel!

    private func path(_ n: Int, _ folder: String = "Druck") -> String { "\(root.path)/Output/\(folder)/K_\(n).jpg" }
    private func url(_ n: Int, _ folder: String = "Druck") -> URL { URL(filePath: path(n, folder), directoryHint: .notDirectory) }
    private func raw(_ n: Int) -> URL { URL(filePath: "\(root.path)/Capture/K_\(n).arw", directoryHint: .notDirectory) }

    /// Foto im Monat `n` (1…12, danach wieder von vorn); ohne Pixel nur markiert, nicht ausgegeben.
    private func photo(_ n: Int, _ versions: [(String, Int)] = [("Druck", 6000)]) -> FinishedPhoto {
        let year = Calendar.current.component(.year, from: .now)
        return FinishedPhoto(key: "k\(n)", originalPath: raw(n).path,
                             versions: versions.map { FinishedVersion(path: path(n, $0.0), width: $0.1, height: $0.1 * 2 / 3) },
                             date: Calendar.current.date(from: DateComponents(year: year, month: (n - 1) % 12 + 1, day: 10, hour: 12)),
                             hasEXIFDate: true, stars: 0)
    }

    /// Suche, die erst mit `open()` endet.
    private actor Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }
        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private func makeModel(_ photos: [FinishedPhoto]) -> (BrowserModel, PhotobookModel) {
        let b = BrowserModel()
        browser = b
        b.persistCollections = { _ in }
        b.collectionStore = VirtualCollectionStore()
        um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        let m: PhotobookModel = b.photobook
        m.scanner = { _, _, _, _ in XCTFail("Fotobuch-Suche im Kalender"); return ([], [:]) }
        setPhotos(photos, m)
        m.analyzer = { urls, _, _, _ in
            urls.map { PhotoCurationRecord(url: $0, date: nil, camera: nil, isRAW: false, userStars: 0, metrics: PhotoAnalysisMetrics(), hasEXIFDate: true) }
        }
        return (b, m)
    }

    private func setPhotos(_ photos: [FinishedPhoto], _ m: PhotobookModel, gate: Gate? = nil) {
        m.calendarScanner = { _, _ in
            await gate?.wait()
            return .init(photos: photos, finishedFiles: photos.count)
        }
    }

    private func step(_ work: () -> Void) {
        um.beginUndoGrouping()
        work()
        um.endUndoGrouping()
    }

    /// Angelegtes Projekt mit Fotos 1…n.
    private func makeProject(_ photos: [FinishedPhoto]) async throws -> (BrowserModel, PhotobookModel, String) {
        let (b, m) = makeModel(photos)
        m.startNewCalendar()
        m.addSources([root])
        m.searchCalendar()
        await m.waitForWork()
        step { m.commitCollections() }
        return (b, m, try XCTUnwrap(m.selectedGroup))
    }

    private func calendar(_ b: BrowserModel, _ g: String) -> CalendarSettings? { b.collectionStore.settings(forGroup: g)?.calendar }

    private func items(_ b: BrowserModel, _ g: String, _ t: CurationTier) -> [String] {
        b.collectionStore.collections(inGroup: g).first { $0.tier == t }?.items ?? []
    }

    // MARK: Anlegen und öffnen

    func testNewDraftSearchCreateAndReopenWithoutBookAnalysis() async throws {
        let (b, m) = makeModel((1...14).map { photo($0) })
        m.startNewCalendar()
        let year = Calendar.current.component(.year, from: .now)
        XCTAssertTrue(m.isCalendar)
        XCTAssertEqual(m.calendarDraft.year, year)
        XCTAssertEqual(m.title, "Jahreskalender \(year + 1)")
        XCTAssertEqual(m.calendarDraft.paper, .a3Landscape)
        XCTAssertEqual(m.targets, [.mustHave: 49, .nice: 24, .additional: 36])
        XCTAssertEqual(m.calendarSearchDisabledReason, Tip.Calendar.needSource)

        m.addSources([root])
        m.searchCalendar()
        XCTAssertTrue(m.isAnalyzing)
        XCTAssertEqual(b.activity.tasks.count, 1)
        await m.waitForWork()
        XCTAssertFalse(m.isAnalyzing)
        XCTAssertTrue(b.activity.tasks.isEmpty)
        XCTAssertEqual(m.calendarSlots.count, 13)
        XCTAssertTrue(b.collectionStore.groupNames.isEmpty, "Der Vorschlag ist noch nicht gespeichert")
        XCTAssertNotNil(m.calendarExportDisabledReason)

        step { m.commitCollections() }
        let g = try XCTUnwrap(m.selectedGroup)
        XCTAssertNil(m.pendingTiers)
        XCTAssertNil(m.calendarExportDisabledReason)
        XCTAssertEqual(calendar(b, g)?.photos.count, 14)
        XCTAssertEqual(calendar(b, g)?.assignedSlots.count, 1, "Nur das Titelbild")

        let runs = m.analysisRuns
        m.closeProject()
        XCTAssertFalse(m.isCalendar)
        m.openProject(g)
        await m.waitForWork()
        XCTAssertTrue(m.isCalendar)
        XCTAssertEqual(m.analysisRuns, runs, "Öffnen darf die Fotobuch-Analyse nicht starten")
        XCTAssertFalse(m.isAnalyzing)
        XCTAssertNil(m.pendingTiers)
        XCTAssertEqual(m.calendarSlots.count, 13)
        XCTAssertEqual(m.calendarDraft.sources.map(\.url.path), [root.path])
    }

    func testDraftNameFollowsYearUntilEdited() {
        let (_, m) = makeModel([])
        m.startNewCalendar()
        m.calendarDraft.year = 2024
        XCTAssertEqual(m.title, "Jahreskalender 2025")
        m.calendarDraft.projectName = "Für Oma"
        m.calendarDraft.year = 2023
        XCTAssertEqual(m.title, "Für Oma")
    }

    func testNothingFoundExplainsWhy() async {
        let (_, m) = makeModel([])
        m.startNewCalendar()
        m.addSources([root])
        m.searchCalendar()
        await m.waitForWork()
        XCTAssertNil(m.pendingTiers)
        XCTAssertNotNil(m.calendarNotice)
        XCTAssertNotNil(m.createDisabledReason)
    }

    func testRenameKeepsProjectOpen() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2)])
        m.calendarDraft.projectName = "Wandkalender"
        XCTAssertEqual(m.selectedGroup, g, "Erst nach der Eingabe")
        step { m.commitCalendarName() }
        XCTAssertEqual(m.selectedGroup, "Wandkalender")
        XCTAssertTrue(b.collectionStore.isCalendar(group: "Wandkalender"))
        XCTAssertFalse(b.collectionStore.groupNames.contains(g))
        XCTAssertTrue(m.isCalendar)
    }

    // MARK: Felder

    func testAssignAndResetSlotAreSingleUndoSteps() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2), photo(13)])
        step { m.moveToTier([url(13)], .rest) }
        let before = b.collectionStore
        XCTAssertEqual(m.calendarSlots, [1: [url(1)], 2: [url(2)]])

        step { m.assign(url(13), toSlot: 2) }
        XCTAssertEqual(m.calendarSlots[2], [url(13), url(2)], "Kommt dazu und ersetzt nichts")
        XCTAssertTrue(items(b, g, .mustHave).contains(path(13)))
        um.undo()
        XCTAssertEqual(b.collectionStore, before, "Feld und Stufe in einem Schritt zurück")

        step { m.assign(url(1), toSlot: 0) }
        XCTAssertEqual(m.calendarSlots, [0: [url(1)], 2: [url(2)]])
        step { m.assign(url(2), toSlot: 0) }
        XCTAssertEqual(m.calendarSlots, [0: [url(2)], 1: [url(1)]], "Das alte Titelbild liegt wieder in seinem Monat")
        step { m.resetSlot(url(2)) }
        XCTAssertEqual(m.calendarSlots, [1: [url(1)], 2: [url(2)]])
        um.undo()
        XCTAssertEqual(m.calendarSlots[0], [url(2)])
    }

    func testPhotoMovedToMustHaveJoinsItsMonth() async throws {
        let (_, m, _) = try await makeProject([photo(1), photo(2), photo(13)])
        step { m.moveToTier([url(13)], .rest) }
        step { m.moveToTier([url(13)], .mustHave) }
        XCTAssertEqual(m.calendarSlots.values.joined().filter { $0 == url(13) }.count, 1)
    }

    func testForeignPhotoIsRejected() async throws {
        let (b, m, _) = try await makeProject([photo(1)])
        let before = b.collectionStore
        XCTAssertFalse(m.assign(URL(filePath: "/tmp/fremd.jpg"), toSlot: 3))
        XCTAssertEqual(b.collectionStore, before)
    }

    func testAssignInProposalStaysLocal() async throws {
        let (b, m) = makeModel([photo(1), photo(2)])
        m.startNewCalendar()
        m.addSources([root])
        m.searchCalendar()
        await m.waitForWork()
        let slots = m.calendarSlots
        step { m.assign(url(2), toSlot: 7) }
        XCTAssertEqual(m.calendarSlots[7], [url(2)])
        XCTAssertTrue(b.collectionStore.groupNames.isEmpty)
        um.undo()
        XCTAssertEqual(m.calendarSlots, slots)
    }

    func testPhotoLeavingMustHaveFreesItsSlot() async throws {
        let (_, m, _) = try await makeProject([photo(1), photo(2)])
        step { m.assign(url(1), toSlot: 5) }
        step { m.moveToTier([url(1)], .nice) }
        XCTAssertNil(m.calendarSlots[5])
        um.undo()
        XCTAssertEqual(m.calendarSlots[5], [url(1)])
    }

    func testMonthFilterUsesCaptureDate() async throws {
        let (_, m, _) = try await makeProject([photo(1), photo(2), photo(13)])
        m.selectedMonth = 1
        XCTAssertEqual(Set(m.displayed(of: m.tiers).tiers.values.flatMap { $0 }), [url(1), url(13)])
        XCTAssertEqual(m.calendarCounts(m.tiers), [1: 2, 2: 1])
        step { m.assign(url(2), toSlot: 1) }
        XCTAssertEqual(m.calendarCounts(m.tiers), [1: 3], "Von Hand umgelegte Fotos zählen im neuen Monat")
    }

    func testChosenVersionSurvivesRefresh() async throws {
        let p = photo(1, [("Druck", 6000), ("Web", 2048)])
        let (b, m, g) = try await makeProject([p, photo(2)])
        step { m.assign(url(1), toSlot: 4) }
        step { m.chooseVersion(p.versions[1], of: url(1)) }
        XCTAssertEqual(m.calendarSlots[4], [url(1, "Web")])
        XCTAssertEqual(calendar(b, g)?.photos[path(1, "Web")]?.versionPinned, true)
        step { m.refreshCalendar() }
        await m.waitForWork()
        XCTAssertEqual(m.calendarSlots[4], [url(1, "Web")])
    }

    // MARK: Aktualisieren

    func testRefreshKeepsDecisionsMadeDuringSearch() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2)])
        let gate = Gate()
        setPhotos([photo(1), photo(2), photo(3)], m, gate: gate)
        m.refreshCalendar()
        step { m.moveToTier([url(1)], .additional) }
        step { m.assign(url(2), toSlot: 9) }
        um.beginUndoGrouping()
        await gate.open()
        await m.waitForWork()
        um.endUndoGrouping()
        XCTAssertEqual(items(b, g, .additional), [path(1)])
        XCTAssertEqual(m.calendarSlots[9], [url(2)])
        XCTAssertEqual(items(b, g, .rest), [path(3)], "Neue Fotos kommen in den Rest")
        XCTAssertEqual(calendar(b, g)?.photos[path(3)]?.isNew, true)
        um.undo()
        XCTAssertEqual(items(b, g, .rest), [])
        XCTAssertEqual(items(b, g, .additional), [path(1)])
        XCTAssertEqual(m.calendarSlots[9], [url(2)])
    }

    func testSettingsAreSavedAndSurviveUndo() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2)])
        step { m.assign(url(1), toSlot: 6) }
        m.calendarDraft.paper = .a4Landscape
        m.calendarDraft.year = nil
        XCTAssertEqual(calendar(b, g)?.paper, .a4Landscape)
        XCTAssertNil(try XCTUnwrap(calendar(b, g)).year)
        um.undo()
        XCTAssertNil(m.calendarSlots[6])
        XCTAssertEqual(calendar(b, g)?.paper, .a4Landscape, "⌘Z betrifft Fotos, nicht Einstellungen")
    }

    func testChangingTargetKeepsCalendar() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2)])
        let before = calendar(b, g)
        b.setMustHaveTarget(20, forGroup: g)
        XCTAssertEqual(m.calendarDraft.mustHaveTarget, 20)
        m.applyTargets(must: 14, nice: 10, additional: 5)
        XCTAssertEqual(b.collectionStore.mustHaveTarget(forGroup: g), 14)
        XCTAssertEqual(calendar(b, g), before)
        XCTAssertNil(m.pendingTiers)
    }

    func testNewProposalForExistingProjectKeepsRemovedPhotosAway() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2), photo(3)])
        var store = b.collectionStore
        for i in store.collections.indices { store.collections[i].items.removeAll { $0 == path(3) } }
        b.saveCollections(store)
        m.redistribute()
        await m.waitForWork()
        XCTAssertNotNil(m.pendingTiers)
        XCTAssertNotNil(m.calendarExportDisabledReason)
        m.discardPending()
        XCTAssertEqual(b.collectionStore, store)

        m.redistribute()
        await m.waitForWork()
        let ids = Set(b.collectionStore.collections.map(\.id))
        step { m.commitCollections() }
        XCTAssertEqual(Set(b.collectionStore.collections.map(\.id)), ids)
        XCTAssertFalse(CurationTier.allCases.contains { items(b, g, $0).contains(path(3)) })
        XCTAssertNotNil(calendar(b, g)?.photos[path(3)], "Bleibt als entfernt bekannt")
    }

    // MARK: Abbruch und Wechsel

    func testCancelledSearchChangesNothing() async throws {
        let (b, m, g) = try await makeProject([photo(1)])
        let before = b.collectionStore
        let gate = Gate()
        setPhotos([], m, gate: gate)
        m.refreshCalendar()
        let task = m.analysisTask
        m.cancelAnalysis()
        await gate.open()
        await task?.value
        XCTAssertFalse(m.isAnalyzing)
        XCTAssertTrue(b.activity.tasks.isEmpty)
        XCTAssertEqual(b.collectionStore, before)
        XCTAssertNil(m.calendarNotice, "Ein Abbruch ist kein „nichts gefunden“")
        XCTAssertEqual(m.selectedGroup, g)
    }

    func testSwitchingProjectDuringSearchDropsResult() async throws {
        let (b, m, g) = try await makeProject([photo(1)])
        let before = b.collectionStore
        let gate = Gate()
        setPhotos([photo(1), photo(2)], m, gate: gate)
        m.refreshCalendar()
        let task = m.analysisTask
        m.startNewCalendar()
        await gate.open()
        await task?.value
        XCTAssertNil(m.pendingTiers)
        XCTAssertNil(m.selectedGroup)
        XCTAssertEqual(b.collectionStore, before)
        XCTAssertEqual(items(b, g, .rest), [])
    }

    func testChangedSettingsCancelRunningSearch() async {
        let (b, m) = makeModel([])
        let gate = Gate()
        setPhotos([photo(1)], m, gate: gate)
        m.startNewCalendar()
        m.addSources([root])
        m.searchCalendar()
        let task = m.analysisTask
        m.calendarDraft.year = 2020
        XCTAssertFalse(m.isAnalyzing)
        XCTAssertTrue(b.activity.tasks.isEmpty)
        await gate.open()
        await task?.value
        XCTAssertNil(m.pendingTiers)
    }

    // MARK: Ausgabe

    func testExportContainsOnlyFinishedFiles() async throws {
        let (b, m, g) = try await makeProject([photo(1), photo(2, []), photo(3), photo(4, [])])
        step { m.moveToTier([url(3), raw(4)], .nice) }
        step { m.assign(url(1), toSlot: 1) }
        step { m.assign(raw(2), toSlot: 2) }
        let plan = try XCTUnwrap(CalendarExportPlan(group: g, store: b.collectionStore))
        XCTAssertEqual(plan.info.fields.map(\.slot), [1, 2])
        XCTAssertEqual(plan.items(includeNice: false).map(\.photo.path), [path(1)])
        XCTAssertEqual(plan.items(includeNice: true).map(\.photo.path), [path(1), path(3)])
        XCTAssertEqual(plan.info.niceNotExported, [raw(4)])
    }

    func testDestinationInsideSourceIsDetected() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("kalender-ziel-\(UUID().uuidString)", isDirectory: true)
        let source = base.appendingPathComponent("Quelle", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        XCTAssertTrue(CalendarExportPlan.isSearched(source, sources: [source]))
        XCTAssertTrue(CalendarExportPlan.isSearched(base.appendingPathComponent("quelle/Kalender"), sources: [source]))
        XCTAssertFalse(CalendarExportPlan.isSearched(base.appendingPathComponent("Quelle 2"), sources: [source]))
    }

    // MARK: Durchsehen

    func testUndoOfReplacingRestoresTargetOfOldProject() async throws {
        let (b, m) = makeModel([photo(1)])
        var options = CurationOptions()
        options.mustHaveCount = 100
        um.beginUndoGrouping()
        b.curation.createCollections(editingGroup: nil, projectName: "X", tiers: [.mustHave: [url(9)]], replaceExisting: true,
                                     settings: CurationGroupSettings(folders: [root], options: options), openMustHaveTab: false)
        um.endUndoGrouping()
        m.startNewCalendar()
        m.addSources([root])
        m.calendarDraft.projectName = "X"
        m.searchCalendar()
        await m.waitForWork()
        m.replaceExisting = true
        um.beginUndoGrouping()
        m.commitCollections()
        um.endUndoGrouping()
        XCTAssertTrue(b.collectionStore.isCalendar(group: "X"))
        b.undo()
        XCTAssertFalse(b.collectionStore.isCalendar(group: "X"))
        XCTAssertEqual(b.collectionStore.mustHaveTarget(forGroup: "X"), 100)
    }

    func testExcludingFolderRemovesItsPhotosOnRefresh() async throws {
        func inSession(_ n: Int, _ name: String) -> FinishedPhoto {
            let dir = "\(root.path)/\(name)"
            return FinishedPhoto(key: "\(dir)/k\(n)", originalPath: nil,
                                 versions: [FinishedVersion(path: "\(dir)/Output/Web/k\(n).jpg", width: 6000, height: 4000)],
                                 date: photo(n).date, hasEXIFDate: true, stars: 0)
        }
        let a = inSession(1, "A"), b1 = inSession(2, "B"), all = [a, b1]
        let (b, m, g) = try await makeProject(all)
        XCTAssertEqual(m.calendarSlots.count, 2)
        let folder = try XCTUnwrap(m.excludableFolder(of: b1.versions[0].url))
        XCTAssertEqual(folder.path, root.path + "/B")
        XCTAssertNil(m.excludableFolder(of: url(1)), "ganze Quelle")
        m.setExcludedFolders([folder, folder.appending(path: "Output")])
        XCTAssertEqual(calendar(b, g)?.excludedFolders, [folder.path])
        setPhotos([a], m)
        step { m.refreshCalendar() }
        um.beginUndoGrouping()
        await m.waitForWork()
        um.endUndoGrouping()
        XCTAssertEqual(CurationTier.allCases.flatMap { items(b, g, $0) }, [a.versions[0].path])
        XCTAssertEqual(calendar(b, g)?.photos.count, 1)
        XCTAssertEqual(m.calendarSlots, [1: [a.versions[0].url]])
        // Wieder aufgenommen: kommt als neues Foto zurück.
        m.setExcludedFolders([])
        XCTAssertNil(calendar(b, g)?.excludedFolders)
        setPhotos(all, m)
        um.beginUndoGrouping()
        m.refreshCalendar()
        await m.waitForWork()
        um.endUndoGrouping()
        XCTAssertEqual(items(b, g, .rest), [b1.versions[0].path])
    }

    /// Die Auswahl der Sitzungen und Ordner ist beim neuen Kalender der erste Schritt, beim gespeicherten nicht.
    func testNewCalendarStartsWithSourceSelection() async throws {
        let (_, m, g) = try await makeProject([photo(1)])
        m.closeProject()
        XCTAssertFalse(m.showsCalendarSources)
        m.openProject(g)
        XCTAssertFalse(m.showsCalendarSources)
        m.startNewCalendar()
        XCTAssertTrue(m.showsCalendarSources)
        m.closeProject()
        XCTAssertFalse(m.showsCalendarSources)
    }

    func testReviewWording() async throws {
        let (b, _, g) = try await makeProject([photo(1), photo(2)])
        b.startReview(g)
        let r = try XCTUnwrap(b.review)
        XCTAssertEqual(r.wording, .calendar)
        XCTAssertEqual(PhotobookReviewModel.choices(for: .mustHave, wording: r.wording).first?.title, "Bleibt im Kalender")
        XCTAssertEqual(PhotobookReviewModel.choices(for: .nice, wording: r.wording).first?.title, "In den Kalender")
        XCTAssertEqual(PhotobookReviewModel.choices(for: .mustHave).first?.title, "Bleibt im Buch")
        XCTAssertNotNil(r.date(of: url(1)), "Aufnahmezeit aus dem Projekt")
        b.endReview()
    }
}
