import Metal
import XCTest
@testable import LandscapeCore

/// Rechenart 3: Farbe über Weiß läuft beim Dekodieren aus, damit ein übergelaufener Kanal keine Ränder um die
/// Sonne zeichnet.
final class HighlightFadeTests: XCTestCase {
    private typealias C = SIMD3<Float>
    private let ctx = MetalContext.shared, dev = Developer()

    /// Verlauf zur Sonne hin: Rot läuft bei 2,9 über, Grün und Blau steigen weiter.
    private let ramp: [C] = (0..<256).map { i in
        let v = 0.5 * pow(Float(12), Float(i) / 255)
        return C(min(v, 2.9), 0.52 * v, 0.17 * v)
    }

    /// Ein Bild, das in jeder Zeile gleich ist; zurück kommt eine Zeile.
    private func faded(_ px: [C], baselineExposure: Float) -> [C] {
        let w = px.count, h = 64
        let t = ctx.makeTexture(w, h, .rgba32Float, storage: .shared)
        var b = (0..<w * h).map { SIMD4(px[$0 % w].x, px[$0 % w].y, px[$0 % w].z, 1) }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: w * 16)
        let cb = ctx.queue.makeCommandBuffer()!
        dev.fadeHighlights(t, baselineExposure: baselineExposure, cb)
        cb.commit(); cb.waitUntilCompleted()
        t.getBytes(&b, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return b[(32 * w)..<(33 * w)].map { C($0.x, $0.y, $0.z) }
    }

    private func luminance(_ c: C) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// Eine gleichmäßige Fläche der Farbe `c`.
    private func flat(_ c: C, baselineExposure: Float = 0.4) -> C {
        faded(Array(repeating: c, count: 64), baselineExposure: baselineExposure)[32]
    }

    func testBelowWhiteUnchangedAndLuminanceKept() {
        let out = faded(ramp, baselineExposure: 0.4)
        for (i, c) in ramp.enumerated() {
            if c.max() <= 1 { XCTAssertEqual(out[i], c) }
            XCTAssertEqual(luminance(out[i]), luminance(c), accuracy: 1e-3, "die Helligkeit bleibt")
            if i > 0 { XCTAssertGreaterThanOrEqual(luminance(out[i]), luminance(out[i - 1]) - 1e-4, "kein Ring bei \(i)") }
        }
    }

    /// Zur Sonne hin Orange → Gelb → Blassgelb: Grün holt deutlich auf, Blau nur wenig, Weiß wird es nicht.
    func testStaysWarmTowardsTheSun() {
        let out = faded(ramp, baselineExposure: 0.4)
        let last = out[178] // hier erreicht Rot die Grenze (vorher G/R 0,52)
        XCTAssertGreaterThan(last.y / last.x, 0.63)
        XCTAssertLessThan(last.y / last.x, 0.75)
        XCTAssertLessThan(last.z / last.x, 0.4)
        var ratio: Float = 0
        for c in out.suffix(60) {
            XCTAssertGreaterThanOrEqual(c.y / c.x, ratio - 0.005, "G/R fällt nicht zurück")
            ratio = c.y / c.x
        }
    }

    /// Blasser Himmel behält seine Farbe, goldene Töne knapp über Weiß auch.
    func testPaleAndModerateColorsStay() {
        // Blass, golden, Rosa nahe der Grenze, weiß.
        for c in [C(2.4, 1.9, 1.3), C(1.3, 0.8, 0.45), C(2.4, 1.3, 1.25), C(repeating: 2.48)] {
            let out = flat(c)
            for k in 0..<3 { XCTAssertEqual(out[k], c[k], accuracy: 0.04 * c[k]) }
        }
    }

    /// Ein dunkler Ast vor der Sonne bekommt keinen Farbhof.
    func testDarkDetailInFrontOfTheSunIsUntouched() {
        var px = Array(repeating: C(2.9, 1.5, 0.45), count: 128)
        px[64] = C(0.05, 0.04, 0.03)
        XCTAssertEqual(faded(px, baselineExposure: 0.4)[64], px[64])
    }

    /// Kameras mit Lichterschutz (negative Grundbelichtung) laufen früher über.
    func testLowerBaselineExposureActsEarlier() {
        let c = C(1.4, 0.7, 0.25)
        let low = flat(c, baselineExposure: -0.75), normal = flat(c)
        XCTAssertGreaterThan(low.y / low.x, normal.y / normal.x + 0.1)
    }
}
