import Metal
import XCTest
@testable import LandscapeCore

/// Rechenart 3: „Tiefen“ richtet sich bei Gegenlicht nach dem Schwarz des Bildes.
final class ShadowBlackTests: XCTestCase {
    private typealias C = SIMD3<Float>
    private let ctx = MetalContext.shared, dev = Developer()
    private let width = 256, height = 128

    /// Oben ein Verlauf von t = `low` bis 1, darunter der Vordergrund (ab Zeile 48) mit t = `ground`.
    private func scene(low: Float, ground: Float, blackRows: Int = 0) -> [C] {
        (0..<width * height).map { i in
            let x = i % width, y = i / width
            if y >= height - blackRows { return C(repeating: 0) }
            let t = y < 48 ? low + (1 - low) * Float(x) / Float(width - 1) : ground
            return C(repeating: 0.18 * pow(2, t))
        }
    }

    /// Verlaufszeile des entwickelten Bildes als t.
    private func ramp(_ px: [C], shadows: Double, process: Int) -> [Float] {
        let src = ctx.makeTexture(width, height, .rgba32Float, storage: .shared)
        let data = px.map { SIMD4($0.x, $0.y, $0.z, 1) }
        src.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data,
                    bytesPerRow: width * 16)
        var s = DevelopSettings()
        s.process = process
        s.shadows = shadows
        let out = ctx.makeTexture(width, height, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        dev.develop(dev.prepare(src, scale: 1, process: process, cb), s, into: out, cb)
        cb.commit(); cb.waitUntilCompleted()
        var row = [SIMD4<Float>](repeating: .zero, count: width)
        out.getBytes(&row, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 20, width, 1), mipmapLevel: 0)
        return row.map { log2(max($0.y, 1e-9) / 0.18) }
    }

    func testBacklightOpensForegroundNotClouds() {
        let px = scene(low: -9.5, ground: -9)
        let flat = ramp(px, shadows: 0, process: 3)
        let old = ramp(px, shadows: 100, process: 2), new = ramp(px, shadows: 100, process: 3)
        func column(_ t: Float) -> Int { Int((t + 9.5) / 10.5 * Float(width - 1)) }
        XCTAssertGreaterThan(new[column(-9)] - flat[column(-9)], old[column(-9)] - flat[column(-9)] + 1)
        XCTAssertLessThan(new[column(-2)] - flat[column(-2)], 0.5 * (old[column(-2)] - flat[column(-2)]))
        for x in 1..<width { XCTAssertGreaterThan(new[x], new[x - 1], "monoton bei \(x)") }
    }

    func testNormalRangeAndNegativeStayAsBefore() {
        for (px, values) in [(scene(low: -5, ground: -4), [100.0, -100]), (scene(low: -9.5, ground: -9), [-100]),
                             // Ein schwarzer Rahmen macht aus einem normalen Bild kein Gegenlicht.
                             (scene(low: -5, ground: -4, blackRows: 12), [100])] {
            for v in values {
                let a = ramp(px, shadows: v, process: 2), b = ramp(px, shadows: v, process: 3)
                for x in 0..<width { XCTAssertEqual(a[x], b[x], accuracy: 0.01) }
            }
        }
    }

    /// Ähnliche Bilder, ähnliche Wirkung: kein Sprung, wenn das Schwarz langsam tiefer wird.
    func testEffectIsContinuousInBlackPoint() {
        var last: Float?
        for ground in stride(from: Float(-5), through: -9.8, by: -0.2) {
            let lifted = ramp(scene(low: -5, ground: ground), shadows: 100, process: 3)[0]
            if let last { XCTAssertEqual(lifted, last, accuracy: 0.3, "Sprung bei \(ground)") }
            last = lifted
        }
    }
}
