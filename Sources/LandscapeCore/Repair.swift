import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd
import UniformTypeIdentifiers

// Bereichsreparatur (Flares, störende Äste): Inhalt aus einem automatisch gesuchten Quellbereich
// kopieren und die Differenz zum Rand glatt ins Innere fortsetzen (Push-Pull-Membran, eine schnelle
// Näherung an Poisson-Blending). So passen Helligkeit und Farbe nahtlos.

enum RepairShaders {
    static let source = #"""

// ---------------------------------------------------------------- Reparatur

// Differenz Ziel − Quelle, nur außerhalb des Strichs bekannt (Gewicht 1), innen unbekannt.
kernel void repairDiff(texture2d<float, access::sample> cur  [[texture(0)]],
                       texture2d<float, access::read>   mask [[texture(1)]],
                       texture2d<float, access::write>  dst  [[texture(2)]],
                       constant float2 &offset [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float2 suv = uv + offset;
    bool inImage = all(suv >= 0.0) && all(suv <= 1.0);
    float w = (mask.read(gid).r < 0.01 && inImage) ? 1.0 : 0.0;
    float3 t = cur.sample(lin, uv).rgb, s = cur.sample(lin, suv).rgb;
    float3 d = t - s;
    // Robust: Randpunkte, an denen Ziel und Quelle stark abweichen (der Rand schneidet eine Kante,
    // z. B. Himmel gegen Fels), zählen kaum – sonst würde die Kante ins Innere verschmiert.
    float3 dg = sign(t) * pow(abs(t), 1.0 / 2.2) - sign(s) * pow(abs(s), 1.0 / 2.2);
    w *= exp(-dot(dg, dg) / (2.0 * 0.22 * 0.22)) + 1e-4;
    dst.write(float4(d * w, w), gid);
}

// Inhaltssensitives Entfernen: bekannte Umgebungspixel (außerhalb der Maske) direkt in die Pyramide.
kernel void repairInpaintInit(texture2d<float, access::sample> cur  [[texture(0)]],
                              texture2d<float, access::read>   mask [[texture(1)]],
                              texture2d<float, access::write>  dst  [[texture(2)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float m = clamp(mask.read(gid).r, 0.0, 1.0);
    float w = m < 0.01 ? 1.0 : 0.0;
    float3 c = cur.sample(lin, uv).rgb;
    dst.write(float4(c * w, w), gid);
}

// Masken mehrerer Striche zusammenfassen.
kernel void maskClear(texture2d<float, access::write> dst [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(0.0), gid);
}
kernel void maskMax(texture2d<float, access::read>       src [[texture(0)]],
                    texture2d<float, access::read_write> dst [[texture(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    dst.write(float4(max(src.read(gid).r, dst.read(gid).r)), gid);
}

// Objekt-Maske weich um einige Pixel erweitern, damit keine Ränder stehen bleiben.
kernel void maskDilate(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant int &radius [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int w = int(src.get_width()), h = int(src.get_height());
    int r = clamp(radius, 1, 16);
    float best = src.read(gid).r;
    if (best < 0.99) {
        for (int dy = -r; dy <= r; dy++) {
            int y = clamp(int(gid.y) + dy, 0, h - 1);
            for (int dx = -r; dx <= r; dx++) {
                float d = length(float2(dx, dy));
                if (d > float(r)) continue;
                int x = clamp(int(gid.x) + dx, 0, w - 1);
                float v = src.read(uint2(x, y)).r;
                float falloff = 1.0 - smoothstep(float(r) * 0.55, float(r), d);
                best = max(best, v * falloff);
            }
        }
    }
    dst.write(float4(best, 0, 0, 1), gid);
}

// Push: 2×2-Mittel der gewichteten Werte.
kernel void pushDown(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    int2 p = int2(gid) * 2;
    float4 s = src.read(uint2(min(p, mx))) + src.read(uint2(min(p + int2(1, 0), mx)))
             + src.read(uint2(min(p + int2(0, 1), mx))) + src.read(uint2(min(p + int2(1, 1), mx)));
    dst.write(s * 0.25, gid);
}

// Pull: wo die feine Stufe wenig Gewicht hat, mit der (bereits gefüllten) groben Stufe auffüllen.
kernel void pullUp(texture2d<float, access::sample>     coarse [[texture(0)]],
                   texture2d<float, access::read_write> fine   [[texture(1)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= fine.get_width() || gid.y >= fine.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(fine.get_width(), fine.get_height());
    float4 c = coarse.sample(lin, uv);
    float3 cn = c.a > 1e-6 ? c.rgb / c.a : float3(0.0);
    float4 f = fine.read(gid);
    float a = clamp(f.a, 0.0, 1.0);
    float3 fn = f.a > 1e-6 ? f.rgb / f.a : float3(0.0);
    fine.write(float4(mix(cn, fn, a), 1.0), gid);
}

// Gerichtetes Textur-Inpainting (8 Strahlen + Varianten): holt Farbe & Struktur aus den nächstgelegenen
// sauberen Rändern mit weicher Winkel- und Tangentialvariation (vermeidet Sternmuster).
kernel void repairInpaintDirectional(texture2d<float, access::sample> cur    [[texture(0)]],
                                     texture2d<float, access::sample> mask   [[texture(1)]],
                                     texture2d<float, access::read>   filled [[texture(2)]],
                                     texture2d<float, access::write>  dst    [[texture(3)]],
                                     constant float2 &offset [[buffer(0)]],
                                     constant int &variant [[buffer(1)]],
                                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 inv = 1.0 / size;
    float2 uv = (float2(gid) + 0.5) * inv;
    float4 c = cur.sample(lin, uv);
    float m = clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    if (m <= 0.001) { dst.write(c, gid); return; }

    int modeVar = variant % 4;
    if (modeVar == 2 && dot(offset, offset) > 1e-8) {
        float2 texel = inv;
        float2 suv = uv + offset;
        float3 src = cur.sample(lin, suv).rgb;
        float3 srcLow = (cur.sample(lin, suv + float2(-6, -6) * texel).rgb
                       + cur.sample(lin, suv + float2( 6, -6) * texel).rgb
                       + cur.sample(lin, suv + float2(-6,  6) * texel).rgb
                       + cur.sample(lin, suv + float2( 6,  6) * texel).rgb
                       + cur.sample(lin, suv + float2(-3,  0) * texel).rgb
                       + cur.sample(lin, suv + float2( 3,  0) * texel).rgb
                       + cur.sample(lin, suv + float2( 0, -3) * texel).rgb
                       + cur.sample(lin, suv + float2( 0,  3) * texel).rgb) * 0.125;
        float3 patch = filled.read(gid).rgb + (src - srcLow) * 0.90;
        dst.write(float4(mix(c.rgb, max(patch, 0.0), m), c.a), gid);
        return;
    }

    float rot = float(variant) * 0.392699;
    float cr = cos(rot), sr = sin(rot);
    float stepPx = max(size.x, size.y) > 1200.0 ? 2.0 : 1.0;
    float bandScale = (modeVar == 2) ? 64.0 : 44.0;
    float band = max(bandScale * (max(size.x, size.y) / 2000.0), 16.0);
    // Sanftes räumliches Rauschen entlang der Tangente verhindert sternförmige Muster in der Mitte.
    float h = fract(sin(dot(float2(gid) + float(variant) * 17.3, float2(12.9898, 78.233))) * 43758.5453);
    float3 sum = float3(0.0);
    float wSum = 0.0;

    for (int d = 0; d < 8; d++) {
        float ang = float(d) * 0.78539816 + rot;
        float2 dir = float2(cos(ang), sin(ang));
        float2 perp = float2(-dir.y, dir.x);
        float hitDist = -1.0;
        for (int k = 1; k <= 220; k++) {
            float dist = float(k) * stepPx;
            float2 p = float2(gid) + 0.5 + dir * dist;
            if (p.x < 1.0 || p.y < 1.0 || p.x >= size.x - 1.0 || p.y >= size.y - 1.0) break;
            if (mask.sample(lin, p * inv).r < 0.02) {
                hitDist = dist;
                break;
            }
        }
        if (hitDist > 0.0) {
            float jitter = (h - 0.5) * min(hitDist * 0.35, 10.0);
            float2 b = float2(gid) + 0.5 + dir * (hitDist + 4.0) + perp * jitter;
            float t = fmod(hitDist + float(variant) * 7.0, 2.0 * band);
            float s = t < band ? t : 2.0 * band - t;
            float2 sampleUV = clamp((b + dir * s) * inv, float2(0.001), float2(0.999));
            float3 col = cur.sample(lin, sampleUV).rgb;
            float w = 1.0 / (hitDist * hitDist + 24.0);
            if (modeVar == 1) { w *= (1.0 + 3.0 * abs(dir.x) * abs(dir.x)); }
            sum += col * w;
            wSum += w;
        }
    }
    float3 smoothFill = filled.read(gid).rgb;
    float3 dirFill = wSum > 1e-8 ? (sum / wSum) : smoothFill;
    float3 inpainted = (modeVar == 3) ? mix(dirFill, smoothFill, 0.65) : mix(dirFill, smoothFill, 0.12);
    dst.write(float4(mix(c.rgb, max(inpainted, 0.0), m), c.a), gid);
}

// Ergebnis: Quelle + geglättete Differenz, mit der Strichmaske über das Bild.
kernel void repairCompose(texture2d<float, access::sample> cur    [[texture(0)]],
                          texture2d<float, access::read>   mask   [[texture(1)]],
                          texture2d<float, access::read>   filled [[texture(2)]],
                          texture2d<float, access::write>  dst    [[texture(3)]],
                          constant float2 &offset [[buffer(0)]],
                          constant int &mode [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float4 c = cur.sample(lin, uv);
    float m = clamp(mask.read(gid).r, 0.0, 1.0);
    if (m <= 0.0) { dst.write(c, gid); return; }
    // 0 = Reparieren (Membran), 1 = Stempel, 2 = Stempel Abdunkeln, 3 = Stempel Aufhellen, 4 = Entfernen (Inhalt).
    float3 src = cur.sample(lin, uv + offset).rgb;
    float3 inpainted = filled.read(gid).rgb;
    if (mode == 4 && dot(offset, offset) > 1e-8) {
        float2 texel = 1.0 / float2(cur.get_width(), cur.get_height());
        float2 suv = uv + offset;
        float3 srcLow = (cur.sample(lin, suv + float2(-6, -6) * texel).rgb
                       + cur.sample(lin, suv + float2( 6, -6) * texel).rgb
                       + cur.sample(lin, suv + float2(-6,  6) * texel).rgb
                       + cur.sample(lin, suv + float2( 6,  6) * texel).rgb
                       + cur.sample(lin, suv + float2(-3,  0) * texel).rgb
                       + cur.sample(lin, suv + float2( 3,  0) * texel).rgb
                       + cur.sample(lin, suv + float2( 0, -3) * texel).rgb
                       + cur.sample(lin, suv + float2( 0,  3) * texel).rgb) * 0.125;
        inpainted += (src - srcLow) * 0.85;
    }
    float3 healed = mode == 4 ? inpainted
                  : mode == 0 ? src + filled.read(gid).rgb
                  : mode == 2 ? min(c.rgb, src)
                  : mode == 3 ? max(c.rgb, src)
                  : src;
    dst.write(float4(mix(c.rgb, max(healed, 0.0), m), c.a), gid);
}
"""#
}

extension LightEngine {
    /// Strich- oder Objektmaske in der Größe w×h (weiche Kante), zwischengespeichert.
    func strokeMask(_ s: RepairStroke, _ w: Int, _ h: Int) -> MTLTexture {
        var hs = Hasher()
        hs.combine(s.points); hs.combine(s.radius); hs.combine(allBytes: s.maskData); hs.combine(s.expand)
        hs.combine(s.mode == nil || s.mode == .heal || s.mode == .inpaint)
        hs.combine(w); hs.combine(h); hs.combine(fullScale)
        let key = hs.finalize()
        if let m = strokeMasks[key] { return m }
        let m = ctx.makeTexture(w, h, .r16Float)
        if let data = s.maskData, let buf = grayMask(data, w, h, quality: .high) {
            let raw = ctx.makeTexture(w, h, .r8Unorm, storage: .shared)
            raw.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: buf, bytesPerRow: w)
            let baseR = max(3, min(14, Int(round(Double(min(w, h)) * 0.005))))
            let radius = Int32(max(1, min(24, baseR + Int((s.expand ?? 0).rounded()))))
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "maskDilate", [raw, m]) { $0.set(radius, 0) }
            cb.commit(); cb.waitUntilCompleted()
        } else {
            ctx.fill(m, white: false)
            var b = Brush()
            b.hardness = 0.7; b.opacity = 1; b.white = true
            let r = Float(s.radius / fullScale * Double(w) / Double(max(width, 1)))
            ctx.paintMask(m, points: s.points.map { CGPoint(x: $0[0] * Double(w), y: $0[1] * Double(h)) }, radius: r, brush: b)
        }
        if strokeMasks.count > 64 { strokeMasks.removeAll() }
        strokeMasks[key] = m
        return m
    }

    /// Alle Striche einer Reparatur-Ebene als eine Maske (für die Maskenansicht).
    func strokesTexture(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let all = ctx.makeTexture(acc.width, acc.height, .r16Float)
        ctx.dispatch(cb, "maskClear", [all])
        for s in a.repairs { ctx.dispatch(cb, "maskMax", [strokeMask(s, acc.width, acc.height), all]) }
        return all
    }

    /// Reparatur: Ergebnis-Textur mit allen Strichen (nacheinander, spätere sehen frühere).
    func repairTexture(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let w = acc.width, h = acc.height
        var cur = ctx.makeTexture(w, h)
        ctx.encodeCopy(cb, acc, to: cur)
        guard !a.repairs.isEmpty else { return cur }
        // Pyramide einmal anlegen, für jeden Strich wiederverwenden.
        var levels = [ctx.makeTexture(w, h, .rgba16Float)]
        while levels.last!.width > 1 || levels.last!.height > 1 {
            let p = levels.last!
            levels.append(ctx.makeTexture(max(1, (p.width + 1) / 2), max(1, (p.height + 1) / 2), .rgba16Float))
        }
        for s in a.repairs {
            let mask = strokeMask(s, w, h)
            let off = SIMD2<Float>(Float(s.offset[0]), Float(s.offset[1]))
            let mode = (s.mode ?? .heal).gpu
            if mode == 4, s.fill?.isPending == true { continue }
            if mode == 4, let f = s.fill, let plan = planTexture(f) {
                let box = SIMD4<Float>(Float(f.box[0]), Float(f.box[1]), Float(f.box[2]), Float(f.box[3]))
                ctx.dispatch(cb, "fillDiff", [cur, mask, plan, levels[0]]) { $0.set(box, 0) }
                for k in 1..<levels.count { ctx.dispatch(cb, "pushDown", [levels[k - 1], levels[k]]) }
                for k in stride(from: levels.count - 2, through: 0, by: -1) { ctx.dispatch(cb, "pullUp", [levels[k + 1], levels[k]]) }
                let next = ctx.makeTexture(w, h)
                ctx.dispatch(cb, "fillCompose", [cur, mask, plan, levels[0], next]) { $0.set(box, 0) }
                cur = next
                continue
            }
            if mode == 0 || mode == 4 {
                if mode == 4 {
                    ctx.dispatch(cb, "repairInpaintInit", [cur, mask, levels[0]])
                } else {
                    ctx.dispatch(cb, "repairDiff", [cur, mask, levels[0]]) { $0.set(off, 0) }
                }
                for k in 1..<levels.count { ctx.dispatch(cb, "pushDown", [levels[k - 1], levels[k]]) }
                for k in stride(from: levels.count - 2, through: 0, by: -1) {
                    ctx.dispatch(cb, "pullUp", [levels[k + 1], levels[k]])
                }
            }
            let next = ctx.makeTexture(w, h)
            if mode == 4 {
                let variant = Int32(s.variant ?? 0)
                ctx.dispatch(cb, "repairInpaintDirectional", [cur, mask, levels[0], next]) {
                    $0.set(off, 0); $0.set(variant, 1)
                }
            } else {
                ctx.dispatch(cb, "repairCompose", [cur, mask, levels[0], next]) { $0.set(off, 0); $0.set(mode, 1) }
            }
            cur = next
        }
        return cur
    }

    /// Sucht einen passenden Quellbereich für einen Strich: Ring um den Strich in Ziel und verschobener
    /// Quelle möglichst ähnlich, Quelle darf den Strich nicht überdecken. Liefert den normierten Versatz.
    public func findSource(for s: RepairStroke, in tex: MTLTexture) -> [Double] {
        guard !s.points.isEmpty || s.maskData != nil else { return [0, 0] }
        lock.lock(); defer { lock.unlock() }
        let (img, w, h) = gammaPixels(tex)
        let r = max(1.5, s.radius / fullScale * Double(w) / Double(max(tex.width, 1)))
        let area: SourceArea
        if let data = s.maskData, s.points.isEmpty, let mask = grayMask(data, w, h, quality: .default) {
            guard let found = maskArea(mask, w, h) else { return [0, 0] }
            area = found
        } else {
            guard let found = strokeArea(s.points, radius: r, w, h) else { return s.offset }
            area = found
        }
        guard !area.inside.isEmpty, area.maxX > area.minX, area.maxY > area.minY else { return [0, 0] }
        let extent = max(Double(area.maxX - area.minX), Double(area.maxY - area.minY))
        guard let best = bestOffset(img, w, h, area, extent: extent) else {
            return s.mode == .inpaint ? [0, 0] : [Double(max(extent, area.radius * 3)) / Double(w), 0]
        }
        return [Double(best.dx) / Double(w), Double(best.dy) / Double(h)]
    }

    /// Das auf höchstens 512 px verkleinerte Bild in Gamma-Werten, damit Unterschiede in dunklen Bereichen zählen.
    private func gammaPixels(_ tex: MTLTexture) -> (img: [SIMD3<Float>], w: Int, h: Int) {
        let cb = ctx.queue.makeCommandBuffer()!
        let small = ctx.downscale(tex, maxSide: 512, cb)
        let shared = ctx.makeTexture(small.width, small.height, .rgba16Float, storage: .shared)
        ctx.encodeCopy(cb, small, to: shared)
        cb.commit(); cb.waitUntilCompleted()
        let w = shared.width, h = shared.height
        var px = [Float16](repeating: 0, count: w * h * 4)
        shared.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var img = [SIMD3<Float>](repeating: .zero, count: w * h)
        for i in 0..<(w * h) {
            img[i] = SIMD3(pow(max(Float(px[i * 4]), 0), 1 / 2.2), pow(max(Float(px[i * 4 + 1]), 0), 1 / 2.2),
                           pow(max(Float(px[i * 4 + 2]), 0), 1 / 2.2))
        }
        return (img, w, h)
    }

    /// Strich im verkleinerten Bild: seine Pixel, der Vergleichsring darum und der Rahmen um beides.
    private struct SourceArea {
        var inside: Set<Int>
        var ring: [Int]
        var minX, maxX, minY, maxY: Int
        /// Halbe Strichbreite; bei Masken die Ringbreite.
        var radius: Double
    }

    /// Bereich eines Maskenstrichs; nil, wenn die Maske leer ist.
    private func maskArea(_ buf: [UInt8], _ w: Int, _ h: Int) -> SourceArea? {
        var inside = Set<Int>(), ring: [Int] = []
        var minX = w - 1, maxX = 0, minY = h - 1, maxY = 0
        for y in 0..<h {
            for x in 0..<w where buf[y * w + x] > 75 {
                inside.insert(y * w + x)
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard !inside.isEmpty else { return nil }
        let band = 4
        minX = max(0, minX - band); maxX = min(w - 1, maxX + band)
        minY = max(0, minY - band); maxY = min(h - 1, maxY + band)
        for y in minY...maxY {
            for x in minX...maxX {
                let idx = y * w + x
                guard !inside.contains(idx) else { continue }
                var near = false
                for dy in -band...band where !near && y + dy >= 0 && y + dy < h {
                    for dx in -band...band where x + dx >= 0 && x + dx < w {
                        if inside.contains((y + dy) * w + (x + dx)) { near = true; break }
                    }
                }
                if near { ring.append(idx) }
            }
        }
        return SourceArea(inside: inside, ring: ring, minX: minX, maxX: maxX, minY: minY, maxY: maxY, radius: Double(band))
    }

    /// Bereich eines gemalten Strichs mit halber Breite `r`; nil, wenn er außerhalb des Bilds liegt oder keine Punkte hat
    /// (Maskenstrich mit unlesbarer Maske).
    private func strokeArea(_ points: [[Double]], radius r: Double, _ w: Int, _ h: Int) -> SourceArea? {
        guard !points.isEmpty else { return nil }
        let pts = points.map { SIMD2(Double($0[0]) * Double(w), Double($0[1]) * Double(h)) }
        let band = max(2.0, r * 0.6)
        let minX = max(0, Int((pts.map(\.x).min()! - r - band).rounded(.down)))
        let maxX = min(w - 1, Int((pts.map(\.x).max()! + r + band).rounded(.up)))
        let minY = max(0, Int((pts.map(\.y).min()! - r - band).rounded(.down)))
        let maxY = min(h - 1, Int((pts.map(\.y).max()! + r + band).rounded(.up)))
        guard maxX > minX, maxY > minY else { return nil }
        var inside = Set<Int>(), ring: [Int] = []
        let step = max(1, Int(r / 2))
        let sample = stride(from: 0, to: pts.count, by: step).map { pts[$0] } + [pts.last!]
        for y in minY...maxY {
            for x in minX...maxX {
                let q = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
                let d = sample.map { simd_length(q - $0) }.min()!
                if d <= r { inside.insert(y * w + x) } else if d <= r + band { ring.append(y * w + x) }
            }
        }
        return SourceArea(inside: inside, ring: ring, minX: minX, maxX: maxX, minY: minY, maxY: maxY, radius: r)
    }

    /// Probiert Versätze auf Kreisen um den Strich; nil, wenn keiner ins Bild passt, ohne den Strich zu überdecken.
    private func bestOffset(_ img: [SIMD3<Float>], _ w: Int, _ h: Int, _ area: SourceArea,
                            extent: Double) -> (dx: Int, dy: Int)? {
        let inside = area.inside, ring = area.ring, r = area.radius
        // Feste Reihenfolge: Die Summe unten hinge sonst in der letzten Stelle vom Programmstart ab.
        let pixels = inside.sorted()
        var best = (dx: 0, dy: 0), bestCost = Double.infinity
        for dist in [0.8, 1.1, 1.5, 2.0, 2.8, 4.0, 5.5] {
            let d = max(extent * 0.5, r * 1.2) * dist + r
            for k in 0..<24 {
                let ang = Double(k) / 24 * 2 * .pi
                let dx = Int((cos(ang) * d).rounded()), dy = Int((sin(ang) * d).rounded())
                guard area.minX + dx >= 0, area.maxX + dx < w, area.minY + dy >= 0, area.maxY + dy < h else { continue }
                // Quelle darf den Strich nicht enthalten.
                var overlap = 0
                for i in pixels where inside.contains(i + dy * w + dx) { overlap += 1 }
                if overlap > 0 { continue }
                var cost = 0.0
                for i in ring {
                    let e = img[i] - img[i + dy * w + dx]
                    cost += Double(simd_dot(e, e))
                }
                // Innen: Struktur der Quelle soll zur Umgebung passen (kein heller Fleck hineinkopieren).
                var mean = SIMD3<Float>(), n: Float = 0
                for i in ring { mean += img[i]; n += 1 }
                mean /= max(n, 1)
                var inner = 0.0
                for i in pixels { let e = img[i + dy * w + dx] - mean; inner += Double(simd_dot(e, e)) }
                cost = cost / Double(max(ring.count, 1)) + 0.5 * inner / Double(max(inside.count, 1))
                cost *= 1 + 0.03 * dist   // näher ist besser
                if cost < bestCost { bestCost = cost; best = (dx, dy) }
            }
        }
        return bestCost == .infinity ? nil : best
    }

    /// Zeichnet ein Masken-PNG als 8-Bit-Graustufen in w×h; nil, wenn die Daten kein PNG sind.
    private func grayMask(_ data: Data, _ w: Int, _ h: Int, quality: CGInterpolationQuality) -> [UInt8]? {
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h)
        buf.withUnsafeMutableBytes { bytes in
            if let cgCtx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                cgCtx.interpolationQuality = quality
                cgCtx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        return buf
    }

    /// Kodiert eine r16Float-Maskentextur (0…1) als kompaktes 8-Bit-Graustufen-PNG für `RepairStroke.maskData`.
    public func maskPNGData(from tex: MTLTexture) -> Data? {
        lock.lock(); defer { lock.unlock() }
        let w = tex.width, h = tex.height
        let shared = ctx.makeTexture(w, h, .r16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.encodeCopy(cb, tex, to: shared)
        cb.commit(); cb.waitUntilCompleted()
        var px = [Float16](repeating: 0, count: w * h)
        shared.getBytes(&px, bytesPerRow: w * 2, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var bytes = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            bytes[i] = UInt8(clamping: Int((min(max(Float(px[i]), 0), 1) * 255).rounded()))
        }
        let cs = CGColorSpaceCreateDeviceGray()
        guard let cgCtx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let cg = cgCtx.makeImage(),
              let out = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
