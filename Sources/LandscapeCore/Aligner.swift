import CoreGraphics
import simd
import Vision

/// Ausrichten per Vision-Homographie auf verkleinerten Bildern.
public enum Aligner {
    /// Wie Visions `warpTransform` in unsere Konvention (Referenz-Pixel → schwebende Pixel,
    /// Ursprung oben links) übersetzt wird. Per `lp-cli align-test` an echten Bildern bestimmt.
    public struct Convention: Sendable, CustomStringConvertible {
        public var flipY: Bool
        public var invert: Bool
        public static let all = [false, true].flatMap { f in [false, true].map { Convention(flipY: f, invert: $0) } }
        public var description: String { tr("flipY=\(flipY) invert=\(invert)") }
    }
    public static var convention = Convention(flipY: true, invert: true)

    /// Rohe Vision-Homographie zwischen zwei kleinen Bildern.
    /// Prüft auf unplausible Trapez-/Perspektiv-Verzerrungen (z. B. bei Wellen, Sonne oder starken
    /// Belichtungsunterschieden) und fällt dann automatisch auf reine Translation zurück.
    public static func visionWarp(reference: CGImage, floating: CGImage) throws -> simd_float3x3 {
        let req = VNHomographicImageRegistrationRequest(targetedCGImage: floating, options: [:])
        try VNImageRequestHandler(cgImage: reference, options: [:]).perform([req])
        if let obs = req.results?.first as? VNImageHomographicAlignmentObservation,
           isPlausible(obs.warpTransform, size: (reference.width, reference.height)) {
            return obs.warpTransform
        }
        // Fallback: reine Translation (verhindert Trapez-Verzerrung bei schwierigen Motiven)
        let treq = VNTranslationalImageRegistrationRequest(targetedCGImage: floating, options: [:])
        try VNImageRequestHandler(cgImage: reference, options: [:]).perform([treq])
        guard let tobs = treq.results?.first as? VNImageTranslationAlignmentObservation else {
            throw LPError.message(tr("Vision lieferte keine Ausrichtung"))
        }
        let t = tobs.alignmentTransform
        let limit = Float(max(reference.width, reference.height)) * 0.06
        guard hypot(Float(t.tx), Float(t.ty)) <= limit else {
            throw LPError.message(tr("Vision-Translation zu groß"))
        }
        return simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(Float(t.tx), Float(t.ty), 1)))
    }

    private static func isPlausible(_ v: simd_float3x3, size: (Int, Int)) -> Bool {
        let w = Float(size.0), h = Float(size.1)
        guard w > 0, h > 0 else { return false }
        let m = fullResMatrix(v, small: size, full: size)
        let corners = [SIMD2<Float>(0, 0), SIMD2(w, 0), SIMD2(w, h), SIMD2(0, h)]
        var warped: [SIMD2<Float>] = []
        let maxShift = max(w, h) * 0.06
        for c in corners {
            let p = m * SIMD3(c.x, c.y, 1)
            guard p.z > 0.2 else { return false }
            let q = SIMD2(p.x / p.z, p.y / p.z)
            if hypot(q.x - c.x, q.y - c.y) > maxShift { return false }
            warped.append(q)
        }
        let top = hypot(warped[1].x - warped[0].x, warped[1].y - warped[0].y)
        let bottom = hypot(warped[2].x - warped[3].x, warped[2].y - warped[3].y)
        let left = hypot(warped[3].x - warped[0].x, warped[3].y - warped[0].y)
        let right = hypot(warped[2].x - warped[1].x, warped[2].y - warped[1].y)
        guard min(top, bottom) > 0, min(left, right) > 0 else { return false }
        let horizRatio = max(top, bottom) / min(top, bottom)
        let vertRatio = max(left, right) / min(left, right)
        let scaleX = ((top + bottom) * 0.5) / w
        let scaleY = ((left + right) * 0.5) / h
        return horizRatio <= 1.08 && vertRatio <= 1.08 && (0.94...1.06).contains(scaleX) && (0.94...1.06).contains(scaleY)
    }

    /// Übersetzt die Vision-Matrix für ein kleines Bild (sw × sh) auf volle Auflösung (fw × fh).
    public static func fullResMatrix(_ v: simd_float3x3, convention c: Convention = convention,
                                     small: (Int, Int), full: (Int, Int)) -> simd_float3x3 {
        var m = v
        if c.flipY {
            let h = Float(small.1)
            let f = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, h, 1)))
            m = f * m * f
        }
        if c.invert { m = m.inverse }
        let s = simd_float3x3(diagonal: SIMD3(Float(full.0) / Float(small.0), Float(full.1) / Float(small.1), 1))
        return s * m * s.inverse
    }

    /// Mittlere absolute Helligkeitsdifferenz nach dem Ausrichten (CPU, kleine Bilder) – zum Testen.
    public static func meanAbsDiff(reference: CGImage, floating: CGImage, matrix m: simd_float3x3) -> Double {
        let r = gray(reference), f = gray(floating)
        let w = reference.width, h = reference.height
        var sum = 0.0, n = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                let p = m * SIMD3(Float(x) + 0.5, Float(y) + 0.5, 1)
                let qx = Int(p.x / p.z), qy = Int(p.y / p.z)
                guard qx >= 0, qy >= 0, qx < w, qy < h else { continue }
                sum += abs(Double(r[y * w + x]) - Double(f[qy * w + qx]))
                n += 1
            }
        }
        return n > 0 ? sum / Double(n) : .infinity
    }

    static func gray(_ img: CGImage) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: img.width * img.height)
        let ctx = CGContext(data: &buf, width: img.width, height: img.height, bitsPerComponent: 8,
                            bytesPerRow: img.width, space: CGColorSpaceCreateDeviceGray(),
                            bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return buf
    }
}
