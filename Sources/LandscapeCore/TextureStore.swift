import CoreGraphics
import Foundation
import Metal

/// Gemeinsame Hilfen für Masken- und Maltexturen: kopieren, malen, im Projektpaket speichern.
extension MetalContext {
    /// Kopie mit gleichem Format (für Rückgängig).
    public func copy(_ t: MTLTexture) -> MTLTexture {
        let c = makeTexture(t.width, t.height, t.pixelFormat)
        let cb = queue.makeCommandBuffer()!
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: t, to: c)
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return c
    }

    func fill(_ t: MTLTexture, white: Bool) {
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, white ? "fillOne" : "clear", [t])
        cb.commit(); cb.waitUntilCompleted()
    }

    private func dabRegion(_ p: CGPoint, _ r: Float, _ t: MTLTexture) -> (Int, Int, Int, Int)? {
        let x0 = max(0, Int(Float(p.x) - r - 1)), y0 = max(0, Int(Float(p.y) - r - 1))
        let x1 = min(t.width, Int(Float(p.x) + r + 2)), y1 = min(t.height, Int(Float(p.y) + r + 2))
        return x1 > x0 && y1 > y0 ? (x0, y0, x1, y1) : nil
    }

    /// Tupfer in eine einkanalige Maske (r16Float). Punkte und Radius in Pixeln der Maske.
    func paintMask(_ m: MTLTexture, points: [CGPoint], radius: Float, brush: Brush) {
        let r = max(radius, 0.75)   // sonst träfe ein kleiner Pinsel in der verkleinerten Ansicht kein Pixel
        let cb = queue.makeCommandBuffer()!
        for p in points {
            guard let (x0, y0, x1, y1) = dabRegion(p, r, m) else { continue }
            let d = DabParamsGPU(center: SIMD2(Float(p.x), Float(p.y)), radius: r, hardness: Float(brush.hardness),
                                 strength: Float(brush.opacity), target: brush.white ? 1 : 0,
                                 origin: SIMD2(Int32(x0), Int32(y0)))
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(pipeline("brushDab"))
            enc.setTexture(m, index: 0)
            enc.set(d, 0)
            enc.dispatchThreads(MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
        }
        cb.commit(); cb.waitUntilCompleted()
    }

    /// Tupfer in eine Farbebene (rgba16Float). `erase` nimmt Deckung weg statt Farbe aufzutragen.
    func paintColor(_ t: MTLTexture, points: [CGPoint], radius: Float, hardness: Double, opacity: Double,
                    color: SIMD3<Float>, erase: Bool) {
        let r = max(radius, 0.75)
        let cb = queue.makeCommandBuffer()!
        for p in points {
            guard let (x0, y0, x1, y1) = dabRegion(p, r, t) else { continue }
            let d = PaintDabGPU(center: SIMD2(Float(p.x), Float(p.y)), radius: r, hardness: Float(hardness),
                                strength: Float(opacity), erase: erase ? 1 : 0, origin: SIMD2(Int32(x0), Int32(y0)),
                                color: SIMD4(color, 1))
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(pipeline("paintDab"))
            enc.setTexture(t, index: 0)
            enc.set(d, 0)
            enc.dispatchThreads(MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
        }
        cb.commit(); cb.waitUntilCompleted()
    }

    // MARK: Speichern

    private static func header(_ w: Int, _ h: Int) -> Data {
        var d = Data()
        withUnsafeBytes(of: UInt32(w).littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(h).littleEndian) { d.append(contentsOf: $0) }
        return d
    }

    /// Größe und entpackte Pixel; nil, wenn die Größe nicht in eine Textur passt oder nicht zu den Daten.
    private static func read(_ file: Data, bytesPerPixel: Int) -> (Int, Int, Data)? {
        guard file.count > 8 else { return nil }
        let w = Int(file.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        let h = Int(file.dropFirst(4).prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard (1...ForeignFiles.maxTexture).contains(w), (1...ForeignFiles.maxTexture).contains(h),
              let raw = ForeignFiles.unpack(Data(file.dropFirst(8)), count: w * h * bytesPerPixel) else { return nil }
        return (w, h, raw)
    }

    /// Maske als 8 Bit, LZFSE-komprimiert.
    func saveMask8(_ m: MTLTexture, to url: URL) throws {
        let shared = makeTexture(m.width, m.height, .r8Unorm, storage: .shared)
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, "copyMask8", [m, shared])
        cb.commit(); cb.waitUntilCompleted()
        var data = Data(count: m.width * m.height)
        data.withUnsafeMutableBytes {
            shared.getBytes($0.baseAddress!, bytesPerRow: m.width, from: MTLRegionMake2D(0, 0, m.width, m.height), mipmapLevel: 0)
        }
        let packed = try (data as NSData).compressed(using: .lzfse) as Data
        try ForeignFiles.write(Self.header(m.width, m.height) + packed, to: url)
    }

    /// Lädt eine 8-Bit-Maske als r16Float (zum Malen read_write).
    func loadMask8(_ url: URL) -> MTLTexture? {
        guard let file = try? Data(contentsOf: url), let (w, h, raw) = Self.read(file, bytesPerPixel: 1) else { return nil }
        let t8 = makeTexture(w, h, .r8Unorm, storage: .shared)
        raw.withUnsafeBytes { t8.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w) }
        let t = makeTexture(w, h, .r16Float)
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, "copyMask8", [t8, t])
        cb.commit(); cb.waitUntilCompleted()
        return t
    }

    /// Farbebene als RGBA Float16, LZFSE-komprimiert (leere Bereiche kosten fast nichts).
    func saveRGBA16(_ t: MTLTexture, to url: URL) throws {
        let shared = makeTexture(t.width, t.height, .rgba16Float, storage: .shared)
        let cb = queue.makeCommandBuffer()!
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: t, to: shared)
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        let bpr = t.width * 8
        var data = Data(count: bpr * t.height)
        data.withUnsafeMutableBytes {
            shared.getBytes($0.baseAddress!, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        }
        let packed = try (data as NSData).compressed(using: .lzfse) as Data
        try ForeignFiles.write(Self.header(t.width, t.height) + packed, to: url)
    }

    func loadRGBA16(_ url: URL) -> MTLTexture? {
        guard let file = try? Data(contentsOf: url), let (w, h, raw) = Self.read(file, bytesPerPixel: 8) else { return nil }
        let shared = makeTexture(w, h, .rgba16Float, storage: .shared)
        raw.withUnsafeBytes { shared.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 8) }
        return copy(shared)
    }
}

struct PaintDabGPU {
    var center: SIMD2<Float>; var radius: Float; var hardness: Float
    var strength: Float; var erase: Float; var origin: SIMD2<Int32>
    var color: SIMD4<Float>
}
