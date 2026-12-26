import simd
import XCTest
@testable import LandscapeCore

/// Drehung zweier Nachbaraufnahmen eines Panoramas aus Punktpaaren, darunter viele falsche.
final class PanoramaAlignerTests: XCTestCase {
    private let size = (1800, 1200)
    private let focal: Float = 900
    private let turn = simd_float3x3(simd_quatf(angle: 0.6, axis: simd_normalize(SIMD3<Float>(0.05, 1, 0.02))))

    /// 120 richtige Paare (auf 0,5 px genau) und 80 zufällige.
    private func pairs() -> ([SIMD2<Float>], [SIMD2<Float>]) {
        var rng = PanoramaAligner.SeededGenerator(state: 7)
        var a: [SIMD2<Float>] = [], b: [SIMD2<Float>] = []
        func point() -> SIMD2<Float> { SIMD2(.random(in: 0...1800, using: &rng), .random(in: 0...1200, using: &rng)) }
        while a.count < 120 {
            let q = point(), r = turn * PanoramaAligner.ray(q.x, q.y, size.0, size.1, focal)
            guard r.z > 0.2 else { continue }
            let p = SIMD2(focal * r.x / r.z + 900, focal * r.y / r.z + 600)
            guard (0...1800).contains(p.x), (0...1200).contains(p.y) else { continue }
            a.append(p + SIMD2(.random(in: -0.5...0.5, using: &rng), .random(in: -0.5...0.5, using: &rng)))
            b.append(q)
        }
        for _ in 0..<80 { a.append(point()); b.append(point()) }
        return (a, b)
    }

    func testFindsTheRotationDespiteWrongPairs() throws {
        let (a, b) = pairs()
        let (R, count, error) = try XCTUnwrap(PanoramaAligner.ransacRotation(a, b, size: size, f: focal))
        XCTAssertLessThan(PanoramaAligner.angle(R, turn), 0.05)
        XCTAssertGreaterThanOrEqual(count, 118)
        XCTAssertLessThan(error, 1)
    }

    /// Wer dieselbe Reihe neu aufbaut, bekommt dasselbe Bild (vorher jedes Mal ein etwas anderes).
    func testSameSeriesGivesTheSameRotation() throws {
        let (a, b) = pairs()
        let first = try XCTUnwrap(PanoramaAligner.ransacRotation(a, b, size: size, f: focal))
        for _ in 0..<20 {
            let again = try XCTUnwrap(PanoramaAligner.ransacRotation(a, b, size: size, f: focal))
            XCTAssertEqual(again.0, first.0)
            XCTAssertEqual(again.1, first.1)
        }
    }
}
