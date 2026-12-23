import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore

final class ThumbnailSharpnessTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("Scharf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    /// JPEG mit eingebetteter Mini-Vorschau  mit kleinerer Vorschau.
    private func makeJPEG(_ w: Int, _ h: Int) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        let url = dir.appendingPathComponent("\(w)x\(h).jpg")
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, try XCTUnwrap(ctx.makeImage()), [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        return url
    }

    func testSmallEmbeddedPreviewIsNotStretched() throws {
        let url = try makeJPEG(2048, 1365)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let embedded = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceThumbnailMaxPixelSize: 2400,
        ] as CFDictionary))
        XCTAssertLessThan(embedded.width, 400, "Die Testdatei braucht eine kleine eingebettete Vorschau")
        XCTAssertFalse(Thumbnail.isLargeEnough(embedded, for: src, maxPixel: 400))

        XCTAssertEqual(Thumbnail.make(url, maxPixel: 400)?.width, 400)
        XCTAssertEqual(Thumbnail.make(url, maxPixel: 1400)?.width, 1400)
        XCTAssertEqual(Thumbnail.make(url, maxPixel: 2400)?.width, 2048, "Nicht größer als das Original")
        XCTAssertEqual(PhotoAnalyzer.analyze(url: url, includeFaces: false, includeFeaturePrint: false).analyzedPixels, 360)
    }

    func testOldAnalysisOfJPEGIsRepeated() async throws {
        let url = try makeJPEG(1200, 800)
        let cache = PhotoAnalysisCache(url: dir.appendingPathComponent("cache.plist"))
        cache.set(PhotoAnalysisMetrics(sharpness: 0.123, cachedDateIsEXIF: false), for: url)
        _ = await PhotoAnalyzer.analyzeBatch(urls: [url], includeFaces: false, includeFeaturePrint: false, cache: cache)
        XCTAssertEqual(cache.get(for: url)?.analyzedPixels, 360)
    }

    func testSessionPerDay() throws {
        let card = dir.appendingPathComponent("Karte"), out = dir.appendingPathComponent("Ziel")
        try FileManager.default.createDirectory(at: card, withIntermediateDirectories: true)
        for (i, day) in [1_790_000_000.0, 1_790_200_000].enumerated() {
            let f = card.appendingPathComponent("\(i).jpg")
            try FileManager.default.moveItem(at: makeJPEG(300 + i, 200), to: f)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: day)], ofItemAtPath: f.path)
        }
        var o = SessionImport.Options()
        func roots() -> Int { SessionImport.plan(source: card, newSessionIn: out, sessionName: "{datesortdash}_X", options: o).newSessionRoots.count }
        XCTAssertEqual(roots(), 2)
        o.sessionPerDay = false
        XCTAssertEqual(roots(), 1)
    }

    func testExistingSettingsKeepSessionPerDay() throws {
        XCTAssertFalse(IngestSettings().sessionPerDay)
        XCTAssertTrue(try JSONDecoder().decode(IngestSettings.self, from: Data(#"{"seqn":"0042"}"#.utf8)).sessionPerDay)
        let new = try JSONDecoder().decode(IngestSettings.self, from: JSONEncoder().encode(IngestSettings()))
        XCTAssertFalse(new.sessionPerDay)
    }
}
