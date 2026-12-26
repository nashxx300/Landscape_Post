import CoreML
import CoreVideo
import Foundation
import Metal

// Tiefe aus einem Bild (Konzept 3.7): Depth Anything V2 Small rechnet grob mit 518 × 392 px, die Kante entsteht
// bei uns – gemeinsame bilaterale Hochskalierung (Kopf 2007): Jedes Pixel mittelt die grobe Tiefe der Umgebung,
// gewichtet nach Abstand und nach Farbähnlichkeit zum Bild. So folgt die Tiefe Felskanten und Bäumen statt
// in 8-px-Treppen auszulaufen.

enum DepthShaders {
    static let source = #"""

// ---------------------------------------------------------------- Tiefenkarte

// Eingabe für das Modell: Bild auf 518 × 392 skaliert (hochkant um 90° gedreht), Gamma, BGRA.
kernel void depthInput(texture2d<float, access::sample> src [[texture(0)]],
                       texture2d<float, access::write>  dst [[texture(1)]],
                       constant int &rotate [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    // Gedreht: Modell-x läuft entlang der Bildhöhe (von unten nach oben), Modell-y entlang der Breite.
    float2 s = rotate != 0 ? float2(uv.y, 1.0 - uv.x) : uv;
    float3 c = pow(clamp(src.sample(lin, s).rgb, 0.0, 1.0), 1.0 / 2.2);
    dst.write(float4(c, 1.0), gid);
}

// Bild in Gamma in der Größe der groben Tiefe (Führung für die Hochskalierung).
kernel void depthGuideLow(texture2d<float, access::sample> src [[texture(0)]],
                          texture2d<float, access::write>  dst [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    dst.write(float4(pow(clamp(src.sample(lin, uv).rgb, 0.0, 1.0), 1.0 / 2.2), 1.0), gid);
}

// Gemeinsame bilaterale Hochskalierung: grobe Tiefe (low) → Größe von dst, Kante aus guide.
// p.x = Farbschärfe σr, p.y = räumliches σ in groben Pixeln.
kernel void depthUpsample(texture2d<float, access::read>   guide    [[texture(0)]],
                          texture2d<float, access::read>   low      [[texture(1)]],
                          texture2d<float, access::read>   guideLow [[texture(2)]],
                          texture2d<float, access::write>  dst      [[texture(3)]],
                          constant float2 &p [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float2 lowSize = float2(low.get_width(), low.get_height());
    float2 q = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height()) * lowSize - 0.5;
    int2 mx = int2(guide.get_width(), guide.get_height()) - 1;
    float3 c = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++)
            c += pow(clamp(guide.read(uint2(clamp(int2(gid) + int2(i, j), int2(0), mx))).rgb, 0.0, 1.0), 1.0 / 2.2);
    c /= 9.0;
    int2 q0 = int2(floor(q));
    int2 lmx = int2(lowSize) - 1;
    float inv2s = 1.0 / (2.0 * p.y * p.y), inv2r = 1.0 / (2.0 * p.x * p.x);
    float sw = 0.0, sd = 0.0;
    for (int j = -2; j <= 3; j++)
        for (int i = -2; i <= 3; i++) {
            int2 k = clamp(q0 + int2(i, j), int2(0), lmx);
            float2 d = float2(q0 + int2(i, j)) - q;
            float3 dc = guideLow.read(uint2(k)).rgb - c;
            float w = exp(-dot(d, d) * inv2s - dot(dc, dc) * inv2r);
            sw += w; sd += w * low.read(uint2(k)).r;
        }
    dst.write(float4(sw > 1e-8 ? sd / sw : low.read(uint2(clamp(int2(round(q)), int2(0), lmx))).r), gid);
}
"""#
}

private let depthLock = NSLock()

extension MetalContext {
    /// Grobe Tiefe (Modellauflösung, Bildausrichtung) normiert 0…1, 1 = nah, Wurzel der inversen Tiefe. nil, wenn das Modell fehlt.
    public func depthLow(_ tex: MTLTexture) throws -> (w: Int, h: Int, data: [Float])? {
        guard let model = try ModelStore.shared.model(.depth) else { return nil }
        let raw = try depthRaw(tex, model)
        // Robust normieren (1.–99.5. Perzentil); das Modell liefert relative inverse Tiefe (groß = nah).
        let sorted = raw.data.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.01)], hi = sorted[Int(Double(sorted.count - 1) * 0.995)]
        let span = max(hi - lo, 1e-6)
        // Wurzel spreizt die Ferne: Das Modell drängt Berge und Hintergrund sonst in die untersten 15 %.
        return (raw.w, raw.h, raw.data.map { min(max(($0 - lo) / span, 0), 1).squareRoot() })
    }

    /// Ausgabe des Modells ohne Normierung (Himmel ≈ 0), Modellauflösung in Bildausrichtung.
    func depthRaw(_ tex: MTLTexture, _ model: MLModel) throws -> (w: Int, h: Int, data: [Float]) {
        let rotate = tex.height > tex.width
        let mw = 518, mh = 392
        var cb = queue.makeCommandBuffer()!
        let small = downscale(tex, maxSide: 1036, cb)
        let input = makeTexture(mw, mh, .bgra8Unorm, storage: .shared)
        dispatch(cb, "depthInput", [small, input]) { $0.set(Int32(rotate ? 1 : 0), 0) }
        cb.commit(); cb.waitUntilCompleted()
        cb = queue.makeCommandBuffer()!

        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, mw, mh, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        guard let buf = pb else { throw LPError.message(tr("Tiefe: Puffer konnte nicht angelegt werden.")) }
        CVPixelBufferLockBaseAddress(buf, [])
        input.getBytes(CVPixelBufferGetBaseAddress(buf)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                       from: MTLRegionMake2D(0, 0, mw, mh), mipmapLevel: 0)
        CVPixelBufferUnlockBaseAddress(buf, [])

        // Ein geladenes Modell verträgt nur eine Berechnung zur Zeit (Himmelsmasken können gleichzeitig rechnen).
        depthLock.lock()
        defer { depthLock.unlock() }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buf)]))
        guard let ob = out.featureValue(for: "depth")?.imageBufferValue else { throw LPError.message(tr("Tiefe: keine Ausgabe.")) }
        CVPixelBufferLockBaseAddress(ob, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(ob, .readOnly) }
        let ow = CVPixelBufferGetWidth(ob), oh = CVPixelBufferGetHeight(ob), rb = CVPixelBufferGetBytesPerRow(ob)
        let base = CVPixelBufferGetBaseAddress(ob)!
        var raw = [Float](repeating: 0, count: ow * oh)
        for y in 0..<oh {
            let row = (base + y * rb).assumingMemoryBound(to: Float16.self)
            for x in 0..<ow { raw[y * ow + x] = Float(row[x]) }
        }
        guard rotate else { return (ow, oh, raw) }
        // Zurückdrehen: Bildpixel (x, y) ↔ Modell (mx = h-1-y, my = x).
        let w = oh, h = ow
        var r = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { r[y * w + x] = raw[x * ow + (ow - 1 - y)] } }
        return (w, h, r)
    }

    /// Tiefenkarte (r16Float, weiß = nah) in der Größe der Textur, höchstens 4096 px lange Seite, Kante am Bild
    /// verfeinert. nil, wenn das Modell nicht installiert ist.
    public func depthMap(_ tex: MTLTexture) throws -> MTLTexture? {
        guard let d = try depthLow(tex) else { return nil }
        let low = makeTexture(d.w, d.h, .r32Float, storage: .shared)
        d.data.withUnsafeBytes { low.replace(region: MTLRegionMake2D(0, 0, d.w, d.h), mipmapLevel: 0,
                                             withBytes: $0.baseAddress!, bytesPerRow: d.w * 4) }
        let cb = queue.makeCommandBuffer()!
        let guide = downscale(tex, maxSide: 4096, cb)
        let small = downscale(tex, maxSide: 1036, cb)
        let guideLow = makeTexture(d.w, d.h, .rgba16Float)
        dispatch(cb, "depthGuideLow", [small, guideLow])
        let out = makeTexture(guide.width, guide.height, .r16Float)
        dispatch(cb, "depthUpsample", [guide, low, guideLow, out]) { $0.set(SIMD2<Float>(0.06, 1.2), 0) }
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return out
    }
}
