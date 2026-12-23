import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

@MainActor
final class SelectionModelTests: XCTestCase {
    private func urls(_ n: Int) -> [URL] {
        (1...n).map { URL(filePath: "/tmp/photosort-test/IMG_\($0).jpg", directoryHint: .notDirectory) }
    }

    private func model(_ n: Int) -> (SelectionModel, [URL]) {
        let m = SelectionModel()
        let u = urls(n)
        m.order = u
        return (m, u)
    }

    func testClickSelectsOnly() {
        let (m, u) = model(5)
        m.click(u[1])
        m.click(u[3])
        XCTAssertEqual(m.selection, [u[3]])
        XCTAssertEqual(m.focus, u[3])
        XCTAssertEqual(m.anchor, u[3])
    }

    func testCommandClickToggles() {
        let (m, u) = model(5)
        m.click(u[0])
        m.click(u[2], modifiers: .command)
        XCTAssertEqual(m.selection, [u[0], u[2]])
        XCTAssertEqual(m.focus, u[2])
        m.click(u[0], modifiers: .command)
        XCTAssertEqual(m.selection, [u[2]])
    }

    func testShiftClickSelectsRangeFromAnchor() {
        let (m, u) = model(6)
        m.click(u[1])
        m.click(u[4], modifiers: .shift)
        XCTAssertEqual(m.selection, Set(u[1...4]))
        XCTAssertEqual(m.anchor, u[1])
        // Anker bleibt: zweiter ⇧-Klick ersetzt den Bereich
        m.click(u[0], modifiers: .shift)
        XCTAssertEqual(m.selection, Set(u[0...1]))
        XCTAssertEqual(m.focus, u[0])
    }

    func testTargetsFallBackToFocusAndKeepVisibleOrder() {
        let (m, u) = model(4)
        m.focus = u[2]
        XCTAssertEqual(m.targets, [u[2]])
        m.selection = [u[3], u[1]]
        XCTAssertEqual(m.targets, [u[1], u[3]])
    }

    func testMoveClampsAndSelectsFocus() {
        let (m, u) = model(3)
        m.move(1)
        XCTAssertEqual(m.focus, u[0])
        m.move(5)
        XCTAssertEqual(m.focus, u[2])
        XCTAssertEqual(m.selection, [u[2]])
    }

    func testFilterHidingFocusJumpsToNextVisibleNeighbour() {
        let (m, u) = model(6)
        m.click(u[2])
        let previous = m.order
        // Filter blendet u[2] und u[3] aus
        m.order = [u[0], u[1], u[4], u[5]]
        m.reconcile(previousOrder: previous)
        XCTAssertEqual(m.focus, u[4], "nächster sichtbarer Nachfolger, nicht der Anfang")
        XCTAssertEqual(m.selection, [u[4]])
    }

    func testFilterHidingFocusAtEndFallsBackToPredecessor() {
        let (m, u) = model(4)
        m.click(u[3])
        let previous = m.order
        m.order = [u[0], u[1]]
        m.reconcile(previousOrder: previous)
        XCTAssertEqual(m.focus, u[1])
    }

    func testFilterKeepsFocusWhenStillVisible() {
        let (m, u) = model(4)
        m.click(u[1])
        let previous = m.order
        m.order = [u[1], u[2]]
        m.reconcile(previousOrder: previous)
        XCTAssertEqual(m.focus, u[1])
    }

    func testFilterStateChangeMovesFocusOnBrowserModel() {
        let browser = BrowserModel()
        browser.persistCollections = { _ in }
        let infos = (1...4).map { Library.placeholder(for: URL(filePath: "/tmp/photosort-test/F_\($0).jpg", directoryHint: .notDirectory)) }
        browser.photos = infos
        browser.ratingsByURL = [
            infos[0].url: Rating(stars: 3), infos[1].url: Rating(stars: 1),
            infos[2].url: Rating(stars: 3), infos[3].url: Rating(stars: 3),
        ]
        browser.filter.starsFilter = IngestSettings.allStars
        let order = browser.selection.order
        XCTAssertEqual(order.count, 4)
        browser.selection.select(only: order[1])
        browser.filter.starsFilter = [3]
        XCTAssertEqual(browser.visiblePhotos.count, 3)
        XCTAssertNotNil(browser.selection.focus)
        XCTAssertTrue(browser.selection.order.contains(browser.selection.focus!))
        XCTAssertEqual(browser.selection.focus, browser.selection.order[1], "Nachfolger des ausgeblendeten Fotos")
    }
}

@MainActor
final class UndoRedoTests: XCTestCase {
    private func makeBrowser() -> (BrowserModel, UndoManager, VirtualCollectionStore, [VirtualCollection]) {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        let photo = URL(filePath: "/tmp/photosort-test/A.jpg", directoryHint: .notDirectory)
        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(name: "Test", tiers: [.mustHave: [photo]])
        b.collectionStore = store
        return (b, um, store, created)
    }

    private func perform(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    func testTierMoveUndoRedo() {
        let (b, um, original, created) = makeBrowser()
        let must = created.first { $0.tier == .mustHave }!
        let nice = created.first { $0.tier == .nice }!
        let photo = URL(filePath: "/tmp/photosort-test/A.jpg", directoryHint: .notDirectory)
        b.activeSource = .collection(must.id)

        perform(um) { b.ratings.moveTargetsToTier(.nice, targets: [photo]) }
        XCTAssertEqual(b.collectionStore.collection(id: nice.id)?.items.count, 1)
        XCTAssertEqual(b.collectionStore.collection(id: must.id)?.items.count, 0)
        XCTAssertTrue(b.canUndo)
        XCTAssertEqual(um.undoActionName, "1 Foto nach „Nice“ verschieben")
        XCTAssertTrue(b.undoMenuTitle.hasPrefix("Rückgängig: "))

        b.undo()
        XCTAssertEqual(b.collectionStore, original, "Undo stellt den Stand vor der Verschiebung her")
        XCTAssertTrue(b.canRedo)
        XCTAssertEqual(um.redoActionName, "1 Foto nach „Nice“ verschieben")

        b.redo()
        XCTAssertEqual(b.collectionStore.collection(id: nice.id)?.items.count, 1)
        XCTAssertEqual(b.collectionStore.collection(id: must.id)?.items.count, 0)

        b.undo()
        XCTAssertEqual(b.collectionStore, original)
    }

    /// Mehrere markierte Fotos per Drag & Drop auf eine andere Stufe: verschieben, nicht verdoppeln, mit ⌘Z.
    func testDropOnTierMovesSelectionAndUndoes() throws {
        let (b, um, _, _) = makeBrowser()
        let photos = (1...3).map { URL(filePath: "/tmp/photosort-test/D\($0).jpg", directoryHint: .notDirectory) }
        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(name: "Drop", tiers: [.rest: photos])
        b.collectionStore = store
        let rest = try XCTUnwrap(created.first { $0.tier == .rest }).id
        let additional = try XCTUnwrap(created.first { $0.tier == .additional }).id
        b.activeSource = .collection(rest)
        b.photos = try photos.map { try XCTUnwrap(PhotoInfo.stub($0)) }
        b.selection.selection = Set(photos)

        perform(um) { b.addPhotos([photos[1]], toCollection: additional) }   // gezogen wird ein Foto der Auswahl
        XCTAssertEqual(b.collectionStore.collection(id: additional)?.items.count, 3)
        XCTAssertEqual(b.collectionStore.collection(id: rest)?.items.count, 0)
        XCTAssertTrue(b.photos.isEmpty, "Verschobene Fotos verschwinden aus der geöffneten Stufe")

        b.undo()
        XCTAssertEqual(b.collectionStore, store)
        b.redo()
        XCTAssertEqual(b.collectionStore.collection(id: rest)?.items.count, 0)
    }

    /// Verschieben über den Inspektor: Das Foto verschwindet sofort aus der geöffneten Stufe, das nächste bekommt den Fokus.
    func testMoveToTierInGroupUpdatesOpenTier() throws {
        let (b, um, _, _) = makeBrowser()
        let photos = (1...3).map { URL(filePath: "/tmp/photosort-test/M\($0).jpg", directoryHint: .notDirectory) }
        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(name: "Insp", tiers: [.mustHave: photos])
        b.collectionStore = store
        let must = try XCTUnwrap(created.first { $0.tier == .mustHave }).id
        b.activeSource = .collection(must)
        b.photos = photos.map { Library.placeholder(for: $0) }
        b.selection.select(only: photos[1])

        perform(um) { b.ratings.moveToTier(.rest, urls: [photos[1]], inGroup: "Insp") }
        XCTAssertEqual(Set(b.photos.map(\.url)), [photos[0], photos[2]])
        XCTAssertFalse(b.visibleIDs.contains(photos[1].path))
        XCTAssertEqual(b.selection.focus, photos[2])

        // Im Fotobuch verschoben: erst beim Zurückkehren zu „Sichten“ aktualisieren.
        b.switchWorkspace(.photobook)
        perform(um) { b.ratings.moveToTier(.nice, urls: [photos[0]], inGroup: "Insp") }
        XCTAssertEqual(b.photos.count, 2)
        b.switchWorkspace(.library)
        XCTAssertEqual(b.photos.map(\.url), [photos[2]])
    }

    func testDropRepairsPhotoInTwoTiers() throws {
        let (b, um, _, _) = makeBrowser()
        let photo = URL(filePath: "/tmp/photosort-test/D1.jpg", directoryHint: .notDirectory)
        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(name: "Drop", tiers: [.rest: [photo], .additional: [photo]])
        b.collectionStore = store
        let rest = try XCTUnwrap(created.first { $0.tier == .rest }).id
        let additional = try XCTUnwrap(created.first { $0.tier == .additional }).id
        perform(um) { b.addPhotos([photo], toCollection: additional) }
        XCTAssertEqual(b.collectionStore.collection(id: rest)?.items.count, 0)
        XCTAssertEqual(b.collectionStore.collection(id: additional)?.items.count, 1)
    }

    func testCollectionChangeUndoRedo() {
        let (b, um, original, created) = makeBrowser()
        let must = created.first { $0.tier == .mustHave }!
        let photo = URL(filePath: "/tmp/photosort-test/A.jpg", directoryHint: .notDirectory)

        perform(um) { b.removePhotos([photo], fromCollection: must.id) }
        XCTAssertEqual(b.collectionStore.collection(id: must.id)?.items.count, 0)
        XCTAssertEqual(um.undoActionName, "1 Foto aus „\(must.name)“ entfernen")

        b.undo()
        XCTAssertEqual(b.collectionStore, original)
        b.redo()
        XCTAssertEqual(b.collectionStore.collection(id: must.id)?.items.count, 0)
        b.undo()
        XCTAssertEqual(b.collectionStore, original)
        XCTAssertFalse(b.canUndo)
    }
}

@MainActor
final class RatingUndoTests: XCTestCase {
    private func makeBrowser() -> (BrowserModel, UndoManager) {
        let b = BrowserModel()
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        b.ratings.writeRatings = { _ in }
        return (b, um)
    }

    private func perform(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    private let photo = URL(filePath: "/tmp/photosort-test/R1.jpg", directoryHint: .notDirectory)

    func testStarsUndoAndRedo() {
        let (b, um) = makeBrowser()
        b.ratingsByURL = [photo: Rating(stars: 2)]
        perform(um) { b.ratings.setStars(5, for: [photo], allowAutoAdvance: false) }
        XCTAssertEqual(b.ratingsByURL[photo]?.stars, 5)
        XCTAssertTrue(b.canUndo)

        b.undo()
        XCTAssertEqual(b.ratingsByURL[photo]?.stars, 2, "Undo stellt die alten Sterne wieder her")
        XCTAssertTrue(b.canRedo)

        b.redo()
        XCTAssertEqual(b.ratingsByURL[photo]?.stars, 5, "Redo setzt die neuen Sterne wieder")
    }

    func testLabelUndoRestoresPreviousLabel() {
        let (b, um) = makeBrowser()
        b.ratingsByURL = [photo: Rating(stars: 3, label: "Grün")]
        perform(um) { b.ratings.setColorLabel("Rot", for: [photo], allowAutoAdvance: false) }
        XCTAssertEqual(b.ratingsByURL[photo]?.label, "Rot")

        b.undo()
        XCTAssertEqual(b.ratingsByURL[photo]?.label, "Grün")
        XCTAssertEqual(b.ratingsByURL[photo]?.stars, 3)
    }

    /// Fotobuch: Der Ordner der Fotos ist nicht geöffnet, ihr Stand steht nur im Sidecar.
    func testRatingPhotoOutsideTheOpenFolderKeepsItsStoredValues() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "rating-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "A.jpg")
        try Data().write(to: url)
        try """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="5" xmp:Label="Grün"/></rdf:RDF></x:xmpmeta>
        """.write(to: Library.sidecarURL(for: url), atomically: true, encoding: .utf8)
        let (b, um) = makeBrowser()
        var written: [Rating] = []
        b.ratings.writeRatings = { written += $0.map(\.0) }
        perform(um) { b.ratings.setStars(3, for: [url], allowAutoAdvance: false) }
        XCTAssertEqual(written.last?.stars, 3)
        XCTAssertEqual(written.last?.label, "Grün", "Das Etikett darf beim Bewerten nicht verloren gehen")
        b.undo()
        XCTAssertEqual(written.last?.stars, 5, "Undo darf nicht 0 Sterne schreiben")
        XCTAssertEqual(written.last?.label, "Grün")
    }

    func testUndoAfterSwitchingFolderKeepsRedoValue() {
        let (b, um) = makeBrowser()
        var written: [Rating] = []
        b.ratings.writeRatings = { written += $0.map(\.0) }
        b.ratingsByURL = [photo: Rating(stars: 2)]
        perform(um) { b.ratings.setStars(5, for: [photo], allowAutoAdvance: false) }
        b.ratingsByURL = [:]   // anderer Ordner geöffnet
        b.undo()
        b.redo()
        XCTAssertEqual(written.map(\.stars), [5, 2, 5], "Redo darf nicht 0 Sterne schreiben")
        XCTAssertTrue(b.ratingsByURL.isEmpty, "Fremde Fotos gehören nicht in die Anzeige")
    }

    func testCardUndoDoesNotLeakIntoOtherSource() throws {
        let (b, um) = makeBrowser()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cards-\(UUID().uuidString)")
        var closed: [(String, [String: Int?])] = []
        b.ratings.writeCardRatings = { _ in }
        b.ratings.updateClosedCard = { closed.append(($0, $1)) }
        let info = try XCTUnwrap(PhotoInfo.stub(photo))
        b.photos = [info]
        b.cardRatings = CardRatings(id: "Karte", directory: dir)
        perform(um) { b.ratings.setStars(4, for: [photo], allowAutoAdvance: false) }
        XCTAssertEqual(b.cardRatings?.stars(info), 4)
        b.undo()
        XCTAssertNil(b.cardRatings?.stars(info), "Ohne früheren Eintrag gilt wieder die Kamera-Bewertung")
        b.redo()
        b.cardRatings = nil    // normaler Ordner geöffnet
        b.undo()
        XCTAssertNil(b.cardRatings, "Kartenbewertung darf nicht im Ordner landen")
        XCTAssertEqual(closed.first?.0, "Karte")
    }

    func testCardLabelUndo() throws {
        let (b, um) = makeBrowser()
        b.ratings.writeCardRatings = { _ in }
        b.photos = [try XCTUnwrap(PhotoInfo.stub(photo))]
        b.cardRatings = CardRatings(id: "Karte", directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        perform(um) { b.ratings.setColorLabel("Rot", for: [photo], allowAutoAdvance: false) }
        b.undo()
        XCTAssertNil(b.ratingsByURL[photo]?.label)
    }

    func testUndoNamesTheAction() {
        let (b, um) = makeBrowser()
        perform(um) { b.ratings.setStars(4, for: [photo], allowAutoAdvance: false) }
        XCTAssertEqual(um.undoActionName, "4 Sterne (1 Foto)")
        XCTAssertEqual(b.undoMenuTitle, "Rückgängig: 4 Sterne (1 Foto)")
    }
}

@MainActor
final class FilterSearchTests: XCTestCase {
    func testSearchMatchesPartOfFileNameIgnoringCase() throws {
        let f = FilterState()
        let photos = try ["IMG_0001.JPG", "IMG_0002.JPG", "Strand_01.jpg"].map {
            try XCTUnwrap(PhotoInfo.stub(URL(filePath: "/tmp/photosort-test/\($0)", directoryHint: .notDirectory)))
        }
        f.searchText = "strand"
        let names = f.visiblePhotos(from: photos, rating: { _ in Rating() }).map(\.fileName)
        XCTAssertEqual(names, ["Strand_01.jpg"])
        XCTAssertTrue(f.isFiltered)

        f.searchText = "img_000"
        XCTAssertEqual(f.visiblePhotos(from: photos, rating: { _ in Rating() }).count, 2)

        f.resetFilters()
        XCTAssertEqual(f.visiblePhotos(from: photos, rating: { _ in Rating() }).count, 3)
        XCTAssertFalse(f.isFiltered)
    }
}

@MainActor
final class SourceHistoryTests: XCTestCase {
    func testBackAndForwardWalkTheSourceHistory() {
        let b = BrowserModel()
        let a = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/A", directoryHint: .isDirectory))
        let c = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/C", directoryHint: .isDirectory))
        b.loadSource(a)
        b.selectSource(c)
        XCTAssertEqual(b.activeSource, c)
        XCTAssertTrue(b.canGoBackSource)
        XCTAssertFalse(b.canGoForwardSource)

        b.goBackSource()
        XCTAssertEqual(b.activeSource, a)
        XCTAssertTrue(b.canGoForwardSource)

        b.goForwardSource()
        XCTAssertEqual(b.activeSource, c)
    }

    func testNewSelectionClearsForwardHistory() {
        let b = BrowserModel()
        let a = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/A", directoryHint: .isDirectory))
        let c = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/C", directoryHint: .isDirectory))
        let d = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/D", directoryHint: .isDirectory))
        b.loadSource(a)
        b.selectSource(c)
        b.goBackSource()
        b.selectSource(d)
        XCTAssertFalse(b.canGoForwardSource, "Ein neues Ziel verwirft den Vorwärts-Verlauf")
    }

    func testHistoryBelongsToTheTab() {
        let b = BrowserModel()
        let a = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/A", directoryHint: .isDirectory))
        let c = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/C", directoryHint: .isDirectory))
        let d = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/D", directoryHint: .isDirectory))
        b.loadSource(a)
        b.selectSource(c)
        b.filter.searchText = "strand"
        let first = b.activeTabID
        b.openInNewTab(d)
        XCTAssertFalse(b.canGoBackSource, "Neuer Tab hat keinen fremden Verlauf")
        XCTAssertEqual(b.filter.searchText, "", "Suche gehört zum Tab")
        b.switchToTab(first)
        XCTAssertTrue(b.canGoBackSource)
        XCTAssertEqual(b.filter.searchText, "strand")
    }

    func testHistoryFollowsRenamedAndDropsTrashedFolder() {
        let b = BrowserModel()
        let a = URL(filePath: "/tmp/photosort-test/A", directoryHint: .isDirectory).standardizedFileURL
        let a2 = URL(filePath: "/tmp/photosort-test/A2", directoryHint: .isDirectory).standardizedFileURL
        b.loadSource(.folder(a))
        b.selectSource(.folder(URL(filePath: "/tmp/photosort-test/C", directoryHint: .isDirectory)))
        b.remapSourceHistory(from: a, to: a2)
        b.goBackSource()
        XCTAssertEqual(b.activeSource?.folderURL?.path, a2.path)
        b.goForwardSource()
        b.removeFromSourceHistory(folder: a2)
        XCTAssertFalse(b.canGoBackSource)
    }
}

final class ThumbGridLayoutTests: XCTestCase {
    /// Werte an einem echten `LazyVGrid` gemessen: 800 pt breit, Zellen 160×140, Abstand und Rand 12.
    private let layout = ThumbGridLayout(width: 800, cell: CGSize(width: 160, height: 140), spacing: 12, inset: 12, count: 7)

    func testFramesMatchCenteredGrid() {
        XCTAssertEqual(layout.columns, 4)
        XCTAssertEqual(layout.frame(0), CGRect(x: 62, y: 12, width: 160, height: 140))
        XCTAssertEqual(layout.frame(1).minX, 234)
        XCTAssertEqual(layout.frame(4), CGRect(x: 62, y: 164, width: 160, height: 140))
    }

    func testHits() {
        XCTAssertNil(layout.index(at: CGPoint(x: 30, y: 50)), "linker Rand ist leer")
        XCTAssertNil(layout.index(at: CGPoint(x: 100, y: 158)), "Lücke zwischen den Zeilen")
        XCTAssertEqual(layout.index(at: CGPoint(x: 240, y: 50)), 1)
        XCTAssertEqual(layout.indices(in: CGRect(x: 200, y: 100, width: 100, height: 100)), [0, 1, 4, 5])
        XCTAssertEqual(layout.indices(in: CGRect(x: 0, y: 400, width: 800, height: 100)), [])
    }
}

@MainActor
final class SidebarDoubleClickTests: XCTestCase {
    private let a = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/dk-a", directoryHint: .isDirectory).standardizedFileURL)
    private let c = LibrarySource.folder(URL(filePath: "/tmp/photosort-test/dk-c", directoryHint: .isDirectory).standardizedFileURL)

    private func browser(showing source: LibrarySource?) -> BrowserModel {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        if let source { b.selectSource(source) }
        return b
    }

    /// Reihenfolge wie in der Oberfläche: Klick, Klick, Doppelklick.
    private func doubleClick(_ b: BrowserModel, _ s: LibrarySource) {
        b.selectSourceFromSidebar(s)
        b.selectSourceFromSidebar(s)
        b.openInNewTabFromSidebar(s)
    }

    func testSingleClickStaysInCurrentTab() {
        let b = browser(showing: a)
        b.selectSourceFromSidebar(c)
        XCTAssertEqual(b.tabs.map(\.source), [c])
        XCTAssertTrue(b.canGoBackSource)
    }

    func testDoubleClickOpensAdditionalTabAndKeepsPreviousOne() {
        let b = browser(showing: a)
        let first = b.activeTabID
        doubleClick(b, c)
        XCTAssertEqual(b.tabs.map(\.source), [a, c])
        XCTAssertEqual(b.activeSource, c)
        XCTAssertNotEqual(b.activeTabID, first)
        b.switchToTab(first)
        XCTAssertEqual(b.activeSource, a)
        XCTAssertFalse(b.canGoBackSource, "Der erste Klick hinterlässt keine Spur im Verlauf")
    }

    func testLateSecondClickAfterDoubleClickChangesNothing() {
        let b = browser(showing: a)
        b.selectSourceFromSidebar(c)
        b.openInNewTabFromSidebar(c)
        b.selectSourceFromSidebar(c)
        XCTAssertEqual(b.tabs.map(\.source), [a, c])
        XCTAssertEqual(b.activeSource, c)
    }

    func testDoubleClickSwitchesToExistingTab() {
        let b = browser(showing: a)
        let first = b.activeTabID
        doubleClick(b, c)
        let second = b.activeTabID
        b.switchToTab(first)
        doubleClick(b, c)
        XCTAssertEqual(b.tabs.map(\.source), [a, c])
        XCTAssertEqual(b.activeTabID, second)
    }

    func testDoubleClickOnOpenSourceOrInEmptyTabAddsNoTab() {
        let b = browser(showing: a)
        doubleClick(b, a)
        XCTAssertEqual(b.tabs.map(\.source), [a])
        let empty = browser(showing: nil)
        doubleClick(empty, c)
        XCTAssertEqual(empty.tabs.map(\.source), [c])
    }

    func testSidebarOpensInLibraryAndKeepsCalendarDraft() {
        let b = browser(showing: a)
        b.startCalendarProject()
        b.selectSourceFromSidebar(a)
        XCTAssertEqual(b.workspace, .library, "auch wenn der Ordner schon offen war")
        XCTAssertTrue(b.photobook.hasProject)
        b.switchWorkspace(.photobook)
        b.openInNewTabFromSidebar(c)
        XCTAssertEqual(b.workspace, .library)
        XCTAssertEqual(b.activeSource, c)
        XCTAssertTrue(b.photobook.isCalendar)
    }

    func testTierKeysFollowSettings() {
        var s = ShortcutSettings()
        XCTAssertEqual(CurationTier.allCases.map { TierShortcutBar.key(for: $0, in: s) }, ["⌥1", "⌥2", "⌥3", "⌥4"])
        XCTAssertEqual(TierShortcutBar.key(.tierPromote, in: s), "⌥↑")
        s.setShortcut(.unassigned, for: .tierNice)
        XCTAssertNil(TierShortcutBar.key(for: .nice, in: s))
    }

    func testDeletingProjectCanBeUndone() {
        let b = browser(showing: nil)
        var store = VirtualCollectionStore()
        _ = store.createCurationGroup(name: "Reise", tiers: [.mustHave: [URL(filePath: "/tmp/a.jpg")], .rest: [URL(filePath: "/tmp/b.jpg")]])
        let free = store.create(name: "Frei")
        b.saveCollections(store)
        b.deleteProject("Reise")
        XCTAssertEqual(b.collectionStore.groupNames, [])
        XCTAssertEqual(b.toasts.toasts.last?.actionTitle, "Rückgängig")
        b.undo()
        XCTAssertEqual(b.collectionStore.groupNames, ["Reise"])
        XCTAssertEqual(b.collectionStore.collections(inGroup: "Reise").first { $0.tier == .mustHave }?.items.count, 1)
        b.deleteCollection(id: free.id)
        XCTAssertNil(b.collectionStore.collection(id: free.id))
        b.undo()
        XCTAssertNotNil(b.collectionStore.collection(id: free.id))
    }

    func testDeletedCalendarComesBackWithItsMonths() {
        let b = browser(showing: nil)
        var store = VirtualCollectionStore()
        _ = store.createCurationGroup(name: "Kalender", tiers: [.mustHave: [URL(filePath: "/tmp/a.jpg")]])
        var cal = CalendarSettings(year: 2026)
        cal.assignedSlots = ["/tmp/a.jpg": 3]
        store.setSettings(CurationGroupSettings(folders: [], options: CurationOptions(), calendar: cal), forGroup: "Kalender")
        b.saveCollections(store)
        b.deleteProject("Kalender")
        b.undo()
        XCTAssertEqual(b.collectionStore.settings(forGroup: "Kalender")?.calendar?.assignedSlots, ["/tmp/a.jpg": 3])
    }

    func testMenuKeyHintsFollowSettings() {
        let b = browser(showing: nil)
        b.shortcutSettings = ShortcutSettings()
        XCTAssertEqual(b.keyHint(.tierPromote), " (⌥↑)")
        b.shortcutSettings.setShortcut(.unassigned, for: .tierPromote)
        XCTAssertEqual(b.keyHint(.tierPromote), "")
    }

    func testNewProjectShowsItsSettingsEvenWithHiddenInspector() {
        let b = browser(showing: nil)
        b.showInspector = false
        b.startPhotobookProject()
        XCTAssertTrue(b.showInspector, "Quellen und „Analysieren“ stehen in der rechten Spalte")
        b.photobook.showsPhotoPanel = true
        b.startCalendarProject()
        XCTAssertFalse(b.photobook.showsPhotoPanel)
        XCTAssertEqual(Workspace.photobook.title, "Fotobuch & Kalender")
    }
}
