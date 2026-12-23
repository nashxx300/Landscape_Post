import CoreImage
import XCTest
@testable import LandscapeCore

/// RAW-Dateien, die macOS nicht (richtig) öffnet: verständliche Meldung statt eines falschen Bildes.
final class RawSupportTests: XCTestCase {
    func testPlaceholderOnlyForTinyImages() {
        // Gemessen: Panorama-DNG mit 21839 × 8525 Pixeln, macOS liefert 698 × 282.
        XCTAssertTrue(ImageLoader.isPlaceholder(native: CGSize(width: 698, height: 282), width: 21839, height: 8525))
        XCTAssertFalse(ImageLoader.isPlaceholder(native: CGSize(width: 18290, height: 8153), width: 18290, height: 8153))
        // Üblicher Rand am Sensor und halbe Auflösung (sRAW) sind in Ordnung.
        XCTAssertFalse(ImageLoader.isPlaceholder(native: CGSize(width: 5184, height: 3888), width: 5240, height: 3912))
        XCTAssertFalse(ImageLoader.isPlaceholder(native: CGSize(width: 2736, height: 1824), width: 5472, height: 3648))
    }

    func testUnreadableRawSaysUnsupported() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lp-\(UUID().uuidString).cr3")
        try Data(repeating: 7, count: 4096).write(to: u)
        defer { try? FileManager.default.removeItem(at: u) }
        XCTAssertThrowsError(try ImageLoader.loadCIImage(u)) {
            guard case LPError.rawUnsupported(u) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try Developer().decode(u, raw: DevelopSettings().rawParams, maxSide: 400)) {
            guard case LPError.rawUnsupported(u) = $0 else { return XCTFail("\($0)") }
        }
    }

    func testMissingFileIsNotReportedAsUnsupportedCamera() {
        let u = URL(fileURLWithPath: "/tmp/gibt-es-nicht-\(UUID().uuidString).nef")
        XCTAssertThrowsError(try ImageLoader.loadCIImage(u)) {
            guard case LPError.cannotLoad(u) = $0 else { return XCTFail("\($0)") }
        }
    }
}
