import Foundation
import Metal
import simd

// Zwei Bausteine für Nachtbilder in Station 4:
// „Lichtverschmutzung“: Der Himmelshintergrund wird aus vielen Stützstellen
// des Himmels als glatte Fläche (Polynom) geschätzt – helle Stellen der Milchstraße und Sterne fallen dabei heraus –
// und abgezogen. Gerechnet wird im entwickelten Bild (Gamma), denn nach Tonkurve und
// Schwarzpunkt ist der Hintergrund im Linearen kein sanfter Verlauf mehr. Es wird nur abgedunkelt: Ecken, die
// dunkler sind als das Ziel, bleiben, wie sie sind (sonst grau verrauscht).
// „Sterne verkleinern“: nur Sterne werden mit einem Minimumfilter
// kleiner, die Milchstraße und der Vordergrund bleiben unverändert.

/// Regler des Bausteins „Lichtverschmutzung“.
public struct SkyBackground: Codable, Equatable, Sendable {
    /// Wie viel des geschätzten Verlaufs abgezogen wird (0…100 %).
    public var strength = 80.0
    /// Farbstich des Hintergrunds entfernen (0…100 %): 100 = neutral grau.
    public var neutral = 70.0
    /// Feinheit der Fläche: 1 = Ebene (linearer Verlauf), 2 = gewölbt, 3 = frei geformt.
    public var degree = 2.0
    public init() {}
}

/// Regler des Bausteins „Sterne verkleinern“.
public struct StarReduce: Codable, Equatable, Sendable {
    /// Wie stark (0…100 %).
    public var amount = 50.0
    /// Radius des Minimumfilters in Pixeln der vollen Auflösung.
    public var size = 1.0
    /// Ab welchem Helligkeitsvorsprung vor der Umgebung ein Punkt als Stern gilt (0…100).
    public var threshold = 5.0
    public init() {}
}

/// Polynom-Koeffizienten (3 Kanäle × 10 Terme) und Zielfarbe für den Kernel.
struct BgCoefGPU {
    var c0 = SIMD4<Float>(), c1 = SIMD4<Float>(), c2 = SIMD4<Float>(), c3 = SIMD4<Float>()
    var c4 = SIMD4<Float>(), c5 = SIMD4<Float>(), c6 = SIMD4<Float>(), c7 = SIMD4<Float>()
    var target = SIMD4<Float>()
    /// x = Stärke 0…1, y = Anzahl Terme (Polynom und Ziel im Gamma-Raum)
    var p = SIMD4<Float>()

    subscript(i: Int) -> Float {
        get { withUnsafeBytes(of: self) { $0.load(fromByteOffset: i * 4, as: Float.self) } }
        set { withUnsafeMutableBytes(of: &self) { $0.storeBytes(of: newValue, toByteOffset: i * 4, as: Float.self) } }
    }
}

enum AstroShaders {
    static let source = #"""

// ---------------------------------------------------------------- Lichtverschmutzung

struct BgCoef { float4 c[8]; float4 target; float4 p; };

inline float bgCoef(constant BgCoef &k, int i) { return k.c[i / 4][i % 4]; }

kernel void skyBackground(texture2d<float, access::read>  src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          constant BgCoef &k [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float u = (float(gid.x) + 0.5) / float(dst.get_width()) * 2.0 - 1.0;
    float v = (float(gid.y) + 0.5) / float(dst.get_height()) * 2.0 - 1.0;
    float t[10] = { 1.0, u, v, u * u, u * v, v * v, u * u * u, u * u * v, u * v * v, v * v * v };
    int n = int(k.p.y);
    float3 b = 0.0;
    for (int i = 0; i < n; i++) {
        b.r += bgCoef(k, i) * t[i];
        b.g += bgCoef(k, 10 + i) * t[i];
        b.b += bgCoef(k, 20 + i) * t[i];
    }
    float4 c = src.read(gid);
    // Abzug je Kanal; insgesamt nie aufhellen (nur der Farbstich darf einzelne Kanäle anheben).
    float3 d = b - k.target.rgb;
    d -= min(lumG(d), 0.0);
    float3 g = toGamma(max(c.rgb, 0.0)) - k.p.x * d;
    dst.write(float4(toLinear(max(g, 0.0)), c.a), gid);
}

// ---------------------------------------------------------------- Sterne verkleinern

// Sternmaske: Punkte, die deutlich heller sind als ihre weichgezeichnete Umgebung (Gamma). p.x = Schwelle.
kernel void starLead(texture2d<float, access::read>  src  [[texture(0)]],
                     texture2d<float, access::read>  soft [[texture(1)]],
                     texture2d<float, access::write> dst  [[texture(2)]],
                     constant float &t [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float lead = lumG(toGamma(max(src.read(gid).rgb, 0.0))) - lumG(toGamma(max(soft.read(gid).rgb, 0.0)));
    dst.write(float4(smoothstep(t, t * 2.0 + 0.02, lead)), gid);
}

// Separabler Minimum- (mode 0, je Kanal) oder Maximumfilter (mode 1) mit Radius r.
kernel void minMaxRGB(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant int2 &dir [[buffer(0)]],
                      constant int2 &rm  [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float4 c = src.read(gid);
    for (int i = -rm.x; i <= rm.x; i++) {
        float4 q = src.read(uint2(clamp(int2(gid) + dir * i, int2(0), mx)));
        c = rm.y == 0 ? min(c, q) : max(c, q);
    }
    dst.write(c, gid);
}

kernel void starReduceCompose(texture2d<float, access::read>  src  [[texture(0)]],
                              texture2d<float, access::read>  mn   [[texture(1)]],
                              texture2d<float, access::read>  mask [[texture(2)]],
                              texture2d<float, access::write> dst  [[texture(3)]],
                              constant float &amount [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    float m = clamp(mask.read(gid).r, 0.0, 1.0) * amount;
    dst.write(float4(mix(c.rgb, mn.read(gid).rgb, m), c.a), gid);
}
"""#
}

extension LightEngine {

    // MARK: Lichtverschmutzung

    /// Stützstellen für den Himmelshintergrund: untere Quantile kleiner Zellen im Himmel (Gamma 2,2), mit Lage −1…1.
    private func backgroundSamples(_ img: MTLTexture, _ a: Adjustment) -> [(u: Double, v: Double, c: SIMD3<Double>)] {
        let s = ctx.readSmall(img, maxSide: 512)
        let skyTex = a.mask.skyEnabled ? skyTexture(img) : nil
        let m = skyTex.map { ctx.readSmall($0, maxSide: 512) }
        let cell = 8
        let gw = s.w / cell, gh = s.h / cell
        var pts: [(u: Double, v: Double, c: SIMD3<Double>)] = []

        var r: [Float] = [], g: [Float] = [], b: [Float] = []
        for cy in 0..<gh {
            for cx in 0..<gw {
                r.removeAll(keepingCapacity: true); g.removeAll(keepingCapacity: true); b.removeAll(keepingCapacity: true)
                for y in (cy * cell)..<(cy * cell + cell) {
                    for x in (cx * cell)..<(cx * cell + cell) {
                        if let m {
                            let mx = min(m.w - 1, x * m.w / s.w), my = min(m.h - 1, y * m.h / s.h)
                            var sky = m.data[my * m.w + mx].x
                            if a.mask.skyInvert { sky = 1 - sky }
                            guard sky > 0.9 else { continue }
                        }
                        let c = s.data[y * s.w + x]
                        r.append(pow(max(c.x, 0), 1 / 2.2)); g.append(pow(max(c.y, 0), 1 / 2.2)); b.append(pow(max(c.z, 0), 1 / 2.2))
                    }
                }
                guard r.count >= cell * cell * 3 / 4 else { continue }
                r.sort(); g.sort(); b.sort()
                let q = r.count * 3 / 10
                let u = (Double(cx) + 0.5) / Double(gw) * 2 - 1, v = (Double(cy) + 0.5) / Double(gh) * 2 - 1
                pts.append((u, v, SIMD3(Double(r[q]), Double(g[q]), Double(b[q]))))
            }
        }
        return pts
    }

    /// Schätzt den Himmelshintergrund von `img` (CPU, ≈ 512 px): Stützstellen = untere Quantile kleiner Zellen im
    /// Himmel, Polynom je Kanal mit Ausreißer-Abweisung (Milchstraße, Wolkenränder nach oben weg).
    func backgroundFit(_ img: MTLTexture, _ a: Adjustment) -> BgCoefGPU {
        let pts = backgroundSamples(img, a)
        var k = BgCoefGPU()
        func lum(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        let deg = Int(a.skyBackground.degree.rounded())
        let n = deg <= 1 ? 3 : (deg == 2 ? 6 : 10)
        guard pts.count >= n * 4 else { return k }
        func terms(_ u: Double, _ v: Double) -> [Double] {
            Array([1, u, v, u * u, u * v, v * v, u * u * u, u * u * v, u * v * v, v * v * v].prefix(n))
        }
        var keep = Array(repeating: true, count: pts.count)
        var coef = [[Double]](repeating: [Double](repeating: 0, count: n), count: 3)
        for _ in 0..<5 {
            for ch in 0..<3 {
                var A = [Double](repeating: 0, count: n * n), rhs = [Double](repeating: 0, count: n)
                for (i, p) in pts.enumerated() where keep[i] {
                    let t = terms(p.u, p.v)
                    for x in 0..<n {
                        rhs[x] += t[x] * p.c[ch]
                        for y in 0..<n { A[x * n + y] += t[x] * t[y] }
                    }
                }
                if let c = StarAligner.solve(A, rhs, n) { coef[ch] = c }
            }
            let res = pts.map { p -> Double in
                let t = terms(p.u, p.v)
                var f = SIMD3<Double>.zero
                for ch in 0..<3 { for i in 0..<n { f[ch] += coef[ch][i] * t[i] } }
                return lum(p.c) - lum(f)
            }
            let kept = res.indices.filter { keep[$0] }.map { res[$0] }.sorted()
            let med = kept[kept.count / 2]
            let spread = kept.map { abs($0 - med) }.sorted()
            let mad = spread[kept.count / 2] * 1.4826 + 1e-6
            let next = res.map { r -> Bool in
                let d = r - med
                return d < 2 * mad && d > -3 * mad
            }
            if next.filter({ $0 }).count < n * 4 || next == keep { break }
            keep = next
        }
        for ch in 0..<3 { for i in 0..<n { k[ch * 10 + i] = Float(coef[ch][i]) } }
        // Ziel: das dunkle Ende des geschätzten Hintergrunds (20 %-Quantil), Farbe zum Teil neutral.
        let fits = pts.indices.filter { keep[$0] }.map { i -> SIMD3<Double> in
            let t = terms(pts[i].u, pts[i].v)
            return SIMD3((0..<n).reduce(0.0) { $0 + coef[0][$1] * t[$1] }, (0..<n).reduce(0.0) { $0 + coef[1][$1] * t[$1] },
                         (0..<n).reduce(0.0) { $0 + coef[2][$1] * t[$1] })
        }
        let sorted = fits.sorted { lum($0) < lum($1) }
        let dark = sorted[sorted.count / 5]
        let tl = max(lum(dark), 0)
        let mean = fits.reduce(SIMD3<Double>.zero, +) / Double(fits.count)
        let cast = lum(mean) > 1e-6 ? mean * (tl / lum(mean)) : SIMD3(repeating: tl)
        let nt = a.skyBackground.neutral / 100
        let target = cast * (1 - nt) + SIMD3(repeating: tl) * nt
        k.target = SIMD4(Float(target.x), Float(target.y), Float(target.z), 0)
        k.p = SIMD4(Float(a.skyBackground.strength / 100), Float(n), 0, 0)
        return k
    }

    public func debugFit(_ img: MTLTexture, _ a: Adjustment) -> String {
        lock.lock(); defer { lock.unlock() }
        let k = backgroundFit(img, a)
        return tr("p=\(k.p) target=\(k.target) r=\((0..<6).map { k[$0] }) g=\((10..<16).map { k[$0] })")
    }

    func backgroundTexture(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let k = backgroundFits[a.id] ?? backgroundFit(skyBase ?? acc, a)
        let out = ctx.makeTexture(acc.width, acc.height)
        ctx.dispatch(cb, "skyBackground", [acc, out]) { $0.set(k, 0) }
        return out
    }

    // MARK: Sterne verkleinern

    func starReduceTexture(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let w = acc.width, h = acc.height
        let s = a.starReduce
        // Radius in Pixeln dieser Auflösung; unter 1 px (Vorschau) anteilig, damit kleine Sterne nicht verschwinden.
        let rw = s.size / fullScale
        let r = Int32(max(1, rw.rounded()))
        let amount = s.amount / 100 * min(1, rw)
        // Umgebung: weichgezeichnet (σ ≈ 3 px der Arbeitsgröße), Sternmaske = Vorsprung davor.
        let sigma: Float = 3, br = Int32(9)
        let t1 = ctx.makeTexture(w, h), soft = ctx.makeTexture(w, h)
        ctx.dispatch(cb, "blurRGBA", [acc, t1]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(br, 1); e.set(sigma, 2) }
        ctx.dispatch(cb, "blurRGBA", [t1, soft]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(br, 1); e.set(sigma, 2) }
        let m0 = ctx.makeTexture(w, h, .r16Float), m1 = ctx.makeTexture(w, h, .r16Float)
        ctx.dispatch(cb, "starLead", [acc, soft, m0]) { $0.set(Float(s.threshold / 100), 0) }
        // Maske um den Filterradius erweitern (der Hof des Sterns gehört dazu), dann leicht weich.
        ctx.dispatch(cb, "minMaxRGB", [m0, m1]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(SIMD2<Int32>(r + 1, 1), 1) }
        ctx.dispatch(cb, "minMaxRGB", [m1, m0]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(SIMD2<Int32>(r + 1, 1), 1) }
        ctx.dispatch(cb, "blurRGBA", [m0, m1]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(Int32(3), 1); e.set(Float(1), 2) }
        ctx.dispatch(cb, "blurRGBA", [m1, m0]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(Int32(3), 1); e.set(Float(1), 2) }
        // Minimum je Kanal
        let n1 = ctx.makeTexture(w, h), n2 = ctx.makeTexture(w, h)
        ctx.dispatch(cb, "minMaxRGB", [acc, n1]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(SIMD2<Int32>(r, 0), 1) }
        ctx.dispatch(cb, "minMaxRGB", [n1, n2]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(SIMD2<Int32>(r, 0), 1) }
        let out = ctx.makeTexture(w, h)
        ctx.dispatch(cb, "starReduceCompose", [acc, n2, m0, out]) { $0.set(Float(amount), 0) }
        return out
    }
}
