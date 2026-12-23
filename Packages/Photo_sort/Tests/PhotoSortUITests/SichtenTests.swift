import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// M3 „Sichten“: Zellmodell, Dichte, Inspektor-Ableitungen, Seitenleisten-Logik, ⌥⏎ im Fotobuch-Arbeitsbereich.
@MainActor
final class SichtenTests: XCTestCase {
    private func url(_ n: Int) -> URL {
        URL(filePath: "/tmp/photosort-test/S_\(n).jpg", directoryHint: .notDirectory)
    }

    private func photo(_ n: Int) -> PhotoInfo { Library.placeholder(for: url(n)) }

    // MARK: Zellmodell

    func testCellModelDerivesRatingLabelAndFlags() {
        let m = ThumbCellModel.make(photo: photo(1), rating: Rating(stars: 4, label: "Grün"),
                                    inCollection: true, hasDevelop: true, isImported: false,
                                    density: .standard, pixels: 320)
        XCTAssertEqual(m.rating, 4)
        XCTAssertEqual(m.label, "Grün")
        XCTAssertEqual(m.flags, [.inCollection, .developed])
        XCTAssertFalse(m.isRejected)
        XCTAssertEqual(m.title, "S_1.jpg")
        XCTAssertEqual(m.image, .file(url(1), pixels: 320))
        XCTAssertNil(m.exifText, "Belichtungszeile nur bei „Ausführlich“")
    }

    func testCellModelRejectedAndTierAndStack() {
        let m = ThumbCellModel.make(photo: photo(2), rating: Rating(stars: -1), inCollection: false,
                                    hasDevelop: false, isImported: true, density: .detailed, pixels: 160,
                                    folderLabel: "Reise", tier: .nice, stackCount: 3)
        XCTAssertTrue(m.isRejected)
        XCTAssertEqual(m.tier, .nice)
        XCTAssertEqual(m.stackCount, 3)
        XCTAssertEqual(m.source, "Reise")
        XCTAssertEqual(m.flags, [.imported])
        XCTAssertNotNil(m.exifText)
    }

    func testEqualModelsAreEqualSoCellsSkipRedraw() {
        let a = ThumbCellModel.make(photo: photo(1), rating: Rating(stars: 2), inCollection: false,
                                    hasDevelop: false, isImported: false, density: .standard, pixels: 320)
        var b = a
        XCTAssertEqual(a, b)
        b.rating = 3
        XCTAssertNotEqual(a, b)
    }

    func testBandCellModelCarriesTierAndStackSize() {
        let m = PhotobookBandCell.model(url: url(1), tier: .mustHave, stars: 5, label: nil, hiddenCount: 4)
        XCTAssertEqual(m.tier, .mustHave)
        XCTAssertEqual(m.stackCount, 5)
        XCTAssertEqual(m.rating, 5)
        XCTAssertEqual(PhotobookBandCell.model(url: url(1), tier: .rest, stars: 0, label: nil, hiddenCount: 0).stackCount, 1)
    }

    // MARK: Dichte

    func testDensityCycleOrder() {
        XCTAssertEqual(ThumbDensity.imageOnly.next, .standard)
        XCTAssertEqual(ThumbDensity.standard.next, .detailed)
        XCTAssertEqual(ThumbDensity.detailed.next, .imageOnly)
    }

    func testBrowserCycleDensityAndRoute() {
        let b = BrowserModel()
        XCTAssertEqual(b.thumbDensity, .standard)
        b.cycleDensity()
        XCTAssertEqual(b.thumbDensity, .detailed)
        b.cycleDensity(); b.cycleDensity()
        XCTAssertEqual(b.thumbDensity, .standard)
        // J ist im Raster belegt.
        let ctx = KeyContext(workspace: .sichten, view: .raster)
        XCTAssertEqual(KeyRouter(settings: ShortcutSettings()).route(key: "j", baseCharacters: "", modifiers: [], context: ctx),
                       .cycleDensity)
    }

    func testCellHeightGrowsWithDensity() {
        let w: CGFloat = 160
        XCTAssertLessThan(ThumbCell.height(forWidth: w, density: .imageOnly), ThumbCell.height(forWidth: w, density: .standard))
        XCTAssertLessThan(ThumbCell.height(forWidth: w, density: .standard), ThumbCell.height(forWidth: w, density: .detailed))
    }

    // MARK: Inspektor

    func testSummaryUniformMixedAndNone() {
        let none = InspectorLogic.summary(ratings: [], tiers: [])
        XCTAssertEqual(none.stars, .none)

        let uniform = InspectorLogic.summary(ratings: [Rating(stars: 3), Rating(stars: 3)], tiers: [.nice, .nice])
        XCTAssertEqual(uniform.stars, .uniform(3))
        XCTAssertEqual(uniform.tier.uniformValue ?? nil, .nice)

        let mixed = InspectorLogic.summary(
            ratings: [Rating(stars: 3, label: "Rot"), Rating(stars: 4, label: "Rot"), Rating(stars: 3, label: nil)],
            tiers: [.nice, .rest, nil])
        XCTAssertTrue(mixed.stars.isMixed)
        XCTAssertTrue(mixed.label.isMixed)
        XCTAssertTrue(mixed.tier.isMixed)
    }

    func testSummaryDistinguishesNoLabelFromMixed() {
        let s = InspectorLogic.summary(ratings: [Rating(stars: 1), Rating(stars: 1)], tiers: [nil, nil])
        XCTAssertFalse(s.label.isMixed)
        XCTAssertEqual(s.label, .uniform(nil))
    }

    func testProjectGroupPrefersActiveThenUniqueMembership() {
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "A", tiers: [.mustHave: [url(1)], .nice: [url(2)]])
        store.createCurationGroup(name: "B", tiers: [.mustHave: [url(2)]])
        XCTAssertEqual(InspectorLogic.projectGroup(for: [url(1)], active: nil, store: store), "A")
        XCTAssertNil(InspectorLogic.projectGroup(for: [url(2)], active: nil, store: store), "in zwei Projekten: mehrdeutig")
        XCTAssertEqual(InspectorLogic.projectGroup(for: [url(2)], active: "B", store: store), "B")
        XCTAssertNil(InspectorLogic.projectGroup(for: [url(9)], active: nil, store: store))
        let idx = InspectorLogic.tierIndex(group: "A", store: store)
        XCTAssertEqual(idx[url(1).standardizedFileURL.path], .mustHave)
        XCTAssertEqual(idx[url(2).standardizedFileURL.path], .nice)
    }

    func testInfoRowsSkipMissingValues() {
        var p = photo(1)
        p.camera = "Kamera A"
        p.fNumber = 2.8
        p.exposureTime = 1.0 / 250
        p.iso = 100
        p.width = 6000; p.height = 4000
        let rows = InspectorLogic.infoRows(for: p, fileSize: 12_000_000)
        XCTAssertEqual(rows.first?.value, "S_1.jpg")
        XCTAssertTrue(rows.contains { $0.label == "Kamera" && $0.value == "Kamera A" })
        XCTAssertFalse(rows.contains { $0.label == "Objektiv" })
        XCTAssertEqual(rows.first { $0.label == "Belichtung" }?.value, "1/250 s · f/2,8 · ISO 100")
        XCTAssertTrue(rows.contains { $0.label == "Größe" && $0.value.contains("24,0 MP") })
        XCTAssertTrue(rows.contains { $0.label == "Dateigröße" })
    }

    func testHistogramLoaderComputesAsyncAndIgnoresStaleResults() async {
        let loader = InspectorInfoLoader()
        loader.loadImage = { _ in nil }
        loader.show(url(1))
        XCTAssertNil(loader.histogram, "bis zum Ergebnis Skeleton")
        for _ in 0..<50 where loader.histogram == nil { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(loader.histogram, "nicht lesbares Bild liefert leeres Histogramm statt Dauer-Skeleton")
        loader.show(nil)
        XCTAssertNil(loader.histogram)
    }

    // MARK: Seitenleiste

    func testSidebarTargetsAndOrder() {
        var o = CurationOptions()
        o.mustHaveCount = 30; o.niceCount = 60; o.additionalCount = 90
        let settings = CurationGroupSettings(folders: [], options: o)
        XCTAssertEqual(SidebarProjectLogic.target(for: .mustHave, in: settings), 30)
        XCTAssertEqual(SidebarProjectLogic.target(for: .additional, in: settings), 90)
        XCTAssertNil(SidebarProjectLogic.target(for: .rest, in: settings))
        XCTAssertNil(SidebarProjectLogic.target(for: .nice, in: nil))

        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "G", tiers: [.rest: [url(3)], .mustHave: [url(1), url(2)]])
        let cols = SidebarProjectLogic.ordered(store.collections(inGroup: "G"))
        XCTAssertEqual(cols.first?.tier, .mustHave)
        XCTAssertEqual(cols.last?.tier, .rest)
        XCTAssertEqual(SidebarProjectLogic.total(cols), 3)
    }

    // MARK: ⌥⏎ im Fotobuch-Arbeitsbereich

    private func photobookBrowser() -> (BrowserModel, UndoManager) {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "Reise", tiers: [.mustHave: [url(1)], .nice: [url(2)]])
        b.collectionStore = store
        return (b, um)
    }

    func testActiveGroupComesFromOpenProjectInPhotobookWorkspace() {
        let (b, _) = photobookBrowser()
        XCTAssertNil(b.ratings.activePhotobookGroup)
        b.photobook.openProject("Reise")
        XCTAssertNil(b.ratings.activePhotobookGroup, "im Arbeitsbereich Sichten weiter nur über die aktive Sammlung")
        b.workspace = .photobook
        XCTAssertEqual(b.ratings.activePhotobookGroup, "Reise")
    }

    func testSwapTiersWorksInPhotobookWorkspaceAndUndoes() {
        let (b, um) = photobookBrowser()
        let original = b.collectionStore
        b.photobook.openProject("Reise")
        b.workspace = .photobook
        b.selection.order = [url(1), url(2)]
        b.selection.click(url(1))
        b.selection.click(url(2), modifiers: .command)

        um.beginUndoGrouping()
        XCTAssertTrue(b.swapSelectedTiers())
        um.endUndoGrouping()
        XCTAssertEqual(b.collectionStore.tier(of: url(1), inGroup: "Reise"), .nice)
        XCTAssertEqual(b.collectionStore.tier(of: url(2), inGroup: "Reise"), .mustHave)
        XCTAssertEqual(um.undoActionName, "Stufen tauschen")
        b.undo()
        XCTAssertEqual(b.collectionStore, original)
    }

    func testSwapNeedsExactlyTwoPhotos() {
        let (b, um) = photobookBrowser()
        b.photobook.openProject("Reise")
        b.workspace = .photobook
        b.selection.order = [url(1), url(2)]
        b.selection.click(url(1))
        XCTAssertFalse(b.swapSelectedTiers())
        XCTAssertFalse(um.canUndo)
    }

    func testSwapScopeIncludesGridInPhotobookWorkspace() {
        let ctx = KeyContext(workspace: .fotobuch, view: .raster, isPhotobookCollection: true)
        let action = KeyRouter(settings: ShortcutSettings())
            .route(key: KeyToken.return, baseCharacters: "", modifiers: [.option], context: ctx)
        XCTAssertEqual(action, .swapCompareTiers)
    }
}
