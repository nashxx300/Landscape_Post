import CoreGraphics
import Foundation
import Metal
import simd

// Panorama als Ebene: Drehungen der Aufnahmen (aus `PanoramaAligner`), Projektion auf Zylinder oder Kugel, weiche
// Überblendung der Überlappungen. Rechnet in jeder Auflösung (Arbeitskopie und voll), wie die Stapel-Ebene.

public enum PanoProjection: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Senkrechte bleiben senkrecht – für breite Panoramen meist am schönsten.
    case cylindrical
    /// Für Panoramen mit viel Himmel und Vordergrund; Horizont kann sich biegen.
    case spherical
    public var id: String { rawValue }
    public var title: String { self == .cylindrical ? tr("Zylindrisch") : tr("Kugelförmig") }
    var gpu: Int32 { self == .cylindrical ? 0 : 1 }
}

public struct PanoMember: Codable, Equatable, Sendable {
    public var frameID: UUID
    /// Drehung Kamera → Welt (spaltenweise 3×3).
    public var rotation: [Float]
    public init(frameID: UUID, rotation: simd_float3x3) {
        self.frameID = frameID
        self.rotation = [rotation[0][0], rotation[0][1], rotation[0][2], rotation[1][0], rotation[1][1], rotation[1][2],
                         rotation[2][0], rotation[2][1], rotation[2][2]]
    }
    var matrix: simd_float3x3 {
        simd_float3x3(columns: (SIMD3(rotation[0], rotation[1], rotation[2]), SIMD3(rotation[3], rotation[4], rotation[5]),
                                SIMD3(rotation[6], rotation[7], rotation[8])))
    }
}

/// Panorama-Ebene: Aufnahmen mit Drehung, Brennweite (Anteil der Bildbreite) und Bildausschnitt in Winkeln.
public struct LayerPano: Codable, Equatable, Sendable {
    public var projection = PanoProjection.spherical
    public var members: [PanoMember]
    /// Brennweite / Breite der Aufnahme.
    public var focal: Double
    /// Ausdehnung auf der Projektionsfläche (Brennweite = 1): x = Winkel, y = tan bzw. Winkel.
    public var minX = -1.0, maxX = 1.0, minY = -1.0, maxY = 1.0
    /// Anzahl passender Merkmalspunkte je Nachbarpaar (i ↔ i+1) aus der Ausrichtung.
    public var pairInliers: [Int]?
    public init(members: [PanoMember], focal: Double) { self.members = members; self.focal = focal }

    /// Ausdehnung neu bestimmen (Ränder aller Aufnahmen projizieren).
    mutating func updateBounds(aspect: Double) {
        var x0 = Double.infinity, x1 = -Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        let f = focal, h = aspect   // Breite 1, Höhe = aspect
        for m in members {
            let R = m.matrix
            for k in 0...40 {
                let t = Double(k) / 40
                for (u, v) in [(t, 0.0), (t, 1.0), (0.0, t), (1.0, t)] {
                    let r = R * SIMD3<Float>(Float(u - 0.5), Float((v - 0.5) * h), Float(f))
                    let d = SIMD3<Double>(r) / Double(simd_length(r))
                    let th = atan2(d.x, d.z)
                    let y = projection == .cylindrical ? d.y / max((d.x * d.x + d.z * d.z).squareRoot(), 1e-6) : asin(d.y)
                    x0 = min(x0, th); x1 = max(x1, th); y0 = min(y0, y); y1 = max(y1, y)
                }
            }
        }
        minX = x0; maxX = x1; minY = max(y0, -3); maxY = min(y1, 3)
    }

    /// Projektion wechseln; `imageAspect` = Höhe / Breite der Aufnahmen.
    public mutating func setProjection(_ pr: PanoProjection, imageAspect: Double) {
        projection = pr
        updateBounds(aspect: imageAspect)
    }

    /// Seitenverhältnis der Projektionsfläche (Breite / Höhe).
    public var aspect: Double { (maxX - minX) / max(maxY - minY, 1e-6) }
}

struct PanoParamsGPU {
    var rt: simd_float3x3          // Welt → Kamera
    var focal: Float               // Pixel der Quelle
    var srcSize: SIMD2<Float>
    var origin: SIMD2<Float>       // (minX, minY)
    var step: SIMD2<Float>         // Einheiten pro Ausgabepixel
    var projection: Int32
    /// Für das Randgewicht: Höhe / Breite der Aufnahme und Brennweite / Breite, unabhängig von der Texturgröße.
    var aspect: Float
    var focalRel: Float
}

enum PanoShaders {
    static let source = #"""

// ---------------------------------------------------------------- Panorama

struct PanoParams { float3x3 rt; float focal; float2 srcSize; float2 origin; float2 step; int projection; float aspect; float focalRel; };

// Strahl der Fläche → Pixel der Aufnahme; w = Abstand zum Bildrand (0 außerhalb).
inline float2 panoSrc(uint2 gid, constant PanoParams &p, thread float &w) {
    float2 q = p.origin + (float2(gid) + 0.5) * p.step;
    float3 d;
    if (p.projection == 0) d = float3(sin(q.x), q.y, cos(q.x));
    else d = float3(sin(q.x) * cos(q.y), sin(q.y), cos(q.x) * cos(q.y));
    float3 r = p.rt * d;
    w = 0.0;
    if (r.z <= 1e-4) return float2(-1.0);
    float2 xy = p.focal * r.xy / r.z + p.srcSize * 0.5;
    if (xy.x < 1.0 || xy.y < 1.0 || xy.x > p.srcSize.x - 1.0 || xy.y > p.srcSize.y - 1.0) return float2(-1.0);
    // Gewicht aus dem Seitenverhältnis der Aufnahme, nicht aus der Texturgröße: Die Naht wird mit der Größe aus
    // dem Projekt bestimmt, projiziert wird die verkleinerte Textur, und deren Seitenverhältnis weicht durch das
    // Runden leicht ab. Mit der Texturgröße gewann oben und unten dann keine Aufnahme (unscharfe, schwarze Flächen).
    float2 uv = float2(p.focalRel, p.focalRel / p.aspect) * r.xy / r.z + 0.5;
    float2 e = min(uv, 1.0 - uv);
    w = max(min(e.x, e.y), 0.0) + 1e-5;
    return xy;
}

// Größtes Randabstands-Gewicht aller Aufnahmen (bestimmt die Naht: jedes Pixel aus der „mittigsten“ Aufnahme).
kernel void panoWeightMax(texture2d<float, access::read_write> mx [[texture(0)]],
                          constant PanoParams &p [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= mx.get_width() || gid.y >= mx.get_height()) return;
    float w; panoSrc(gid, p, w);
    if (w > 0.0) mx.write(float4(max(mx.read(gid).r, w)), gid);
}

// Aufnahme projizieren: (rgb·a, a) zum Auffüllen über den Rand hinaus, Maske = 1 wo sie gewinnt.
kernel void panoWarp(texture2d<float, access::sample> src  [[texture(0)]],
                     texture2d<float, access::read>   mx   [[texture(1)]],
                     texture2d<float, access::write>  col  [[texture(2)]],
                     texture2d<float, access::write>  mask [[texture(3)]],
                     constant PanoParams &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, col)) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    float w; float2 xy = panoSrc(gid, p, w);
    if (w <= 0.0) { col.write(float4(0.0), gid); mask.write(float4(0.0), gid); return; }
    float4 c = src.sample(s, xy);
    col.write(float4(c.rgb, 1.0), gid);
    mask.write(float4(w >= mx.read(gid).r * 0.9999 ? 1.0 : 0.0), gid);
}

// (rgb, a) → (rgb·a, a) als Eingang für Push-Pull.
kernel void premulCopy(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    dst.write(float4(c.rgb * c.a, c.a), gid);
}

kernel void panoFinish(texture2d<float, access::read>  blended [[texture(0)]],
                       texture2d<float, access::read>  mx      [[texture(1)]],
                       texture2d<float, access::write> dst     [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    bool covered = mx.read(gid).r > 0.0;
    dst.write(covered ? float4(max(blended.read(gid).rgb, 0.0), 1.0) : float4(0.0), gid);
}

// (alte weiche Überblendung, für Vergleiche) Σ Farbe·w und Σ w.
kernel void panoProject(texture2d<float, access::sample>     src [[texture(0)]],
                        texture2d<float, access::read_write> acc [[texture(1)]],
                        constant PanoParams &p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 q = p.origin + (float2(gid) + 0.5) * p.step;
    float3 d;
    if (p.projection == 0) d = float3(sin(q.x), q.y, cos(q.x));
    else d = float3(sin(q.x) * cos(q.y), sin(q.y), cos(q.x) * cos(q.y));
    float3 r = p.rt * d;
    if (r.z <= 1e-4) return;
    float2 xy = p.focal * r.xy / r.z + p.srcSize * 0.5;
    if (xy.x < 1.0 || xy.y < 1.0 || xy.x > p.srcSize.x - 1.0 || xy.y > p.srcSize.y - 1.0) return;
    float2 e = min(xy, p.srcSize - xy) / p.srcSize;      // 0 am Rand, 0,5 in der Mitte
    float w = pow(clamp(min(e.x, e.y) * 2.0, 0.0, 1.0), 2.0) + 1e-4;
    float4 c = src.sample(s, xy);
    acc.write(acc.read(gid) + float4(c.rgb * w, w), gid);
}
"""#
}

extension CompositeEngine {
    /// Größe der Projektionsfläche in Pixeln, wenn die Aufnahmen `srcWidth` breit sind (Brennweite in Pixeln).
    static func panoCanvas(_ pano: LayerPano, srcWidth: Int, maxSide: Int?, maxPixels: Double = 120e6) -> (Int, Int, Double) {
        let fpx = pano.focal * Double(srcWidth)
        var w = (pano.maxX - pano.minX) * fpx, h = (pano.maxY - pano.minY) * fpx
        var k = 1.0
        if let m = maxSide, max(w, h) > Double(m) { k = Double(m) / max(w, h) }
        if w * h * k * k > maxPixels { k = (maxPixels / (w * h)).squareRoot() }
        k = min(k, Double(ForeignFiles.maxTexture) / max(w, h))   // breiter kann eine Metal-Textur nicht sein
        w *= k; h *= k
        return (max(16, Int(w.rounded())), max(16, Int(h.rounded())), k)
    }

    /// Rechnet die Panorama-Ebene: jede Aufnahme entwickeln, auf die Fläche legen und mehrbandig überblenden
    /// (Burt-Adelson): jedes Pixel aus der Aufnahme, in der es am weitesten vom Rand liegt; grobe Helligkeit
    /// weich, feine Details hart verlaufen – keine Geisterbilder bei ziehendem Nebel.
    func panoTexture(_ l: Layer, _ pano: LayerPano, _ p: Project, decode: (Frame) throws -> DecodedImage) throws -> MTLTexture {
        let step = SIMD2<Float>(Float((pano.maxX - pano.minX) / Double(width)), Float((pano.maxY - pano.minY) / Double(height)))
        func params(_ m: PanoMember, _ f: Frame, _ w: Int, _ h: Int) -> PanoParamsGPU {
            let aspect = f.info.width > 0 && f.info.height > 0 ? Double(f.info.height) / Double(f.info.width) : Double(h) / Double(w)
            return PanoParamsGPU(rt: m.matrix.transpose, focal: Float(pano.focal * Double(w)), srcSize: SIMD2(Float(w), Float(h)),
                                 origin: SIMD2(Float(pano.minX), Float(pano.minY)), step: step, projection: pano.projection.gpu,
                                 aspect: Float(aspect), focalRel: Float(pano.focal))
        }
        let members = pano.members.compactMap { m in p.frame(m.frameID).map { (m, $0) } }
        // 1. Naht: größtes Randgewicht je Pixel (nur Geometrie, Größe der Aufnahme aus dem Projekt).
        let mx = ctx.makeTexture(width, height, .r32Float)
        var cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [mx])
        for (m, f) in members {
            let (w, h) = (f.info.width, f.info.height)
            ctx.dispatch(cb, "panoWeightMax", [mx]) { $0.set(params(m, f, w, h), 0) }
        }
        cb.commit(); cb.waitUntilCompleted()
        // 2. Jede Aufnahme projizieren, über den Rand hinaus auffüllen, in die Pyramide geben.
        let levels = max(2, min(8, Int(log2(Double(min(width, height)) / 16))))
        let blender = PanoBlender(ctx: ctx, width: width, height: height, levels: levels)
        let col = ctx.makeTexture(width, height), mask = ctx.makeTexture(width, height, .r32Float)
        for (m, f) in members {
            let d = try decode(f)
            cb = ctx.queue.makeCommandBuffer()!
            let t = developer.develop(d, p.develop, frame: f, cb)
            let pr = params(m, f, t.width, t.height)
            ctx.dispatch(cb, "panoWarp", [t, mx, col, mask], grid: col) { $0.set(pr, 0) }
            let filled = blender.fill(col, cb)
            blender.add(filled, mask, cb)
            cb.commit(); cb.waitUntilCompleted()
        }
        cb = ctx.queue.makeCommandBuffer()!
        let blended = blender.finish(cb)
        let out = ctx.makeTexture(width, height)
        ctx.dispatch(cb, "panoFinish", [blended, mx, out])
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return out
    }

    /// Panorama-Projekt aufbauen: entwickeln, ausrichten, eine Panorama-Ebene als Basis.
    func buildPano(_ project: Project, _ frames: [Frame], progress: (String) -> Void) throws -> Project {
        var p = project
        let raw = p.develop.rawParams
        let t0 = Date()
        let ordered = frames.sorted { ($0.info.date ?? .distantPast, $0.info.fileName) < ($1.info.date ?? .distantPast, $1.info.fileName) }
        var grays: [GrayImage] = []
        for (n, f) in ordered.enumerated() {
            let d = try image(for: f, raw)
            let cb = ctx.queue.makeCommandBuffer()!
            let t = developer.develop(d, p.develop, frame: f, cb)
            cb.commit(); cb.waitUntilCompleted()
            grays.append(ctx.grayImage(t, maxSide: 1200))
            progress(tr("Entwickelt \(n + 1)/\(ordered.count): \(f.info.fileName)"))
        }
        progress(tr("Panorama ausrichten …"))
        let (pano, report) = try Self.alignPano(ordered, images: grays)
        progress(report)
        var l = Layer(frameID: ordered[ordered.count / 2].id)
        l.pano = pano
        p.layers = [l]
        masks = [:]
        alignedCache = [:]
        _ = try alignedTexture(l, p)
        progress(String(format: tr("Panorama aus %d Aufnahmen: %d × %d (voll %.0f px breit) in %.1f s"),
                        ordered.count, width, height, fullBaseWidth, Date().timeIntervalSince(t0)))
        return p
    }

    /// Ausrichtung einer Panorama-Reihe aus kleinen Graustufenbildern.
    public static func alignPano(_ frames: [Frame], images: [GrayImage]) throws -> (LayerPano, String) {
        guard let first = frames.first, let img0 = images.first else { throw LPError.message(tr("Panorama: keine Aufnahmen")) }
        let long = Double(max(first.info.width, first.info.height))
        let guessFull = first.info.focalPixelsLongSide ?? long * 0.8
        let k = Double(max(img0.w, img0.h)) / long
        let r = try PanoramaAligner.align(images, focalGuess: Float(guessFull * k))
        var pano = LayerPano(members: zip(frames, r.rotations).map { PanoMember(frameID: $0.id, rotation: $1) },
                             focal: Double(r.focal) / Double(img0.w))
        pano.pairInliers = r.inliers
        pano.updateBounds(aspect: Double(img0.h) / Double(img0.w))
        return (pano, r.report)
    }
}

extension MetalContext {
    /// Graustufen (Gamma) einer Textur, verkleinert auf `maxSide` – Eingabe für die Panorama-Ausrichtung.
    public func grayImage(_ tex: MTLTexture, maxSide: Int) -> GrayImage {
        let s = readSmall(tex, maxSide: maxSide)
        return GrayImage(w: s.w, h: s.h, v: s.data.map { c in
            pow(max(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 0), 1 / 2.2)
        })
    }
}

/// Mehrband-Überblendung mit vorgegebenen Masken (wie `FocusStacker`, aber Gewicht = Maske der Aufnahme).
final class PanoBlender {
    let ctx: MetalContext
    var gauss: [MTLTexture] = []
    var weights: [MTLTexture] = []
    var acc: [MTLTexture] = []
    var wsum: [MTLTexture] = []
    var fillLevels: [MTLTexture] = []

    init(ctx: MetalContext, width: Int, height: Int, levels: Int) {
        self.ctx = ctx
        var sizes = [(width, height)]
        while sizes.count < levels { sizes.append(((sizes.last!.0 + 1) / 2, (sizes.last!.1 + 1) / 2)) }
        for (k, s) in sizes.enumerated() {
            gauss.append(k == 0 ? ctx.makeTexture(1, 1) : ctx.makeTexture(s.0, s.1, .rgba16Float))
            weights.append(ctx.makeTexture(s.0, s.1, .r32Float))
            acc.append(ctx.makeTexture(s.0, s.1, .rgba32Float))
            wsum.append(ctx.makeTexture(s.0, s.1, .r32Float))
        }
        let cb = ctx.queue.makeCommandBuffer()!
        for t in acc + wsum { ctx.dispatch(cb, "clear", [t]) }
        cb.commit()
        // Push-Pull-Ebenen zum Auffüllen (bis 1 px)
        fillLevels = [ctx.makeTexture(width, height, .rgba16Float)]
        while fillLevels.last!.width > 1 || fillLevels.last!.height > 1 {
            let q = fillLevels.last!
            fillLevels.append(ctx.makeTexture(max(1, (q.width + 1) / 2), max(1, (q.height + 1) / 2), .rgba16Float))
        }
    }

    /// Farben über den Rand der Aufnahme hinaus fortsetzen (Push-Pull), damit die Pyramide kein Schwarz einmischt.
    func fill(_ premul: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        ctx.dispatch(cb, "premulCopy", [premul, fillLevels[0]])
        for k in 1..<fillLevels.count { ctx.dispatch(cb, "pushDown", [fillLevels[k - 1], fillLevels[k]]) }
        for k in stride(from: fillLevels.count - 2, through: 0, by: -1) { ctx.dispatch(cb, "pullUp", [fillLevels[k + 1], fillLevels[k]]) }
        return fillLevels[0]
    }

    func add(_ image: MTLTexture, _ mask: MTLTexture, _ cb: MTLCommandBuffer) {
        gauss[0] = image
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: mask, to: weights[0])
        b.endEncoding()
        for k in 1..<gauss.count {
            ctx.dispatch(cb, "pyrDown", [gauss[k - 1], gauss[k]])
            ctx.dispatch(cb, "pyrDown", [weights[k - 1], weights[k]])
        }
        let top = gauss.count - 1
        for k in 0...top {
            let next = k < top ? gauss[k + 1] : gauss[k]
            ctx.dispatch(cb, "accumulateLevel", [gauss[k], next, weights[k], acc[k], wsum[k]], grid: acc[k]) {
                $0.set(Int32(k == top ? 1 : 0), 0)
            }
        }
    }

    func finish(_ cb: MTLCommandBuffer) -> MTLTexture {
        let top = acc.count - 1
        var coarser = acc[top]
        for k in stride(from: top, through: 0, by: -1) {
            let out = ctx.makeTexture(acc[k].width, acc[k].height, .rgba16Float)
            ctx.dispatch(cb, "collapseLevel", [acc[k], wsum[k], coarser, out]) { $0.set(Int32(k == top ? 1 : 0), 0) }
            coarser = out
        }
        return coarser
    }
}
