import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

final class ExportRecipeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() {
        suite = "ExportRecipeTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testStandardRecipeMatchesTodaysDefaults() {
        let o = PhotobookExportOptions(destinationFolder: URL(fileURLWithPath: "/"))
        let r = PhotobookExportRecipe.standard
        XCTAssertEqual(r.maxLongEdge, o.maxLongEdge)
        XCTAssertEqual(r.jpegQuality, o.jpegQuality)
        XCTAssertEqual(r.chronologicalNumbering, o.chronologicalNumbering)
        XCTAssertEqual(r.preferExternalOutput, o.preferExternalOutput)
        XCTAssertEqual(r.applyQuickDevelop, o.applyQuickDevelop)
        XCTAssertEqual(r.name, "Fotobuch (JPEG, sRGB, 3600 px)")
    }

    func testEmptyStoreOffersOnlyStandard() {
        let store = ExportRecipeStore(defaults: defaults)
        XCTAssertEqual(store.all(), [.standard])
        XCTAssertEqual(store.lastUsed(), .standard)
    }

    func testSaveLoadReplaceAndOrder() {
        let store = ExportRecipeStore(defaults: defaults)
        var web = PhotobookExportRecipe.standard
        web.name = "Web"; web.maxLongEdge = 2400; web.jpegQuality = 0.8
        XCTAssertTrue(store.save(web))
        var big = web
        big.name = "Großformat"; big.maxLongEdge = 4500
        XCTAssertTrue(store.save(big))
        // Neuer Store auf denselben Defaults liest dieselben Rezepte.
        let again = ExportRecipeStore(defaults: defaults)
        XCTAssertEqual(again.all().map(\.name), [PhotobookExportRecipe.standard.name, "Web", "Großformat"])
        XCTAssertEqual(again.all()[1].maxLongEdge, 2400)
        // Gleicher Name ersetzt.
        web.jpegQuality = 0.9
        XCTAssertTrue(again.save(web))
        XCTAssertEqual(again.userRecipes().count, 2)
        XCTAssertEqual(again.userRecipes().first { $0.name == "Web" }?.jpegQuality, 0.9)
    }

    func testStandardNameAndEmptyNameAreRejected() {
        let store = ExportRecipeStore(defaults: defaults)
        var r = PhotobookExportRecipe.standard
        XCTAssertFalse(store.save(r))
        r.name = "   "
        XCTAssertFalse(store.save(r))
        XCTAssertEqual(store.all(), [.standard])
    }

    func testDeleteAndLastUsed() {
        let store = ExportRecipeStore(defaults: defaults)
        var r = PhotobookExportRecipe.standard
        r.name = "Web"; r.maxLongEdge = 2400
        store.save(r)
        store.lastUsedName = "Web"
        XCTAssertEqual(store.lastUsed().maxLongEdge, 2400)
        store.delete(name: "Web")
        XCTAssertEqual(store.all(), [.standard])
        XCTAssertEqual(store.lastUsed(), .standard)
        // Standard lässt sich nicht löschen.
        store.delete(name: PhotobookExportRecipe.standard.name)
        XCTAssertEqual(store.all(), [.standard])
    }

    func testApplyKeepsDestination() {
        var o = PhotobookExportOptions(destinationFolder: URL(fileURLWithPath: "/Ziel"))
        var r = PhotobookExportRecipe.standard
        r.maxLongEdge = 2400; r.applyQuickDevelop = false
        r.apply(to: &o)
        XCTAssertEqual(o.maxLongEdge, 2400)
        XCTAssertFalse(o.applyQuickDevelop)
        XCTAssertEqual(o.destinationFolder.path, "/Ziel")
    }
}
