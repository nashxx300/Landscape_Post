import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// „Bearbeiten mit“ im Raster: Stapel, Übernahme mit Bewertung. Nur Testordner, keine Nutzerdaten.
@MainActor
final class EditWithTests: XCTestCase {
    private func makeBrowser() -> BrowserModel {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        b.persistEditVariants = { _ in }
        b.ratings.writeRatings = { _ in }
        b.editVariants = EditVariantStore()
        return b
    }

    private func stub(_ path: String) -> PhotoInfo { Library.placeholder(for: URL(filePath: path, directoryHint: .notDirectory)) }

    func testVariantHiddenUntilStackOpened() {
        let b = makeBrowser()
        let a = stub("/tmp/ps-edit/Capture/A.CR3"), c = stub("/tmp/ps-edit/Capture/C.CR3"), v = stub("/tmp/ps-edit/Output/A_DxO.jpg")
        var store = EditVariantStore()
        store.links[v.url.path] = .init(original: a.url.path, editor: .rawDeveloper, added: Date())
        b.editVariants = store
        b.photos = [a, c, v]
        XCTAssertEqual(b.visiblePhotos.map(\.url), [a.url, c.url])
        XCTAssertEqual(b.variantStackCounts, [a.url: 2])
        b.toggleVariantStack(a.url)
        XCTAssertEqual(b.visiblePhotos.map(\.url), [a.url, v.url, c.url])
        XCTAssertEqual(b.variantEditorTitle(v.url), "RAW-Entwickler")
        b.selection.select(only: v.url)
        b.toggleVariantStack(v.url)
        XCTAssertEqual(b.visiblePhotos.map(\.url), [a.url, c.url])
        XCTAssertEqual(b.selection.focus, a.url, "Zuklappen springt aufs Original")
    }

    func testAddingVariantsLoadsThemWithTheOriginal() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ps-edit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appending(path: "Output"), withIntermediateDirectories: true)
        let v = dir.appending(path: "Output/A_DxO.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: v)
        let a = stub(dir.appending(path: "A.CR3").path)
        let gone = dir.appending(path: "Output/A_alt.jpg")
        let got = BrowserModel.addingVariants([a], [a.url.standardizedFileURL.path: [v, gone]])
        XCTAssertEqual(got.map { $0.url.lastPathComponent }, ["A.CR3", "A_DxO.jpg"])
        XCTAssertEqual(BrowserModel.addingVariants(got, [a.url.standardizedFileURL.path: [v]]).count, 2, "nicht doppelt")
    }

    func testAdoptCopiesRatingAndOffersToShow() {
        let b = makeBrowser()
        var written: [(Rating, URL)] = []
        b.ratings.writeRatings = { written += $0 }
        let a = stub("/tmp/ps-edit/Capture/A.CR3")
        b.photos = [a]
        b.ratingsByURL = [a.url: Rating(stars: 4, label: "Grün")]
        var store = EditVariantStore()
        store.begin(a.url, editor: .imageEditor, folders: [URL(filePath: "/tmp/ps-edit/Output")], at: Date().addingTimeInterval(-60))
        b.editVariants = store
        let v = URL(filePath: "/tmp/ps-edit/Output/A.jpg")
        b.adoptEditedVariants([.init(url: v, modified: Date().addingTimeInterval(-10)),
                               .init(url: URL(filePath: "/tmp/ps-edit/Output/B.jpg"), modified: Date().addingTimeInterval(-10))])
        XCTAssertEqual(b.editVariants.original(of: v)?.path, a.url.path)
        XCTAssertEqual(written.map(\.1), [v])
        XCTAssertEqual(written.first?.0, Rating(stars: 4, label: "Grün"))
        XCTAssertEqual(b.status, "A.jpg aus Bildeditor als Variante übernommen")
    }

    func testFileStillBeingWrittenWaits() {
        let b = makeBrowser()
        let a = stub("/tmp/ps-edit/Capture/A.CR3")
        var store = EditVariantStore()
        store.begin(a.url, editor: .rawDeveloper, folders: [URL(filePath: "/tmp/ps-edit/Output")], at: Date().addingTimeInterval(-60))
        b.editVariants = store
        b.adoptEditedVariants([.init(url: URL(filePath: "/tmp/ps-edit/Output/A_DxO.jpg"), modified: Date())])
        XCTAssertTrue(b.editVariants.links.isEmpty)
    }

    func testStartMessageNamesFolder() {
        XCTAssertTrue(BrowserModel.editStartedMessage(.rawDeveloper, count: 1, output: URL(filePath: "/S/Output"))
            .hasPrefix("Foto in RAW-Entwickler geöffnet. Dort in den Ordner „Output“ exportieren"))
    }
}

/// Projekt-Lupe (Doppelklick im Fotobuch): Pfeiltasten bleiben in den Projektfotos, auch wenn das Raster sich ändert.
@MainActor
final class ProjectLoupeOrderTests: XCTestCase {
    func testRatingChangeKeepsLoupeOrder() {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        b.ratings.writeRatings = { _ in }
        let lib = (1...3).map { Library.placeholder(for: URL(filePath: "/tmp/ps-loupe/L\($0).jpg", directoryHint: .notDirectory)) }
        b.photos = lib
        let project = (1...3).map { URL(filePath: "/tmp/ps-loupe/P\($0).jpg") }
        b.openProjectLoupe(at: project[0], in: project)
        b.ratingsByURL[lib[0].url] = Rating(stars: 5)   // löst Neuberechnung des Rasters aus
        b.selection.move(1)
        XCTAssertEqual(b.selection.focus, project[1])
        XCTAssertEqual(b.loupePhotos.map(\.url), project)
        b.closeProjectLoupe()
        XCTAssertEqual(b.selection.order, lib.map(\.url))
    }
}
