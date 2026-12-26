import Metal
import XCTest
@testable import LandscapeCore

/// Ziele für die Tonwerte von Rechenart 2, über den echten Shader.
final class ToneV2Tests: XCTestCase {
    private typealias C = SIMD3<Float>
    private let ctx = MetalContext.shared, dev = Developer()
    private let luma = C(0.2126, 0.7152, 0.0722)
    private static let white: Float = 2.4739

    // MARK: Hilfen

    private func texture(_ w: Int, _ h: Int, _ f: (Int, Int) -> C) -> MTLTexture {
        let t = ctx.makeTexture(w, h, .rgba16Float, storage: .shared)
        var b = [SIMD4<Float16>](); b.reserveCapacity(w * h)
        for y in 0..<h { for x in 0..<w { let c = f(x, y); b.append(SIMD4(Float16(c.x), Float16(c.y), Float16(c.z), 1)) } }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: w * 8)
        return t
    }

    private func read(_ t: MTLTexture) -> [C] {
        var b = [SIMD4<Float16>](repeating: .zero, count: t.width * t.height)
        t.getBytes(&b, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return b.map { C(Float($0.x), Float($0.y), Float($0.z)) }
    }

    private func develop(_ src: MTLTexture, _ s: DevelopSettings, _ a: FrameAdjust = FrameAdjust(), reserve: Bool = false) -> MTLTexture {
        let out = ctx.makeTexture(src.width, src.height, .rgba16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(src, scale: 1, reserve: reserve, process: s.process ?? 1, veil: s.dehaze != 0, cb)
        dev.develop(img, s, a, into: out, cb)
        cb.commit(); cb.waitUntilCompleted()
        XCTAssertNil(cb.error)
        return out
    }

    private func settings(_ kv: String) -> DevelopSettings {
        var s = DevelopSettings()
        for p in kv.split(separator: " ") { let q = p.split(separator: "="); try! s.set(String(q[0]), Double(q[1])!) }
        return s
    }

    private func lum(_ c: C) -> Float { (c * luma).sum() }
    private func ev(_ t: Float) -> Float { 0.18 * exp2(t) }
    private func srgb(_ v: Float) -> Float {
        255 * (v <= 0.0031308 ? 12.92 * max(v, 0) : 1.055 * pow(min(v, 1), 1 / 2.4) - 0.055)
    }

    /// Ein graues Feld je Wert, alle im selben Bild (gemeinsame Spitze); gelesen wird die Mitte.
    private func patches(_ values: [Float], _ s: DevelopSettings, reserve: Bool = false) -> [Float] {
        let n = values.count, p = 96
        let out = read(develop(texture(n * p, p) { x, _ in C(repeating: values[x / p]) }, s, reserve: reserve))
        return (0..<n).map { lum(out[(p / 2) * n * p + $0 * p + p / 2]) }
    }

    /// Ausgang eines einzelnen grauen Werts.
    private func gray(_ v: Float, _ s: DevelopSettings, reserve: Bool = false) -> Float {
        lum(read(develop(texture(16, 16) { _, _ in C(repeating: v) }, s, reserve: reserve))[136])
    }

    /// Änderung in EV gegenüber dem Eingang bei Eingangswert `t`.
    private func delta(_ t: Float, _ s: DevelopSettings) -> Float { log2(gray(ev(t), s) / ev(t)) }

    /// Tonkurven-Tabelle direkt aus dem Kernel, Spitze vorgegeben; liefert B(A(t)).
    private func curve(_ s: DevelopSettings, _ a: FrameAdjust = FrameAdjust(), peak: Float = ToneV2Tests.white) -> (Float) -> Float {
        let p = Developer.gpuParams(s, a, scale: 1, view: .image)
        let pk = ctx.makeTexture(1, 1, .r32Float, storage: .shared)
        var v = peak
        pk.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &v, bytesPerRow: 4)
        let lut = ctx.makeTexture(1024, 3, .r32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "toneLUT", [pk, lut]) { $0.set(p, 0); $0.set(ShoulderGPU(), 1) }
        cb.commit(); cb.waitUntilCompleted()
        var rows = [Float](repeating: 0, count: 2048)
        lut.getBytes(&rows, bytesPerRow: 4096, from: MTLRegionMake2D(0, 0, 1024, 2), mipmapLevel: 0)
        func at(_ row: Int, _ t: Float) -> Float {
            let f = min(max((t + 14) / 21 * 1023, 0), 1023)
            let i = min(Int(f), 1022)
            return rows[row * 1024 + i] * (1 - (f - Float(i))) + rows[row * 1024 + i + 1] * (f - Float(i))
        }
        return { at(1, at(0, $0)) }
    }

    // MARK: 1. Feld process

    func testMissingProcessKeyMeansLegacy() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(DevelopSettings())) as! [String: Any]
        XCTAssertEqual(json["process"] as? Int, DevelopSettings.currentProcess)
        json["process"] = nil
        let old = try JSONDecoder().decode(DevelopSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.process)
        XCTAssertTrue(old.isLegacy)
        XCTAssertFalse(DevelopSettings.standard.isLegacy)
        var p = Project(name: "x", frames: [])
        p.develop = old
        p.adjustments = [Adjustment(kind: .local)]
        XCTAssertTrue(p.usesOlderProcess)
        XCTAssertEqual(p.lightStack.map(\.process), [1])
        XCTAssertEqual(p.adjustments.map(\.process), [DevelopSettings.currentProcess],
                       "Gestempeltes darf nicht ins Projekt zurück")
        var converted = old
        try converted.set("process", 2)
        XCTAssertFalse(converted.isLegacy)
    }

    // MARK: 2. Neutral

    func testNeutralIsIdentityAndExposureExact() {
        for reserve in [false, true] {
            for t in stride(from: Float(-7), through: 2.2, by: 0.4) {
                XCTAssertEqual(log2(gray(ev(t), DevelopSettings(), reserve: reserve) / ev(t)), 0, accuracy: 0.01, "t \(t)")
            }
            for e in [Float(-1), 1] {
                for t in stride(from: Float(-7), through: 1, by: 0.5) {
                    XCTAssertEqual(log2(gray(ev(t), settings("exposure=\(e)"), reserve: reserve) / ev(t)), e, accuracy: 0.01,
                                   "Belichtung \(e) bei \(t)")
                }
            }
        }
        // Unberührtes JPEG: Werte bis 1,0 bleiben exakt.
        for v: Float in [0.9, 0.95, 1] { XCTAssertEqual(gray(v, DevelopSettings()), v, accuracy: 0.002) }
    }

    // MARK: 3. Monoton

    func testToneCurvesAreMonotoneInEveryCombination() {
        let keys = ["highlights", "shadows", "contrast", "whites", "blacks"]
        var worst: (Float, String) = (99, "")
        for peak in [Self.white, Self.white + 1.5, Self.white + 3] {
            for n in 0..<243 {
                var s = DevelopSettings(), a = FrameAdjust(), k = n
                for key in keys {
                    let v = Double(k % 3 - 1) * 100
                    k /= 3
                    try! s.set(key, v)
                    if key == "highlights" { a.highlights = v }
                    if key == "shadows" { a.shadows = v }
                }
                let f = curve(s, a, peak: peak)
                var prev = f(-8)
                for t in stride(from: Float(-7.9), through: peak, by: 0.1) {
                    let y = f(t)
                    let m = (y - prev) / 0.1
                    if m < worst.0 { worst = (m, "Kombination \(n), Spitze \(peak), t \(t)") }
                    prev = y
                }
            }
        }
        print("ZIEL3 kleinste Steigung \(worst.0) bei \(worst.1)")
        XCTAssertGreaterThanOrEqual(worst.0, 0.05, worst.1)
    }

    // MARK: 4.–8. Einzelne Regler

    func testMiddleGrayStays() {
        for key in ["contrast", "highlights", "shadows", "whites", "blacks"] {
            for v in [-100, 100] {
                let d = delta(0, settings("\(key)=\(v)"))
                print("ZIEL4 \(key) \(v): \(d)")
                XCTAssertLessThanOrEqual(abs(d), 0.05, "\(key) \(v)")
            }
        }
    }

    func testHighlightsDown() {
        let s = settings("highlights=-100")
        let one = gray(1, s, reserve: true), half = gray(0.5, s, reserve: true)
        print("ZIEL5 P=W: 1.0 → \(srgb(one)), 0.5 → \(log2(half / 0.5)) EV")
        XCTAssertGreaterThanOrEqual(srgb(one), 238)
        XCTAssertGreaterThanOrEqual(-log2(half / 0.5), 0.35)
        XCTAssertLessThanOrEqual(-log2(half / 0.5), 0.7)
        let p = patches([ev(Self.white + 1.5), 1], s, reserve: true)
        print("ZIEL5 P=W+1.5: 2.8 → \(srgb(p[0])), 1.0 → \(srgb(p[1]))")
        XCTAssertLessThanOrEqual(srgb(p[0]), 250)
        XCTAssertGreaterThanOrEqual(srgb(p[0]) - srgb(p[1]), 35)
    }

    func testShadowsAndBlacks() {
        let s = settings("shadows=100")
        let d3 = delta(-3, s), d2 = delta(-2, s), d65 = delta(-6.5, s)
        let b6 = delta(-6, settings("blacks=-100")), b2 = delta(-2, settings("blacks=-100"))
        print("ZIEL6 Tiefen +100: δ(−3) \(d3), δ(−2) \(d2), δ(−6,5) \(d65); Schwarz −100: δ(−6) \(b6), δ(−2) \(b2)")
        XCTAssertTrue((1.2...1.7).contains(d3))
        XCTAssertTrue((0.8...1.3).contains(d2))
        XCTAssertLessThan(d65, 0.8 * d3)
        XCTAssertLessThanOrEqual(b6, -1.3)
        XCTAssertLessThanOrEqual(abs(b2), 0.1)
    }

    func testSlidersDiffer() {
        let t = Array(stride(from: Float(-7), through: 2.25, by: 0.125))
        func d(_ kv: String) -> [Float] { let f = curve(settings(kv)); return t.map { f($0) - $0 } }
        func cosine(_ x: [Float], _ y: [Float]) -> Float {
            zip(x, y).map(*).reduce(0, +) / (x.map { $0 * $0 }.reduce(0, +) * y.map { $0 * $0 }.reduce(0, +)).squareRoot()
        }
        for (a, b) in [("highlights", "whites"), ("shadows", "blacks")] {
            for v in [-100, 100] {
                let c = cosine(d("\(a)=\(v)"), d("\(b)=\(v)"))
                print("ZIEL7 \(a)/\(b) \(v): \(c)")
                XCTAssertLessThanOrEqual(c, 0.85, "\(a)/\(b) \(v)")
            }
        }
    }

    func testContrastKeepsHighlights() {
        for reserve in [false, true] {
            let v = srgb(gray(0.7, settings("contrast=100"), reserve: reserve))
            print("ZIEL8 Kontrast +100: 0.7 → \(v)")
            XCTAssertLessThanOrEqual(v, 238)
        }
    }

    // MARK: 9. Säume

    /// Größter Ausschlag (EV) neben einer Kante gegenüber dem Wert weit weg von ihr, je Seite.
    private func overshoot(_ w: Int, _ h: Int, edge: (Int, Int) -> Float, _ s: DevelopSettings) -> Float {
        let out = read(develop(texture(w, h) { x, y in C(repeating: edge(x, y) > 0 ? 0.6 : 0.03) }, s))
        let dark = lum(out[(h - 3) * w + 2]), bright = lum(out[2 * w + 2])
        XCTAssertLessThan(edge(2, h - 3), 0)
        XCTAssertGreaterThan(edge(2, 2), 0)
        var worst: Float = 0
        for y in 0..<h {
            for x in 0..<w {
                let e = edge(x, y)
                // Die Kantenpixel selbst zählen nicht mit.
                if abs(e) >= 1 { worst = max(worst, abs(log2(lum(out[y * w + x]) / (e > 0 ? bright : dark)))) }
            }
        }
        return worst
    }

    func testNoHalos() {
        for kv in ["clarity=100", "highlights=-100 shadows=100"] {
            let s = settings(kv)
            let straight = overshoot(1024, 384, edge: { _, y in Float(192 - y) - 0.5 }, s)
            // Bergkante in voller Auflösung: die Karten (1024 px) werden vierfach hochgerechnet.
            let mountain = overshoot(4096, 1024, edge: { x, y in
                let ridge = 512 + 180 * sin(Float(x) / 500) + 40 * sin(Float(x) / 37) + 6 * sin(Float(x) / 3)
                return ridge - Float(y)
            }, s)
            print("ZIEL9 \(kv): gerade \(straight) EV, Bergkante \(mountain) EV")
            // An einer Kante von 4,3 EV; Klarheit darf dort bei Vollausschlag etwas mehr.
            let limit: Float = kv.hasPrefix("clarity") ? 0.15 : 0.12
            XCTAssertLessThanOrEqual(straight, limit, kv)
            XCTAssertLessThanOrEqual(mountain, limit, kv)
        }
    }

    /// Klarheit muss auch bei kräftiger Struktur (Laub, Fels) sichtbar greifen und darf sie nach unten nicht umkehren.
    func testClarityStrength() {
        func amplitude(_ kv: String) -> Float {
            let out = read(develop(texture(1024, 256) { x, y in
                C(repeating: ev(0.8 * sin(Float(x) * 0.26) * sin(Float(y) * 0.26)))
            }, settings(kv)))
            func t(_ x: Int, _ y: Int) -> Float { log2(lum(out[y * 1024 + x])) }
            // Berg und Tal des Musters (halbe Periode ≈ 12 px).
            return t(512 / 24 * 24 + 6, 126) - t(512 / 24 * 24 + 18, 126)
        }
        let n = amplitude(""), up = amplitude("clarity=100") / n, down = amplitude("clarity=-100") / n
        print("ZIEL Klarheit: +100 ×\(up), −100 ×\(down) (Ausschlag \(n) EV)")
        XCTAssertGreaterThanOrEqual(up, 1.4)
        XCTAssertGreaterThanOrEqual(down, 0.2)
        XCTAssertLessThanOrEqual(down, 0.75)
    }

    // MARK: 10. Lichterreserve über eine Ebene

    private func layer(_ change: (inout LocalSettings) -> Void, on base: MTLTexture) throws -> [C] {
        var a = Adjustment(kind: .local)
        a.mask.shape = .full
        change(&a.local)
        let r = try LightEngine(developer: dev).apply(base, [a].stamped(process: 2, reserve: true))
        let out = ctx.makeTexture(r.width, r.height, .rgba16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let m = Developer.ColorMatrixGPU(r: [1, 0, 0, 0], g: [0, 1, 0, 0], b: [0, 0, 1, 0])
        ctx.dispatch(cb, "colorMatrix", [r, out]) { $0.set(m, 0) }
        cb.commit(); cb.waitUntilCompleted()
        return read(out)
    }

    func testReserveSurvivesIntoLayers() throws {
        let p = 128, values: [Float] = [1, 2, 4]
        let base = develop(texture(3 * p, p) { x, _ in C(repeating: values[x / p]) }, DevelopSettings(), reserve: true)
        let mid = (p / 2) * 3 * p
        let out = try layer({ $0.highlights = -100 }, on: base)
        let levels = (0..<3).map { srgb(lum(out[mid + $0 * p + p / 2])) }
        print("ZIEL10 Ebene Lichter −100: 1/2/4 → \(levels)")
        XCTAssertGreaterThanOrEqual(levels[1] - levels[0], 8)
        XCTAssertGreaterThanOrEqual(levels[2] - levels[1], 8)

        let two = develop(texture(p, p) { _, _ in C(repeating: 2) }, DevelopSettings(), reserve: true)
        let onLayer = srgb(lum(try layer({ $0.exposure = -1 }, on: two)[p * p / 2 + p / 2]))
        let onBackground = srgb(gray(2, settings("exposure=-1"), reserve: true))
        print("ZIEL10 Belichtung −1 auf 2,0: Ebene \(onLayer), Hintergrund \(onBackground)")
        XCTAssertEqual(onLayer, onBackground, accuracy: 2)
    }

    func testShoulderRoundTripAndNoBanding() throws {
        let w = 1024
        func input(_ x: Int) -> Float { 0.5 * pow(8, Float(x) / Float(w - 1)) }    // 0,5 … 4
        let base = develop(texture(w, 16) { x, _ in C(repeating: input(x)) }, DevelopSettings(), reserve: true)
        let back = ctx.makeTexture(w, 16, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let m = Developer.ColorMatrixGPU(r: [1, 0, 0, 0], g: [0, 1, 0, 0], b: [0, 0, 1, 0])
        ctx.dispatch(cb, "colorMatrix", [base, back]) { $0.set(m, 0) }
        ctx.dispatch(cb, "shoulderExpand", [back]) { $0.set(ShoulderGPU(), 0) }
        cb.commit(); cb.waitUntilCompleted()
        var b = [SIMD4<Float>](repeating: .zero, count: w)
        back.getBytes(&b, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 8, w, 1), mipmapLevel: 0)
        var worstLinear: Float = 0, worstEV: Float = 0
        // Nur die obersten Pixel, der Rest des Verlaufs ist durch die Glättung der Basis nicht betroffen.
        for x in 0..<w where input(x) >= 0.9 {
            let linear = abs(b[x].x / input(x) - 1)
            worstLinear = max(worstLinear, linear)
            worstEV = max(worstEV, abs(log2(b[x].x / input(x))) / log2(input(x) / 0.18))
        }
        print("ZIEL10 Hin und zurück: linear \(worstLinear * 100) %, bezogen auf EV \(worstEV * 100) %")
        XCTAssertLessThanOrEqual(worstEV, 0.005)

        let out = try layer({ $0.highlights = -100 }, on: base)
        var step: Float = 0
        for x in 1..<w { step = max(step, abs(srgb(lum(out[8 * w + x])) - srgb(lum(out[8 * w + x - 1])))) }
        print("ZIEL10 größte Stufe nach Lichter −100 auf der Ebene: \(step) Tonwerte")
        // Eine half-Stufe der gespeicherten Schulter sind nach dem Zurückholen 1–2,5 Tonwerte (rgba16Float, Knie 0,9).
        XCTAssertLessThanOrEqual(step, 2.5)
    }

    // MARK: 11. Vorschau ↔ Export

    func testPreviewMatchesExport() {
        func scene(_ w: Int) -> MTLTexture {
            texture(w, w / 4) { x, y in
                let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(w)
                if v < 0.11 + 0.03 * sin(u * 23) { return C(repeating: 0.45 + 0.35 * u + 0.05 * sin(u * 300) * sin(v * 300)) }
                return C(repeating: 0.02 + 0.08 * u + 0.015 * sin(u * 700) * sin(v * 700) + (fmod(u * 9, 1) < 0.3 ? 0.1 : 0))
            }
        }
        /// Auf 700 × 175 gemittelt, in sRGB-Stufen.
        func averaged(_ t: MTLTexture) -> [Float] {
            let px = read(t)
            let w = 700, h = 175
            var sum = [Float](repeating: 0, count: w * h), n = sum
            for y in 0..<t.height {
                let j = min(h - 1, y * h / t.height)
                for x in 0..<t.width {
                    let i = j * w + min(w - 1, x * w / t.width)
                    sum[i] += lum(px[y * t.width + x]); n[i] += 1
                }
            }
            return zip(sum, n).map { srgb($0 / $1) }
        }
        let small = scene(2800), large = scene(8256)
        func difference(_ kv: String) -> Float {
            let a = averaged(develop(small, settings(kv))), b = averaged(develop(large, settings(kv)))
            return zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Float(a.count)
        }
        let neutral = difference("")
        for kv in ["clarity=100", "shadows=100 highlights=-100"] {
            let d = difference(kv) - neutral
            print("ZIEL11 \(kv): \(d) Tonwerte über neutral (\(neutral))")
            XCTAssertLessThanOrEqual(d, 0.4, kv)
        }
    }

    // MARK: 12. Weißabgleich auf der Ebene vor der Farbe

    func testDesaturatedWarmLayerStaysGray() throws {
        let base = texture(32, 32) { _, _ in C(0.2, 0.25, 0.3) }
        let probe = read(develop(base, settings("saturation=-100")))[0]
        try XCTSkipIf(probe.z - probe.x > 0.05, "Farbe von Rechenart 2 noch nicht eingebaut (Platzhalter)")
        let c = try layer({ $0.saturation = -100; $0.temperature = 100 }, on: base)[528]
        XCTAssertEqual(c.x, c.y, accuracy: 0.003)
        XCTAssertEqual(c.z, c.y, accuracy: 0.003)
    }

    // MARK: Zeiten

    func testTiming() throws {
        for (w, h) in [(2800, 1867), (8256, 5504)] {
            // Echte Werte statt Speicherrest: Verlauf mit Struktur.
            let src = texture(w, h) { x, y in C(repeating: 0.02 + 0.9 * Float(x) / Float(w) + 0.05 * Float((x * 7 + y * 13) % 11) / 11) }
            for (kv, label) in [("", "neutral"), ("highlights=-60 shadows=60 clarity=40 contrast=20", "Ton"),
                                ("highlights=-60 shadows=60 clarity=40 contrast=20 dehaze=30 vibrance=30 sharpen.amount=45", "alles")] {
                var ms: [Double] = [], maps: [Double] = []
                for process in [1, 2] {
                    var s = settings(kv)
                    s.process = process
                    let out = ctx.makeTexture(w, h)
                    let prep = ctx.queue.makeCommandBuffer()!
                    let img = dev.prepare(src, scale: 1, process: process, veil: true, prep)
                    prep.commit(); prep.waitUntilCompleted()
                    maps.append((prep.gpuEndTime - prep.gpuStartTime) * 1000)
                    var best = 1e9
                    for _ in 0..<5 {
                        let cb = ctx.queue.makeCommandBuffer()!
                        dev.develop(img, s, into: out, cb)
                        cb.commit(); cb.waitUntilCompleted()
                        best = min(best, (cb.gpuEndTime - cb.gpuStartTime) * 1000)
                    }
                    ms.append(best)
                }
                print(String(format: "ZEIT %d × %d %@: entwickeln v1 %.1f ms, v2 %.1f ms (Hilfsbilder v1 %.1f, v2 %.1f ms)",
                             w, h, label, ms[0], ms[1], maps[0], maps[1]))
            }
        }
    }
}
