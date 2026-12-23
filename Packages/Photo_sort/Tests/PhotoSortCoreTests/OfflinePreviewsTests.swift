import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore

final class OfflinePreviewsTests: XCTestCase {
    private var dir: URL!
    private var previews: OfflinePreviews!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("Offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        previews = OfflinePreviews(directory: dir.appendingPathComponent("Vorschauen"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func photo(_ name: String, width: Int = 3000) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: width / 2, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let url = dir.appendingPathComponent(name)
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        return url
    }

    func testPreviewSurvivesMissingOriginal() throws {
        let a = try photo("a.jpg")
        XCTAssertEqual(try previews.update(a), .created)
        XCTAssertEqual(try previews.update(a), .current)
        try FileManager.default.removeItem(at: a)
        XCTAssertEqual(try previews.update(a), .unreachable)
        XCTAssertEqual(previews.image(for: a, maxPixel: 2400)?.width, 2400)
        XCTAssertEqual(previews.image(for: a, maxPixel: 400)?.width, 400)
        XCTAssertEqual(previews.usage(of: [a.standardizedFileURL.path, "/x/y.jpg"]).count, 1)
    }

    func testChangedOriginalIsRenewed() throws {
        let a = try photo("a.jpg")
        XCTAssertEqual(try previews.update(a), .created)
        _ = try photo("a.jpg", width: 1000)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: a.path)
        XCTAssertEqual(try previews.update(a), .created)
        XCTAssertEqual(previews.image(for: a, maxPixel: 2400)?.width, 1000)
    }

    func testUnreadableFile() throws {
        let bad = dir.appendingPathComponent("kaputt.jpg")
        try Data("x".utf8).write(to: bad)
        XCTAssertEqual(try previews.update(bad), .unreadable)
        XCTAssertFalse(previews.has(bad))
    }

    func testRemoveKeepsOthersAndForeignFiles() throws {
        let a = try photo("a.jpg"), b = try photo("b.jpg")
        _ = try previews.update(a)
        _ = try previews.update(b)
        let foreign = previews.directory.appendingPathComponent("fremd.jpg")
        try Data("x".utf8).write(to: foreign)
        previews.removeAll(except: [a.standardizedFileURL.path])
        XCTAssertTrue(previews.has(a))
        XCTAssertFalse(previews.has(b))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "Das Original bleibt")
    }

    func testFreeSpaceIsKnownBeforeFirstPreview() throws {
        let known = try XCTUnwrap(dir.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity)
        XCTAssertGreaterThan(try XCTUnwrap(previews.freeBytes), Int64(known) / 2)
    }

    func testVolumes() {
        XCTAssertEqual(Volumes.name(ofPath: "/Volumes/Lexar/x/a.jpg"), "Lexar")
        XCTAssertNil(Volumes.name(ofPath: "/Users/x/Volumes/a.jpg"))
        XCTAssertEqual(Volumes.missing(in: ["/Volumes/Lexar/a", "/Volumes/NAS/b", "/Users/c"], mounted: ["NAS"]), ["Lexar"])
        XCTAssertEqual(Volumes.missing(in: ["/Volumes/Gibt es nicht/a"], mounted: Volumes.mounted()), ["Gibt es nicht"])
        for v in Volumes.mounted() { XCTAssertTrue(FileManager.default.fileExists(atPath: "/Volumes/\(v)"), v) }
    }

    func testOfflineFlagFollowsProject() throws {
        var s = VirtualCollectionStore()
        s.createCurationGroup(name: "Buch", tiers: [:])
        s.setOffline(true, group: "Buch")
        XCTAssertTrue(s.renameGroup("Buch", to: "Reise"))
        XCTAssertTrue(s.isOffline(group: "Reise"))
        XCTAssertFalse(s.isOffline(group: "Buch"))
        XCTAssertEqual(try JSONDecoder().decode(VirtualCollectionStore.self, from: JSONEncoder().encode(s)), s)
        s.deleteGroup("Reise")
        XCTAssertNil(s.offlineGroups)
    }
}
