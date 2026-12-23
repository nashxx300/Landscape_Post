import CoreGraphics
import Foundation
import Metal
import simd

// Phase 3 („Seascape“): Stapel-Ebenen, Momentpinsel, Feinausrichten, Sonnenstern.

/// Wie die Aufnahmen einer Stapel-Ebene zusammengerechnet werden.
public enum StackBlend: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Simulierte Langzeitbelichtung.
    case mean
    /// Entfernt bewegte Störungen (Menschen, Möwen), Wasser wird ruhiger als beim Mittelwert.
    case median
    /// Hellster Wert je Pixel: Gischt und Schaumspuren sammeln sich (wie „Aufhellen“).
    case maximum
    /// Belichtungsreihe zu einem Bild mit großem Umfang verrechnen (vor der Entwicklung, linear).
    case hdr
    /// Mittelwert ohne Ausreißer (Satelliten, Flugzeuge): wie Starry Landscape Stacker für den Himmel.
    case clipped
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mean: tr("Mittelwert")
        case .median: tr("Median")
        case .maximum: tr("Maximum")
        case .hdr: "HDR"
        case .clipped: tr("Ohne Ausreißer")
        }
    }
    var gpu: Int32 { self == .maximum ? 1 : 0 }
}

/// Eine Aufnahme in einer Stapel-Ebene, mit eigener Ausrichtung (Basis → Aufnahme, normiert).
public struct StackMember: Codable, Equatable, Sendable {
    public var frameID: UUID
    public var matrix: [Float] = Layer.identity
    /// Abgewählte Aufnahmen bleiben im Stapel, zählen aber nicht mit (Live-Stapel).
    public var included = true
    public init(frameID: UUID) { self.frameID = frameID }

    var homography: simd_float3x3 {
        var l = Layer(frameID: frameID)
        l.matrix = matrix
        return l.homography
    }
}

/// Mehrere Aufnahmen, die zu einer Ebene zusammengerechnet werden (Mittelwert-Stapel).
public struct LayerStack: Codable, Equatable, Sendable {
    public var mode = StackBlend.mean
    /// Erste Aufnahme = Referenz (`Layer.frameID`).
    public var members: [StackMember]
    /// Himmelsstapel (Milchstraße): Jede Aufnahme zählt nur mit ihren Himmelspixeln, damit der mitgedrehte
    /// Vordergrund keinen Saum über den Horizont legt.
    public var skyOnly: Bool?
    public init(members: [StackMember]) { self.members = members }
    public var includedCount: Int { members.filter(\.included).count }
}

extension Role {
    /// Rollen, aus denen man mit dem Momentpinsel malt (Wellen, Wasser, Stapel, Sonnenstern).
    public var isMoment: Bool { [.water, .wave, .stack, .sunstar, .stars].contains(self) }
}

extension CompositeEngine {

    // MARK: Stapel

    /// Entwickelt, richtet aus und verrechnet die Aufnahmen einer Stapel-Ebene in der aktuellen Größe.
    /// `decode` liefert die Aufnahme in der passenden Auflösung (Arbeitskopie oder voll).
    func stackTexture(_ l: Layer, _ s: LayerStack, _ p: Project, isBase: Bool,
                      decode: (Frame) throws -> DecodedImage) throws -> MTLTexture {
        let members = s.members.filter(\.included)
        let out = ctx.makeTexture(width, height)
        guard !members.isEmpty else {
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "clear", [out])
            cb.commit(); cb.waitUntilCompleted()
            return out
        }
        let skyWeight = try s.skyOnly == true ? p.frame(l.frameID).map { try nightMask($0, p, decode: decode) } : nil
        func aligned(_ m: StackMember) throws -> MTLTexture {
            guard let f = p.frame(m.frameID) else { throw LPError.message(tr("Stapel: Aufnahme fehlt")) }
            let d = try decode(f)
            let cb = ctx.queue.makeCommandBuffer()!
            let t = developer.develop(d, p.develop, frame: f, cb)
            if let skyWeight { ctx.dispatch(cb, "alphaFromMask", [t, skyWeight], grid: t) }
            cb.commit(); cb.waitUntilCompleted()
            var tl = Layer(frameID: m.frameID)
            tl.matrix = m.matrix
            tl.nudge = l.nudge
            tl.localWarp = isBase ? nil : l.localWarp
            // Referenz der Basis: unverändert übernehmen (kein Randverlust durch Interpolation).
            if isBase && tl.matrix == Layer.identity && tl.nudge == [0, 0] && t.width == width && t.height == height {
                return t
            }
            return warp(t, tl, keepAlpha: skyWeight != nil)
        }
        if s.mode == .hdr {
            return try hdrTexture(l, members, p, isBase: isBase, decode: decode)
        }
        if (s.mode == .median || s.mode == .clipped) && members.count > 2 {
            guard members.count <= 48 else { throw LPError.message(tr("\(s.mode.title): höchstens 48 Aufnahmen – bitte Mittelwert nehmen")) }
            let bytes = UInt64(members.count * width * height * 8)
            guard bytes < ProcessInfo.processInfo.physicalMemory / 2 else {
                throw LPError.message(tr("Median braucht \(bytes >> 30) GB – zu viel Speicher, bitte Mittelwert nehmen"))
            }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            d.textureType = .type2DArray
            d.arrayLength = members.count
            d.usage = [.shaderRead]
            d.storageMode = .private
            guard let arr = ctx.device.makeTexture(descriptor: d) else { throw LPError.message(tr("Median: kein Speicher")) }
            for (k, m) in members.enumerated() {
                let t = try aligned(m)
                let cb = ctx.queue.makeCommandBuffer()!
                let b = cb.makeBlitCommandEncoder()!
                b.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                       sourceSize: MTLSize(width: width, height: height, depth: 1),
                       to: arr, destinationSlice: k, destinationLevel: 0, destinationOrigin: MTLOrigin())
                b.endEncoding()
                cb.commit(); cb.waitUntilCompleted()
            }
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, s.mode == .clipped ? "stackClipped" : "stackMedian", [arr, out]) { $0.set(Int32(members.count), 0) }
            cb.commit(); cb.waitUntilCompleted()
            return out
        }
        // Mittelwert / Maximum streamend: Speicher unabhängig von der Anzahl.
        let mode = s.mode == .median || s.mode == .hdr || s.mode == .clipped ? Int32(0) : s.mode.gpu
        let acc = ctx.makeTexture(width, height, .rgba32Float)
        var cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        cb.commit()
        for m in members {
            let t = try aligned(m)
            cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "stackAccumulate", [t, acc], grid: acc) { $0.set(mode, 0) }
            cb.commit(); cb.waitUntilCompleted()
        }
        cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "stackResolve", [acc, out]) { $0.set(mode, 0) }
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return out
    }

    /// Matrizen (normiert, inkl. Feinverschiebung), deren Bildfläche für den Zuschnitt gültig sein muss.
    func coverageMatrices(_ l: Layer, isBase: Bool) -> [simd_float3x3] {
        // Bildelemente decken absichtlich nur einen Teil ab.
        if l.element == true { return [] }
        guard let s = l.stack else { return isBase ? [] : [normalizedMatrix(l)] }
        // Himmelsstapel: Die Referenz (unverschoben, Stativ) deckt den ganzen Himmel ab, die anderen Aufnahmen zählen
        // nur, wo sie hinreichen – kein Randverlust.
        if s.skyOnly == true && l.matrix == Layer.identity && l.nudge == [0, 0] { return [] }
        // Unverschobene Aufnahmen (Stativ) decken das ganze Bild ab.
        return s.members.filter { $0.included && !($0.matrix == Layer.identity && l.nudge == [0, 0]) }.map { m in
            var tl = l
            tl.matrix = m.matrix
            return normalizedMatrix(tl)
        }
    }

    // MARK: Momentpinsel

    /// Malt in die Maske der Ebene. Mit `clearAbove` werden beim Einblenden (weißer Pinsel) alle sichtbaren
    /// Ebenen darüber an derselben Stelle ausgeblendet, damit der gewählte Moment wirklich zu sehen ist.
    /// Liefert die IDs aller geänderten Masken.
    @discardableResult
    public func paintMoment(_ p: Project, layer id: UUID, points: [CGPoint], brush: Brush, clearAbove: Bool) -> [UUID] {
        lock.lock(); defer { lock.unlock() }
        paint(id, points: points, brush: brush)
        guard clearAbove, brush.white, let i = p.layers.firstIndex(where: { $0.id == id }) else { return [id] }
        var black = brush
        black.white = false
        var changed = [id]
        for l in p.layers[(i + 1)...] where l.visible {
            paint(l.id, points: points, brush: black)
            changed.append(l.id)
        }
        return changed
    }

    // MARK: Ansichten

    /// Composite aller sichtbaren Ebenen unter Index `n`.
    func renderBelow(_ p: Project, _ n: Int) throws -> MTLTexture {
        let acc = ctx.makeTexture(width, height)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        for (k, l) in p.layers.prefix(n).enumerated() where l.visible || k == 0 {
            blend(cb, acc, try alignedTexture(l, p), l, isBase: k == 0)
        }
        cb.commit(); cb.waitUntilCompleted()
        return acc
    }

    // MARK: Feinausrichten

    /// Sucht die Restverschiebung einer Ebene gegenüber dem Bild darunter (normierte Kreuzkorrelation in
    /// einem Ausschnitt um `around`, Arbeitspixel; nil = Maskenschwerpunkt bzw. Bildmitte), subpixelgenau.
    /// Liefert die neue Feinverschiebung (volle Auflösung) und die Korrelation (1 = deckungsgleich).
    public func refineAlignment(_ p: Project, layer id: UUID, around: CGPoint? = nil) throws -> (nudge: [Double], score: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else {
            throw LPError.message(tr("Die Basis wird nicht verschoben – eine andere Ebene wählen"))
        }
        let l = p.layers[i]
        _ = try alignedTexture(p.layers[0], p)
        let below = try renderBelow(p, i)
        let tex = try alignedTexture(l, p)
        let c = around ?? maskCentroid(l.id) ?? CGPoint(x: Double(width) / 2, y: Double(height) / 2)
        let R = min(768, width, height)
        let x0 = min(max(Int(c.x) - R / 2, 0), width - R), y0 = min(max(Int(c.y) - R / 2, 0), height - R)
        let a = ctx.lumaRegion(below, x0, y0, R, R), b = ctx.lumaRegion(tex, x0, y0, R, R)

        // Grob auf halber Größe (±24 Arbeitspixel), dann fein auf voller Größe (±3) mit Parabel-Interpolation.
        let (ah, bh) = (Self.half(a, R), Self.half(b, R))
        let Rh = R / 2
        var best = (dx: 0, dy: 0, s: -2.0)
        for dy in -12...12 {
            for dx in -12...12 {
                let s = Self.ncc(ah, bh, Rh, dx, dy, margin: 14, step: 2)
                if s > best.s { best = (dx, dy, s) }
            }
        }
        var fine = [[Double]](repeating: [Double](repeating: -2, count: 7), count: 7)
        var bf = (dx: best.dx * 2, dy: best.dy * 2, s: -2.0)
        for j in -3...3 {
            for k in -3...3 {
                let s = Self.ncc(a, b, R, best.dx * 2 + k, best.dy * 2 + j, margin: 32, step: 2)
                fine[j + 3][k + 3] = s
                if s > bf.s { bf = (best.dx * 2 + k, best.dy * 2 + j, s) }
            }
        }
        func parabola(_ m: Double, _ c0: Double, _ p: Double) -> Double {
            let d = m - 2 * c0 + p
            return abs(d) < 1e-9 ? 0 : min(max(0.5 * (m - p) / d, -0.5), 0.5)
        }
        let fj = bf.dy - best.dy * 2 + 3, fk = bf.dx - best.dx * 2 + 3
        var sx = Double(bf.dx), sy = Double(bf.dy)
        if fk > 0 && fk < 6 { sx += parabola(fine[fj][fk - 1], fine[fj][fk], fine[fj][fk + 1]) }
        if fj > 0 && fj < 6 { sy += parabola(fine[fj - 1][fk], fine[fj][fk], fine[fj + 1][fk]) }
        // Gefunden: unten(x) ≈ Ebene(x + s) → Inhalt der Ebene um −s verschieben.
        let k = fullScale
        return ([l.nudge[0] - sx * k, l.nudge[1] - sy * k], bf.s)
    }

    /// Normierte Kreuzkorrelation zweier R×R-Ausschnitte bei Verschiebung (dx, dy); NaN = ungültig.
    static func ncc(_ a: [Float], _ b: [Float], _ R: Int, _ dx: Int, _ dy: Int, margin: Int, step: Int) -> Double {
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0, n = 0.0
        var y = margin
        while y < R - margin {
            let ra = y * R, rb = (y + dy) * R + dx
            var x = margin
            while x < R - margin {
                let va = a[ra + x], vb = b[rb + x]
                if !va.isNaN && !vb.isNaN {
                    let fa = Double(va), fb = Double(vb)
                    sa += fa; sb += fb; saa += fa * fa; sbb += fb * fb; sab += fa * fb; n += 1
                }
                x += step
            }
            y += step
        }
        guard n > 100 else { return -2 }
        let cov = sab - sa * sb / n, va = saa - sa * sa / n, vb = sbb - sb * sb / n
        guard va > 1e-9, vb > 1e-9 else { return -2 }
        return cov / (va * vb).squareRoot()
    }

    static func half(_ a: [Float], _ R: Int) -> [Float] {
        let h = R / 2
        var o = [Float](repeating: .nan, count: h * h)
        for y in 0..<h {
            for x in 0..<h {
                let i = 2 * y * R + 2 * x
                o[y * h + x] = (a[i] + a[i + 1] + a[i + R] + a[i + R + 1]) / 4
            }
        }
        return o
    }

    /// Schwerpunkt der Maske in Arbeitspixeln (nil, wenn leer oder ganz weiß).
    func maskCentroid(_ id: UUID) -> CGPoint? {
        guard let m = masks[id] else { return nil }
        let v = ctx.readSmall(m, maxSide: 128)
        var sx = 0.0, sy = 0.0, s = 0.0
        for y in 0..<v.h { for x in 0..<v.w { let w = Double(v.data[y * v.w + x].x); sx += w * Double(x); sy += w * Double(y); s += w } }
        guard s > 1, s < 0.9 * Double(v.w * v.h) else { return nil }
        return CGPoint(x: (sx / s + 0.5) / Double(v.w) * Double(width), y: (sy / s + 0.5) / Double(v.h) * Double(height))
    }

    // MARK: Sonnenstern

    /// Setzt den Sonnenstern ein: Maske schwarz, weicher weißer Tupfer am hellsten Punkt der Aufnahme.
    /// Liefert den Punkt (Arbeitspixel). `radius` in Pixeln voller Auflösung (nil = 7 % der Bildbreite).
    @discardableResult
    public func insertSunstar(_ p: Project, layer id: UUID, radius: Double? = nil) throws -> CGPoint {
        lock.lock(); defer { lock.unlock() }
        guard let l = p.layers.first(where: { $0.id == id }) else { throw LPError.message(tr("Ebene fehlt")) }
        let tex = try alignedTexture(l, p)
        let n = ctx.brightestPoint(tex)
        let pt = CGPoint(x: n.x * Double(width), y: n.y * Double(height))
        fillMask(id, white: false)
        var b = Brush()
        b.radius = radius ?? 0.07 * (fullBaseWidth > 0 ? fullBaseWidth : Double(width))
        b.hardness = 0
        b.opacity = 1
        paint(id, points: [pt], brush: b)
        return pt
    }

    // MARK: Himmelsvorschlag

    /// Faktor 0…1 (kleine Textur): 1 für helle Bereiche, die mit dem oberen Bildrand verbunden sind (Himmel),
    /// 0 für helle Inseln darunter (Gischt, Schaum, Schnee im Vordergrund).
    func skyConnectivity(_ highlight: MTLTexture) -> MTLTexture {
        let v = ctx.readSmall(highlight, maxSide: 256)
        let w = v.w, h = v.h
        let m = v.data.map { Double($0.x) }
        // Breitester Pfad vom oberen Rand: conn = max über Wege (min der Maske entlang des Weges).
        var conn = [Double](repeating: 0, count: w * h)
        for x in 0..<w { conn[x] = m[x] }
        for _ in 0..<60 {
            var changed = false
            for pass in 0..<2 {
                let ys = pass == 0 ? Array(0..<h) : Array((0..<h).reversed())
                let xs = pass == 0 ? Array(0..<w) : Array((0..<w).reversed())
                for y in ys {
                    for x in xs {
                        let i = y * w + x
                        var best = conn[i]
                        if x > 0 { best = max(best, min(m[i], conn[i - 1])) }
                        if x < w - 1 { best = max(best, min(m[i], conn[i + 1])) }
                        if y > 0 { best = max(best, min(m[i], conn[i - w])) }
                        if y < h - 1 { best = max(best, min(m[i], conn[i + w])) }
                        if best > conn[i] + 1e-6 { conn[i] = best; changed = true }
                    }
                }
            }
            if !changed { break }
        }
        var f = conn.map { c -> Float in
            let t = min(max((c - 0.3) / 0.35, 0), 1)
            return Float(t * t * (3 - 2 * t))
        }
        let t = ctx.makeTexture(w, h, .r32Float, storage: .shared)
        f.withUnsafeMutableBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        return t
    }
}

extension MetalContext {
    /// Verkleinerte Kopie (lange Seite ≤ maxSide) als Float-Werte für die CPU.
    func readSmall(_ tex: MTLTexture, maxSide: Int) -> (w: Int, h: Int, data: [SIMD4<Float>]) {
        let cb = queue.makeCommandBuffer()!
        let small = downscale(tex, maxSide: maxSide, cb)
        let shared = makeTexture(small.width, small.height, small.pixelFormat, storage: .shared)
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: small, to: shared)
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return (shared.width, shared.height, readFloats(shared))
    }

    /// Verkleinerte Kopie als RGBA-Float (für Werkzeuge außerhalb des Kerns).
    public func readSmallPublic(_ tex: MTLTexture, maxSide: Int) -> [SIMD4<Float>] { readSmall(tex, maxSide: maxSide).data }

    /// Liest eine geteilte Textur (rgba16Float, r16Float, r32Float) als RGBA-Float.
    func readFloats(_ t: MTLTexture) -> [SIMD4<Float>] {
        let w = t.width, h = t.height, n = w * h
        switch t.pixelFormat {
        case .rgba16Float:
            var buf = [Float16](repeating: 0, count: n * 4)
            t.getBytes(&buf, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return (0..<n).map { SIMD4(Float(buf[$0 * 4]), Float(buf[$0 * 4 + 1]), Float(buf[$0 * 4 + 2]), Float(buf[$0 * 4 + 3])) }
        case .r16Float:
            var buf = [Float16](repeating: 0, count: n)
            t.getBytes(&buf, bytesPerRow: w * 2, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return buf.map { SIMD4(Float($0), 0, 0, 1) }
        default:
            var buf = [Float](repeating: 0, count: n)
            t.getBytes(&buf, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            return buf.map { SIMD4($0, 0, 0, 1) }
        }
    }

    /// Helligkeit (Gamma 2.2) eines Ausschnitts; NaN, wo die Textur keine Abdeckung hat.
    func lumaRegion(_ tex: MTLTexture, _ x0: Int, _ y0: Int, _ w: Int, _ h: Int) -> [Float] {
        let region = makeTexture(w, h, .rgba16Float, storage: .shared)
        let cb = queue.makeCommandBuffer()!
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x0, y: y0, z: 0),
               sourceSize: MTLSize(width: w, height: h, depth: 1), to: region, destinationSlice: 0, destinationLevel: 0,
               destinationOrigin: MTLOrigin())
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return readFloats(region).map { c in
            guard c.w > 0.5 else { return .nan }
            let l = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
            return pow(max(l, 0), 1 / 2.2)
        }
    }

    /// Hellster Bereich des Bildes (normiert): Startpunkt für Glow und Sonnenstern.
    public func brightestPoint(_ tex: MTLTexture) -> CGPoint {
        let v = readSmall(tex, maxSide: 128)
        let w = v.w, h = v.h
        let buf = v.data.map { $0.w > 0.5 ? 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z : 0 }
        // 5×5-Mittel, damit nicht ein einzelnes Glanzlicht gewinnt.
        var best = (w / 2, h / 2), bestV: Float = -1
        for y in 2..<max(h - 2, 3) {
            for x in 2..<max(w - 2, 3) where y + 2 < h && x + 2 < w {
                var s: Float = 0
                for j in -2...2 { for i in -2...2 { s += buf[(y + j) * w + x + i] } }
                if s > bestV { bestV = s; best = (x, y) }
            }
        }
        return CGPoint(x: (Double(best.0) + 0.5) / Double(w), y: (Double(best.1) + 0.5) / Double(h))
    }
}
