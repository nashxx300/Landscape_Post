import Metal
import XCTest
import simd
@testable import LandscapeCore

/// Himmelsmaske der Rechenart 3 an gezeichneten Bildern (Rechenart 4: SkyDepthTests). Farben in Gamma-Werten, u/v von 0 bis 1.
final class SkyMask2Tests: XCTestCase {
    private typealias Paint = (_ u: Float, _ v: Float) -> SIMD3<Float>
    private let ctx = MetalContext.shared

    private func image(_ w: Int = 1200, _ h: Int = 800, _ paint: Paint) -> MTLTexture {
        var px = [Float16](repeating: 1, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = paint((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h))
                for k in 0..<3 { px[(y * w + x) * 4 + k] = Float16(pow(min(max(c[k], 0), 1), 2.2)) }
            }
        }
        let t = ctx.makeTexture(w, h, .rgba16Float, storage: .shared)
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 8)
        return t
    }

    private struct Mask {
        let w: Int, h: Int, v: [Float]
        /// Mittel im Rechteck (normierte Koordinaten).
        func mean(_ u: ClosedRange<Float>, _ r: ClosedRange<Float>) -> Float {
            var s: Float = 0, n: Float = 0
            for y in Int(r.lowerBound * Float(h))..<Int(r.upperBound * Float(h)) {
                for x in Int(u.lowerBound * Float(w))..<Int(u.upperBound * Float(w)) { s += v[y * w + x]; n += 1 }
            }
            return s / n
        }
        /// Kleinster Wert im Rechteck.
        func low(_ u: ClosedRange<Float>, _ r: ClosedRange<Float>) -> Float {
            var m: Float = 1
            for y in Int(r.lowerBound * Float(h))..<Int(r.upperBound * Float(h)) {
                for x in Int(u.lowerBound * Float(w))..<Int(u.upperBound * Float(w)) { m = min(m, v[y * w + x]) }
            }
            return m
        }
    }

    private func read(_ t: MTLTexture) -> Mask {
        Mask(w: t.width, h: t.height, v: ctx.readSmallPublic(t, maxSide: max(t.width, t.height)).map(\.x))
    }

    private func mask(_ paint: Paint) -> Mask { read(ctx.skyMask2(image(1200, 800, paint), process: 3)) }

    private func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        a + (b - a) * min(max(t, 0), 1)
    }

    /// Abendhimmel: oben blau, zum Horizont orange.
    private func dusk(_ v: Float) -> SIMD3<Float> { mix([0.22, 0.3, 0.5], [0.9, 0.6, 0.35], v / 0.65) }
    private let earth = SIMD3<Float>(0.07, 0.06, 0.05)

    func testGradientWithSunGlowIsOneSky() {
        let m = mask { u, v in
            guard v < 0.65 else { return self.earth }
            let d = simd_length(SIMD2((u - 0.6) * 1.5, v - 0.5))
            return self.mix(self.dusk(v), [1, 0.97, 0.85], 1 - d / 0.3)
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.62), 0.97)
        XCTAssertLessThan(m.mean(0...1, 0.68...1), 0.01)
    }

    /// Übersteuerter Rotkanal: Rund um die Sonne springt die Farbe hart nach Gelb.
    func testHardYellowJumpAroundSunStaysSky() {
        let m = mask { u, v in
            guard v < 0.65 else { return self.earth }
            let d = simd_length(SIMD2((u - 0.5) * 1.5, v - 0.55))
            if d < 0.04 { return [1, 1, 0.95] }
            return d < 0.14 ? [1, 0.88, 0.25] : self.dusk(v)
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.6), 0.9)
    }

    func testCloudBandsOverDarkGround() {
        let m = mask { u, v in
            guard v < 0.65 else { return self.earth }
            var c = self.dusk(v)
            c = self.mix(c, [0.2, 0.18, 0.24], 1.4 - abs(v - 0.2 - 0.02 * sin(u * 9)) / 0.04)
            c = self.mix(c, [0.98, 0.8, 0.75], 1.4 - abs(v - 0.36) / 0.035)
            return self.mix(c, [0.32, 0.22, 0.26], 1.4 - abs(v - 0.5 - 0.015 * sin(u * 14)) / 0.03)
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.6), 0.95)
        XCTAssertLessThan(m.mean(0...1, 0.68...1), 0.01)
    }

    /// Stamm mit Ästen: Die Äste sind kein Himmel, der Himmel dazwischen schon.
    private func tree(_ u: Float, _ v: Float) -> Bool {
        if abs(u - 0.3) < 0.015 && v > 0.1 { return true }
        for (k, y) in [Float(0.2), 0.32, 0.44].enumerated() {
            let end: Float = k == 1 ? 0.6 : 0.5
            if u > 0.12 && u < end && abs(v - y - (u - 0.3) * 0.15) < 0.008 { return true }
        }
        return false
    }

    func testBranchesAndSkyBetweenThem() {
        let m = mask { u, v in v > 0.65 || self.tree(u, v) ? self.earth : self.dusk(v) }
        XCTAssertLessThan(m.mean(0.29...0.31, 0.15...0.6), 0.1)
        XCTAssertLessThan(m.mean(0.45...0.46, 0.34...0.35), 0.3)
        XCTAssertGreaterThan(m.low(0.34...0.4, 0.235...0.28), 0.9, "zwischen den Ästen ist Himmel")
        XCTAssertGreaterThan(m.low(0.65...1, 0...0.6), 0.97)
    }

    /// Dünne Halme, die die grobe Suche (384 px) nicht auflöst, findet die feine Kante.
    func testThinStemsInBrightSkyAreNotSky() {
        let m = mask { u, v in
            let stem = v > 0.45 && u > 0.2 && u < 0.4 && (u * 1200).truncatingRemainder(dividingBy: 30) < 3
            return v > 0.65 || stem ? self.earth : [0.62, 0.72, 0.85]
        }
        XCTAssertLessThan(m.mean(0.2...0.2025, 0.5...0.6), 0.3)
        XCTAssertGreaterThan(m.mean(0.21...0.22, 0.5...0.6), 0.9)
        XCTAssertGreaterThan(m.low(0.6...1, 0...0.6), 0.97)
    }

    func testReflectionBelowHorizonIsNotSky() {
        let m = mask { _, v in
            if v < 0.55 { return self.dusk(v) }
            if v < 0.63 { return self.earth }
            return self.dusk(1.18 - v) * 0.85
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.52), 0.97)
        XCTAssertLessThan(m.mean(0...1, 0.66...1), 0.01)
    }

    func testBlurredBranchGivesSoftMask() {
        // Deckung des Zweigs läuft von 1 (Mitte) weich auf 0.
        let m = mask { u, v in
            if v > 0.7 { return self.earth }
            let cover = (0.02 - abs(u - 0.5)) / 0.012 + 0.5
            return self.mix(self.dusk(v), self.earth, v > 0.15 ? cover : 0)
        }
        XCTAssertLessThan(m.mean(0.497...0.503, 0.3...0.6), 0.1)
        let edge = m.mean(0.519...0.521, 0.3...0.6)
        XCTAssertGreaterThan(edge, 0.2)
        XCTAssertLessThan(edge, 0.8)
        XCTAssertGreaterThan(m.low(0.55...1, 0...0.65), 0.97)
    }

    func testTexturedGreeneryHasNoSky() {
        let m = mask { u, v in
            let n = sin(u * 310) * sin(v * 270) + sin(u * 97 + v * 61)
            return SIMD3<Float>(0.16, 0.26, 0.1) * (1 + 0.35 * n)
        }
        XCTAssertLessThan(m.mean(0...1, 0...1), 0.001)
    }

    /// Heller Schnee ist kein Himmel, obwohl er heller ist als das tiefe Blau darüber.
    func testSnowSlopeUnderBlueSky() {
        let m = mask { u, v in
            guard v > 0.62 - 0.25 * u else { return self.mix([0.1, 0.2, 0.42], [0.45, 0.58, 0.75], v / 0.6) }
            let drift = sin(u * 40 + v * 90) * sin(v * 33 - u * 12)
            return SIMD3<Float>(0.72, 0.75, 0.84) * (1 + 0.08 * drift)
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.33), 0.95)
        XCTAssertLessThan(m.mean(0...1, 0.68...1), 0.01)
    }

    func testRocksAndSnowWithoutSky() {
        let m = mask { u, v in
            let n = sin(u * 43 + sin(v * 17) * 3) * sin(v * 51 + sin(u * 23) * 2)
            let grain = 0.08 * sin(u * 700) * sin(v * 530)
            return n > 0.2 ? SIMD3<Float>(0.75, 0.76, 0.79) + grain : SIMD3<Float>(0.34, 0.29, 0.2) + grain
        }
        XCTAssertLessThan(m.mean(0...1, 0...1), 0.02)
    }

    /// Himmel nur zwischen Ästen: Die alte Maske gilt, wenn ihre Fläche heller ist als der Rest und oben liegt –
    /// nicht bei dunklem Laub oder hellem Schnee am Boden.
    func testBrightTopIsSkyBehindTrees() {
        let w = 60, h = 40
        func plane(_ top: Float, _ rest: Float) -> SkyPlane {
            SkyPlane(w: w, h: h, rgb: (0..<(w * h)).map { SIMD3(repeating: $0 / w < 16 && $0 % 3 == 0 ? top : rest) })
        }
        let gaps = (0..<(w * h)).map { $0 / w < 16 && $0 % 3 == 0 }
        XCTAssertTrue(SkyChoice.isBrightTop(plane(0.8, 0.2), gaps))
        XCTAssertFalse(SkyChoice.isBrightTop(plane(0.15, 0.3), gaps))
        let withSnow = gaps.indices.map { gaps[$0] || $0 / w > 34 }
        XCTAssertFalse(SkyChoice.isBrightTop(plane(0.8, 0.2), withSnow))
        XCTAssertFalse(SkyChoice.isBrightTop(plane(0.8, 0.2), [Bool](repeating: false, count: w * h)))
    }

    func testSunInHaze() {
        let m = mask { u, v in
            guard v < 0.6 else { return self.mix([0.3, 0.2, 0.18], [0.06, 0.05, 0.05], (v - 0.6) / 0.15) }
            let d = simd_length(SIMD2((u - 0.5) * 1.5, v - 0.52))
            let haze = self.mix([0.35, 0.38, 0.48], [0.85, 0.55, 0.35], v / 0.55)
            return d < 0.025 ? [1, 0.95, 0.8] : self.mix(haze, [1, 0.75, 0.45], 1 - d / 0.2)
        }
        XCTAssertGreaterThan(m.low(0...1, 0...0.56), 0.9)
        XCTAssertLessThan(m.mean(0...1, 0.75...1), 0.01)
    }

    func testProcessBeforeThreeKeepsOldMask() {
        let t = image { u, v in v > 0.6 ? self.earth : self.mix(self.dusk(v), [0.3, 0.3, 0.3], sin(u * 20)) }
        let old = read(ctx.skyMask(t)).v
        XCTAssertEqual(read(ctx.autoSkyMask(t, process: 1)).v, old)
        XCTAssertEqual(read(ctx.autoSkyMask(t, process: 2)).v, old)
        XCTAssertEqual(read(ctx.autoSkyMask(t, process: 3)).v, read(ctx.skyMask2(t, process: 3)).v)
        XCTAssertEqual(read(ctx.autoSkyMask(t)).v, read(ctx.skyMask2(t)).v, "ohne Angabe gilt die aktuelle Rechenart")
    }

    func testResolutionDoesNotMatter() {
        func paint(_ u: Float, _ v: Float) -> SIMD3<Float> { v > 0.6 + 0.05 * sin(u * 7) || tree(u, v) ? earth : dusk(v) }
        let a = read(ctx.skyMask2(image(2800, 1867, paint), process: 3))
        let b = read(ctx.skyMask2(image(4096, 2731, paint), process: 3))
        var diff: Float = 0
        for y in 0..<a.h {
            for x in 0..<a.w { diff += abs(a.v[y * a.w + x] - b.v[(y * b.h / a.h) * b.w + x * b.w / a.w]) }
        }
        XCTAssertLessThan(diff / Float(a.v.count), 0.01)
    }
}
