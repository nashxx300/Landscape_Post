import CoreImage
import XCTest
@testable import PhotoSortCore

/// Lichter-Regler: örtlich, gleich in Vorschau und Export, ohne Wirkung auf Bilder ohne Spielraum über Weiß.
final class QuickDevelopHighlightsTests: XCTestCase {
    func testRadiusScalesWithImage() {
        XCTAssertEqual(QuickDevelopRenderer.localRadius(CGRect(x: 0, y: 0, width: 3000, height: 2000)), 30)
        XCTAssertEqual(QuickDevelopRenderer.localRadius(CGRect(x: 0, y: 0, width: 100, height: 50)), 2)
        XCTAssertEqual(QuickDevelopRenderer.localRadius(CGRect(x: 0, y: 0, width: 50000, height: 1)), 100)
    }

    func testHeadroomRecoveryLeavesSDRAlone() {
        let sdr = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertTrue(QuickDevelopRenderer.recoverHeadroom(sdr, amount: 1) === sdr)
    }

    func testHighlightsDarkenBrightArea() {
        let ctx = CIContext()
        let img = CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.95)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        var s = QuickDevelopSettings()
        s.highlights = -1
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(QuickDevelopRenderer.apply(s, to: img), toBitmap: &px, rowBytes: 4,
                   bounds: CGRect(x: 32, y: 32, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        XCTAssertLessThan(px[0], 240)
    }
}
