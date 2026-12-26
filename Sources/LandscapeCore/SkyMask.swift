import Foundation
import Metal
import simd

// Himmel automatisch auswählen – ohne fremdes KI-Modell:
// 1. grob (512 px): helle, strukturarme Bereiche, die mit dem oberen Rand verbunden sind,
// 2. Farbmodell Himmel/Boden aus den sicheren Bereichen, erneut vom oberen Rand aus verbunden,
// 3. Kante in Arbeitsauflösung: im unsicheren Band (≈ ±3 Zellen) entscheidet jedes Pixel, ob es der lokalen
//    Himmels- oder Bodenfarbe näher liegt – so folgt die Maske Fels, Bäumen und Ästen ohne Hof.

enum SkyShaders {
    static let source = #"""

// ---------------------------------------------------------------- Himmelsmaske (Kante)

// Kante in voller Auflösung: im unsicheren Band der groben Maske entscheidet jedes Pixel, ob es der lokalen
// Himmels- oder Bodenfarbe näher liegt (3×3 gemittelt gegen Rauschen). p.x = Übergangsbreite.
kernel void skyRefine(texture2d<float, access::read>   guide [[texture(0)]],
                      texture2d<float, access::sample> skyC  [[texture(1)]],
                      texture2d<float, access::sample> gndC  [[texture(2)]],
                      texture2d<float, access::sample> low   [[texture(3)]],
                      texture2d<float, access::write>  dst   [[texture(4)]],
                      constant float &tau [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float l = clamp(low.sample(lin, uv).r, 0.0, 1.0);
    if (l > 0.97) { dst.write(float4(1.0), gid); return; }
    if (l < 0.03) { dst.write(float4(0.0), gid); return; }
    int2 mx = int2(guide.get_width(), guide.get_height()) - 1;
    float3 c = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++)
            c += pow(clamp(guide.read(uint2(clamp(int2(gid) + int2(i, j), int2(0), mx))).rgb, 0.0, 1.0), 1.0 / 2.2);
    c /= 9.0;
    float ds = length(c - skyC.sample(lin, uv).rgb), dg = length(c - gndC.sample(lin, uv).rgb);
    dst.write(float4(smoothstep(-tau, tau, dg - ds)), gid);
}
"""#
}

extension MetalContext {
    /// Himmelsmaske (r16Float, weiß = Himmel) in der Größe der Textur, höchstens 4096 px lange Seite.
    public func skyMask(_ tex: MTLTexture) -> MTLTexture {
        let (low, skyC, gndC) = skyLow(tex)
        var cb = queue.makeCommandBuffer()!
        let guide = downscale(tex, maxSide: 4096, cb)
        cb.commit(); cb.waitUntilCompleted()
        let out = makeTexture(guide.width, guide.height, .r16Float)
        cb = queue.makeCommandBuffer()!
        dispatch(cb, "skyRefine", [guide, skyC, gndC, low, out]) { $0.set(Float(0.015), 0) }
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    /// Grobe Himmelswahrscheinlichkeit (≤ 512 px) als r32Float-Textur.
    func skyLow(_ tex: MTLTexture) -> (mask: MTLTexture, sky: MTLTexture, ground: MTLTexture) {
        let s = readSmall(tex, maxSide: 512)
        let w = s.w, h = s.h, n = w * h
        let rgb = s.data.map { c in SIMD3<Float>(pow(min(max(c.x, 0), 1), 1 / 2.2), pow(min(max(c.y, 0), 1), 1 / 2.2),
                                                  pow(min(max(c.z, 0), 1), 1 / 2.2)) }
        let L0 = rgb.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        // 3×3-Median: Sterne und Rauschen zählen nicht als Struktur.
        var L = L0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                var v: [Float] = []
                v.reserveCapacity(9)
                for j in -1...1 { for k in -1...1 { v.append(L0[(y + j) * w + x + k]) } }
                v.sort()
                L[y * w + x] = v[4]
            }
        }
        // Struktur: Sobel-Betrag der Helligkeit.
        var G = [Float](repeating: 0, count: n)
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let gx = L[i - w + 1] + 2 * L[i + 1] + L[i + w + 1] - L[i - w - 1] - 2 * L[i - 1] - L[i + w - 1]
                let gy = L[i + w - 1] + 2 * L[i + w] + L[i + w + 1] - L[i - w - 1] - 2 * L[i - w] - L[i - w + 1]
                G[i] = (gx * gx + gy * gy).squareRoot() / 4
            }
        }
        // Himmel = passende Helligkeitsklasse UND glatt. Welche Klasse Himmel ist, entscheidet der obere Rand (tags und
        // zur blauen Stunde meist die hellere, nachts über angestrahltem Fels die dunklere).
        let t = Self.otsu(L)
        let topRows = max(2, h / 30)
        let topMean = L.prefix(topRows * w).reduce(0, +) / Float(topRows * w)
        let darkSky = topMean < t
        var sky = (0..<n).map { i -> Double in
            let v = darkSky ? (t + 0.06) - L[i] : L[i] - (t - 0.06)
            let b = Double(min(max(v / 0.1, 0), 1))
            let flat = Double(1 - min(max((G[i] - 0.02) / 0.06, 0), 1))
            return b * (0.3 + 0.7 * flat)
        }
        var conn = Self.widestPathFromTop(sky, w, h)
        // Farbmodell aus sicheren Bereichen; Wolkenränder (Struktur) bekommen so ihre Himmelsfarbe zurück.
        let sureSky = (0..<n).filter { conn[$0] > 0.6 }
        let sureGround = (0..<n).filter { conn[$0] < 0.08 && $0 / w > h / 4 }
        if sureSky.count > 50 && sureGround.count > 50 {
            let ms = Self.gaussian(sureSky.map { rgb[$0] }), mg = Self.gaussian(sureGround.map { rgb[$0] })
            sky = (0..<n).map { i in
                let ds = ms.nll(rgb[i]), dg = mg.nll(rgb[i])
                let pc = 1 / (1 + exp(min(max(ds - dg, -30), 30)))
                return min(1, 0.5 * pc + 0.5 * pc * Double(conn[i] > 0.3 ? 1 : conn[i] / 0.3))
            }
            conn = Self.widestPathFromTop(sky, w, h)
        }
        let f = (0..<n).map { i -> Float in
            let v = min(sky[i], conn[i])
            let t2 = min(max((v - 0.3) / 0.4, 0), 1)
            return Float(t2 * t2 * (3 - 2 * t2))
        }
        // Unsicheres Band verbreitern (≈ ±3 Zellen): dort entscheidet später jedes Pixel selbst.
        var band = f
        do {
            let r = 4, sig: Float = 1.8
            let k = (-r...r).map { exp(-Float($0 * $0) / (2 * sig * sig)) }
            let ks = k.reduce(0, +)
            var tmp = band
            for y in 0..<h { for x in 0..<w {
                var s: Float = 0
                for d in -r...r { s += k[d + r] * f[y * w + min(max(x + d, 0), w - 1)] }
                tmp[y * w + x] = s / ks
            } }
            for y in 0..<h { for x in 0..<w {
                var s: Float = 0
                for d in -r...r { s += k[d + r] * tmp[min(max(y + d, 0), h - 1) * w + x] }
                band[y * w + x] = s / ks
            } }
        }
        let out = makeTexture(w, h, .r32Float, storage: .shared)
        band.withUnsafeMutableBytes { out.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        return (out, localColorMean(rgb, f, w, h) { $0 > 0.8 }, localColorMean(rgb, f, w, h) { $0 < 0.2 })
    }

    // Lokale Himmels- und Bodenfarbe aus den sicheren Bereichen (normierte Faltung, σ ≈ 2 % der Breite).
    func localColorMean(_ rgb: [SIMD3<Float>], _ f: [Float], _ w: Int, _ h: Int,
                        _ sel: (Float) -> Bool) -> MTLTexture {
        let n = w * h
        var acc = [SIMD4<Float>](repeating: .zero, count: n)
        var global = SIMD4<Float>.zero
        for i in 0..<n where sel(f[i]) { acc[i] = SIMD4(rgb[i], 1); global += acc[i] }
        let sigma = max(3.0, Double(w) / 50), r = Int(sigma * 2.5)
        let k = (-r...r).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        var tmp = acc
        for y in 0..<h { for x in 0..<w {
            var s = SIMD4<Float>.zero
            for d in -r...r { let xx = min(max(x + d, 0), w - 1); s += k[d + r] * acc[y * w + xx] }
            tmp[y * w + x] = s
        } }
        for y in 0..<h { for x in 0..<w {
            var s = SIMD4<Float>.zero
            for d in -r...r { let yy = min(max(y + d, 0), h - 1); s += k[d + r] * tmp[yy * w + x] }
            acc[y * w + x] = s
        } }
        let g = global.w > 0 ? global / global.w : SIMD4(0.5, 0.5, 0.5, 1)
        var data = [Float](repeating: 0, count: n * 4)
        for i in 0..<n {
            let a = acc[i]
            // Wenig Stützstellen in der Nähe: zum globalen Mittel der Klasse hin.
            let wgt = a.w / (a.w + 0.05)
            let c = a.w > 1e-6 ? (a / a.w) * wgt + g * (1 - wgt) : g
            data[i * 4] = c.x; data[i * 4 + 1] = c.y; data[i * 4 + 2] = c.z; data[i * 4 + 3] = 1
        }
        let t = makeTexture(w, h, .rgba32Float, storage: .shared)
        data.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 16) }
        return t
    }

    static func otsu(_ v: [Float]) -> Float {
        var hist = [Double](repeating: 0, count: 256)
        for x in v { hist[min(255, max(0, Int(x * 255)))] += 1 }
        let total = Double(v.count)
        let sumAll = (0..<256).reduce(0.0) { $0 + Double($1) * hist[$1] }
        var wB = 0.0, sumB = 0.0, best = 0.0, t = 128
        for i in 0..<256 {
            wB += hist[i]
            guard wB > 0, wB < total else { continue }
            sumB += Double(i) * hist[i]
            let mB = sumB / wB, mF = (sumAll - sumB) / (total - wB)
            let between = wB * (total - wB) * (mB - mF) * (mB - mF)
            if between > best { best = between; t = i }
        }
        return Float(t) / 255
    }

    /// Breitester Pfad vom oberen Rand: max über Wege des Minimums entlang des Weges.
    static func widestPathFromTop(_ m: [Double], _ w: Int, _ h: Int, maxPasses: Int = 80) -> [Double] {
        var conn = [Double](repeating: 0, count: w * h)
        for x in 0..<w { conn[x] = m[x] }
        for _ in 0..<maxPasses {
            var changed = false
            for pass in 0..<2 {
                let ys = pass == 0 ? Array(0..<h) : Array((0..<h).reversed())
                let xs = pass == 0 ? Array(0..<w) : Array((0..<w).reversed())
                for y in ys {
                    for x in xs {
                        let i = y * w + x
                        var best = conn[i]
                        if x > 0 { best = max(best, min(m[i], conn[i - 1])) }
                        if x < w - 1 { best = max(best, min(m[i], conn[i + 1])) }
                        if y > 0 { best = max(best, min(m[i], conn[i - w])) }
                        if y < h - 1 { best = max(best, min(m[i], conn[i + w])) }
                        if best > conn[i] + 1e-6 { conn[i] = best; changed = true }
                    }
                }
            }
            if !changed { break }
        }
        return conn
    }

    struct Gauss {
        let mean: SIMD3<Double>
        let inv: simd_double3x3
        let logDet: Double
        func nll(_ x: SIMD3<Float>) -> Double {
            let d = SIMD3<Double>(Double(x.x), Double(x.y), Double(x.z)) - mean
            return 0.5 * simd_dot(d, inv * d) + 0.5 * logDet
        }
    }

    static func gaussian(_ xs: [SIMD3<Float>]) -> Gauss {
        let n = Double(xs.count)
        var m = SIMD3<Double>()
        for x in xs { m += SIMD3(Double(x.x), Double(x.y), Double(x.z)) }
        m /= n
        var c = simd_double3x3(0)
        for x in xs {
            let d = SIMD3(Double(x.x), Double(x.y), Double(x.z)) - m
            c += simd_double3x3(columns: (d * d.x, d * d.y, d * d.z))
        }
        c = c * (1 / n) + simd_double3x3(diagonal: SIMD3(repeating: 0.0004))
        return Gauss(mean: m, inv: c.inverse, logDet: log(max(c.determinant, 1e-30)))
    }
}

extension CompositeEngine {
    /// Himmel (oder Vordergrund) als Maske der Ebene, berechnet aus der Basis. Nicht aus dem Bild darunter: Dort
    /// scheint am Rand, wo verschobene Ebenen nicht hinreichen, die hellere Basis als Streifen durch, und die
    /// Erkennung hielt den dunkleren Himmel daneben für Vordergrund.
    public func applySkyMask(_ p: Project, layer id: UUID, foreground: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        guard p.layers.contains(where: { $0.id == id }) else { return }
        let src = try alignedTexture(p.layers[0], p)
        let sky = ctx.autoSkyMask(src, process: p.develop.process ?? 1)
        let m = ctx.makeTexture(width, height, .r16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "fillOne", [m])
        ctx.dispatch(cb, "maskMultiply", [m, sky], grid: m)
        if foreground { ctx.dispatch(cb, "invertMask", [m]) }
        cb.commit(); cb.waitUntilCompleted()
        setMask(id, m)
        maskRev[id, default: 0] += 1
    }
}
