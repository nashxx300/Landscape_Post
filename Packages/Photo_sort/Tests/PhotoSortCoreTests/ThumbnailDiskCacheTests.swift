import CoreGraphics
import Foundation
import PhotoSortCore
import XCTest

final class ThumbnailDiskCacheTests: XCTestCase {
    private func makeTestImage(width: Int = 64, height: Int = 48) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    func testStoreLoadAndInvalidationOnFileChange() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("thumbcache-\(UUID().uuidString)")
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let src = tmp.appendingPathComponent("photo.nef")
        try Data("v1".utf8).write(to: src)

        let cache = ThumbnailDiskCache(directory: cacheDir)
        XCTAssertNil(cache.load(for: src, maxPixel: 400))

        let img = makeTestImage(width: 80, height: 60)
        cache.storeSync(img, for: src, maxPixel: 400)

        let loaded = cache.load(for: src, maxPixel: 400)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.width, 80)
        XCTAssertEqual(loaded?.height, 60)
        // Andere Zielgröße ist ein eigener Schlüssel.
        XCTAssertNil(cache.load(for: src, maxPixel: 800))

        // Änderung der Quelldatei (Größe) invalidiert den Cache-Eintrag automatisch.
        try Data("v2-longer-content".utf8).write(to: src)
        XCTAssertNil(cache.load(for: src, maxPixel: 400))
    }
}
