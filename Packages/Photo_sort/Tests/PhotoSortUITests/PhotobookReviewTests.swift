import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Geführter Durchgang „Fotobuch durchsehen“.
@MainActor
final class PhotobookReviewTests: XCTestCase {
    private func url(_ n: String) -> URL { URL(filePath: "/tmp/photosort-test/\(n).jpg", directoryHint: .notDirectory) }

    private func makeReview(_ tiers: [CurationTier: [String]]) async throws -> (BrowserModel, UndoManager, PhotobookReviewModel) {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "Buch", tiers: tiers.mapValues { $0.map(url) })
        b.collectionStore = store
        b.startReview("Buch")
        let r = try XCTUnwrap(b.review)
        r.similarTask?.cancel()   // keine echte Bildanalyse; Tests setzen Bündel mit `setSimilar`
        r.dateReader = { _ in [:] }
        r.begin()
        await r.waitForLoad()
        return (b, um, r)
    }

    private func key(_ r: PhotobookReviewModel, _ um: UndoManager, _ k: String) {
        um.beginUndoGrouping()
        r.handleKey(k)
        um.endUndoGrouping()
    }

    private func names(_ b: BrowserModel, _ t: CurationTier) -> [String] {
        (b.collectionStore.collections(inGroup: "Buch").first { $0.tier == t }?.urls ?? [])
            .map { $0.deletingPathExtension().lastPathComponent }
    }

    func testWalkThroughTiers() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A", "B", "C"], .nice: ["D"], .rest: ["R"]])
        XCTAssertEqual(r.step, .mustHave)
        key(r, um, "1")   // A bleibt
        key(r, um, "2")   // B unsicher
        key(r, um, "3")   // C raus
        XCTAssertEqual(names(b, .mustHave), ["A"])
        XCTAssertEqual(names(b, .nice), ["D", "B"])
        XCTAssertEqual(names(b, .rest), ["R", "C"])
        XCTAssertTrue(r.open(.mustHave).isEmpty)

        r.next()
        await r.waitForLoad()
        XCTAssertEqual(r.open(.nice).map(\.lastPathComponent), ["B.jpg", "D.jpg"], "Unsichere erscheinen bei Nice wieder")
        key(r, um, "1")   // B doch ins Buch
        key(r, um, "2")   // D bleibt
        XCTAssertEqual(names(b, .mustHave), ["A", "B"])
        XCTAssertEqual(r.openCount(.mustHave), 0, "Ins Buch geholte müssen nicht noch einmal geprüft werden")
        XCTAssertEqual(r.openCount(.nice), 0)
    }

    func testBackReturnsToEarlierStepAndKeepsTarget() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A"], .nice: ["D"]])
        key(r, um, "3")
        r.next()
        await r.waitForLoad()
        r.setTarget(42)
        r.back()
        await r.waitForLoad()
        XCTAssertEqual(r.step, .mustHave)
        XCTAssertEqual(r.open(.mustHave), [url("A")])
        XCTAssertEqual(b.collectionStore.mustHaveTarget(forGroup: "Buch"), 42, "Rückgängig dreht das Ziel nicht zurück")
        XCTAssertFalse(r.canGoBack)
    }

    func testResumesWhereStopped() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A", "B"]])
        key(r, um, "1")
        b.endReview()
        XCTAssertNil(b.review)
        let data = try JSONEncoder().encode(b.collectionStore)
        b.collectionStore = try JSONDecoder().decode(VirtualCollectionStore.self, from: data)
        b.startReview("Buch")
        XCTAssertEqual(b.review?.open(.mustHave), [url("B")])
    }

    func testTargetChangesNumberOnly() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A", "B"], .nice: ["D"]])
        key(r, um, "1")
        let before = b.collectionStore
        r.setTarget(1)
        XCTAssertEqual(r.target, 1)
        XCTAssertEqual(b.collectionStore.collections, before.collections)
        XCTAssertEqual(b.collectionStore.groupReview, before.groupReview)
        XCTAssertEqual(r.targetText, "1 mehr als geplant")
    }

    func testInspectorTargetIsSavedAtOnce() async throws {
        let (b, _, r) = try await makeReview([.mustHave: ["A", "B"]])
        b.photobook.openProject("Buch")
        b.photobook.draft.mustHaveTarget = 120
        XCTAssertEqual(r.target, 120)
        r.setTarget(90)
        XCTAssertEqual(b.photobook.draft.mustHaveTarget, 90)
        XCTAssertNil(b.photobook.pendingTiers, "Ein neues Ziel verteilt nichts neu")
        b.photobook.closeProject()
    }

    func testRestTogglesAndPhotoInTwoTiersIsRepaired() async throws {
        let (b, um, r) = try await makeReview([.additional: ["X"], .rest: ["X", "Y"]])
        r.go(to: .rest)
        await r.waitForLoad()
        XCTAssertEqual(r.restDays.flatMap(\.urls).count, 2)
        um.beginUndoGrouping(); r.toggleBook(url("X")); um.endUndoGrouping()
        XCTAssertEqual(names(b, .mustHave), ["X"])
        XCTAssertEqual(names(b, .additional), [])
        XCTAssertEqual(r.restDays.flatMap(\.urls).count, 2, "Übersicht springt beim Klicken nicht")
        um.beginUndoGrouping(); r.toggleBook(url("X")); um.endUndoGrouping()
        XCTAssertEqual(names(b, .mustHave), [])
    }

    func testPanelsReturnAndWorkspaceChangeEndsReview() async throws {
        let (b, _, _) = try await makeReview([.mustHave: ["A"]])
        XCTAssertFalse(b.showSidebar)
        b.switchWorkspace(.photobook)
        XCTAssertNil(b.review)
        XCTAssertTrue(b.showSidebar)
        XCTAssertTrue(b.showInspector)
    }

    func testMarksFollowRenameMoveAndDelete() {
        var s = VirtualCollectionStore()
        s.createCurationGroup(name: "Buch", tiers: [.mustHave: [url("A")]])
        s.place(url("A"), in: .mustHave, settled: true, inGroup: "Buch")
        s.remapFiles([url("A"): url("B")])
        s.remapFolder(from: URL(filePath: "/tmp/photosort-test"), to: URL(filePath: "/tmp/neu"))
        XCTAssertTrue(s.renameGroup("Buch", to: "Reise"))
        XCTAssertEqual(s.groupReview?["Reise"], ["/tmp/neu/B.jpg": .mustHave])
        XCTAssertNil(s.groupReview?["Buch"])
        s.deleteGroup("Reise")
        XCTAssertNil(s.groupReview?["Reise"])
    }

    // MARK: Ähnliche Fotos

    private func cluster(_ names: [String]) -> [URL: [URL]] {
        let urls = names.map(url)
        return Dictionary(uniqueKeysWithValues: urls.map { ($0, urls) })
    }

    func testSimilarPhotosInStepArePickedTogetherWithOneUndo() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A", "B", "C", "Z"], .rest: ["D"]])
        XCTAssertNil(r.currentComparison, "Ohne Bündel wird einzeln vorgelegt")
        r.setSimilar(cluster(["A", "B", "C", "D"]))
        let c = try XCTUnwrap(r.currentComparison)
        XCTAssertEqual(c.tiles.map(\.url), [url("A"), url("B"), url("C")])
        XCTAssertEqual(c.hiddenCount, 1)
        XCTAssertEqual(c.pickedCount, 0, "Bei mehreren Fotos wird bewusst gewählt")
        key(r, um, "2")
        XCTAssertEqual(names(b, .mustHave).count, 4, "Wählen allein verschiebt nichts")
        key(r, um, KeyToken.return)
        XCTAssertEqual(Set(names(b, .mustHave)), ["B", "Z"])
        XCTAssertEqual(Set(names(b, .rest)), ["A", "C", "D"])
        XCTAssertEqual(r.open(.mustHave), [url("Z")])
        r.back()
        XCTAssertEqual(names(b, .mustHave), ["A", "B", "C", "Z"])
        XCTAssertEqual(r.currentComparison?.pickedCount, 0)
    }

    func testAllSimilarAcrossTiersSwapsBetterPhotoIn() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A"], .nice: ["B"], .rest: ["C"]])
        r.setSimilar(cluster(["A", "B", "C"]))
        XCTAssertNil(r.currentComparison, "Nur ein offenes Foto: einzeln, mit Hinweis auf ähnliche")
        XCTAssertEqual(r.similarCount(to: url("A")).total, 2)
        key(r, um, "v")
        XCTAssertEqual(r.currentComparison?.tiles.map(\.outcome), [.book, .stays(.nice), .stays(.rest)])
        key(r, um, "1")
        key(r, um, "3")
        XCTAssertEqual(r.currentComparison?.tiles.map(\.outcome), [.rest, .stays(.nice), .book])
        key(r, um, KeyToken.return)
        XCTAssertEqual(names(b, .mustHave), ["C"])
        XCTAssertEqual(names(b, .nice), ["B"])
        XCTAssertEqual(r.openCount(.nice), 1, "Nicht gewählte aus anderen Stufen bleiben offen")
    }

    func testNiceComparisonShowsPhotoAlreadyInBook() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A"], .nice: ["B", "C"]])
        r.setSimilar(cluster(["A", "B", "C"]))
        key(r, um, "1")
        r.next()
        await r.waitForLoad()
        XCTAssertEqual(r.currentComparison?.tiles.map(\.outcome), [.book, .rest, .rest])
        key(r, um, KeyToken.return)
        XCTAssertEqual(names(b, .mustHave), ["A"])
        XCTAssertEqual(r.openCount(.nice), 0)
        r.back()
        XCTAssertEqual(r.step, .nice)
        XCTAssertEqual(names(b, .nice), ["B", "C"])
    }

    func testViewSinglyAndEscape() async throws {
        let (b, um, r) = try await makeReview([.mustHave: ["A", "B"], .rest: ["C"]])
        r.setSimilar(cluster(["A", "B", "C"]))
        r.viewSingly()
        XCTAssertNil(r.currentComparison)
        key(r, um, "2")
        XCTAssertEqual(names(b, .nice), ["A"], "Einzeln gibt es wieder „Unsicher“")
        key(r, um, "v")
        XCTAssertNotNil(r.currentComparison)
        key(r, um, KeyToken.escape)
        XCTAssertNil(r.currentComparison)
        XCTAssertNotNil(b.review, "Esc schließt zuerst den Vergleich")
    }

    func testLongSeriesComesInPortions() async throws {
        let many = (10..<30).map { "S\($0)" }
        let (b, um, r) = try await makeReview([.mustHave: many])
        r.setSimilar(cluster(many))
        XCTAssertEqual(r.currentComparison?.tiles.count, PhotobookReviewModel.maxOpenTiles)
        key(r, um, "1")
        key(r, um, KeyToken.return)
        XCTAssertEqual(r.openCount(.mustHave), 14)
        XCTAssertEqual(r.currentComparison?.tiles.first?.url, url("S10"), "Das gewählte Foto bleibt zum Vergleich dabei")
        XCTAssertEqual(r.currentComparison?.pickedCount, 1)
        XCTAssertEqual(names(b, .rest).count, 5)
    }

    func testColumnsUseSpace() {
        XCTAssertEqual(ReviewComparisonView.columns(count: 2, in: CGSize(width: 1200, height: 500)), 2)
        XCTAssertEqual(ReviewComparisonView.columns(count: 2, in: CGSize(width: 500, height: 1200)), 1)
        XCTAssertEqual(ReviewComparisonView.columns(count: 6, in: CGSize(width: 1200, height: 600)), 3)
    }
}
