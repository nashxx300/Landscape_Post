import XCTest
import Metal
@testable import LandscapeCore

/// Rechenart 2: Dunst, Farbe und Schärfen (mit dem echten Shader gemessen).
final class ColorV2Tests: XCTestCase {
    typealias C = SIMD3<Float>
    let ctx = MetalContext.shared, dev = Developer()
    static let luma = C(0.2126, 0.7152, 0.0722)

    /// Die acht Testfarben (Farbton, Sättigung, Wert im Gamma-Raum).
    static let colors: [C] = [(212, 0.25, 0.75), (212, 0.6, 0.6), (25, 0.4, 0.75), (80, 0.5, 0.45), (35, 0.10, 0.5),
                              (15, 0.75, 0.85), (215, 0.05, 0.9), (190, 0.4, 0.45)].map { rgb($0.0, $0.1, $0.2) }

    static func rgb(_ h: Float, _ s: Float, _ v: Float) -> C {
        func k(_ n: Float) -> Float {
            let q = (n + h / 60).truncatingRemainder(dividingBy: 6)
            return pow(v - v * s * max(0, min(q, 4 - q, 1)), 2.2)
        }
        return C(k(5), k(3), k(1))
    }
    static func hsv(_ c: C) -> (h: Float, s: Float, v: Float) {
        let g = C(pow(max(c.x, 0), 1 / 2.2), pow(max(c.y, 0), 1 / 2.2), pow(max(c.z, 0), 1 / 2.2))
        let mx = g.max(), d = mx - g.min()
        var h: Float = 0
        if d > 1e-6 {
            if mx == g.x { h = ((g.y - g.z) / d + 6).truncatingRemainder(dividingBy: 6) }
            else if mx == g.y { h = (g.z - g.x) / d + 2 } else { h = (g.x - g.y) / d + 4 }
        }
        return (h * 60, mx > 0 ? d / mx : 0, mx)
    }
    static func hueDiff(_ a: C, _ b: C) -> Float { abs(remainder(hsv(a).h - hsv(b).h, 360)) }
    static func lum(_ c: C) -> Float { (c * luma).sum() }
    static func srgb(_ v: Float) -> Float { 255 * (v <= 0.0031308 ? 12.92 * v : 1.055 * pow(min(v, 1), 1 / 2.4) - 0.055) }

    func settings(_ kv: String) -> DevelopSettings {
        var s = DevelopSettings()
        s.process = 2
        s.sharpen.amount = 0
        for p in kv.split(separator: " ") { let q = p.split(separator: "="); try! s.set(String(q[0]), Double(q[1])!) }
        return s
    }

    /// Einziger Weg zum Shader.
    func renderV2(_ texture: MTLTexture, _ s: DevelopSettings, scale: Float = 1) -> [C] {
        let out = ctx.makeTexture(texture.width, texture.height, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(texture, scale: scale, process: 2, veil: s.dehaze != 0, cb)
        dev.develop(img, s, FrameAdjust(), into: out, cb)
        cb.commit(); cb.waitUntilCompleted()
        XCTAssertNil(cb.error)
        var b = [SIMD4<Float>](repeating: .zero, count: out.width * out.height)
        out.getBytes(&b, bytesPerRow: out.width * 16, from: MTLRegionMake2D(0, 0, out.width, out.height), mipmapLevel: 0)
        return b.map { C($0.x, $0.y, $0.z) }
    }

    func texture(_ w: Int, _ h: Int, _ f: (Int, Int) -> C) -> MTLTexture {
        let t = ctx.makeTexture(w, h, .rgba32Float, storage: .shared)
        var b = [SIMD4<Float>](); b.reserveCapacity(w * h)
        for y in 0..<h { for x in 0..<w { b.append(SIMD4(f(x, y), 1)) } }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: w * 16)
        // Die Verkleinerung braucht rgba16Float wie im Programm.
        let half = ctx.makeTexture(w, h, .rgba16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "colorMatrix", [t, half]) {
            $0.set(Developer.ColorMatrixGPU(r: [1, 0, 0, 0], g: [0, 1, 0, 0], b: [0, 0, 1, 0]), 0)
        }
        cb.commit(); cb.waitUntilCompleted()
        return half
    }
    func patch(_ c: C, _ s: String) -> C { renderV2(texture(32, 32) { _, _ in c }, settings(s))[16 * 32 + 16] }

    // MARK: Dunst

    func testDehazeGrey() {
        let grey = C(repeating: 0.18)
        for (amount, lo, hi) in [(25, Float(-0.20), Float(-0.08)), (50, -0.45, -0.2), (100, -1.0, -0.3)] {
            let ev = log2(Self.lum(patch(grey, "dehaze=\(amount)")) / 0.18)
            print("Z| Dunst \(amount) Mittelgrau EV", ev)
            XCTAssertGreaterThanOrEqual(ev, lo)
            XCTAssertLessThanOrEqual(ev, hi)
        }
        // Grau wird mit steigendem Regler nie heller (kein Zurückspringen).
        for t in [Float(-3), -2, -1, 0, 1, 2] {
            var last: Float = 9
            for a in stride(from: 0, through: 100, by: 10) {
                let v = Self.lum(patch(C(repeating: 0.18 * exp2(t)), "dehaze=\(a)"))
                XCTAssertLessThanOrEqual(v, last * 1.01, "Grau \(t) bei \(a)")
                last = v
            }
        }
        var last: Float = -99, minSlope: Float = 99
        for t in stride(from: Float(-8), through: 2.4, by: 0.2) {
            let v = log2(max(Self.lum(patch(C(repeating: 0.18 * exp2(t)), "dehaze=100")), 1e-9) / 0.18)
            if last > -99 { minSlope = min(minSlope, (v - last) / 0.2) }
            last = v
        }
        print("Z| Dunst 100 kleinste Steigung in Grau", minSlope)
        XCTAssertGreaterThanOrEqual(minSlope, 0.05)
    }

    /// Flaues Bild ohne Schwarz: Der dunkelste Teil wandert deutlich nach unten, Weiß bleibt. Hat das Bild schon Schwarz,
    /// verändert Dunst die Tiefen kaum.
    func testDehazeBlackPoint() {
        func dark(_ low: Float, _ amount: Int) -> (dark: Float, white: Float) {
            let w = 600, h = 200
            let t = texture(w, h) { x, _ in C(repeating: x < 200 ? low : (x < 400 ? 0.4 : 0.95)) }
            let a = renderV2(t, settings("")), b = renderV2(t, settings("dehaze=\(amount)"))
            return (log2(b[100 * w + 90].x / a[100 * w + 90].x), Self.srgb(b[100 * w + 510].x))
        }
        for (amount, limit) in [(25, Float(-0.25)), (50, -0.5), (100, -1)] {
            let hazy = dark(0.12, amount), clear = dark(0.006, amount)
            print("Z| Dunst \(amount): Tiefen im flauen Bild", hazy.dark, "EV, im klaren", clear.dark, "EV, Weiß", hazy.white, clear.white)
            XCTAssertLessThanOrEqual(hazy.dark, limit)
            XCTAssertGreaterThanOrEqual(clear.dark, limit * 0.7)
            XCTAssertGreaterThanOrEqual(min(hazy.white, clear.white), 240)
        }
    }

    /// Dunstige Szene: Kontrast zu 0,9 hin gestaucht.
    func testDehazeHazyScene() {
        let w = 512, h = 256
        let scene = texture(w, h) { x, y in
            if x < 40 && y < 40 { return C(repeating: 1) }
            let v: Float = ((x / 16 + y / 16) % 2 == 0) ? 0.15 : 0.55
            return C(repeating: 0.9 + (v - 0.9) * 0.3)
        }
        let a = renderV2(scene, settings(""))
        func contrast(_ o: [C]) -> Float { abs(log2(o[136 * w + 232].x / o[136 * w + 248].x)) }
        var last: Float = 1
        for (amount, limit) in [(10, Float(1)), (25, 1.35), (50, 1.75), (75, 1.9), (100, 2.3)] {
            let b = renderV2(scene, settings("dehaze=\(amount)"))
            let gain = contrast(b) / contrast(a)
            let white = Self.srgb(Self.lum(b[20 * w + 20]))
            print("Z| Dunstszene \(amount): lokaler Kontrast ×", gain, "Weiß", white)
            XCTAssertGreaterThanOrEqual(gain, limit)
            XCTAssertGreaterThan(gain, last, "monoton")
            XCTAssertGreaterThanOrEqual(white, 245)
            last = gain
        }
    }

    /// Nebeltöne nahe Weiß müssen auseinandergehen.
    func testDehazeFogTones() {
        let w = 512, h = 256
        let t = texture(w, h) { x, y in
            if x < 40 && y < 40 { return C(repeating: 1) }
            return C(repeating: (x < w / 2 ? 0.75 : 0.95) * (1 + 0.004 * Self.noise(x, y)))
        }
        func distance(_ o: [C]) -> Float {
            func mean(_ x0: Int) -> Float { (100..<150).flatMap { y in (x0..<(x0 + 50)).map { o[y * w + $0].x } }.reduce(0, +) / 2500 }
            return log2(mean(360) / mean(100))
        }
        let base = distance(renderV2(t, settings("")))
        for (amount, limit) in [(25, Float(1.15)), (50, 1.5), (100, 1.8)] {
            let o = renderV2(t, settings("dehaze=\(amount)"))
            print("Z| Nebeltöne \(amount): Abstand ×", distance(o) / base, "Weiß", Self.srgb(Self.lum(o[20 * w + 20])))
            XCTAssertGreaterThanOrEqual(distance(o) / base, limit)
            XCTAssertGreaterThanOrEqual(Self.srgb(Self.lum(o[20 * w + 20])), 245)
        }
    }

    /// Weiche dunkle Flecken vor hellem Dunst (unscharfe Zweige): keine Ringe, also keine Tonwertumkehr.
    func testDehazeNoRings() {
        let w = 1024, h = 256
        for sigma in [Float(6), 20, 60, 150] {
            for (bright, dark) in [(Float(0.9), Float(0.2)), (0.75, 0.05), (0.5, 0.1)] {
                let t = texture(w, h) { x, y in
                    let r = (Float(x - 512) * Float(x - 512) + Float(y - 128) * Float(y - 128)) / (sigma * sigma)
                    return C(repeating: bright - (bright - dark) * exp(-r))
                }
                for amount in [50, 100] {
                    let o = renderV2(t, settings("dehaze=\(amount)")).map { Self.srgb(Self.lum($0)) }
                    var back: Float = 0, peak: Float = 0
                    for x in 512..<w { let v = o[128 * w + x]; peak = max(peak, v); back = max(back, peak - v) }
                    if back > 1 { print("Z| Ring", sigma, bright, dark, amount, back) }
                    XCTAssertLessThanOrEqual(back, 3, "Ring \(sigma) \(bright) \(dark) \(amount)")
                }
            }
        }
    }

    func testDehazeColors() {
        let extra = [Self.rgb(0, 0.95, 0.9), Self.rgb(120, 0.9, 0.6), Self.rgb(230, 0.9, 0.7), Self.rgb(50, 0.9, 0.95)]
        var hue: Float = 0, sat: Float = 0, zero = 0
        for c in Self.colors + extra {
            for amount in [-100, 50, 100] {
                let o = patch(c, "dehaze=\(amount)")
                if (0..<3).contains(where: { c[$0] >= 0.0005 && o[$0] < 0.0001 }) { zero += 1 }
                if Self.hsv(c).s > 0.08 { hue = max(hue, Self.hueDiff(c, o)) }
                if amount == 50 { sat = max(sat, Self.hsv(o).s / Self.hsv(c).s) }
            }
        }
        print("Z| Dunst Farben: Farbton °", hue, "Sättigung ×", sat, "neu auf 0:", zero)
        XCTAssertEqual(zero, 0)
        XCTAssertLessThanOrEqual(hue, 6)
        XCTAssertLessThanOrEqual(sat, 1.6)
    }

    func testDehazeEdge() {
        let w = 2400, h = 64
        let t = texture(w, h) { x, _ in C(repeating: x < w / 2 ? 0.03 : 0.6) }
        let o = renderV2(t, settings("dehaze=50")).map { log2(max(Self.lum($0), 1e-6)) }
        let r = Array(o[(32 * w)..<(33 * w)])
        let dark = r[w / 8] - r[0..<(w / 2)].min()!, bright = r[(w / 2)...].max()! - r[w * 7 / 8]
        print("Z| Dunst Kante: Saum dunkel", dark, "hell", bright)
        XCTAssertLessThanOrEqual(dark, 0.2)
        XCTAssertLessThanOrEqual(bright, 0.2)
    }

    // MARK: Farbe

    func testSaturationVibranceTogether() {
        var worstHue: Float = 0
        for c in Self.colors {
            var last: Float = 0
            for v in stride(from: 0, through: 100, by: 10) {
                let o = patch(c, "saturation=\(v) vibrance=\(v)")
                let s = Self.hsv(o).s
                XCTAssertGreaterThanOrEqual(s, last - 0.002, "monoton \(c) \(v)")
                last = s
                worstHue = max(worstHue, Self.hueDiff(c, o))
                for i in 0..<3 {
                    XCTAssertFalse(c[i] >= 0.0005 && o[i] < 0.0005, "neu 0: \(c) \(v)")
                    XCTAssertFalse(c[i] < 1 && o[i] >= 1, "neu am Anschlag: \(c) \(v)")
                }
            }
            print("Z| Sätt+Dyn 100:", Self.hsv(c).s, "->", last)
        }
        print("Z| Sätt+Dyn Farbtonverschiebung °", worstHue)
        XCTAssertLessThanOrEqual(worstHue, 2)
    }

    func testVibranceMinusAndContrast() {
        var hue: Float = 0
        for s in [Float(0.02), 0.06, 0.12, 0.5] {
            for h in stride(from: Float(0), to: 360, by: 30) {
                let c = Self.rgb(h, s, 0.6), o = patch(c, "vibrance=-100")
                if Self.hsv(o).s > 0.003 { hue = max(hue, Self.hueDiff(c, o)) }
            }
        }
        print("Z| Dynamik -100 größte Farbtonänderung °", hue)
        XCTAssertLessThan(hue, 5)
        for c in Self.colors {
            let up = Self.hsv(patch(c, "contrast=100")).s / Self.hsv(c).s
            let down = Self.hsv(patch(c, "contrast=-100")).s / Self.hsv(c).s
            XCTAssert(up > 1.001 && up <= 1.15, "Kontrast + \(up)")
            XCTAssert(down < 0.999 && down >= 0.85, "Kontrast - \(down)")
        }
    }

    /// Anteil eines Bandes am Reglerweg (Luminanz −100, gegen das volle Band bei seiner Mitte).
    func testMixerCoverage() {
        func ev(_ hue: Float, _ band: Int) -> Float {
            let c = Self.rgb(hue, 0.6, 0.6)
            return log2(Self.lum(patch(c, "hsl.lum.\(band)=-100")) / Self.lum(c))
        }
        let full = ev(217, 5)
        for hue in [Float(205), 212, 218, 225] {
            let part = ev(hue, 5) / full
            print("Z| Blau bei", hue, "°:", part)
            XCTAssertGreaterThanOrEqual(part, 0.85)
        }
        let leaf = ev(80, 3) / ev(100, 3)
        print("Z| Grün bei 80°:", leaf)
        XCTAssertGreaterThanOrEqual(leaf, 0.5)
        for hue in stride(from: Float(0), to: 360, by: 7) {
            let sum = (0..<8).map { ev(hue, $0) }.reduce(0, +) / full
            XCTAssertEqual(sum, 1, accuracy: 0.02, "Summe bei \(hue)")
        }
    }

    func testMixerPaleGradient() {
        let w = 1000
        let t = texture(w, 8) { x, _ in Self.rgb(212, 0.3 * (1 - Float(x) / Float(w - 1)), 0.75) }
        let o = renderV2(t, settings("hsl.lum.5=-100")).map { Self.srgb(Self.lum($0)) }
        var step: Float = 0
        for x in 0..<(w - 10) { step = max(step, abs(o[4 * w + x + 10] - o[4 * w + x])) }
        print("Z| Himmelsverlauf größter Schritt je 1 %:", step, "Stufen")
        XCTAssertLessThanOrEqual(step, 3)
    }

    /// Blau → Weiß → Orange wie am Horizont: *Blau* −100 dunkelt das Blau gleichmäßig zum Weiß hin ab, ohne neues
    /// Helligkeitsmaximum; Weiß und Orange bleiben. Steiler wird der Übergang dabei, weil Weiß kein Blau ist.
    func testMixerBlueToWhiteToOrange() {
        let w = 1000
        func mix(_ a: C, _ b: C, _ t: Float) -> C {
            let g = a + (b - a) * t
            return C(pow(g.x, 2.2), pow(g.y, 2.2), pow(g.z, 2.2))
        }
        let blue = C(0.34, 0.50, 0.74), white = C(repeating: 0.88), orange = C(0.86, 0.60, 0.36)
        let t = texture(w, 8) { x, _ in
            x < 500 ? mix(blue, white, Float(x) / 500) : mix(white, orange, Float(x - 500) / 499)
        }
        func row(_ s: String) -> [Float] {
            let o = renderV2(t, settings(s))
            return (0..<w).map { Self.srgb(Self.lum(o[4 * w + $0])) }
        }
        let a = row(""), b = row("hsl.lum.5=-100")
        func steepest(_ v: [Float]) -> Float { (0..<490).map { v[$0 + 10] - v[$0] }.max()! }
        var back: Float = 0, peak: Float = 0
        for x in 0...500 { peak = max(peak, b[x]); back = max(back, peak - b[x]) }
        print("Z| Blau→Weiß→Orange: Blau", a[0], "->", b[0], "Schritt je 1 %", steepest(a), "->", steepest(b),
              "zurück", back)
        XCTAssertLessThan(b[0], a[0] - 20, "der Regler wirkt im Blau")
        XCTAssertLessThanOrEqual(back, 0.5, "kein neues örtliches Maximum")
        XCTAssertLessThanOrEqual(steepest(b), 2 * steepest(a))
        for x in 500..<w { XCTAssertEqual(b[x], a[x], accuracy: 0.5, "Weiß und Orange bleiben bei \(x)") }
    }

    // MARK: Schärfen

    static func noise(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374761393 &+ y &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xffff) / 65535 * 2 - 1
    }
    /// Standardabweichung in EV in der Mitte; period 0 = Rauschen.
    func spread(_ kv: String, period: Float) -> Float {
        let w = 400, h = 200
        let t = texture(w, h) { x, y in
            let v = period == 0 ? Self.noise(x, y) : sin(2 * .pi * Float(x) / period) * cos(2 * .pi * Float(y) / period)
            return C(repeating: 0.18 * exp2(0.05 * v))
        }
        let o = renderV2(t, settings(kv)).map { log2(max(Self.lum($0), 1e-7)) }
        var v: [Float] = []
        for y in 52..<148 { v += o[(y * w + 104)..<(y * w + 296)] }
        let m = v.reduce(0, +) / Float(v.count)
        return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Float(v.count)).squareRoot()
    }

    func testMasking() {
        let base = spread("", period: 12)
        func gain(_ m: Int) -> Float { spread("sharpen.amount=45 sharpen.detail=30 sharpen.masking=\(m)", period: 12) / base }
        let all = [0, 1, 2, 5, 10, 20, 40, 60, 80, 100].map { ($0, gain($0)) }
        print("Z| Maskieren → Verstärkung feiner Struktur", all)
        XCTAssertLessThan(abs(all[1].1 / all[0].1 - 1), 0.03)
        for i in 1..<all.count { XCTAssertLessThanOrEqual(all[i].1, all[i - 1].1 + 0.002) }
    }

    func testDetailAndRadius() {
        let noise = spread("", period: 0)
        let low = spread("sharpen.amount=100 sharpen.detail=0", period: 0) / noise
        let high = spread("sharpen.amount=100 sharpen.detail=100", period: 0) / noise
        print("Z| Rauschen: Detail 0 ×", low, "Detail 100 ×", high)
        XCTAssertLessThanOrEqual(low, 0.75 * high)
        let base = spread("", period: 24)
        let r = ["2", "3"].map { spread("sharpen.amount=100 sharpen.detail=100 sharpen.radius=\($0)", period: 24) / base }
        print("Z| 24-px-Struktur: Radius 2 ×", r[0], "Radius 3 ×", r[1])
        XCTAssertGreaterThanOrEqual(r[1], 1.15 * r[0])
    }
}
