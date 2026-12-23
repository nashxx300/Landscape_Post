import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

// MARK: - Draft ↔ CurationOptions

final class PhotobookDraftMappingTests: XCTestCase {
    func testRoundTripKeepsEveryDraftField() {
        var o = CurationOptions()
        o.mustHaveCount = 55; o.niceCount = 111; o.additionalCount = 222
        o.balanceByDay = false; o.clusterSimilarMotifs = false; o.respectRatings = false
        o.preferFaces = false; o.utilityToRest = false; o.preferRAWOverJPEG = false
        o.includeSubfolders = false; o.excludeVideos = false
        o.phoneShareOverride = 0.4
        o.limitToDateRange = true
        o.dateRangeStart = Date(timeIntervalSince1970: 1_700_000_000)
        o.dateRangeEnd = Date(timeIntervalSince1970: 1_700_500_000)
        o.keepPhotosWithoutEXIFDate = false

        let draft = PhotobookSettingsDraft(options: o)
        XCTAssertEqual(draft.mustHaveTarget, 55)
        XCTAssertEqual(draft.niceTarget, 111)
        XCTAssertEqual(draft.additionalTarget, 222)
        XCTAssertFalse(draft.phoneShareAutomatic)
        XCTAssertEqual(draft.phoneShare, 0.4)
        XCTAssertEqual(draft.activeRuleCount, 0)
        XCTAssertEqual(draft.applying(to: CurationOptions()), o)
    }

    func testApplyingKeepsFieldsTheDraftDoesNotKnow() {
        var base = CurationOptions()
        base.motifDistanceThreshold = 0.31
        base.bracketSeriesWindow = 99
        var draft = PhotobookSettingsDraft(options: base)
        draft.mustHaveTarget = 7
        let o = draft.applying(to: base)
        XCTAssertEqual(o.mustHaveCount, 7)
        XCTAssertEqual(o.motifDistanceThreshold, 0.31)
        XCTAssertEqual(o.bracketSeriesWindow, 99)
    }

    func testAutomaticPhoneShareMapsToNilOverride() {
        var draft = PhotobookSettingsDraft()
        draft.phoneShareAutomatic = true
        draft.phoneShare = 0.6
        XCTAssertNil(draft.applying(to: CurationOptions()).phoneShareOverride)
        draft.phoneShareAutomatic = false
        XCTAssertEqual(draft.applying(to: CurationOptions()).phoneShareOverride, 0.6)
    }

    func testDateRangeIsPrefilledFromBoundsAndNeverInverted() {
        let lo = Date(timeIntervalSince1970: 1_000_000), hi = Date(timeIntervalSince1970: 2_000_000)
        var draft = PhotobookSettingsDraft(options: CurationOptions(), dateBounds: lo...hi)
        XCTAssertEqual(draft.dateRangeStart, lo)
        XCTAssertEqual(draft.dateRangeEnd, hi)
        draft.limitToDateRange = true
        draft.dateRangeStart = hi
        draft.dateRangeEnd = lo
        let o = draft.applying(to: CurationOptions())
        XCTAssertEqual(o.dateRangeStart, hi)
        XCTAssertEqual(o.dateRangeEnd, hi, "Ende liegt nie vor dem Start")
    }
}

// MARK: - Tagesfilter, Tages-Streifen, Stapel

final class PhotobookLogicTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: 12))! }
    private func url(_ n: Int) -> URL { URL(filePath: "/tmp/photosort-test/IMG_\(n).jpg", directoryHint: .notDirectory) }

    func testDayFilterKeepsOnlyPhotosOfThatDay() {
        let keys = [url(1): CurationEngine.dayKey(for: day(14)), url(2): CurationEngine.dayKey(for: day(15)),
                    url(3): CurationEngine.dayKey(for: day(15))]
        let tiers: [CurationTier: [URL]] = [.mustHave: [url(1), url(2)], .nice: [url(3)], .additional: [], .rest: []]
        let filtered = PhotobookLogic.filter(tiers, day: day(15), dayKeys: keys)
        XCTAssertEqual(filtered[.mustHave], [url(2)])
        XCTAssertEqual(filtered[.nice], [url(3)])
        XCTAssertEqual(PhotobookLogic.filter(tiers, day: nil, dayKeys: keys), tiers)
    }

    func testDayEntriesFollowManualMustHaveMoves() {
        let k14 = CurationEngine.dayKey(for: day(14)), k15 = CurationEngine.dayKey(for: day(15))
        let b = [CurationDayBreakdown(dayKey: k14, title: "", total: 3, mustHave: 1, nice: 1, additional: 1, rest: 0),
                 CurationDayBreakdown(dayKey: k15, title: "", total: 2, mustHave: 0, nice: 1, additional: 0, rest: 1),
                 CurationDayBreakdown(dayKey: "0000-00-00", title: "Ohne Datum", total: 1, mustHave: 0, nice: 0, additional: 0, rest: 1)]
        let keys = [url(1): k14, url(2): k15]
        let plain = PhotobookLogic.dayEntries(breakdowns: b, baseMustHave: [url(1)], currentMustHave: [url(1)], dayKeys: keys)
        XCTAssertEqual(plain.map(\.total), [3, 2], "Tage ohne Datum erscheinen nicht")
        XCTAssertEqual(plain.map(\.mustHave), [1, 0])
        XCTAssertTrue(plain[1].isGap)

        let moved = PhotobookLogic.dayEntries(breakdowns: b, baseMustHave: [url(1)], currentMustHave: [url(2)], dayKeys: keys)
        XCTAssertEqual(moved.map(\.mustHave), [0, 1], "Must-Have-Zahl folgt der Verschiebung; Lücke verschwindet")
        XCTAssertFalse(moved[1].isGap)
    }

    func testCollapseStacksShowsFirstOfEachClusterAndCountsHidden() {
        let cluster = [url(1), url(2), url(3)]
        let clusters = [url(1): cluster, url(2): cluster, url(3): cluster]
        let tiers: [CurationTier: [URL]] = [.mustHave: [url(1)], .nice: [url(2), url(3), url(9)]]
        let r = PhotobookLogic.collapseStacks(tiers, clusters: clusters)
        XCTAssertEqual(r.tiers[.mustHave], [url(1)])
        XCTAssertEqual(r.tiers[.nice], [url(2), url(9)])
        XCTAssertEqual(r.hidden[url(2)], 1)
        XCTAssertNil(r.hidden[url(1)])
        let open = PhotobookLogic.collapseStacks(tiers, clusters: clusters, expanded: [url(1)])
        XCTAssertEqual(open.tiers[.nice], [url(2), url(3), url(9)])
    }
}

// MARK: - Modell: Umverteilen ohne Neu-Analyse, Band-Drop + Undo

@MainActor
final class PhotobookModelTests: XCTestCase {
    private func url(_ n: Int) -> URL { URL(filePath: "/tmp/photosort-test/IMG_\(n).jpg", directoryHint: .notDirectory) }

    private func records(_ n: Int) -> [PhotoCurationRecord] {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 9))!
        return (0..<n).map { i in
            PhotoCurationRecord(
                url: url(i),
                date: start.addingTimeInterval(Double(i) * 1800),
                camera: "Canon", isRAW: true, userStars: 3,
                metrics: PhotoAnalysisMetrics(aestheticScore: Float((i * 37) % 100) / 100)
            )
        }
    }

    /// Hält das BrowserModel am Leben (das Teilmodell referenziert es `unowned`).
    private var keep: BrowserModel?

    private func makeModel(photos n: Int) -> (BrowserModel, PhotobookModel) {
        let b = BrowserModel()
        keep = b
        b.persistCollections = { _ in }
        b.collectionStore = VirtualCollectionStore()   // nie die echten Sammlungen verwenden
        b.undoManager = { let um = UndoManager(); um.groupsByEvent = false; return um }()
        let m = b.photobook!
        let recs = records(n)
        m.scanner = { _, _, _, _ in (recs.map(\.url), [:]) }
        m.analyzer = { _, _, _, progress in progress(n, n, 0); return recs }
        return (b, m)
    }

    func testFittingTargets() {
        typealias T = PhotobookSettingsDraft.Targets
        XCTAssertEqual(T.fitting(photoCount: 32), T(must: 5, nice: 6, additional: 8))
        XCTAssertEqual(T.fitting(photoCount: 300), T(must: 45, nice: 60, additional: 75))
        XCTAssertEqual(T.fitting(photoCount: 3600), .standard)
        XCTAssertEqual(T.fitting(photoCount: 1), T(must: 1, nice: 1, additional: 1))
        XCTAssertEqual(T.fitting(photoCount: 0), T(must: 0, nice: 0, additional: 0))
    }

    /// Ein neues Projekt richtet sich nach der Fotozahl, eigene Zahlen bleiben aber stehen.
    func testNewProjectFitsTargetsUntilEdited() async {
        let (_, m) = makeModel(photos: 40)
        let dir = URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)
        let urls = records(40).map(\.url)
        m.scanner = { dirs, _, _, _ in (urls, Dictionary(uniqueKeysWithValues: dirs.map { ($0, 40) })) }
        m.startNewProject()
        m.setSources([dir])
        for _ in 0..<100 where m.draft.photoCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(m.draft.targets, .init(must: 6, nice: 8, additional: 10))
        m.analyze()
        await m.waitForWork()
        XCTAssertEqual(m.pendingTiers?[.mustHave]?.count, 6)

        m.draft.mustHaveTarget = 12
        let other = URL(filePath: "/tmp/photosort-test2", directoryHint: .isDirectory)
        m.addSources([other])
        for _ in 0..<100 where m.draft.photoCount != 80 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(m.draft.targets, .init(must: 12, nice: 8, additional: 10))
    }

    func testRedistributeAfterTargetChangeNeedsNoNewAnalysis() async {
        let (_, m) = makeModel(photos: 300)
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        XCTAssertEqual(m.analysisRuns, 1)
        XCTAssertFalse(m.isAnalyzing)
        let before = m.pendingTiers?[.mustHave]?.count
        XCTAssertEqual(before, 80, "Standard-Zielgröße Must Have")

        m.draft.mustHaveTarget = 20
        await m.waitForWork()
        XCTAssertEqual(m.pendingTiers?[.mustHave]?.count, 20, "Live-Umverteilen nach geänderter Zielgröße")
        XCTAssertEqual(m.analysisRuns, 1, "keine neue Bildanalyse")

        m.draft.niceTarget = 40
        m.redistribute()
        await m.waitForWork()
        XCTAssertEqual(m.pendingTiers?[.nice]?.count, 40)
        XCTAssertEqual(m.analysisRuns, 1)
    }

    func testRedistributeIsFastWithoutAnalysis() async {
        let (_, m) = makeModel(photos: 1500)
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        let t0 = Date()
        m.draft.mustHaveTarget = 30
        await m.waitForWork()
        let ms = Date().timeIntervalSince(t0) * 1000
        print("Umverteilen 1500 Fotos: \(Int(ms)) ms")
        XCTAssertLessThan(ms, 100)
        XCTAssertEqual(m.analysisRuns, 1)
    }

    func testChangingAnalysisInputsRequiresNewAnalysis() async {
        let (_, m) = makeModel(photos: 50)
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.draft.preferFaces = false
        m.draft.clusterSimilarMotifs = false
        m.analyze()
        await m.waitForWork()
        XCTAssertTrue(m.canRedistributeWithoutAnalysis)
        m.draft.preferFaces = true
        XCTAssertFalse(m.canRedistributeWithoutAnalysis, "Gesichter wurden nicht analysiert")
        m.draft.preferFaces = false
        XCTAssertTrue(m.canRedistributeWithoutAnalysis)
        m.draft.includeSubfolders.toggle()
        XCTAssertFalse(m.canRedistributeWithoutAnalysis)
    }

    func testAnalysisRunsAsCancellableActivity() async {
        let (b, m) = makeModel(photos: 20)
        m.analyzer = { _, _, _, _ in
            try? await Task.sleep(for: .seconds(5))
            return []
        }
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        XCTAssertTrue(m.isAnalyzing)
        XCTAssertEqual(b.activity.tasks.count, 1)
        XCTAssertTrue(b.activity.tasks[0].isCancellable)
        XCTAssertEqual(m.progress, 0)
        b.activity.cancel(b.activity.tasks[0].id)
        XCTAssertFalse(m.isAnalyzing)
        XCTAssertTrue(b.activity.tasks.isEmpty)
        XCTAssertNil(m.result)
    }

    func testCommitCreatesCollectionsAndSwitchesToProject() async {
        let (b, m) = makeModel(photos: 30)
        m.startNewProject()
        m.projectName = "Testreise"
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        XCTAssertNotNil(m.createDisabledReason, "ohne Analyse gesperrt")
        m.analyze()
        await m.waitForWork()
        XCTAssertNil(m.createDisabledReason)
        m.commitCollections()
        XCTAssertEqual(m.selectedGroup, "Testreise")
        XCTAssertNil(m.pendingTiers)
        XCTAssertEqual(b.collectionStore.groupNames, ["Testreise"])
        let total = b.collectionStore.collections(inGroup: "Testreise").map(\.items.count).reduce(0, +)
        XCTAssertEqual(total, 30)
        XCTAssertNotNil(b.collectionStore.settings(forGroup: "Testreise"))
    }

    // MARK: Funktionen des früheren Assistenten-Dialogs

    func testSetSourcesReplacesAndDeduplicatesAndClearEmpties() {
        let (_, m) = makeModel(photos: 3)
        m.startNewProject()
        let a = URL(filePath: "/tmp/photosort-test-a", directoryHint: .isDirectory)
        let c = URL(filePath: "/tmp/photosort-test-c", directoryHint: .isDirectory)
        m.setSources([a, c, a])
        XCTAssertEqual(m.folders, [a, c])
        XCTAssertEqual(m.draft.sources.count, 2)
        m.removeAllSources()
        XCTAssertTrue(m.folders.isEmpty)
        XCTAssertTrue(m.draft.sources.isEmpty)
        XCTAssertNotNil(m.analyzeDisabledReason)
    }

    func testSkipTrashAndOutputInvalidatesAnalysisKey() async {
        let (_, m) = makeModel(photos: 20)
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        XCTAssertTrue(m.canRedistributeWithoutAnalysis)
        m.setSkipSessionTrashAndOutput(false)
        XCTAssertFalse(m.canRedistributeWithoutAnalysis, "andere Foto-Menge verlangt neue Analyse")
        m.setSkipSessionTrashAndOutput(true)
        XCTAssertTrue(m.canRedistributeWithoutAnalysis)
    }

    func testTargetPresetsAndFullDateRange() async {
        let (_, m) = makeModel(photos: 40)
        m.startNewProject()
        m.applyTargets(must: 60, nice: 100, additional: 150)
        XCTAssertEqual(m.targets[.mustHave], 60)
        XCTAssertEqual(m.targets[.additional], 150)
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        let bounds = m.photoDateBounds
        XCTAssertNotNil(bounds)
        XCTAssertEqual(m.photosWithoutDate, 0)
        m.draft.limitToDateRange = true
        m.draft.dateRangeStart = bounds!.upperBound
        m.useFullDateRange()
        XCTAssertEqual(m.draft.dateRangeStart, bounds!.lowerBound)
        XCTAssertEqual(m.draft.dateRangeEnd, bounds!.upperBound)
    }

    func testReplaceExistingUnlocksCreateOnNameCollision() async {
        let (b, m) = makeModel(photos: 10)
        var store = b.collectionStore
        _ = store.createCurationGroup(name: "Doppelt", tiers: [.mustHave: [], .nice: [], .additional: [], .rest: []], replaceExisting: true)
        b.collectionStore = store
        m.startNewProject()
        m.projectName = "Doppelt"
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        XCTAssertTrue(m.nameCollides)
        XCTAssertNotNil(m.createDisabledReason)
        m.replaceExisting = true
        XCTAssertNil(m.createDisabledReason)
        m.commitCollections()
        XCTAssertEqual(b.collectionStore.groupNames, ["Doppelt"])
        let total = b.collectionStore.collections(inGroup: "Doppelt").map(\.items.count).reduce(0, +)
        XCTAssertEqual(total, 10, "das alte Projekt wurde ersetzt")
    }

    func testSuggestedSessionFoldersListNeighboursAndSkipsTrash() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("photosort-sug-\(UUID().uuidString)")
        for n in ["Reise-058", "Reise-059", "Trash", "Output"] {
            try fm.createDirectory(at: root.appendingPathComponent(n), withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: root) }
        let initial = root.appendingPathComponent("Reise-058")
        let found = CurationModel.suggestedSessionFolders(sessionRoot: nil, initial: [initial], recents: [], favorites: [])
        XCTAssertEqual(found.map(\.lastPathComponent), ["Reise-058", "Reise-059"])
        // Ohne Sitzung: offene Ordner und Ordner anderer Projekte, soweit vorhanden und nur einmal.
        let known = CurationModel.suggestedSessionFolders(sessionRoot: nil, initial: [], recents: [], favorites: [],
                                                          known: [initial, root.appendingPathComponent("weg"), initial])
        XCTAssertEqual(known.map(\.lastPathComponent), ["Reise-058"])
    }

    func testBandDropMovesTierAndUndoRestores() {
        let (b, m) = makeModel(photos: 0)
        let photo = url(1)
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "Reise", tiers: [.mustHave: [photo], .nice: [url(2)]])
        b.collectionStore = store
        let original = store
        m.openProject("Reise")
        XCTAssertEqual(m.tiers[.mustHave]?.map(\.lastPathComponent), ["IMG_1.jpg"])

        let um = b.undoManager
        um.beginUndoGrouping()
        let moved = m.moveToTier([photo], .additional)
        um.endUndoGrouping()
        XCTAssertEqual(moved, 1)
        XCTAssertEqual(m.tiers[.mustHave]?.count, 0)
        XCTAssertEqual(m.tiers[.additional]?.map(\.lastPathComponent), ["IMG_1.jpg"])
        XCTAssertEqual(um.undoActionName, "1 Foto nach „Additional“ verschieben")

        b.undo()
        XCTAssertEqual(b.collectionStore, original)
        XCTAssertEqual(m.tiers[.mustHave]?.count, 1)
        b.redo()
        XCTAssertEqual(m.tiers[.additional]?.count, 1)
    }

    func testDropOnSameTierDoesNothing() {
        let (b, m) = makeModel(photos: 0)
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "Reise", tiers: [.mustHave: [url(1)]])
        b.collectionStore = store
        m.openProject("Reise")
        XCTAssertEqual(m.moveToTier([url(1)], .mustHave), 0)
        XCTAssertFalse(b.canUndo)
    }

    func testBandDropOnPendingProposalIsUndoable() async {
        let (b, m) = makeModel(photos: 40)
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        let original = m.pendingTiers!
        let victim = original[.mustHave]![0]
        let um = b.undoManager
        um.beginUndoGrouping()
        XCTAssertEqual(m.moveToTier([victim], .rest), 1)
        um.endUndoGrouping()
        XCTAssertTrue(m.pendingTiers![.rest]!.contains(victim))
        XCTAssertFalse(m.pendingTiers![.mustHave]!.contains(victim))
        b.undo()
        XCTAssertEqual(m.pendingTiers, original)
    }

    func testDayFilterOnDisplayedTiers() async {
        let (_, m) = makeModel(photos: 100)   // 100 Fotos im Halbstundentakt ab 14.11. 09:00 → 3 Tage
        m.startNewProject()
        m.addSources([URL(filePath: "/tmp/photosort-test", directoryHint: .isDirectory)])
        m.analyze()
        await m.waitForWork()
        let all = m.tiers
        XCTAssertEqual(all.values.map(\.count).reduce(0, +), 100)
        XCTAssertFalse(m.dayEntries.isEmpty)
        m.selectedDay = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 14))
        let shown = m.displayed(of: all).tiers
        let n = shown.values.map(\.count).reduce(0, +)
        XCTAssertGreaterThan(n, 0)
        XCTAssertLessThan(n, 100)
        for u in shown.values.joined() { XCTAssertEqual(m.dayKeys[u], "2026-11-14") }
        XCTAssertEqual(m.dayEntries.first?.total, n)
    }
}
