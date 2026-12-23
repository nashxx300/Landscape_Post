import CoreML
import CoreVideo
import Foundation
import Metal

// Objekt auswählen (Konzept 3.7): SAM 2.1 Small. Der Bildkodierer rechnet einmal je Bild (1024 × 1024, gestaucht
// wie im Original), jeder Klick nur Prompt-Kodierer und Maskendekodierer. Die Maske kommt grob (256 × 256, Logits);
// die Kante entsteht wie bei der Tiefe am Bild (gemeinsame bilaterale Hochskalierung), danach weiche Schwelle.

enum SegmentShaders {
    static let source = #"""

// ---------------------------------------------------------------- Objekt auswählen

// Hochskalierte Logits → Maske (weiche Schwelle um 0), in die Größe von dst.
kernel void logitMask(texture2d<float, access::sample> logits [[texture(0)]],
                      texture2d<float, access::write>  dst    [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    dst.write(float4(smoothstep(-1.5, 1.5, logits.sample(lin, uv).r)), gid);
}

// Maske in eine andere Größe übertragen.
kernel void maskResample(texture2d<float, access::sample> src [[texture(0)]],
                         texture2d<float, access::write>  dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    dst.write(float4(src.sample(lin, uv).r), gid);
}
"""#
}

/// Punkt für die Auswahl: Lage normiert (0…1, oben links), `positive` = gehört zum Objekt.
public struct SelectPoint: Equatable, Sendable {
    public var x: Double, y: Double
    public var positive: Bool
    public init(x: Double, y: Double, positive: Bool) { self.x = x; self.y = y; self.positive = positive }
}

/// Rahmen um das Objekt, normiert (0…1, oben links).
public struct SelectBox: Equatable, Sendable {
    public var x0: Double, y0: Double, x1: Double, y1: Double
    public init(x0: Double, y0: Double, x1: Double, y1: Double) {
        self.x0 = min(x0, x1); self.y0 = min(y0, y1); self.x1 = max(x0, x1); self.y1 = max(y0, y1)
    }
}

/// Bildkodierung von SAM für ein Bild (wird zwischengespeichert, damit weitere Klicks sofort wirken).
public final class SegmentEmbedding: @unchecked Sendable {
    let image: MLMultiArray, s0: MLMultiArray, s1: MLMultiArray
    /// Fingerabdruck des Bildes (verkleinert), Größe.
    let key: Int
    init(image: MLMultiArray, s0: MLMultiArray, s1: MLMultiArray, key: Int) {
        self.image = image; self.s0 = s0; self.s1 = s1; self.key = key
    }
}

public final class Segmenter: @unchecked Sendable {
    public static let shared = Segmenter()
    private let lock = NSLock()
    private var cache: [SegmentEmbedding] = []
    let ctx: MetalContext

    public init(context: MetalContext = .shared) { ctx = context }

    public var isInstalled: Bool { ModelStore.shared.isInstalled(.segment) }

    /// Modelle schon laden (beim Wählen des Werkzeugs), damit der erste Klick nicht wartet.
    public func prepare() {
        for i in 0..<3 { _ = try? ModelStore.shared.model(.segment, part: i) }
    }

    /// Fingerabdruck: 24-px-Verkleinerung, grob gerundet, plus Seitenverhältnis.
    private func fingerprint(_ tex: MTLTexture) -> Int {
        var h = Hasher()
        h.combine(tex.width * 10000 / max(tex.height, 1))
        for c in ctx.readSmall(tex, maxSide: 24).data {
            h.combine(Int((c.x * 64).rounded())); h.combine(Int((c.y * 64).rounded())); h.combine(Int((c.z * 64).rounded()))
        }
        return h.finalize()
    }

    /// Bildkodierung (aus dem Zwischenspeicher, wenn dasselbe Bild schon kodiert wurde). nil ohne Modell.
    public func embedding(_ tex: MTLTexture) throws -> SegmentEmbedding? {
        let key = fingerprint(tex)
        lock.lock()
        if let e = cache.first(where: { $0.key == key }) { lock.unlock(); return e }
        lock.unlock()
        guard let enc = try ModelStore.shared.model(.segment, part: 0) else { return nil }
        let n = 1024
        let cb = ctx.queue.makeCommandBuffer()!
        let small = ctx.downscale(tex, maxSide: 2048, cb)
        let input = ctx.makeTexture(n, n, .bgra8Unorm, storage: .shared)
        ctx.dispatch(cb, "depthInput", [small, input]) { $0.set(Int32(0), 0) }
        cb.commit(); cb.waitUntilCompleted()
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, n, n, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        guard let buf = pb else { throw LPError.message(tr("Auswahl: Puffer konnte nicht angelegt werden.")) }
        CVPixelBufferLockBaseAddress(buf, [])
        input.getBytes(CVPixelBufferGetBaseAddress(buf)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                       from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        CVPixelBufferUnlockBaseAddress(buf, [])
        let out = try enc.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buf)]))
        guard let im = out.featureValue(for: "image_embedding")?.multiArrayValue,
              let s0 = out.featureValue(for: "feats_s0")?.multiArrayValue,
              let s1 = out.featureValue(for: "feats_s1")?.multiArrayValue else { throw LPError.message(tr("Auswahl: keine Bildkodierung.")) }
        let e = SegmentEmbedding(image: im, s0: s0, s1: s1, key: key)
        lock.lock()
        cache.insert(e, at: 0)
        if cache.count > 3 { cache.removeLast() }   // je Kodierung ≈ 12 MB
        lock.unlock()
        return e
    }

    /// Grobe Maske (256 × 256 Logits) zu Punkten und Rahmen; nil ohne Modell oder ohne Eingabe.
    public func lowMask(_ e: SegmentEmbedding, points: [SelectPoint], box: SelectBox? = nil) throws -> (data: [Float], score: Float)? {
        // Immer 8 Einträge: Bei wechselnder Zahl übersetzt Core ML das Netz jedes Mal neu. Der Füllpunkt −1 des
        // Originals wirkt in der Core-ML-Fassung nicht neutral, deshalb wird mit Wiederholungen aufgefüllt:
        // Rahmen (Ecken mit Label 2 und 3) vorn, danach die Klickpunkte reihum; ohne Klicks der Rahmen reihum.
        let slots = 8
        let corners: [(Double, Double, Float)] = box.map { b in [(b.x0, b.y0, Float(2)), (b.x1, b.y1, Float(3))] } ?? []
        let clicks = points.suffix(slots - corners.count).map { ($0.x, $0.y, Float($0.positive ? 1 : 0)) }
        guard !(corners.isEmpty && clicks.isEmpty),
              let pe = try ModelStore.shared.model(.segment, part: 1),
              let md = try ModelStore.shared.model(.segment, part: 2) else { return nil }
        let cycle = clicks.isEmpty ? corners : Array(clicks)
        let entries = corners + (0..<(slots - corners.count)).map { cycle[$0 % cycle.count] }
        let p = try MLMultiArray(shape: [1, NSNumber(value: slots), 2], dataType: .float16)
        let l = try MLMultiArray(shape: [1, NSNumber(value: slots)], dataType: .float16)
        for (i, q) in entries.enumerated() {
            p[[0, i, 0] as [NSNumber]] = NSNumber(value: q.0 * 1024)
            p[[0, i, 1] as [NSNumber]] = NSNumber(value: q.1 * 1024)
            l[[0, i] as [NSNumber]] = NSNumber(value: q.2)
        }
        let po = try pe.prediction(from: MLDictionaryFeatureProvider(dictionary: ["points": p, "labels": l]))
        guard let sparse = po.featureValue(for: "sparse_embeddings")?.multiArrayValue,
              let dense = po.featureValue(for: "dense_embeddings")?.multiArrayValue else { return nil }
        let mo = try md.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "image_embedding": e.image, "sparse_embedding": sparse, "dense_embedding": dense,
            "feats_s0": e.s0, "feats_s1": e.s1]))
        guard let masks = mo.featureValue(for: "low_res_masks")?.multiArrayValue,
              let scores = mo.featureValue(for: "scores")?.multiArrayValue else { return nil }
        // Von den drei Vorschlägen den mit der besten Bewertung; bei mehreren Punkten ist das meist der erste.
        let k = (0..<3).max { scores[$0].floatValue < scores[$1].floatValue } ?? 0
        let n = 256
        var data = [Float](repeating: 0, count: n * n)
        let st = masks.strides.map(\.intValue)
        masks.withUnsafeBufferPointer(ofType: Float16.self) { b in
            for y in 0..<n { for x in 0..<n {
                data[y * n + x] = min(max(Float(b[k * st[1] + y * st[2] + x * st[3]]), -12), 12)
            } }
        }
        return (data, scores[k].floatValue)
    }

    /// Maske (r16Float) in der Größe `w` × `h` zu Punkten und Rahmen, Kante an `tex` verfeinert. nil ohne Modell.
    public func mask(_ tex: MTLTexture, points: [SelectPoint], box: SelectBox? = nil, width w: Int, height h: Int) throws -> MTLTexture? {
        guard let e = try embedding(tex), let low = try lowMask(e, points: points, box: box) else { return nil }
        let n = 256
        let lt = ctx.makeTexture(n, n, .r32Float, storage: .shared)
        low.data.withUnsafeBytes { lt.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4) }
        let cb = ctx.queue.makeCommandBuffer()!
        let guide = ctx.downscale(tex, maxSide: 4096, cb)
        let small = ctx.downscale(tex, maxSide: 1024, cb)
        let guideLow = ctx.makeTexture(n, n, .rgba16Float)
        ctx.dispatch(cb, "depthGuideLow", [small, guideLow])
        let up = ctx.makeTexture(guide.width, guide.height, .r16Float)
        ctx.dispatch(cb, "depthUpsample", [guide, lt, guideLow, up]) { $0.set(SIMD2<Float>(0.05, 1.0), 0) }
        let out = ctx.makeTexture(w, h, .r16Float)
        ctx.dispatch(cb, "logitMask", [up, out])
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return out
    }
}

extension LightEngine {
    /// Setzt die gemalte Maske des Bausteins auf `mask` (wird auf die Maskengröße skaliert).
    public func setPaintMask(_ a: Adjustment, _ mask: MTLTexture) {
        lock.lock(); defer { lock.unlock() }
        let m = ensurePaintMask(a)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "maskResample", [mask, m])
        cb.commit(); cb.waitUntilCompleted()
        bumpRevision(a.id)
    }
}
