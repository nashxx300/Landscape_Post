import XCTest
import CoreGraphics
@testable import PhotoSortCore

final class DesignLogicTests: XCTestCase {
    func testMixedValue() {
        XCTAssertEqual(MixedValue<Int>([]), .none)
        XCTAssertEqual(MixedValue([3]), .uniform(3))
        XCTAssertEqual(MixedValue([3, 3, 3]).uniformValue, 3)
        XCTAssertEqual(MixedValue([3, 3, 4]), .mixed)
        XCTAssertTrue(MixedValue([1, 2]).isMixed)
        XCTAssertEqual(MixedValue<String?>([nil, nil]), .uniform(nil))
        XCTAssertEqual(MixedValue<String?>([nil, "Rot"]), .mixed)
    }

    func testTierFill() {
        XCTAssertEqual(TierFillState.state(count: 5, target: 10), .under)
        XCTAssertEqual(TierFillState.state(count: 10, target: 10), .met)
        XCTAssertEqual(TierFillState.state(count: 11, target: 10), .over)
        XCTAssertEqual(TierFillState.state(count: 5, target: nil), .under)
        XCTAssertEqual(TierFillState.fraction(count: 5, target: 10), 0.5)
        XCTAssertEqual(TierFillState.fraction(count: 50, target: 10), 1)
        XCTAssertEqual(TierFillState.fraction(count: 5, target: 0), 0)
    }

    private func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, size: Int = 32) -> CGImage {
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for i in 0..<(size * size) { px[i * 4] = r; px[i * 4 + 1] = g; px[i * 4 + 2] = b }
        let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    func testHistogramSolidColor() async throws {
        let r = await HistogramData.compute(from: solid(255, 0, 128))
        let h = try XCTUnwrap(r)
        XCTAssertEqual(h.red.count, 256)
        XCTAssertEqual(h.red[255], 1, accuracy: 0.001)
        XCTAssertEqual(h.green[0], 1, accuracy: 0.001)
        XCTAssertEqual(h.blue[128], 1, accuracy: 0.001)
        XCTAssertEqual(h.red[0], 0)
        XCTAssertTrue(h.hasHighlightClipping)
        XCTAssertTrue(h.hasShadowClipping)
        XCTAssertEqual(h.clippedHighlights, 1.0 / 3, accuracy: 0.001)
    }

    func testHistogramMidGrayNoClipping() async throws {
        let r = await HistogramData.compute(from: solid(100, 100, 100))
        let h = try XCTUnwrap(r)
        XCTAssertFalse(h.hasHighlightClipping)
        XCTAssertFalse(h.hasShadowClipping)
        XCTAssertEqual(h.luma[100], 1, accuracy: 0.001)
    }

    func testHistogramDownscalesLargeImage() async throws {
        let r = await HistogramData.compute(from: solid(10, 20, 30, size: 600), maxDimension: 64)
        let h = try XCTUnwrap(r)
        XCTAssertEqual(h.red[10], 1, accuracy: 0.001)
    }
}
