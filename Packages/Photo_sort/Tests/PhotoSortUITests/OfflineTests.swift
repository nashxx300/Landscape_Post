import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Projekte ohne angeschlossenes Laufwerk.
@MainActor
final class OfflineTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("OfflineUI-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: dir) }

    private func photo(_ name: String) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let url = dir.appendingPathComponent(name)
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        return url
    }

    private func browser(_ tiers: [CurationTier: [URL]]) -> BrowserModel {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        b.offline.previews = OfflinePreviews(directory: dir.appendingPathComponent("Vorschauen"))
        b.offline.metadata = PhotoMetadataCache(url: dir.appendingPathComponent("meta.plist"))
        b.offline.mounted = { [] }
        var store = VirtualCollectionStore()
        store.createCurationGroup(name: "Buch", tiers: tiers)
        b.collectionStore = store
        return b
    }

    private let away = URL(filePath: "/Volumes/Weg-Test/a.jpg", directoryHint: .notDirectory)

    func testToggleCreatesAndRemovesPreviews() async throws {
        let a = try photo("a.jpg"), c = try photo("c.jpg")
        let b = browser([.mustHave: [a], .rest: [c]])
        b.offline.setOffline(true, group: "Buch")
        await b.offline.waitForSync()
        XCTAssertEqual(b.offline.usage["Buch"]?.available, 2)
        XCTAssertEqual(b.offline.usage["Buch"]?.total, 2)
        XCTAssertNotNil(b.offline.metadata.lookup(path: a.path), "Datum und Sterne gehören dazu")

        b.offline.setOffline(false, group: "Buch")
        await b.offline.waitForSync()
        XCTAssertFalse(b.offline.previews.has(a))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    func testCacheFallsBackToPreviewButNotForFullResolution() async throws {
        let a = try photo("a.jpg")
        let cache = ThumbnailCache()
        cache.offline = OfflinePreviews(directory: dir.appendingPathComponent("Vorschauen"))
        _ = try cache.offline.update(a)
        try FileManager.default.removeItem(at: a)
        let small = await cache.load(a, size: 400), full = await cache.loadFullResolution(a)
        XCTAssertEqual(small?.width, 400)
        XCTAssertNil(full)
    }

    func testRatingWithoutVolumeIsRefused() {
        let b = browser([.mustHave: [away]])
        var written = 0
        b.ratings.writeRatings = { written += $0.count }
        b.ratings.setStars(5, for: [away])
        b.ratings.setColorLabel("Rot", for: [away])
        XCTAssertEqual(written, 0)
        XCTAssertNil(b.ratingsByURL[away])
        XCTAssertTrue(b.toasts.toasts.contains { $0.isError && $0.message.contains("Weg-Test") })
    }

    func testMovingBetweenTiersWorksWithoutVolume() {
        let b = browser([.mustHave: [away]])
        XCTAssertEqual(b.ratings.moveToTier(.nice, urls: [away], inGroup: "Buch"), 1)
        XCTAssertEqual(b.collectionStore.tier(of: away, inGroup: "Buch"), .nice)
    }

    func testRedistributeWithoutVolumeKeepsProject() async {
        let b = browser([.mustHave: [away]])
        b.collectionStore.setSettings(CurationGroupSettings(folders: [away.deletingLastPathComponent()], options: CurationOptions()), forGroup: "Buch")
        b.photobook.openProject("Buch")
        await b.photobook.waitForWork()
        b.photobook.redistribute()
        await b.photobook.waitForWork()
        XCTAssertNil(b.photobook.pendingTiers, "Ein leerer Vorschlag würde beim Übernehmen das Projekt leeren")
        XCTAssertEqual(b.photobook.tiers[.mustHave], [away])
        XCTAssertFalse(b.photobook.isAnalyzing)
        XCTAssertTrue(b.toasts.toasts.contains(where: \.isError))
    }

    func testExportWithoutVolumeIsRefused() throws {
        let b = browser([.mustHave: [try photo("a.jpg"), away]])
        b.exportPhotobook(group: "Buch")
        XCTAssertNil(b.curation.photobookExportPayload)
        XCTAssertTrue(b.toasts.toasts.contains(where: \.isError))
    }

    func testCollectionKeepsPhotosWithPreview() async throws {
        let a = try photo("a.jpg"), c = try photo("c.jpg")
        let b = browser([.mustHave: [a, c]])
        _ = try b.offline.previews.update(a)
        try FileManager.default.removeItem(at: a)
        try FileManager.default.removeItem(at: c)
        let id = try XCTUnwrap(b.collectionStore.collections(inGroup: "Buch").first?.id)
        b.activeSource = .collection(id)
        let stubs = [a, c].map { Library.placeholder(for: $0) }
        b.photos = stubs
        await b.enrichInBackground(stubs: stubs, source: .collection(id), onCard: false, pruneMissing: true)
        XCTAssertEqual(b.photos.map(\.url.lastPathComponent), ["a.jpg"])
    }

    func testToggleIsLockedWithoutVolumeAndNotUndone() async throws {
        let locked = browser([.mustHave: [away]])
        locked.offline.setOffline(true, group: "Buch")
        XCTAssertFalse(locked.offline.isOffline("Buch"))

        let a = try photo("a.jpg")
        let b = browser([.mustHave: [a]])
        let um = UndoManager()
        b.undoManager = um
        b.ratings.moveToTier(.nice, urls: [a], inGroup: "Buch")
        b.offline.setOffline(true, group: "Buch")
        await b.offline.waitForSync()
        um.undo()
        XCTAssertEqual(b.collectionStore.tier(of: a, inGroup: "Buch"), .mustHave)
        XCTAssertTrue(b.offline.isOffline("Buch"))
    }
}
