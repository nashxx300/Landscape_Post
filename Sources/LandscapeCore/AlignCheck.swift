import CoreGraphics
import Foundation
import Metal
import simd

// Ausrichtung prüfen (docs/Ausrichten.md): Vergleich einer Ebene mit der Basis und Bewertung des
// Restversatzes je Ebene. Der Vergleich gleicht die Belichtung an (Faktor aus den Belichtungswerten), damit auch
// Himmelsbelichtungen vergleichbar sind; Differenz und Kanten arbeiten mit Kanten statt Helligkeit.

/// Vergleichsansicht für das Ausrichten.
public enum AlignCompare: Equatable, Sendable {
    /// Überblenden: 0 = Basis, 1 = Ebene.
    case blend(Double)
    /// Kantendifferenz: schwarz = deckungsgleich, hell = Versatz (unabhängig von der Belichtung).
    case difference
    /// Kanten der Basis grün, der Ebene magenta; deckungsgleich = weiß.
    case edges
    /// Nur die Basis bzw. nur die Ebene (Blinken, geteilte Ansicht).
    case base
    case layer

    var gpu: (Int32, Float) {
        switch self {
        case .blend(let t): (0, Float(t))
        case .difference: (1, 0)
        case .edges: (2, 0)
        case .base: (3, 0)
        case .layer: (4, 0)
        }
    }
}

/// Restversatz einer Ebene gegenüber der Basis auf einem Gitter (Pixel der vollen Auflösung).
public struct AlignResidual: Equatable, Sendable {
    public enum Rating: Sendable { case good, fair, poor, unknown }
    public var cols: Int, rows: Int
    /// Versatz je Zelle; nur gültig, wo `measured`.
    public var dx: [Float], dy: [Float]
    public var measured: [Bool]
    /// Zellen mit gleich starken Kanten in beiden Bildern, aber ohne Übereinstimmung: weit daneben (oder bewegt).
    public var unmatched: [Bool] = []
    /// Zahl der Zellen mit Struktur in beiden Bildern.
    public var structured = 0

    public var shifts: [Float] { zip(zip(dx, dy), measured).compactMap { $1 ? hypot($0.0, $0.1) : nil } }
    /// Anteil der Zellen mit genug Struktur für eine Messung.
    public var measuredFraction: Double { Double(measured.filter { $0 }.count) / Double(max(measured.count, 1)) }
    public var median: Double { Self.quantile(shifts, 0.5) }
    /// 90-%-Wert: unempfindlich gegen einzelne Fehlmessungen, zeigt aber, wenn ein Bildteil nicht passt.
    public var p90: Double { Self.quantile(shifts, 0.9) }

    /// Anteil der Zellen ohne Übereinstimmung an denen mit Struktur.
    public var unmatchedFraction: Double { Double(unmatched.filter { $0 }.count) / Double(max(structured, 1)) }
    /// Ein nennenswerter Bildteil passt gar nicht: Der gemessene Versatz der übrigen Zellen sagt dann zu wenig.
    public var partlyLost: Bool { unmatchedFraction >= 0.15 }

    /// Grün bis 1,5 px, gelb bis 4 px, sonst rot (90-%-Wert). Weniger als 4 messbare Zellen → unbekannt (dunkle
    /// Bilder haben oft nur wenige, aber eindeutige Zellen am Horizont).
    public var rating: Rating {
        guard measured.filter({ $0 }).count >= 4 else { return .unknown }
        return p90 > 4 ? .poor : p90 > 1.5 || partlyLost ? .fair : .good
    }

    public var summary: String {
        guard rating != .unknown else { return tr("nicht messbar (zu wenig Struktur)") }
        let text = String(format: tr("Versatz meist %.1f px, bis %.1f px"), median, p90)
        return partlyLost ? text + String(format: tr(" · %.0f %% ohne Übereinstimmung"), unmatchedFraction * 100) : text
    }

    static func quantile(_ v: [Float], _ q: Double) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return Double(s[min(s.count - 1, Int(Double(s.count - 1) * q + 0.5))])
    }
}

extension CompositeEngine {
    /// Faktor, der die Ebene auf die Helligkeit der Basis bringt (linear, aus den Belichtungswerten). 1 für
    /// Stapel und Panoramen oder ohne EXIF.
    public func exposureGain(_ p: Project, layer i: Int) -> Float {
        guard i > 0, p.layers[i].stack == nil, p.layers[i].pano == nil,
              let a = p.frame(p.layers[0].frameID)?.info.exposureValue,
              let b = p.frame(p.layers[i].frameID)?.info.exposureValue else { return 1 }
        return Float(pow(2, min(max(b - a, -6), 6)))
    }

    /// Restversatz der Ebene gegenüber der Basis (Blockvergleich wie „Lokal ausrichten“, ohne Maske: es zählt
    /// das ganze Bild, soweit es Struktur hat).
    public func alignResidual(_ p: Project, layer id: UUID, gridCols: Int = 24) throws -> AlignResidual {
        lock.lock(); defer { lock.unlock() }
        guard let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else {
            throw LPError.message(tr("Die Basis ist der Bezug – eine andere Ebene wählen"))
        }
        let baseTex = try alignedTexture(p.layers[0], p), layerTex = try alignedTexture(p.layers[i], p)
        // Auf Kantenbildern messen: Kanten liegen in scharfer und unscharfer Aufnahme an derselben Stelle, weiche
        // Verläufe (Bokeh, Himmel) haben kaum Kanten und liefern keine Scheintreffer; die Belichtung spielt keine
        // Rolle (Kanten je Bild normiert).
        let A = Self.edgeMap(lumaSmall(baseTex, maxSide: 2048)), B = Self.edgeMap(lumaSmall(layerTex, maxSide: 2048))
        let cols = gridCols, rows = max(2, Int((Double(gridCols) * Double(A.h) / Double(A.w)).rounded()))
        let all = [Bool](repeating: true, count: cols * rows)
        var (sx, sy, conf) = Self.blockShifts(A, B, cols: cols, rows: rows, visible: all, minVariance: 0.002, bothTextured: true)
        // Grobe Stufe (512 px, Suchbereich ≈ 4× so weit): Die feine Suche reicht nur ±12 px bei 2048 und verwirft
        // größere Versätze als unsicher (Z8 aus der Hand: Horizont 45 px versetzt, gemeldet wurde 0).
        let a = Self.edgeMap(lumaSmall(baseTex, maxSide: 512)), b = Self.edgeMap(lumaSmall(layerTex, maxSide: 512))
        let (cx, cy, cc) = Self.blockShifts(a, b, cols: cols, rows: rows, visible: all, minVariance: 0.002, bothTextured: true)
        let up = Float(A.w) / Float(a.w)
        for g in 0..<(cols * rows) where cc[g] > 0 && hypot(cx[g], cy[g]) * up > 8 && (conf[g] == 0 || hypot(sx[g], sy[g]) < 2) {
            sx[g] = cx[g] * up; sy[g] = cy[g] * up; conf[g] = cc[g]
        }
        // Ohne Treffer, obwohl beide Bilder dort gleich starke Kanten haben: Der Versatz liegt außerhalb des
        // Suchbereichs. Unschärfe (Fokusreihe) hat in einem der Bilder deutlich schwächere Kanten und zählt nicht.
        // Gemessen: grob verzogenes Gitter 33 % der Felder mit Struktur, stark unscharfe Fokusreihe 7 %, HDR-Reihe 7 %.
        let hp = max(32, Int(1.5 * Double(A.w) / Double(cols)))
        var structured = 0, unmatched = [Bool](repeating: false, count: cols * rows)
        for g in 0..<(cols * rows) {
            let cx = Int((Double(g % cols) + 0.5) / Double(cols) * Double(A.w))
            let cy = Int((Double(g / cols) + 0.5) / Double(rows) * Double(A.h))
            let va = Self.variance(A.v, A.w, A.h, cx, cy, hp), vb = Self.variance(B.v, A.w, A.h, cx, cy, hp)
            guard va > 0.002, vb > 0.002 else { continue }
            structured += 1
            unmatched[g] = conf[g] == 0 && min(va, vb) > 0.64 * max(va, vb)   // Streuung ≥ 80 %
        }
        let k = Float(fullBaseWidth > 0 ? fullBaseWidth / Double(A.w) : 1)
        return AlignResidual(cols: cols, rows: rows, dx: sx.map { $0 * k }, dy: sy.map { $0 * k }, measured: conf.map { $0 > 0 },
                             unmatched: unmatched, structured: structured)
    }

    /// Kantenstärke (zentrale Differenzen nach leichter Glättung), auf das 99-%-Quantil normiert (0…1).
    static func edgeMap(_ img: (w: Int, h: Int, v: [Float])) -> (w: Int, h: Int, v: [Float]) {
        let w = img.w, h = img.h
        var s = img.v
        // 3×3-Mittel gegen Rauschen.
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                var t: Float = 0
                for j in -1...1 { for i in -1...1 { t += img.v[(y + j) * w + x + i] } }
                s[y * w + x] = t / 9
            }
        }
        var e = [Float](repeating: 0, count: w * h)
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let gx = s[y * w + x + 1] - s[y * w + x - 1], gy = s[(y + 1) * w + x] - s[(y - 1) * w + x]
                e[y * w + x] = (gx * gx + gy * gy).squareRoot()
            }
        }
        let q = e.filter { $0 > 0 }.sorted()
        let n = q.isEmpty ? 1 : max(q[min(q.count - 1, Int(Double(q.count) * 0.99))], 1e-6)
        return (w, h, e.map { min($0 / n, 1) })
    }

    /// Vergleichsbild Basis ↔ Ebene i (beide ausgerichtet) in `acc`. Kanten aus der leicht geglätteten
    /// Helligkeit (σ = 1,5 px), sonst zeigt die Kantenansicht bei hoher ISO vor allem Rauschen.
    func renderAlignCompare(_ cb: MTLCommandBuffer, _ acc: MTLTexture, base: MTLTexture, layer: MTLTexture,
                            _ cmp: AlignCompare, gain: Float) {
        let (mode, t) = cmp.gpu
        let w = acc.width, h = acc.height
        let lb = ctx.makeTexture(w, h, .r32Float), ll = ctx.makeTexture(w, h, .r32Float), tmp = ctx.makeTexture(w, h, .r32Float)
        if mode == 1 || mode == 2 {
            for (src, dst, g) in [(base, lb, Float(1)), (layer, ll, gain)] {
                ctx.dispatch(cb, "alignLuma", [src, dst]) { $0.set(g, 0) }
                ctx.blur(cb, dst, tmp: tmp, radius: 5, sigma: 1.5)
            }
        }
        ctx.dispatch(cb, "alignView", [base, layer, lb, ll, acc], grid: acc) {
            $0.set(SIMD4<Float>(Float(mode), t, gain, 0), 0)
        }
    }
}

extension CompositeEngine {
    /// Passpunkt einrasten: sucht um `guess` (Ebene, aktuelle Lage, Pixel der vollen Auflösung) die Stelle, die dem
    /// Ausschnitt der Basis um `base` am besten entspricht (Kreuzkorrelation auf Kantenbildern bei 2048 px,
    /// subpixelgenau). nil, wenn dort zu wenig Struktur ist oder nichts eindeutig passt.
    public func snapPoint(_ p: Project, layer id: UUID, base: SIMD2<Double>, guess: SIMD2<Double>) throws -> SIMD2<Double>? {
        lock.lock(); defer { lock.unlock() }
        guard let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else { return nil }
        let bt = try alignedTexture(p.layers[0], p), lt = try alignedTexture(p.layers[i], p)
        let full = fullBaseWidth > 0 ? fullBaseWidth : Double(bt.width)
        // Grob (512 px, ±12 px ≈ ±130 px voller Auflösung bei der Z8), dann fein (2048 px, ±6 px um das Grobergebnis):
        // So rastet auch ein Klick ein, der deutlich neben der Stelle liegt.
        let a0 = Self.edgeMap(lumaSmall(bt, maxSide: 512)), b0 = Self.edgeMap(lumaSmall(lt, maxSide: 512))
        let k0 = Double(a0.w) / full
        guard let coarse = Self.bestShift(a0, b0, center: base * k0, start: (guess - base) * k0, hp: 12, radius: 12, minScore: 0.4)
        else { return nil }
        let A = Self.edgeMap(lumaSmall(bt, maxSide: 2048)), B = Self.edgeMap(lumaSmall(lt, maxSide: 2048))
        let k = Double(A.w) / full
        guard let fine = Self.bestShift(A, B, center: base * k, start: coarse * (k / k0), hp: 32, radius: 6, minScore: 0.5)
        else { return nil }
        return base + fine / k
    }

    /// Versatz (Pixel dieser Stufe) des Ausschnitts um `center` von A in B, gesucht um `start` im Bereich ±`radius`,
    /// subpixelgenau. nil bei zu wenig Struktur, schwacher Übereinstimmung oder Treffer am Suchrand.
    static func bestShift(_ A: (w: Int, h: Int, v: [Float]), _ B: (w: Int, h: Int, v: [Float]), center: SIMD2<Double>,
                          start: SIMD2<Double>, hp: Int, radius R: Int, minScore: Double) -> SIMD2<Double>? {
        let cx = Int(center.x), cy = Int(center.y)
        let g = SIMD2(Int(start.x.rounded()), Int(start.y.rounded()))
        guard Self.variance(A.v, A.w, A.h, cx, cy, hp) > 0.001 else { return nil }
        var best = (0, 0, -2.0)
        var grid = [[Double]](repeating: [Double](repeating: -2, count: 2 * R + 1), count: 2 * R + 1)
        for dy in -R...R {
            for dx in -R...R {
                let s = Self.patchNCC(A.v, B.v, A.w, A.h, cx, cy, hp, g.x + dx, g.y + dy, step: 1)
                grid[dy + R][dx + R] = s
                if s > best.2 { best = (dx, dy, s) }
            }
        }
        guard best.2 > minScore, abs(best.0) < R, abs(best.1) < R else { return nil }
        func parabola(_ m: Double, _ c0: Double, _ q: Double) -> Double {
            let d = m - 2 * c0 + q
            return abs(d) < 1e-9 ? 0 : min(max(0.5 * (m - q) / d, -0.5), 0.5)
        }
        let (bx, by) = (best.0 + R, best.1 + R)
        return SIMD2(Double(g.x + best.0) + parabola(grid[by][bx - 1], grid[by][bx], grid[by][bx + 1]),
                     Double(g.y + best.1) + parabola(grid[by - 1][bx], grid[by][bx], grid[by + 1][bx]))
    }

    /// Korrektur aus dem gemessenen Restversatz („Automatik von hier“): Abbildung aktuelle Lage → Basis
    /// (Basis-Pixel der vollen Auflösung), Modell nach Zahl und Verteilung der messbaren Zellen. nil, wenn zu
    /// wenig messbar ist.
    public func residualCorrection(_ r: AlignResidual, width w: Double, height h: Double) -> simd_double3x3? {
        var a: [SIMD2<Double>] = [], b: [SIMD2<Double>] = []
        for g in 0..<(r.cols * r.rows) where r.measured[g] {
            let c = SIMD2((Double(g % r.cols) + 0.5) / Double(r.cols) * w, (Double(g / r.cols) + 0.5) / Double(r.rows) * h)
            a.append(c + SIMD2(Double(r.dx[g]), Double(r.dy[g])))
            b.append(c)
        }
        guard a.count >= 4 else { return nil }
        // Perspektive nur bei genug, über das Bild verteilten Zellen; sonst Ähnlichkeit.
        let spreadX = (b.map(\.x).max() ?? 0) - (b.map(\.x).min() ?? 0)
        let spreadY = (b.map(\.y).max() ?? 0) - (b.map(\.y).min() ?? 0)
        let model = a.count >= 12 && spreadX > w / 2 && spreadY > h / 3 ? 3 : 2
        return ManualAlign.fit(from: a, to: b, maxModel: model)
    }

    /// Restfehler-Karte über ein Vergleichsbild legen: je Gitterzelle grün (≤ 1,5 px), gelb (≤ 4 px) oder rot
    /// (auch Zellen ohne Übereinstimmung), halbdurchsichtig; nicht messbare Zellen bleiben frei.
    public func tintResidual(_ tex: MTLTexture, _ r: AlignResidual) {
        var v = [Float](repeating: -1, count: r.cols * r.rows)
        for g in v.indices where r.measured[g] { v[g] = hypot(r.dx[g], r.dy[g]) }
        if r.partlyLost { for g in v.indices where r.unmatched[g] { v[g] = 1000 } }
        let grid = ctx.makeTexture(r.cols, r.rows, .r32Float, storage: .shared)
        grid.replace(region: MTLRegionMake2D(0, 0, r.cols, r.rows), mipmapLevel: 0, withBytes: v, bytesPerRow: r.cols * 4)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "residualTint", [tex, grid], grid: tex)
        cb.commit(); cb.waitUntilCompleted()
    }
}

enum AlignShaders {
    static let source = #"""

// ---------------------------------------------------------------- Ausrichten prüfen

// Restfehler je Zelle (px, −1 = nicht gemessen) als Farbschleier; Zellränder dünn markiert.
kernel void residualTint(texture2d<float, access::read_write> img  [[texture(0)]],
                         texture2d<float, access::read>       grid [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= img.get_width() || gid.y >= img.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(img.get_width(), img.get_height());
    uint2 c = uint2(min(uv * float2(grid.get_width(), grid.get_height()), float2(grid.get_width() - 1, grid.get_height() - 1)));
    float v = grid.read(c).r;
    if (v < 0.0) return;
    float3 col = v <= 1.5 ? float3(0.1, 0.8, 0.2) : v <= 4.0 ? float3(1.0, 0.8, 0.0) : float3(1.0, 0.15, 0.1);
    float2 f = fract(uv * float2(grid.get_width(), grid.get_height()));
    float edge = (min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) < 0.02) ? 0.5 : 0.3;
    float4 o = img.read(gid);
    img.write(float4(mix(o.rgb, col, edge), o.a), gid);
}

// Wurzel-Helligkeit mit Belichtungsfaktor (danach geglättet für die Kanten).
kernel void alignLuma(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant float &gain [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(sqrt(max(dot(src.read(gid).rgb * gain, float3(0.2126, 0.7152, 0.0722)), 0.0))), gid);
}

inline float alignLum(texture2d<float, access::read> t, int2 p, int2 mx) {
    return t.read(uint2(clamp(p, int2(0), mx))).r;
}

// Kantenstärke (Sobel) der geglätteten Wurzel-Helligkeit.
inline float alignEdge(texture2d<float, access::read> t, int2 p, int2 mx) {
    float a = alignLum(t, p + int2(-1, -1), mx), b = alignLum(t, p + int2(0, -1), mx), c = alignLum(t, p + int2(1, -1), mx);
    float d = alignLum(t, p + int2(-1, 0), mx),                                        f = alignLum(t, p + int2(1, 0), mx);
    float g = alignLum(t, p + int2(-1, 1), mx),  h = alignLum(t, p + int2(0, 1), mx),  i = alignLum(t, p + int2(1, 1), mx);
    float gx = (c + 2.0 * f + i) - (a + 2.0 * d + g);
    float gy = (g + 2.0 * h + i) - (a + 2.0 * b + c);
    return sqrt(gx * gx + gy * gy);
}

// p = (Modus, Überblendung, Belichtungsfaktor der Ebene, –). Modus: 0 Überblenden, 1 Kantendifferenz,
// 2 Kanten grün/magenta, 3 Basis, 4 Ebene. Außerhalb der Ebene (Alpha < 0,5) leicht blau.
kernel void alignView(texture2d<float, access::read>  base  [[texture(0)]],
                      texture2d<float, access::read>  layer [[texture(1)]],
                      texture2d<float, access::read>  lumB  [[texture(2)]],
                      texture2d<float, access::read>  lumL  [[texture(3)]],
                      texture2d<float, access::write> dst   [[texture(4)]],
                      constant float4 &p [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int mode = int(p.x + 0.5);
    float4 b = base.read(gid), l = layer.read(gid);
    bool inside = l.a > 0.5;
    float3 o;
    if (mode == 3) {
        o = b.rgb;
    } else if (mode == 4) {
        o = inside ? l.rgb * p.z : float3(0.02, 0.02, 0.06);
    } else if (mode == 0) {
        o = inside ? mix(b.rgb, l.rgb * p.z, p.y) : b.rgb * float3(0.6, 0.6, 1.0);
    } else {
        int2 q = int2(gid), mx = int2(dst.get_width(), dst.get_height()) - 1;
        float eb = alignEdge(lumB, q, mx), el = alignEdge(lumL, q, mx);
        if (!inside) {
            o = float3(0.0, 0.0, 0.05);
        } else if (mode == 1) {
            float d = clamp(abs(eb - el) * 8.0, 0.0, 1.0);
            o = float3(d * d);
        } else {
            float g = clamp(eb * 8.0, 0.0, 1.0), m = clamp(el * 8.0, 0.0, 1.0);
            float bg = 0.15 * alignLum(lumB, q, mx);
            o = float3(bg) + float3(m, g, m) * 0.9;
            o = o * o;
        }
    }
    dst.write(float4(o, 1.0), gid);
}
"""#
}

extension MetalContext {
    /// Lupe: Ausschnitt `size`×`size` Pixel der Textur um `center` (Pixel, Ursprung oben links), 1:1 in sRGB.
    public func loupe(_ tex: MTLTexture, center: CGPoint, size: Int) -> CGImage? {
        let s = Double(min(size, tex.width, tex.height))
        let x = min(max(center.x - s / 2, 0), Double(tex.width) - s)
        let y = min(max(center.y - s / 2, 0), Double(tex.height) - s)
        let r = CGRect(x: x, y: Double(tex.height) - y - s, width: s, height: s).integral
        return ciContext.createCGImage(ciImage(of: tex).cropped(to: r), from: r, format: .RGBA8,
                                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
