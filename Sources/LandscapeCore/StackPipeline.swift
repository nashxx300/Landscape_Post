import CoreImage
import Metal
import simd

public enum StackMode: String, CaseIterable, Identifiable, Sendable {
    case focus = "Fokus-Stack"
    case mean = "Mittelwert"
    public var id: String { rawValue }
}

public struct StackOptions: Sendable {
    public var mode: StackMode = .focus
    /// Entwicklungsmaßstab (1 = volle Auflösung).
    public var scale: Float = 1
    public var referenceIndex = 0
    public var align = true
    /// Exponent für das Schärfegewicht: höher = härtere Auswahl der schärfsten Aufnahme.
    public var sharpnessPower: Float = 6
    public init() {}
}

public struct StackResult {
    /// Ergebnis, rgba16Float, lineares sRGB, Ursprung oben links.
    public let image: MTLTexture
    /// Ausgerichtete Einzelbilder, verkleinert für die Anzeige (in Eingabereihenfolge).
    public let frames: [MTLTexture]
    public let matrices: [simd_float3x3]
    public let seconds: Double
}

/// Öffnen → Ausrichten → Stapeln, alles auf der GPU, ein Bild nach dem anderen.
/// Speicher: unabhängig von der Bildanzahl (Akkumulator-Pyramide statt aller Bilder im RAM).
public final class StackPipeline {
    let ctx: MetalContext
    public var previewMaxSide = 3000
    static let alignMaxSide = 1600

    public init(context: MetalContext = .shared) { ctx = context }

    public func run(urls: [URL], options: StackOptions, progress: (String) -> Void = { _ in }) throws -> StackResult {
        precondition(!urls.isEmpty)
        let t0 = Date()
        let refIdx = min(max(options.referenceIndex, 0), urls.count - 1)
        let order = [refIdx] + urls.indices.filter { $0 != refIdx }

        var stacker: Stacker?
        var refSmall: CGImage?
        var frames = [MTLTexture?](repeating: nil, count: urls.count)
        var matrices = [simd_float3x3](repeating: matrix_identity_float3x3, count: urls.count)
        var size = (0, 0)

        for (n, i) in order.enumerated() {
            let url = urls[i]
            let ti = Date()
            let ci = try ImageLoader.loadCIImage(url, scale: options.scale)
            let w = Int(ci.extent.width), h = Int(ci.extent.height)
            if n == 0 {
                size = (w, h)
                stacker = options.mode == .focus
                    ? FocusStacker(ctx: ctx, width: w, height: h, power: options.sharpnessPower)
                    : MeanStacker(ctx: ctx, width: w, height: h)
            } else if (w, h) != size {
                throw LPError.sizeMismatch(url)
            }

            // 1. Entwickeln + kleine Kopie für Vision
            let raw = ctx.makeTexture(w, h)
            var cb = ctx.queue.makeCommandBuffer()!
            try ctx.render(ci, into: raw, cb)
            let small8 = ctx.display8(ctx.downscale(raw, maxSide: Self.alignMaxSide, cb), cb)
            cb.commit(); cb.waitUntilCompleted()
            let small = ctx.cgImage(fromShared8: small8)

            // 2. Ausrichten
            var m = matrix_identity_float3x3
            if n == 0 {
                refSmall = small
            } else if options.align, let ref = refSmall {
                do {
                    let v = try Aligner.visionWarp(reference: ref, floating: small)
                    m = Aligner.fullResMatrix(v, small: (small.width, small.height), full: size)
                } catch {
                    throw LPError.alignmentFailed(url)
                }
            }
            matrices[i] = m

            cb = ctx.queue.makeCommandBuffer()!
            let aligned: MTLTexture
            if n == 0 {
                aligned = raw
            } else {
                aligned = ctx.makeTexture(w, h)
                ctx.dispatch(cb, "warpHomography", [raw, aligned]) { $0.set(m, 0) }
            }
            // 3. Stapeln
            stacker!.add(aligned, cb)
            frames[i] = ctx.downscale(aligned, maxSide: previewMaxSide, cb)
            cb.commit(); cb.waitUntilCompleted()
            if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }

            let shift = String(format: tr("dx %.1f dy %.1f"), m[2][0], m[2][1])
            progress(String(format: "%d/%d %@  %.2f s  (%@)", n + 1, urls.count, url.lastPathComponent,
                            Date().timeIntervalSince(ti), shift))
        }

        let cb = ctx.queue.makeCommandBuffer()!
        let result = stacker!.finish(cb)
        cb.commit(); cb.waitUntilCompleted()
        let secs = Date().timeIntervalSince(t0)
        progress(String(format: tr("Fertig: %d Bilder, %d × %d, %.1f s"), urls.count, size.0, size.1, secs))
        return StackResult(image: result, frames: frames.map { $0! }, matrices: matrices, seconds: secs)
    }
}

protocol Stacker {
    func add(_ image: MTLTexture, _ cb: MTLCommandBuffer)
    func finish(_ cb: MTLCommandBuffer) -> MTLTexture
}

/// Laplace-Pyramiden-Fusion mit Schärfegewichten (Mertens-artig), streamend:
/// Σ G(w_i)·L_i und Σ G(w_i) pro Ebene werden aufsummiert und am Ende normiert.
final class FocusStacker: Stacker {
    let ctx: MetalContext
    let power: Float
    var gauss: [MTLTexture] = []    // Bildpyramide (Ebene 0 = Eingabe, wird gesetzt)
    var weights: [MTLTexture] = []  // Gewichtspyramide
    var acc: [MTLTexture] = []
    var wsum: [MTLTexture] = []
    let measure: MTLTexture
    let tmp: MTLTexture
    let sigma: Float

    init(ctx: MetalContext, width: Int, height: Int, power: Float) {
        self.ctx = ctx
        self.power = power
        var sizes = [(width, height)]
        while min(sizes.last!.0, sizes.last!.1) > 32 && sizes.count < 10 {
            sizes.append(((sizes.last!.0 + 1) / 2, (sizes.last!.1 + 1) / 2))
        }
        for (k, s) in sizes.enumerated() {
            gauss.append(k == 0 ? ctx.makeTexture(1, 1) : ctx.makeTexture(s.0, s.1, .rgba16Float))
            weights.append(ctx.makeTexture(s.0, s.1, .r32Float))
            acc.append(ctx.makeTexture(s.0, s.1, .rgba32Float))
            wsum.append(ctx.makeTexture(s.0, s.1, .r32Float))
        }
        measure = ctx.makeTexture(width, height, .r32Float)
        tmp = ctx.makeTexture(width, height, .r32Float)
        // Schärfemaß über einige Pixel glätten (skaliert mit der Bildgröße).
        sigma = max(1.5, Float(max(width, height)) / 2500)
        let cb = ctx.queue.makeCommandBuffer()!
        for t in acc + wsum { ctx.dispatch(cb, "clear", [t]) }
        cb.commit()
    }

    func add(_ image: MTLTexture, _ cb: MTLCommandBuffer) {
        gauss[0] = image
        ctx.dispatch(cb, "focusMeasure", [image, measure])
        let r = Int((sigma * 3).rounded(.up))
        ctx.dispatch(cb, "blur1", [measure, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(Int32(r), 1); e.set(self.sigma, 2) }
        ctx.dispatch(cb, "blur1", [tmp, measure]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(Int32(r), 1); e.set(self.sigma, 2) }
        ctx.dispatch(cb, "focusWeight", [measure, image, weights[0]]) { $0.set(self.power, 0) }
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

/// Mittelwert-Stapel (simulierte Langzeitbelichtung).
final class MeanStacker: Stacker {
    let ctx: MetalContext
    let acc: MTLTexture

    init(ctx: MetalContext, width: Int, height: Int) {
        self.ctx = ctx
        acc = ctx.makeTexture(width, height, .rgba32Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        cb.commit()
    }

    func add(_ image: MTLTexture, _ cb: MTLCommandBuffer) {
        ctx.dispatch(cb, "meanAccumulate", [image, acc], grid: acc)
    }

    func finish(_ cb: MTLCommandBuffer) -> MTLTexture {
        let out = ctx.makeTexture(acc.width, acc.height, .rgba16Float)
        ctx.dispatch(cb, "meanResolve", [acc, out])
        return out
    }
}
