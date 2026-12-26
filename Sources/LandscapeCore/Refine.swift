import CoreGraphics
import Foundation
import Metal
import simd

// Phase 3b: Arbeit an den Säumen eines Composites – Kurve nur für eine Ebene, Maske verfeinern,
// lokale Verformung (statt „Bearbeiten › Transformieren › Verformen“ von Hand).

enum RefineShaders {
    static let source = #"""

// ---------------------------------------------------------------- Phase 3b

// Wie warpHomography, aber vorher um ein grobes Verschiebungsfeld (normiert, bilinear) versetzt.
kernel void warpHomographyField(texture2d<float, access::sample> src   [[texture(0)]],
                                texture2d<float, access::sample> field [[texture(1)]],
                                texture2d<float, access::write>  dst   [[texture(2)]],
                                constant float3x3 &M [[buffer(0)]],
                                uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 pos = float2(gid) + 0.5;
    float2 d = field.sample(lin, pos / size).rg * size;
    float3 p = M * float3(pos + d, 1.0);
    float2 q = p.xy / p.z;
    float w = src.get_width(), h = src.get_height();
    bool inside = q.x >= 2.0 && q.y >= 2.0 && q.x <= w - 2.0 && q.y <= h - 2.0;
    float4 c = src.sample(s, q);
    dst.write(float4(c.rgb, inside ? 1.0 : 0.0), gid);
}

// Maske verkleinern (Minimum) oder erweitern (Maximum), separabel: dir = (1,0) oder (0,1).
kernel void maskMinMax(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant int2 &dir [[buffer(0)]],
                       constant int2 &radiusMax [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float v = src.read(gid).r;
    for (int k = -radiusMax.x; k <= radiusMax.x; k++) {
        float o = src.read(uint2(clamp(int2(gid) + dir * k, int2(0), mx))).r;
        v = radiusMax.y != 0 ? max(v, o) : min(v, o);
    }
    dst.write(float4(v), gid);
}

// Tonwertkorrektur und Dichte auf der Maske: p = (schwarz, weiß, dichte) in 0…1.
kernel void maskLevels(texture2d<float, access::read_write> m [[texture(0)]],
                       constant float4 &p [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= m.get_width() || gid.y >= m.get_height()) return;
    float v = clamp((m.read(gid).r - p.x) / max(p.y - p.x, 1e-3), 0.0, 1.0);
    v = 1.0 - p.z * (1.0 - v);
    m.write(float4(v), gid);
}

// Clipping-Warnung: ausgefressene Lichter rot, abgesoffene Tiefen blau.
kernel void clipOverlay(texture2d<float, access::read_write> t [[texture(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    if (max3(c.r, c.g, c.b) >= 0.999) c.rgb = float3(1.0, 0.0, 0.0);
    else if (max3(c.r, c.g, c.b) <= 0.0015) c.rgb = float3(0.0, 0.15, 1.0);
    t.write(c, gid);
}

// Gradationskurve (Tabelle: RGB, R, G, B) im Gamma-Raum auf eine Ebene; Alpha bleibt.
kernel void layerCurves(texture2d<float, access::read>   src [[texture(0)]],
                        texture2d<float, access::sample> lut [[texture(1)]],
                        texture2d<float, access::write>  dst [[texture(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    float3 g = toGamma(c.rgb);
    g = float3(lutAt(lut, g.r, 0), lutAt(lut, g.g, 0), lutAt(lut, g.b, 0));
    g = float3(lutAt(lut, g.r, 1), lutAt(lut, g.g, 2), lutAt(lut, g.b, 3));
    dst.write(float4(toLinear(g), c.a), gid);
}

// Wie layerCurves, aber nur im Tonbereich `r` (Helligkeit des Eingangs, weich wie „Blend If“, 0…1).
inline float4 curveInRange(float4 c, texture2d<float, access::sample> lut, float4 r) {
    float3 g = toGamma(c.rgb);
    float w = blendIfWeight(clamp(lumG(g), 0.0, 1.0), r);
    if (w <= 0.0) return c;
    float3 o = float3(lutAt(lut, g.r, 0), lutAt(lut, g.g, 0), lutAt(lut, g.b, 0));
    o = float3(lutAt(lut, o.r, 1), lutAt(lut, o.g, 2), lutAt(lut, o.b, 3));
    return float4(toLinear(mix(g, o, w)), c.a);
}

kernel void layerCurvesRange(texture2d<float, access::read>   src [[texture(0)]],
                             texture2d<float, access::sample> lut [[texture(1)]],
                             texture2d<float, access::write>  dst [[texture(2)]],
                             constant float4 &r [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(curveInRange(src.read(gid), lut, r), gid);
}

// Kurve „diese und alle darunter“: in place auf das Zwischenergebnis.
kernel void curveAccum(texture2d<float, access::read_write> acc [[texture(0)]],
                       texture2d<float, access::sample>     lut [[texture(1)]],
                       constant float4 &r [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    acc.write(curveInRange(acc.read(gid), lut, r), gid);
}

// „Blend If“ einer Composite-Ebene als Maske: Gewicht aus der Ebene und dem Bild darunter, mal vorhandene Maske.
// `r`: je Paar (Ebene, darunter) für Grau, Rot, Grün, Blau.
struct LayerBlendIf { float4 r[8]; };
kernel void layerBlendIfMask(texture2d<float, access::read>   layer [[texture(0)]],
                             texture2d<float, access::read>   below [[texture(1)]],
                             texture2d<float, access::sample> mask  [[texture(2)]],
                             texture2d<float, access::write>  dst   [[texture(3)]],
                             constant LayerBlendIf &p [[buffer(0)]],
                             constant int &hasMask [[buffer(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float3 s = clamp(toGamma(layer.read(gid).rgb), 0.0, 1.0), b = clamp(toGamma(below.read(gid).rgb), 0.0, 1.0);
    float w = blendIfWeight(clamp(lumG(s), 0.0, 1.0), p.r[0]) * blendIfWeight(clamp(lumG(b), 0.0, 1.0), p.r[1]);
    for (int k = 0; k < 3; k++) w *= blendIfWeight(s[k], p.r[2 + 2 * k]) * blendIfWeight(b[k], p.r[3 + 2 * k]);
    if (hasMask != 0) {
        float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
        w *= clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    }
    dst.write(float4(w), gid);
}
"""#
}

extension MetalContext {
    /// Kopie mit Clipping-Warnung (Lichter rot, Tiefen blau).
    public func clipWarning(_ tex: MTLTexture) -> MTLTexture {
        let out = copy(tex)
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, "clipOverlay", [out])
        cb.commit(); cb.waitUntilCompleted()
        return out
    }
}

extension Curves {
    public var isIdentity: Bool { points.allSatisfy { $0 == [[0, 0], [1, 1]] } }
}

extension Layer {
    /// Die Kurve wirkt auf das Zwischenergebnis (diese und alle darunter).
    var curvesBelow: Bool { curveBelow == true && curves.map { !$0.isIdentity } ?? false }
    /// Das Ergebnis dieser Ebene hängt vom Bild darunter ab (nicht vorab zusammenfassbar).
    var dependsOnBelow: Bool { curvesBelow || blendIf.map { !$0.isDefault } ?? false }
    /// Eingeschränkter Tonbereich der Kurve in 0…1; nil = alle Töne.
    var curveRangeGPU: SIMD4<Float>? {
        guard let r = curveRange, r.count == 4, r != BlendIf.open else { return nil }
        return SIMD4(Float(r[0] / 255), Float(r[1] / 255), Float(r[2] / 255), Float(r[3] / 255))
    }
}

extension CompositeEngine {

    // MARK: Maske verfeinern

    /// Maske mit Verfeinerung (verkleinern/erweitern, weiche Kante, Tonwert, Dichte) – in den Command Buffer kodiert.
    func effectiveMask(_ cb: MTLCommandBuffer, _ mask: MTLTexture, _ adj: MaskAdjust?) -> MTLTexture {
        guard let a = adj, !a.isIdentity else { return mask }
        // Pixel voller Auflösung → Maskenpixel.
        let k = Double(mask.width) / (fullBaseWidth > 0 ? fullBaseWidth : Double(max(width, 1)))
        var cur = mask
        let r = Int32((abs(a.choke) * k).rounded())
        if r > 0 {
            let t1 = ctx.makeTexture(mask.width, mask.height, .r16Float)
            let t2 = ctx.makeTexture(mask.width, mask.height, .r16Float)
            let grow: Int32 = a.choke < 0 ? 1 : 0
            ctx.dispatch(cb, "maskMinMax", [cur, t1]) { $0.set(SIMD2<Int32>(1, 0), 0); $0.set(SIMD2<Int32>(r, grow), 1) }
            ctx.dispatch(cb, "maskMinMax", [t1, t2]) { $0.set(SIMD2<Int32>(0, 1), 0); $0.set(SIMD2<Int32>(r, grow), 1) }
            cur = t2
        }
        let sigma = Float(a.feather * k / 2)
        if sigma >= 0.5 {
            let t1 = ctx.makeTexture(mask.width, mask.height, .r16Float)
            let t2 = ctx.makeTexture(mask.width, mask.height, .r16Float)
            let rr = Int32((sigma * 3).rounded(.up))
            ctx.blur(cb, cur, tmp: t1, out: t2, radius: rr, sigma: sigma)
            cur = t2
        }
        if a.black != 0 || a.white != 255 || a.density != 100 {
            if cur === mask {
                let t = ctx.makeTexture(mask.width, mask.height, .r16Float)
                ctx.encodeCopy(cb, mask, to: t)
                cur = t
            }
            let p = SIMD4<Float>(Float(a.black / 255), Float(a.white / 255), Float(a.density / 100), 0)
            ctx.dispatch(cb, "maskLevels", [cur]) { $0.set(p, 0) }
        }
        return cur
    }

    // MARK: Kurve der Ebene, Blend If

    /// Die Ebene mit ihrer eigenen Kurve („nur diese Ebene“); eine Kurve für alles darunter gehört nicht zur Ebene.
    func curvedTexture(_ cb: MTLCommandBuffer, _ tex: MTLTexture, _ l: Layer) -> MTLTexture {
        guard l.curveBelow != true, let c = l.curves, !c.isIdentity else { return tex }
        let lut = curveLUT(c)
        let out = ctx.makeTexture(tex.width, tex.height)
        if let r = l.curveRangeGPU {
            ctx.dispatch(cb, "layerCurvesRange", [tex, lut, out]) { $0.set(r, 0) }
        } else {
            ctx.dispatch(cb, "layerCurves", [tex, lut, out])
        }
        return out
    }

    /// Kurve „diese und alle darunter“: nach dem Einblenden der Ebene auf das Zwischenergebnis. Ausgeblendet = aus.
    func curveAllBelow(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ l: Layer) {
        guard l.visible, l.curvesBelow, let c = l.curves else { return }
        let r = l.curveRangeGPU ?? SIMD4<Float>(0, 0, 1, 1)
        ctx.dispatch(cb, "curveAccum", [acc, curveLUT(c)], grid: acc) { $0.set(r, 0) }
    }

    func blendIfMask(_ cb: MTLCommandBuffer, layer: MTLTexture, below: MTLTexture, _ b: BlendIf, mask: MTLTexture?) -> MTLTexture {
        func v(_ a: [Double]) -> SIMD4<Float> {
            a.count == 4 ? SIMD4(Float(a[0] / 255), Float(a[1] / 255), Float(a[2] / 255), Float(a[3] / 255)) : SIMD4(0, 0, 1, 1)
        }
        var p: [SIMD4<Float>] = []
        for ch in 0..<4 { p.append(v(b[this: ch])); p.append(v(b[under: ch])) }
        let out = ctx.makeTexture(below.width, below.height, .r16Float)
        ctx.dispatch(cb, "layerBlendIfMask", [layer, below, mask ?? layer, out], grid: out) { e in
            p.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 0) }
            e.set(Int32(mask != nil ? 1 : 0), 1)
        }
        return out
    }

    private func curveLUT(_ c: Curves) -> MTLTexture {
        var h = Hasher()
        h.combine(c.points)
        let key = h.finalize()
        let lut: MTLTexture
        if let t = curveLUTs[key] {
            lut = t
        } else {
            let n = 1024
            lut = ctx.makeTexture(n, 4, .r32Float, storage: .shared)
            for (r, row) in c.lut(n).enumerated() {
                row.withUnsafeBytes { lut.replace(region: MTLRegionMake2D(0, r, n, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4) }
            }
            if curveLUTs.count > 32 { curveLUTs.removeAll() }
            curveLUTs[key] = lut
        }
        return lut
    }

    // MARK: Lokale Verformung

    func fieldTexture(_ w: LocalWarp) -> MTLTexture? {
        guard w.cols > 0, w.rows > 0, w.dx.count == w.cols * w.rows, w.dy.count == w.dx.count else { return nil }
        var h = Hasher()
        h.combine(w.dx); h.combine(w.dy); h.combine(w.cols)
        let key = h.finalize()
        if let t = fields[key] { return t }
        let t = ctx.makeTexture(w.cols, w.rows, .rg32Float, storage: .shared)
        var data = [Float](repeating: 0, count: w.cols * w.rows * 2)
        for i in 0..<(w.cols * w.rows) { data[2 * i] = w.dx[i]; data[2 * i + 1] = w.dy[i] }
        data.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, w.cols, w.rows), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w.cols * 8) }
        if fields.count > 32 { fields.removeAll() }
        fields[key] = t
        return t
    }

    /// Helligkeit (Gamma) einer Textur, verkleinert; NaN ohne Abdeckung.
    func lumaSmall(_ tex: MTLTexture, maxSide: Int) -> (w: Int, h: Int, v: [Float]) {
        let s = ctx.readSmall(tex, maxSide: maxSide)
        return (s.w, s.h, s.data.map { c in
            guard c.w > 0.5 else { return .nan }
            return pow(max(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 0), 1 / 2.2)
        })
    }

    /// Mittlere Helligkeitsabweichung (Gamma, 0…1) zwischen Ebene und Bild darunter, mittlere 90 %, nur wo die
    /// Maske der Ebene sichtbar ist (sonst überall). Maß für die Ausrichtung.
    public func alignmentError(_ p: Project, layer id: UUID) throws -> Double {
        lock.lock(); defer { lock.unlock() }
        guard let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else { return 0 }
        _ = try alignedTexture(p.layers[0], p)
        let a = lumaSmall(try renderBelow(p, i), maxSide: 1024)
        let b = lumaSmall(try alignedTexture(p.layers[i], p), maxSide: 1024)
        let m = p.layers[i].hasMask ? masks[id].map { ctx.readSmall($0, maxSide: 1024) } : nil
        var s = 0.0, n = 0.0
        for y in (a.h / 20)..<(a.h - a.h / 20) {
            for x in (a.w / 20)..<(a.w - a.w / 20) {
                let va = a.v[y * a.w + x], vb = b.v[y * b.w + x]
                if va.isNaN || vb.isNaN { continue }
                var w = 1.0
                if let m { w = Double(m.data[min(m.h - 1, y * m.h / a.h) * m.w + min(m.w - 1, x * m.w / a.w)].x) }
                s += w * Double(abs(va - vb)); n += w
            }
        }
        return n > 0 ? s / n : 0
    }

    /// Lokale Ausrichtung gegen das Bild darunter: Blockvergleich auf einem Gitter (normierte Kreuzkorrelation,
    /// grob → fein, subpixelgenau), unsichere Blöcke (flach, bewegtes Wasser) verworfen, Feld geglättet.
    /// Ersetzt das „Verformen“ von Hand bei 11 mm und nahem Vordergrund.
    /// Zwei Durchgänge: Der grobe (512 px, große Blöcke) findet Versätze bis gut 2 % der Breite, der feine misst den
    /// Rest. Ein Gitter von Hand bleibt angewandt; gemessen wird nur, was danach noch fehlt.
    public func localAlign(_ p: Project, layer id: UUID, gridCols: Int = 40) throws -> LocalWarp {
        lock.lock(); defer { lock.unlock() }
        guard let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else {
            throw LPError.message(tr("Die Basis wird nicht verformt – eine andere Ebene wählen"))
        }
        var q = p
        q.layers[i].localWarp = nil
        let mesh = q.layers[i].hasMesh ? q.layers[i].meshWarp : nil
        /// Im Ausgabebild gemessenes Feld → Feld der Automatik (liegt unter dem Gitter).
        func auto(_ w: LocalWarp) -> LocalWarp { mesh?.sourceField(w) ?? w }
        _ = try alignedTexture(q.layers[0], q)
        let A = lumaSmall(try renderBelow(q, i), maxSide: 2048)
        var B = lumaSmall(try alignedTexture(q.layers[i], q), maxSide: 2048)
        let W = A.w, H = A.h
        let cols = gridCols, rows = max(2, Int((Double(gridCols) * Double(H) / Double(W)).rounded()))
        // Nur wo die Ebene sichtbar ist (Maske): dort entscheidet die Ausrichtung. Bewegtes Wasser außerhalb
        // der Maske würde sonst scheinbare Verschiebungen liefern.
        let maskSmall = p.layers[i].hasMask ? masks[id].map {
            ctx.readSmall(effectiveMask(ctx.queue.makeCommandBuffer()!, $0, nil), maxSide: max(cols, rows) * 2)
        } : nil
        func visible(_ cols: Int, _ rows: Int) -> [Bool] {
            guard let v = maskSmall else { return [Bool](repeating: true, count: cols * rows) }
            return (0..<(cols * rows)).map { g in
                let x = min(v.w - 1, Int((Double(g % cols) + 0.5) / Double(cols) * Double(v.w)))
                let y = min(v.h - 1, Int((Double(g / cols) + 0.5) / Double(rows) * Double(v.h)))
                return v.data[y * v.w + x].x > 0.15
            }
        }
        // 1. Grob: nur wenn die Versätze über das hinausgehen, was der feine Durchgang selbst findet.
        var coarse = Self.coarseShifts(A, B, visible: visible)
        if let c = coarse {
            q.layers[i].localWarp = auto(c)
            let moved = lumaSmall(try alignedTexture(q.layers[i], q), maxSide: 2048)
            // Gegenprobe: Der grobe Durchgang gilt nur, wenn die Blöcke damit wirklich besser passen.
            if Self.blockScore(A, moved) > Self.blockScore(A, B) + 0.005 { B = moved } else { coarse = nil }
        }
        // 2. Fein, danach beide Felder zusammensetzen.
        let (gx, gy) = Self.smoothedShifts(A, B, cols: cols, rows: rows, visible: visible(cols, rows))
        var total = LocalWarp(cols: cols, rows: rows, dx: gx.map { $0 / Float(W) }, dy: gy.map { $0 / Float(H) })
        if let c = coarse {
            for g in 0..<(cols * rows) {
                let f = SIMD2(Double(total.dx[g]), Double(total.dy[g]))
                let at = SIMD2((Double(g % cols) + 0.5) / Double(cols), (Double(g / cols) + 0.5) / Double(rows))
                let d = f + c.sample(at + f)
                total.dx[g] = Float(d.x); total.dy[g] = Float(d.y)
            }
        }
        return auto(total)
    }

    /// Grober Durchgang auf einem Viertel der Auflösung: 16 Spalten, Suchbereich ±12 px von 512 (≈ 2,3 % der
    /// Breite), nur Blöcke mit Struktur in beiden Bildern, deren Versatz zu den Nachbarn passt. nil, wenn nichts
    /// Nennenswertes (über 6 px bei 2048) gefunden wird.
    static func coarseShifts(_ A: (w: Int, h: Int, v: [Float]), _ B: (w: Int, h: Int, v: [Float]),
                             visible: (Int, Int) -> [Bool]) -> LocalWarp? {
        func quarter(_ a: (w: Int, h: Int, v: [Float])) -> (w: Int, h: Int, v: [Float]) {
            (a.w / 4, a.h / 4, halve(halve(a.v, a.w, a.h), a.w / 2, a.h / 2))
        }
        let a = quarter(A), b = quarter(B)
        guard a.w >= 128, a.h >= 96 else { return nil }
        let cols = 16, rows = max(2, Int((16 * Double(a.h) / Double(a.w)).rounded()))
        var (sx, sy, conf) = blockShifts(a, b, cols: cols, rows: rows, visible: visible(cols, rows), bothTextured: true)
        // Einzelgänger verwerfen: Ein Versatz zählt nur, wenn mindestens zwei Nachbarn ähnlich liegen.
        let raw = conf
        for g in 0..<(cols * rows) where raw[g] > 0 && (sx[g] != 0 || sy[g] != 0) {
            var similar = 0
            for j in max(0, g / cols - 1)...min(rows - 1, g / cols + 1) {
                for k in max(0, g % cols - 1)...min(cols - 1, g % cols + 1) {
                    let o = j * cols + k
                    if o != g, raw[o] > 0, abs(sx[o] - sx[g]) < 3, abs(sy[o] - sy[g]) < 3 { similar += 1 }
                }
            }
            if similar < 2 { conf[g] = 0 }
        }
        let (gx, gy) = smooth(sx, sy, conf, cols: cols, rows: rows)
        guard zip(gx, gy).contains(where: { hypot($0, $1) > 1.5 }) else { return nil }
        return LocalWarp(cols: cols, rows: rows, dx: gx.map { $0 / Float(a.w) }, dy: gy.map { $0 / Float(a.h) })
    }

    /// Wie gut zwei Bilder ohne Versatz blockweise zusammenpassen: mittlere Kreuzkorrelation der Blöcke mit Struktur.
    static func blockScore(_ A: (w: Int, h: Int, v: [Float]), _ B: (w: Int, h: Int, v: [Float])) -> Double {
        let hp = max(32, A.w / 48)
        var s = 0.0, n = 0.0
        for cy in stride(from: hp, to: A.h - hp, by: 2 * hp) {
            for cx in stride(from: hp, to: A.w - hp, by: 2 * hp) where variance(A.v, A.w, A.h, cx, cy, hp) > 0.0004 {
                let v = patchNCC(A.v, B.v, A.w, A.h, cx, cy, hp, 0, 0, step: 2)
                if v > -2 { s += v; n += 1 }
            }
        }
        return n > 0 ? s / n : 0
    }

    /// Blockvergleich mit Ausreißerfilter und Glättung: Versätze in Pixeln von A je Gitterzelle.
    static func smoothedShifts(_ A: (w: Int, h: Int, v: [Float]), _ B: (w: Int, h: Int, v: [Float]), cols: Int, rows: Int,
                               visible: [Bool]) -> ([Float], [Float]) {
        let (sx, sy, conf) = blockShifts(A, B, cols: cols, rows: rows, visible: visible)
        return smooth(sx, sy, conf, cols: cols, rows: rows)
    }

    static func smooth(_ sx: [Float], _ sy: [Float], _ conf: [Float], cols: Int, rows: Int) -> ([Float], [Float]) {
        // 1. Ausreißer: gemessene Werte durch den Median der gemessenen 3×3-Nachbarn ersetzen.
        let valid = conf.map { $0 > 0 }
        func median3(_ v: [Float], _ gx: Int, _ gy: Int) -> Float {
            var n: [Float] = []
            for j in max(0, gy - 1)...min(rows - 1, gy + 1) {
                for k in max(0, gx - 1)...min(cols - 1, gx + 1) where valid[j * cols + k] { n.append(v[j * cols + k]) }
            }
            n.sort()
            return n.isEmpty ? 0 : n[n.count / 2]
        }
        var mx = sx, my = sy
        for g in 0..<(cols * rows) where valid[g] { mx[g] = median3(sx, g % cols, g / cols); my[g] = median3(sy, g % cols, g / cols) }
        // 2. Lücken aus der Nähe füllen (normierte Faltung); ohne Stützstellen in der Nähe → 0.
        func convolve(_ vx: [Float], _ vy: [Float], _ w: [Float], sigma: Double, reach: Int, prior: Double) -> ([Float], [Float]) {
            var ox = [Float](repeating: 0, count: cols * rows), oy = ox
            for gy in 0..<rows {
                for gx in 0..<cols {
                    var wx = 0.0, wy = 0.0, ws = 0.0
                    for j in max(0, gy - reach)...min(rows - 1, gy + reach) {
                        for k in max(0, gx - reach)...min(cols - 1, gx + reach) {
                            let c = Double(w[j * cols + k])
                            guard c > 0 else { continue }
                            let d2 = Double((j - gy) * (j - gy) + (k - gx) * (k - gx))
                            let ww = c * exp(-d2 / (2 * sigma * sigma))
                            wx += ww * Double(vx[j * cols + k]); wy += ww * Double(vy[j * cols + k]); ws += ww
                        }
                    }
                    ox[gy * cols + gx] = ws > 0 ? Float(wx / (ws + prior)) : 0
                    oy[gy * cols + gx] = ws > 0 ? Float(wy / (ws + prior)) : 0
                }
            }
            return (ox, oy)
        }
        let (fx, fy) = convolve(mx, my, valid.map { $0 ? 1 : 0 }, sigma: 1.5, reach: 4, prior: 0.1)
        for g in 0..<(cols * rows) where !valid[g] { mx[g] = fx[g]; my[g] = fy[g] }
        // 3. Leicht glätten (keine Sprünge im Bild).
        let (gx, gy) = convolve(mx, my, [Float](repeating: 1, count: cols * rows), sigma: 0.7, reach: 2, prior: 0)
        return (gx, gy)
    }

    /// Blockvergleich auf einem Gitter: je Zelle der Versatz von B gegenüber A in Pixeln von A (normierte
    /// Kreuzkorrelation, grob auf halber Auflösung, dann fein und subpixelgenau, Suchbereich ±12 px bei 2048).
    /// `conf` 0 = nicht gemessen (flach, unsicher, ausgeblendet); > 0 = gemessen. Passt der Block ohne Versatz
    /// kaum schlechter, gilt Versatz 0 (Unschärfe der Fokusreihe, bewegte Wolken).
    /// `minVariance`: Mindeststruktur eines Blocks; `bothTextured`: auch in B (gegen Fehlmessungen auf weichen
    /// Verläufen wie Bokeh, wo nur die Unschärfe verschieden ist).
    static func blockShifts(_ A: (w: Int, h: Int, v: [Float]), _ B: (w: Int, h: Int, v: [Float]), cols: Int, rows: Int,
                            visible: [Bool], minVariance: Double = 0.0004,
                            bothTextured: Bool = false) -> (sx: [Float], sy: [Float], conf: [Float]) {
        let W = A.w, H = A.h
        let hp = max(32, Int(1.5 * Double(W) / Double(cols)))  // halbe Blockgröße = 1,5 Zellbreiten (überlappend)
        let (ah, bh) = (Self.halve(A.v, W, H), Self.halve(B.v, W, H))
        let Wh = W / 2, Hh = H / 2
        let R = 6                                             // halbe Auflösung: ±12 px bei 2048 (≈ 0,6 % der Breite)

        var sx = [Float](repeating: 0, count: cols * rows), sy = sx, conf = sx
        sx.withUnsafeMutableBufferPointer { sxp in
            sy.withUnsafeMutableBufferPointer { syp in
                conf.withUnsafeMutableBufferPointer { cp in
                    DispatchQueue.concurrentPerform(iterations: cols * rows) { g in
                        guard visible[g] else { return }
                        let gx = g % cols, gy = g / cols
                        let cx = Int((Double(gx) + 0.5) / Double(cols) * Double(W))
                        let cy = Int((Double(gy) + 0.5) / Double(rows) * Double(H))
                        // Textur prüfen: flache Blöcke (Himmel) tragen nichts bei.
                        guard Self.variance(A.v, W, H, cx, cy, hp) > minVariance,
                              !bothTextured || Self.variance(B.v, W, H, cx, cy, hp) > minVariance else { return }
                        var best = (0, 0, -2.0)
                        for dy in -R...R {
                            for dx in -R...R {
                                let s = Self.patchNCC(ah, bh, Wh, Hh, cx / 2, cy / 2, hp / 2, dx, dy, step: 2)
                                if s > best.2 { best = (dx, dy, s) }
                            }
                        }
                        guard abs(best.0) < R, abs(best.1) < R else { return }   // am Suchrand: unsicher
                        var fine = [[Double]](repeating: [Double](repeating: -2, count: 5), count: 5)
                        var bf = (best.0 * 2, best.1 * 2, -2.0)
                        for j in -2...2 {
                            for k in -2...2 {
                                let s = Self.patchNCC(A.v, B.v, W, H, cx, cy, hp, best.0 * 2 + k, best.1 * 2 + j, step: 2)
                                fine[j + 2][k + 2] = s
                                if s > bf.2 { bf = (best.0 * 2 + k, best.1 * 2 + j, s) }
                            }
                        }
                        guard bf.2 > 0.6 else { return }
                        // Nur verschieben, wenn es deutlich besser passt als gar nicht: Unschärfe (Fokusreihe) und
                        // bewegte Wolken/Wellen haben flache Maxima und würden sonst scheinbare Versätze liefern.
                        let zero = Self.patchNCC(A.v, B.v, W, H, cx, cy, hp, 0, 0, step: 2)
                        if bf.2 - zero < 0.02 + 0.1 * (1 - zero) {
                            cp[g] = Float((max(zero, 0.6) - 0.6) / 0.4) + 0.05
                            return
                        }
                        func parabola(_ m: Double, _ c0: Double, _ p: Double) -> Double {
                            let d = m - 2 * c0 + p
                            return abs(d) < 1e-9 ? 0 : min(max(0.5 * (m - p) / d, -0.5), 0.5)
                        }
                        let fj = bf.1 - best.1 * 2 + 2, fk = bf.0 - best.0 * 2 + 2
                        var ox = Double(bf.0), oy = Double(bf.1)
                        if fk > 0 && fk < 4 { ox += parabola(fine[fj][fk - 1], fine[fj][fk], fine[fj][fk + 1]) }
                        if fj > 0 && fj < 4 { oy += parabola(fine[fj - 1][fk], fine[fj][fk], fine[fj + 1][fk]) }
                        sxp[g] = Float(ox); syp[g] = Float(oy)
                        cp[g] = Float((bf.2 - 0.6) / 0.4)
                    }
                }
            }
        }
        return (sx, sy, conf)
    }

    static func halve(_ a: [Float], _ w: Int, _ h: Int) -> [Float] {
        let hw = w / 2, hh = h / 2
        var o = [Float](repeating: .nan, count: hw * hh)
        for y in 0..<hh {
            for x in 0..<hw {
                let i = 2 * y * w + 2 * x
                o[y * hw + x] = (a[i] + a[i + 1] + a[i + w] + a[i + w + 1]) / 4
            }
        }
        return o
    }

    static func variance(_ a: [Float], _ w: Int, _ h: Int, _ cx: Int, _ cy: Int, _ hp: Int) -> Double {
        var s = 0.0, ss = 0.0, n = 0.0
        for y in stride(from: max(0, cy - hp), to: min(h, cy + hp), by: 2) {
            for x in stride(from: max(0, cx - hp), to: min(w, cx + hp), by: 2) {
                let v = a[y * w + x]
                if v.isNaN { continue }
                s += Double(v); ss += Double(v * v); n += 1
            }
        }
        guard n > 16 else { return 0 }
        return ss / n - (s / n) * (s / n)
    }

    /// NCC eines Blocks um (cx, cy) mit halber Größe hp: a(x) gegen b(x + d); Ränder und NaN werden übersprungen.
    static func patchNCC(_ a: [Float], _ b: [Float], _ w: Int, _ h: Int, _ cx: Int, _ cy: Int, _ hp: Int,
                         _ dx: Int, _ dy: Int, step: Int) -> Double {
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0, n = 0.0
        let y0 = max(max(0, -dy), cy - hp), y1 = min(min(h, h - dy), cy + hp)
        let x0 = max(max(0, -dx), cx - hp), x1 = min(min(w, w - dx), cx + hp)
        guard y1 > y0, x1 > x0 else { return -2 }
        var y = y0
        while y < y1 {
            let ra = y * w, rb = (y + dy) * w + dx
            var x = x0
            while x < x1 {
                let va = a[ra + x], vb = b[rb + x]
                if !va.isNaN && !vb.isNaN {
                    let fa = Double(va), fb = Double(vb)
                    sa += fa; sb += fb; saa += fa * fa; sbb += fb * fb; sab += fa * fb; n += 1
                }
                x += step
            }
            y += step
        }
        guard n > 30 else { return -2 }
        let cov = sab - sa * sb / n, va = saa - sa * sa / n, vb = sbb - sb * sb / n
        guard va > 1e-9, vb > 1e-9 else { return -2 }
        return cov / (va * vb).squareRoot()
    }
}
