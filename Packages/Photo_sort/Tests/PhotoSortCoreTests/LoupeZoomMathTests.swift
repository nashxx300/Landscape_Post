import XCTest
@testable import PhotoSortCore

final class SpaceHandToolTests: XCTestCase {
    func testQuickReleaseIsTap() {
        var t = SpaceHandTool()
        t.press(at: 10)
        XCTAssertTrue(t.isHeld)
        XCTAssertEqual(t.release(at: 10.1), .tap)
        XCTAssertFalse(t.isHeld)
    }

    func testLongHoldIsHandEvenWithoutDrag() {
        var t = SpaceHandTool()
        t.press(at: 10)
        XCTAssertEqual(t.release(at: 10 + SpaceHandTool.tapThreshold + 0.01), .hand)
    }

    func testDragMakesItHandEvenWhenShort() {
        var t = SpaceHandTool()
        t.press(at: 10)
        t.noteDrag()
        XCTAssertEqual(t.release(at: 10.05), .hand)
    }

    func testAutoRepeatDoesNotRestartTimer() {
        var t = SpaceHandTool()
        t.press(at: 10)
        t.press(at: 10.2)   // Wiederholung der gehaltenen Taste
        XCTAssertEqual(t.release(at: 10.4), .hand)
    }

    func testReleaseWithoutPressAndDragWithoutPress() {
        var t = SpaceHandTool()
        t.noteDrag()
        XCTAssertNil(t.release(at: 1))
        t.press(at: 2)
        XCTAssertEqual(t.release(at: 2.1), .tap, "Ziehen ohne gehaltene Leertaste darf nicht vormerken")
    }

    func testStateIsResetAfterRelease() {
        var t = SpaceHandTool()
        t.press(at: 1); t.noteDrag(); _ = t.release(at: 1.1)
        t.press(at: 5)
        XCTAssertEqual(t.release(at: 5.1), .tap)
    }
}

final class LoupeZoomMathTests: XCTestCase {
    let viewport = CGSize(width: 1000, height: 600)
    let image = CGSize(width: 4000, height: 3000)   // eingepasst: 800 × 600, mittig

    func testSteppedScaleIsClamped() {
        XCTAssertEqual(LoupeZoomMath.steppedScale(1, zoomIn: false), 1)
        XCTAssertEqual(LoupeZoomMath.steppedScale(1, zoomIn: true), 1.4, accuracy: 1e-9)
        XCTAssertEqual(LoupeZoomMath.steppedScale(7, zoomIn: true), 8)
        XCTAssertEqual(LoupeZoomMath.steppedScale(1.2, zoomIn: false), 1)
    }

    func testFittedSize() {
        XCTAssertEqual(LoupeZoomMath.fittedSize(image: image, viewport: viewport), CGSize(width: 800, height: 600))
        XCTAssertEqual(LoupeZoomMath.fittedSize(image: .zero, viewport: viewport), .zero)
    }

    func testAnchorIsMouseOnImageAndCenterOutside() {
        // Maus bei (600, 300) → 100 pt rechts der Mitte, auf dem Bild.
        let on = LoupeZoomMath.anchor(hover: CGPoint(x: 600, y: 300), viewport: viewport, image: image, scale: 1, offset: .zero)
        XCTAssertEqual(on, CGPoint(x: 100, y: 0))
        // Maus im schwarzen Rand links (x = 50 → −450 von der Mitte; Bild reicht nur bis −400).
        let off = LoupeZoomMath.anchor(hover: CGPoint(x: 50, y: 300), viewport: viewport, image: image, scale: 1, offset: .zero)
        XCTAssertEqual(off, .zero)
        XCTAssertEqual(LoupeZoomMath.anchor(hover: nil, viewport: viewport, image: image, scale: 1, offset: .zero), .zero)
        // Gezoomt (2×) liegt derselbe Punkt wieder auf dem Bild.
        let zoomed = LoupeZoomMath.anchor(hover: CGPoint(x: 50, y: 300), viewport: viewport, image: image, scale: 2, offset: .zero)
        XCTAssertEqual(zoomed, CGPoint(x: -450, y: 0))
    }

    func testPointUnderMouseStaysFixed() {
        let anchor = CGPoint(x: 100, y: -50)
        let r = LoupeZoomMath.zoom(to: 2, from: 1, offset: .zero, anchor: anchor, viewport: viewport)
        XCTAssertEqual(r.scale, 2)
        // Bildpunkt unter dem Anker vorher: p − o/…; nachher muss derselbe Punkt wieder unter p liegen.
        let before = (anchor.x - 0) / 1
        let after = (anchor.x - r.offset.width) / r.scale
        XCTAssertEqual(before, after, accuracy: 1e-9)
        let beforeY = (anchor.y - 0) / 1
        let afterY = (anchor.y - r.offset.height) / r.scale
        XCTAssertEqual(beforeY, afterY, accuracy: 1e-9)
    }

    func testZoomAroundCenterKeepsOffsetZero() {
        let r = LoupeZoomMath.zoom(to: 3, from: 1, offset: .zero, anchor: .zero, viewport: viewport)
        XCTAssertEqual(r.offset, .zero)
    }

    func testOffsetIsClampedAtEdges() {
        // Anker ganz am Rand würde mehr verschieben, als das Bild hergibt.
        let r = LoupeZoomMath.zoom(to: 2, from: 1, offset: .zero, anchor: CGPoint(x: 500, y: 300), viewport: viewport)
        XCTAssertEqual(r.offset.width, -500, accuracy: 1e-9)   // max = 1000 · (2 − 1) / 2
        XCTAssertEqual(r.offset.height, -300, accuracy: 1e-9)
    }

    func testZoomBackToFitResetsOffset() {
        let r = LoupeZoomMath.zoom(to: 1, from: 2, offset: CGSize(width: -200, height: 40), anchor: .zero, viewport: viewport)
        XCTAssertEqual(r.scale, 1)
        XCTAssertEqual(r.offset, .zero)
    }
}
