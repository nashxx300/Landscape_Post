import XCTest
@testable import LandscapeCore

/// Zuschnitt-Geometrie (`CropRect`) und Speicherbudget.
final class CropTests: XCTestCase {
    func testRotationDefaultsToZero() {
        XCTAssertEqual(CropRect(x: 0, y: 0, width: 1, height: 1).rotation, 0)
    }

    func testCenter() {
        let c = CropRect(x: 0.2, y: 0.1, width: 0.4, height: 0.6)
        XCTAssertEqual(c.centerX, 0.4, accuracy: 1e-12)
        XCTAssertEqual(c.centerY, 0.4, accuracy: 1e-12)
    }

    func testLiesInsideUnrotated() {
        XCTAssertTrue(CropRect(x: 0, y: 0, width: 1, height: 1).liesInside(width: 600, height: 400))
        XCTAssertTrue(CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8).liesInside(width: 600, height: 400))
        XCTAssertFalse(CropRect(x: 0.1, y: 0.1, width: 0.95, height: 0.8).liesInside(width: 600, height: 400))
        XCTAssertFalse(CropRect(x: -0.1, y: 0, width: 0.5, height: 0.5).liesInside(width: 600, height: 400))
    }

    func testRotatedFullFrameDoesNotFit() {
        var c = CropRect(x: 0, y: 0, width: 1, height: 1)
        c.angle = 5
        XCTAssertFalse(c.liesInside(width: 600, height: 400))
        XCTAssertTrue(c.liesInside(width: 600, height: 400, scale: 0.8))
    }

    func testFittedKeepsValidCropUnchanged() {
        let c = CropRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        XCTAssertEqual(c.fitted(width: 600, height: 400), c)
    }

    func testFittedShrinksRotatedCropToInside() {
        var c = CropRect(x: 0, y: 0, width: 1, height: 1)
        c.angle = 4
        let f = c.fitted(width: 600, height: 400)
        XCTAssertTrue(f.liesInside(width: 600, height: 400))
        XCTAssertLessThan(f.width, 1)
        XCTAssertEqual(f.centerX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.centerY, 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.width / f.height, 1, accuracy: 1e-9, "Seitenverhältnis in normierten Werten bleibt")
        XCTAssertEqual(f.rotation, 4)
    }

    func testFittedGrowEnlargesToLimit() {
        var c = CropRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1)
        c.angle = 3
        let g = c.fitted(width: 600, height: 400, grow: true)
        XCTAssertGreaterThan(g.width, 0.1)
        XCTAssertTrue(g.liesInside(width: 600, height: 400))
        // Fast an der Grenze: 2 % größer passt nicht mehr.
        var bigger = CropRect(x: g.centerX - g.width * 0.51, y: g.centerY - g.height * 0.51,
                              width: g.width * 1.02, height: g.height * 1.02)
        bigger.angle = 3
        XCTAssertFalse(bigger.liesInside(width: 600, height: 400))
    }

    func testCenteredAspect() {
        // 1:1 aus 3:2: volle Höhe, 2/3 Breite.
        let sq = CropRect.centered(aspect: 1, baseAspect: 1.5)
        XCTAssertEqual(sq.width, 2.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(sq.height, 1, accuracy: 1e-12)
        XCTAssertEqual(sq.x, 1.0 / 6.0, accuracy: 1e-12)
        // 16:9 aus 3:2: volle Breite, niedriger.
        let w = CropRect.centered(aspect: 16.0 / 9, baseAspect: 1.5)
        XCTAssertEqual(w.width, 1, accuracy: 1e-12)
        XCTAssertEqual(w.height, 1.5 / (16.0 / 9), accuracy: 1e-12)
        // Gleiches Verhältnis = ganzes Bild.
        XCTAssertEqual(CropRect.centered(aspect: 1.5, baseAspect: 1.5), CropRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testCropCodableKeepsAngle() throws {
        var c = CropRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        c.angle = -2.5
        XCTAssertEqual(try JSONDecoder().decode(CropRect.self, from: JSONEncoder().encode(c)), c)
    }

    // MARK: Speicherbudget

    func testWorkSideBoundsAndMonotony() {
        for f in [1, 3, 5, 10, 40] {
            let s = MemoryBudget.workSide(frames: f)
            XCTAssertTrue((1600...4096).contains(s))
        }
        XCTAssertGreaterThanOrEqual(MemoryBudget.workSide(frames: 2), MemoryBudget.workSide(frames: 20))
        XCTAssertEqual(MemoryBudget.workSide(frames: 1000), 1600, "nie unter minSide")
        XCTAssertLessThanOrEqual(MemoryBudget.workSide(frames: 1, maxSide: 2048), 2048)
    }

    func testBudgetIsFractionOfPhysical() {
        XCTAssertEqual(MemoryBudget.bytes, MemoryBudget.physical / 10 * 4)
        XCTAssertGreaterThan(MemoryBudget.physical, 0)
    }
}
