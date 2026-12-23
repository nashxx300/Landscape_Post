import CoreGraphics
import CoreImage
import Foundation
import Metal
import simd
import Vision

// Montage: Ein Bildelement aus einer anderen Aufnahme (z. B. ein Schiff vor die Palmen) wird nicht ausgerichtet,
// sondern frei platziert (Handlage wie beim manuellen Ausrichten) und sein Motiv per Vision freigestellt. Die
// Freistellmaske liegt in Koordinaten der Aufnahme und wandert deshalb beim Verschieben und Skalieren mit; die
// gewöhnliche Ebenenmaske (Basis-Koordinaten) bleibt zum Nachmalen.

extension CompositeEngine {
    /// Lage eines Bildelements (normiert, Basis → Aufnahme): ganz im Bild, Seitenverhältnis erhalten, mittig.
    static func elementPlacement(base: (Int, Int), element: (Int, Int)) -> simd_float3x3 {
        let (rw, rh) = (Float(base.0), Float(base.1)), (ew, eh) = (Float(element.0), Float(element.1))
        let s = min(rw / ew, rh / eh)
        let ox = (rw - ew * s) / 2, oy = (rh - eh * s) / 2
        return simd_float3x3(columns: (SIMD3(rw / (s * ew), 0, 0), SIMD3(0, rh / (s * eh), 0),
                                       SIMD3(-ox / (s * ew), -oy / (s * eh), 1)))
    }

    /// Umriss der Aufnahme einer Ebene in Basis-Pixeln (Breite w, Höhe h) vor der Handkorrektur.
    public static func footprint(_ l: Layer, width w: Double, height h: Double) -> [SIMD2<Double>] {
        let inv = l.homography.inverse
        return [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)].map { c in
            let v = inv * SIMD3(c.x, c.y, 1)
            return SIMD2(Double(v.x / v.z) * w, Double(v.y / v.z) * h)
        }
    }

    /// Freistellmaske des Hauptmotivs in Koordinaten der entwickelten Aufnahme `t`; nil, wenn Vision keins findet.
    func subjectCutout(_ t: MTLTexture) throws -> MTLTexture? { try ctx.subjectMask(t, maxSide: 3072) }

    /// Bildelement freistellen (oder die Freistellung entfernen): rechnet die Maske neu aus der entwickelten Aufnahme.
    /// Liefert false, wenn Vision kein Motiv findet.
    public func setCutout(_ p: Project, layer id: UUID, _ on: Bool) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard on else { cutouts[id] = nil; return true }
        guard let l = p.layers.first(where: { $0.id == id }), let f = p.frame(l.frameID) else { return false }
        let d = try image(for: f, p.develop.rawParams)
        let cb = ctx.queue.makeCommandBuffer()!
        let t = developer.develop(d, p.develop, frame: f, cb)
        cb.commit(); cb.waitUntilCompleted()
        guard let m = try subjectCutout(t) else { return false }
        cutouts[id] = m
        return true
    }

    /// Freistellmasken für das Rendern in voller Auflösung übernehmen (Export).
    public func setCutouts(_ c: [UUID: MTLTexture]) {
        lock.lock(); defer { lock.unlock() }
        cutouts = c
    }
}

extension MetalContext {
    /// Grobe Maske an die Kanten des Bildes legen: gemeinsame bilaterale Hochskalierung wie bei der KI-Tiefe, danach den
    /// weichen Rand etwas nach innen ziehen. Sonst bliebe beim Abdunkeln des Hintergrunds ein heller Saum ums Motiv.
    func refineMask(_ mask: MTLTexture, guide base: MTLTexture) -> MTLTexture {
        let cb = queue.makeCommandBuffer()!
        let guide = downscale(base, maxSide: 4096, cb)
        let low = makeTexture(mask.width, mask.height, .rgba16Float)
        dispatch(cb, "depthGuideLow", [downscale(base, maxSide: max(mask.width, mask.height), cb), low])
        let up = makeTexture(guide.width, guide.height, .r16Float), out = makeTexture(guide.width, guide.height, .r16Float)
        dispatch(cb, "depthUpsample", [guide, mask, low, up]) { $0.set(SIMD2<Float>(0.08, 1.5), 0) }
        dispatch(cb, "maskTighten", [up, out]) { $0.set(SIMD2<Float>(0.35, 0.95), 0) }
        cb.commit(); cb.waitUntilCompleted()
        return cb.error == nil ? out : mask
    }

    /// Freistellmaske des Hauptmotivs in Koordinaten von `t`; nil, wenn Vision keins findet.
    /// Kleine Motive (Schiff auf dem Meer) erkennt die Freistellung im ganzen Bild nicht: dann zuerst die
    /// auffälligsten Stellen suchen und dort freistellen.
    public func subjectMask(_ t: MTLTexture, maxSide: Int) throws -> MTLTexture? {
        let cb = queue.makeCommandBuffer()!
        let small = downscale(t, maxSide: maxSide, cb)
        let s8 = display8(small, cb)
        cb.commit(); cb.waitUntilCompleted()
        let img = cgImage(fromShared8: s8)
        let W = img.width, H = img.height
        guard let gray = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let ci = CIContext()

        /// Maske der Freistellung von `part` an die Stelle `rect` (oben links, Pixel von `img`) zeichnen.
        func cutout(_ part: CGImage, into rect: CGRect) throws -> Bool {
            let req = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: part)
            try handler.perform([req])
            guard let r = req.results?.first, !r.allInstances.isEmpty else { return false }
            let pb = try r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler)
            guard let m = ci.createCGImage(CIImage(cvPixelBuffer: pb), from: CGRect(x: 0, y: 0, width: part.width, height: part.height),
                                           format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { return false }
            gray.draw(m, in: CGRect(x: rect.minX, y: CGFloat(H) - rect.maxY, width: rect.width, height: rect.height))
            return true
        }

        var found = try cutout(img, into: CGRect(x: 0, y: 0, width: W, height: H))
        if !found {
            let sal = VNGenerateObjectnessBasedSaliencyImageRequest()
            try VNImageRequestHandler(cgImage: img).perform([sal])
            let objects = (sal.results?.first?.salientObjects ?? []).sorted { $0.confidence > $1.confidence }
            for o in objects.prefix(3) {
                // Ausschnitt um das Objekt: dreifache Größe, mindestens ein Viertel der kurzen Seite.
                let b = o.boundingBox
                let cx = b.midX * CGFloat(W), cy = (1 - b.midY) * CGFloat(H)
                let side = max(max(b.width * CGFloat(W), b.height * CGFloat(H)) * 3, 0.25 * CGFloat(min(W, H)))
                let r = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
                    .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
                guard r.width >= 16, r.height >= 16, let part = img.cropping(to: r) else { continue }
                if try cutout(part, into: r) { found = true }
            }
        }
        guard found, let data = gray.data else { return nil }
        let bytes = [UInt8](UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: W * H))
        guard bytes.contains(where: { $0 > 127 }) else { return nil }
        return mask8Texture(bytes, W, H)
    }

    /// 8-Bit-Maske (Zeilen von oben) als r16Float-Textur.
    func mask8Texture(_ bytes: [UInt8], _ w: Int, _ h: Int) -> MTLTexture {
        let t8 = makeTexture(w, h, .r8Unorm, storage: .shared)
        bytes.withUnsafeBytes { t8.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w) }
        let t = makeTexture(w, h, .r16Float)
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, "copyMask8", [t8, t])
        cb.commit(); cb.waitUntilCompleted()
        return t
    }
}

enum MontageShaders {
    static let source = #"""

// ---------------------------------------------------------------- Montage

// Weichen Maskenrand zusammenziehen: unter p.x = 0, über p.y = 1.
kernel void maskTighten(texture2d<float, access::read>  src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant float2 &p              [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(smoothstep(p.x, p.y, src.read(gid).r)), gid);
}

// Wie warpHomography, Alpha zusätzlich aus der Freistellmaske (Koordinaten der Aufnahme, beliebige Größe).
kernel void warpHomographyCutout(texture2d<float, access::sample> src [[texture(0)]],
                                 texture2d<float, access::sample> cut [[texture(1)]],
                                 texture2d<float, access::write>  dst [[texture(2)]],
                                 constant float3x3 &M             [[buffer(0)]],
                                 uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    constexpr sampler n(coord::normalized, filter::linear, address::clamp_to_zero);
    float3 p = M * float3(float(gid.x) + 0.5, float(gid.y) + 0.5, 1.0);
    float2 q = p.xy / p.z;
    float w = src.get_width(), h = src.get_height();
    bool inside = q.x >= 0.0 && q.y >= 0.0 && q.x <= w && q.y <= h;
    float4 c = src.sample(s, q);
    float a = inside ? clamp(cut.sample(n, q / float2(w, h)).r, 0.0, 1.0) : 0.0;
    dst.write(float4(c.rgb, a), gid);
}
"""#
}
