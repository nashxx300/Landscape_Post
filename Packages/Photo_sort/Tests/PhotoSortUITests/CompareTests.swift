import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

@MainActor
final class CompareViewModeTests: XCTestCase {
    private func makeBrowser(_ n: Int = 5) -> (BrowserModel, [URL]) {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let infos = (1...n).map {
            Library.placeholder(for: URL(filePath: "/tmp/photosort-test/V_\($0).jpg", directoryHint: .notDirectory))
        }
        b.photos = infos
        return (b, b.selection.order)
    }

    func testLoupeFlagMapsToViewMode() {
        let (b, _) = makeBrowser()
        XCTAssertEqual(b.viewMode, .grid)
        b.loupe = true
        XCTAssertEqual(b.viewMode, .loupe)
        XCTAssertTrue(b.loupe)
        b.loupe = false
        XCTAssertEqual(b.viewMode, .grid)
        XCTAssertEqual(BrowserViewMode.compare.keyView, .vergleich)
        XCTAssertEqual(BrowserViewMode.survey.keyView, .uebersicht)
    }

    func testCompareStartsWithFocusPinnedAndNextCandidate() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[1])
        XCTAssertTrue(b.showCompare())
        XCTAssertEqual(b.viewMode, .compare)
        XCTAssertEqual(b.selection.pinned, u[1])
        XCTAssertEqual(b.compareCandidate, u[2])
    }

    func testCompareAtLastPhotoUsesPredecessor() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[4])
        b.showCompare()
        XCTAssertEqual(b.compareCandidate, u[3])
    }

    func testCompareWithTwoSelectedUsesBoth() {
        let (b, u) = makeBrowser()
        b.selection.click(u[0])
        b.selection.click(u[3], modifiers: .command)
        b.showCompare()
        XCTAssertEqual(b.selection.pinned, u[0])
        XCTAssertEqual(b.compareCandidate, u[3])
    }

    func testStepCandidateSkipsPinnedAndClamps() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[1])
        b.showCompare()                 // pinned 1, Kandidat 2
        b.stepCandidate(-1)             // 1 ist fixiert → 0
        XCTAssertEqual(b.compareCandidate, u[0])
        b.stepCandidate(-1)             // am Anfang bleibt es
        XCTAssertEqual(b.compareCandidate, u[0])
        b.stepCandidate(1)              // überspringt das fixierte Bild
        XCTAssertEqual(b.compareCandidate, u[2])
        b.stepCandidate(1); b.stepCandidate(1); b.stepCandidate(1)
        XCTAssertEqual(b.compareCandidate, u[4])
        XCTAssertEqual(b.selection.pinned, u[1], "Das fixierte Bild bewegt sich nie")
    }

    /// Inspektor und Bewertung folgen der aktiven Seite, in der Übersicht der fokussierten Kachel.
    func testViewTargetFollowsActivePhoto() {
        let (b, u) = makeBrowser()
        b.selection.click(u[0])
        b.selection.click(u[3], modifiers: .command)
        XCTAssertNil(b.viewTarget)
        b.showCompare()
        XCTAssertEqual(b.viewTarget, u[3])
        b.compareActiveSide = .pinned
        XCTAssertEqual(b.viewTarget, u[0])
        b.showGrid()
        XCTAssertNil(b.viewTarget)
        b.selection.click(u[1], modifiers: .command)
        b.showSurvey()
        XCTAssertEqual(b.viewTarget, b.surveyFocus)
        XCTAssertNotNil(b.viewTarget)
    }

    func testPromoteCandidateMakesItPinned() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[0])
        b.showCompare()
        b.promoteCandidate()
        XCTAssertEqual(b.selection.pinned, u[1])
        XCTAssertEqual(b.compareCandidate, u[2])
    }

    func testCompareNeedsTwoPhotos() {
        let (b, _) = makeBrowser(1)
        XCTAssertFalse(b.showCompare())
        XCTAssertEqual(b.viewMode, .grid)
    }

    func testLeavingCompareFocusesActivePhoto() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[0])
        b.showCompare()
        b.stepCandidate(1)
        b.showGrid()
        XCTAssertEqual(b.viewMode, .grid)
        XCTAssertEqual(b.selection.focus, u[2])
        XCTAssertNil(b.selection.pinned)
        XCTAssertNil(b.compareCandidate)
    }

    func testFilterRemovingCandidateRepairsCompare() {
        let (b, u) = makeBrowser(4)
        b.ratingsByURL = [u[0]: Rating(stars: 3), u[1]: Rating(stars: 1), u[2]: Rating(stars: 3), u[3]: Rating(stars: 3)]
        b.filter.starsFilter = IngestSettings.allStars
        b.selection.select(only: u[0])
        b.showCompare()
        XCTAssertEqual(b.compareCandidate, u[1])
        b.filter.starsFilter = [3]
        XCTAssertEqual(b.viewMode, .compare)
        XCTAssertEqual(b.compareCandidate, u[2])
    }

    func testSwapTiersInactiveOutsidePhotobook() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[0])
        b.showCompare()
        XCTAssertFalse(b.swapCompareTiers())
        XCTAssertFalse(b.canUndo)
    }

    // MARK: Übersicht

    func testSurveyUsesSelectionAndRemovesOnlyFromSurvey() {
        let (b, u) = makeBrowser()
        b.selection.click(u[0])
        b.selection.click(u[2], modifiers: .command)
        b.selection.click(u[4], modifiers: .command)
        XCTAssertTrue(b.showSurvey())
        XCTAssertEqual(b.viewMode, .survey)
        XCTAssertEqual(b.surveyURLs, [u[0], u[2], u[4]])
        b.surveyFocus = u[2]
        b.removeFromSurvey()
        XCTAssertEqual(b.surveyURLs, [u[0], u[4]])
        XCTAssertEqual(b.surveyFocus, u[4])
        XCTAssertEqual(b.selection.selection, [u[0], u[2], u[4]], "Auswahl bleibt unverändert")
        XCTAssertEqual(b.photos.count, 5, "Fotos bleiben erhalten")
    }

    func testSurveyNeedsTwoSelectedPhotos() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[0])
        XCTAssertFalse(b.showSurvey())
        XCTAssertEqual(b.viewMode, .grid)
    }

    func testSurveyIsCappedAtTwelve() {
        let (b, _) = makeBrowser(15)
        b.selection.selectAll()
        b.showSurvey()
        XCTAssertEqual(b.surveyURLs.count, BrowserModel.surveyLimit)
    }

    func testAdoptLastRemainingPhotoIntoSelection() {
        let (b, u) = makeBrowser()
        b.selection.click(u[1])
        b.selection.click(u[3], modifiers: .command)
        b.showSurvey()
        b.surveyFocus = u[1]
        b.removeFromSurvey()
        XCTAssertEqual(b.surveyURLs, [u[3]])
        b.adoptSurvey()
        XCTAssertEqual(b.viewMode, .grid)
        XCTAssertEqual(b.selection.selection, [u[3]])
        XCTAssertEqual(b.selection.focus, u[3])
    }

    func testRemovingLastSurveyPhotoReturnsToGrid() {
        let (b, u) = makeBrowser()
        b.selection.click(u[0])
        b.selection.click(u[1], modifiers: .command)
        b.showSurvey()
        b.removeFromSurvey(u[0])
        b.removeFromSurvey(u[1])
        XCTAssertEqual(b.viewMode, .grid)
    }

    func testSurveyFromCompareUsesBothPhotos() {
        let (b, u) = makeBrowser()
        b.selection.select(only: u[2])
        b.showCompare()
        XCTAssertTrue(b.showSurvey())
        XCTAssertEqual(b.surveyURLs, [u[2], u[3]])
        XCTAssertNil(b.selection.pinned)
    }
}

@MainActor
final class TierSwapTests: XCTestCase {
    private let a = URL(filePath: "/tmp/photosort-test/A.jpg", directoryHint: .notDirectory)
    private let b = URL(filePath: "/tmp/photosort-test/B.jpg", directoryHint: .notDirectory)

    private func makeBrowser() -> (BrowserModel, UndoManager, VirtualCollectionStore, [VirtualCollection]) {
        let browser = BrowserModel()
        browser.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        browser.undoManager = um
        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(name: "Test", tiers: [.mustHave: [a], .nice: [b]])
        browser.collectionStore = store
        return (browser, um, store, created)
    }

    private func perform(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    func testStoreSwapExchangesTiers() {
        var (_, _, store, _) = makeBrowser()
        let result = store.swapTiers(a, b, inGroup: "Test")
        XCTAssertEqual(result?.tierOfA, .nice)
        XCTAssertEqual(result?.tierOfB, .mustHave)
        XCTAssertEqual(store.tier(of: a, inGroup: "Test"), .nice)
        XCTAssertEqual(store.tier(of: b, inGroup: "Test"), .mustHave)
        // Gleiche Stufe: nichts zu tauschen.
        var same = VirtualCollectionStore()
        _ = same.createCurationGroup(name: "G", tiers: [.nice: [a, b]])
        XCTAssertNil(same.swapTiers(a, b, inGroup: "G"))
    }

    func testSwapTiersUndoRedo() {
        let (browser, um, original, created) = makeBrowser()
        let must = created.first { $0.tier == .mustHave }!
        browser.activeSource = .collection(must.id)

        var swapped = false
        perform(um) { swapped = browser.ratings.swapTiers(a, b) }
        XCTAssertTrue(swapped)
        XCTAssertEqual(browser.collectionStore.tier(of: a, inGroup: "Test"), .nice)
        XCTAssertEqual(browser.collectionStore.tier(of: b, inGroup: "Test"), .mustHave)
        XCTAssertEqual(um.undoActionName, "Stufen tauschen")
        XCTAssertTrue(browser.canUndo)

        browser.undo()
        XCTAssertEqual(browser.collectionStore, original)
        XCTAssertEqual(um.redoActionName, "Stufen tauschen")

        browser.redo()
        XCTAssertEqual(browser.collectionStore.tier(of: a, inGroup: "Test"), .nice)
        XCTAssertEqual(browser.collectionStore.tier(of: b, inGroup: "Test"), .mustHave)

        browser.undo()
        XCTAssertEqual(browser.collectionStore, original)
        XCTAssertFalse(browser.canUndo)
    }

    func testSwapOutsidePhotobookCollectionDoesNothing() {
        let (browser, um, original, _) = makeBrowser()
        browser.activeSource = nil
        XCTAssertFalse(browser.ratings.swapTiers(a, b))
        XCTAssertEqual(browser.collectionStore, original)
        XCTAssertFalse(um.canUndo)
    }
}
