import CoreImage
import Foundation
import Metal
import simd
import UniformTypeIdentifiers

public enum AspectRatio: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, free, r3x2, r4x5, r1x1, r16x9
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .original: tr("Original")
        case .free: tr("Frei")
        case .r3x2: "3 : 2"
        case .r4x5: "4 : 5"
        case .r1x1: "1 : 1"
        case .r16x9: "16 : 9"
        }
    }

    /// Breite/Höhe; bei Hochformat-Bildern wird das Verhältnis gedreht.
    public func value(baseAspect: Double) -> Double {
        let portrait = baseAspect < 1
        let r: Double
        switch self {
        case .original, .free: return baseAspect
        case .r3x2: r = 3.0 / 2
        case .r4x5: r = 5.0 / 4
        case .r1x1: r = 1
        case .r16x9: r = 16.0 / 9
        }
        return portrait ? 1 / r : r
    }
}

extension CompositeEngine {
    /// Normierte Matrix inkl. Feinverschiebung: Basis (0…1) → Aufnahme (0…1).
    func normalizedMatrix(_ l: Layer) -> simd_float3x3 {
        let fw = Float(fullBaseWidth > 0 ? fullBaseWidth : Double(max(width, 1)))
        let fh = fw * Float(height) / Float(max(width, 1))
        let shift = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0),
                                            SIMD3(-Float(l.nudge[0]) / fw, -Float(l.nudge[1]) / fh, 1)))
        return l.homography * shift
    }

    /// Gültige Bildfläche (alle sichtbaren Ebenen decken sie ab) auf einem n×n-Raster in normierten Koordinaten.
    func validGrid(_ p: Project, n: Int = 256) -> [Bool] {
        // Panorama: gültig ist, was die Aufnahmen abdecken (Alpha der Panorama-Ebene).
        if let first = p.layers.first, first.pano != nil, let (texKey, tex) = alignedCache[first.id] {
            var h = Hasher()
            h.combine(n); h.combine(first.id); h.combine(texKey)
            let key = h.finalize()
            if let c = validCache, c.key == key { return c.grid }
            let s = ctx.readSmall(tex, maxSide: 512)
            let grid = (0..<(n * n)).map { k in
                let x = min(s.w - 1, (k % n) * s.w / n), y = min(s.h - 1, (k / n) * s.h / n)
                return s.data[y * s.w + x].w > 0.5
            }
            validCache = (key, grid)
            return grid
        }
        let layers = p.layers.enumerated().filter { $0.offset == 0 || $0.element.visible }
        var h = Hasher()
        h.combine(n)
        for (k, l) in layers {
            for m in coverageMatrices(l, isBase: k == 0) { for c in [m.columns.0, m.columns.1, m.columns.2] { h.combine(c.x); h.combine(c.y); h.combine(c.z) } }
            // Von Hand verformte Ebenen: Gitter und Automatik bestimmen mit, was abgedeckt ist.
            if k > 0, l.hasMesh, let w = l.meshWarp {
                h.combine(w.cols); h.combine(w.dx); h.combine(w.dy); h.combine(l.localWarp?.dx); h.combine(l.localWarp?.dy)
            }
        }
        let key = h.finalize()
        if let c = validCache, c.key == key { return c.grid }
        // Ohne Gitter zählt wie bisher nur die Matrix (auch bei „Lokal ausrichten“).
        let parts = layers.map { k, l in (mats: coverageMatrices(l, isBase: k == 0), field: k > 0 && l.hasMesh ? l.effectiveWarp : nil) }
        var valid = [Bool](repeating: true, count: n * n)
        for j in 0..<n {
            for i in 0..<n {
                let uv = SIMD2(Double(i) / Double(n - 1), Double(j) / Double(n - 1))
                for part in parts where valid[j * n + i] {
                    let d = part.field?.sample(uv) ?? .zero
                    let q = SIMD3(Float(uv.x + d.x), Float(uv.y + d.y), 1)
                    for m in part.mats {
                        let r = m * q
                        let x = r.x / r.z, y = r.y / r.z
                        if x < 0.002 || y < 0.002 || x > 0.998 || y > 0.998 { valid[j * n + i] = false; break }
                    }
                }
            }
        }
        validCache = (key, valid)
        return valid
    }

    /// Liegt der (gedrehte) Zuschnitt ganz im gültigen Bereich? `scale` vergrößert/verkleinert ihn um seine Mitte.
    public func cropIsValid(_ p: Project, _ c: CropRect, scale s: Double = 1) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let n = 256
        let valid = validGrid(p, n: n)
        let W = Double(max(width, 1)), H = Double(max(height, 1))
        let th = c.rotation * .pi / 180
        let w = c.width * W * s, h = c.height * H * s
        let cx = c.centerX * W, cy = c.centerY * H
        // Rand des Rahmens abtasten, ins Bild zurückdrehen (Rahmen = Bild um −θ gedreht).
        for k in 0...64 {
            let t = Double(k) / 64
            for (u, v) in [(t, 0.0), (t, 1.0), (0.0, t), (1.0, t)] {
                let dx = (u - 0.5) * w, dy = (v - 0.5) * h
                let x = cx + cos(th) * dx + sin(th) * dy, y = cy - sin(th) * dx + cos(th) * dy
                let i = Int((x / W * Double(n - 1)).rounded()), j = Int((y / H * Double(n - 1)).rounded())
                guard i >= 0, j >= 0, i < n, j < n, valid[j * n + i] else { return false }
            }
        }
        return true
    }

    /// Verkleinert einen (gedrehten) Zuschnitt um seine Mitte, bis er ganz im gültigen Bereich liegt.
    /// `grow`: so groß wie möglich (gleiche Mitte und Proportion) – nach dem Drehen.
    public func fitCrop(_ p: Project, _ c: CropRect, grow: Bool = false) -> CropRect {
        lock.lock(); defer { lock.unlock() }
        if !grow && cropIsValid(p, c) { return c }
        var lo = 0.0, hi = grow ? 1 / max(c.width, c.height) * 1.5 : 1.0
        for _ in 0..<20 { let m = (lo + hi) / 2; if cropIsValid(p, c, scale: m) { lo = m } else { hi = m } }
        var r = c
        r.width = c.width * lo; r.height = c.height * lo
        r.x = c.centerX - r.width / 2; r.y = c.centerY - r.height / 2
        return r
    }

    /// Größtes Rechteck im Seitenverhältnis, das ganz in allen sichtbaren Ebenen liegt (keine leeren Ränder
    /// nach dem Ausrichten). Rasterbasiert auf 256 Stützstellen pro Seite, dann um 0,5 % nach innen.
    public func autoCrop(_ p: Project, aspect: AspectRatio) -> CropRect {
        lock.lock(); defer { lock.unlock() }
        let baseAspect = Double(width) / Double(max(height, 1))
        let target = aspect.value(baseAspect: baseAspect)
        let n = 256
        let valid = validGrid(p, n: n)
        // Summenfeld der ungültigen Punkte, damit jede Rechteckprüfung O(1) ist.
        var sum = [Int](repeating: 0, count: (n + 1) * (n + 1))
        for j in 0..<n {
            for i in 0..<n {
                sum[(j + 1) * (n + 1) + i + 1] = (valid[j * n + i] ? 0 : 1) + sum[j * (n + 1) + i + 1]
                    + sum[(j + 1) * (n + 1) + i] - sum[j * (n + 1) + i]
            }
        }
        func ok(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Bool {
            guard x0 >= 0, y0 >= 0, x1 < n, y1 < n else { return false }
            return sum[(y1 + 1) * (n + 1) + x1 + 1] - sum[y0 * (n + 1) + x1 + 1] - sum[(y1 + 1) * (n + 1) + x0]
                + sum[y0 * (n + 1) + x0] == 0
        }
        // Normiertes Seitenverhältnis im Raster (Raster ist quadratisch, Bild nicht).
        let k = target / baseAspect   // Breite/Höhe in normierten Einheiten
        // Ganz gültig (Einzelbild, nichts verschoben): größtes mittiges Rechteck, kein Sicherheitsrand.
        if sum[n * (n + 1) + n] == 0 {
            let w = min(1, k), h = min(1, 1 / k)
            return CropRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
        }
        var best = CropRect(x: 0, y: 0, width: 1, height: 1)
        var bestArea = 0.0
        for cj in stride(from: n / 4, through: 3 * n / 4, by: 4) {
            for ci in stride(from: n / 4, through: 3 * n / 4, by: 4) {
                // Größte Höhe h (in Rasterpunkten) per Bisektion.
                var lo = 0.0, hi = Double(n)
                for _ in 0..<14 {
                    let h = (lo + hi) / 2, w = h * k
                    let x0 = Int((Double(ci) - w / 2).rounded(.down)), x1 = Int((Double(ci) + w / 2).rounded(.up))
                    let y0 = Int((Double(cj) - h / 2).rounded(.down)), y1 = Int((Double(cj) + h / 2).rounded(.up))
                    if ok(x0, y0, x1, y1) { lo = h } else { hi = h }
                }
                let h = lo / Double(n - 1), w = h * k
                // Bei gleicher Fläche die Mitte bevorzugen.
                let centerPenalty = 1e-4 * (abs(Double(ci) / Double(n) - 0.5) + abs(Double(cj) / Double(n) - 0.5))
                if w * h - centerPenalty > bestArea, w <= 1, h <= 1 {
                    bestArea = w * h - centerPenalty
                    best = CropRect(x: Double(ci) / Double(n - 1) - w / 2, y: Double(cj) / Double(n - 1) - h / 2,
                                    width: w, height: h)
                }
            }
        }
        // Sicherheitsrand gegen Interpolationssäume.
        let m = 0.005
        return CropRect(x: best.x + best.width * m, y: best.y + best.height * m,
                        width: best.width * (1 - 2 * m), height: best.height * (1 - 2 * m))
    }

    /// Volle Auflösung, Ebene für Ebene (Speicher ≈ 3 Bilder statt aller Ebenen).
    /// `masks` kommen aus der Arbeitsauflösung und werden beim Mischen hochskaliert.
    public func renderFull(_ p: Project, masks: [UUID: MTLTexture], progress: (String) -> Void = { _ in }) throws -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        guard let first = p.layers.first, let bf = p.frame(first.frameID) else { throw LPError.message(tr("Keine Ebenen")) }
        let raw = p.develop.rawParams
        if let pano = first.pano {
            // Mehrband-Überblendung braucht ≈ 110 B/px: Größe aus dem Speicherbudget (64 GB → bis 120 MP, 8 GB → ≈ 30 MP).
            let maxPx = min(120e6, Double(MemoryBudget.bytes) / 110)
            let (W, H, k) = Self.panoCanvas(pano, srcWidth: bf.info.width, maxSide: nil, maxPixels: maxPx)
            setSize(W, H)
            fullBaseWidth = Double(W)
            progress(tr("Panorama \(W) × \(H) …"))
            let developer = self.developer
            // Aufnahmen nur so groß dekodieren, wie das (ggf. verkleinerte) Panorama sie braucht.
            let side: Int? = k < 0.95 ? Int(Double(max(bf.info.width, bf.info.height)) * k * 1.1) : nil
            return try panoTexture(first, pano, p) { try developer.decode($0.url, raw: raw, maxSide: side) }
        }
        let bd = try developer.decode(bf.url, raw: raw, maxSide: nil)
        let W = bd.width, H = bd.height
        fullBaseWidth = Double(W)
        let acc = ctx.makeTexture(W, H)
        var cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        let baseDev = first.stack == nil ? developer.develop(bd, p.develop, frame: bf, cb) : nil
        cb.commit(); cb.waitUntilCompleted()
        // Arbeitsgröße für die Masken-/Matrixlogik auf volle Größe setzen.
        setSize(W, H)
        let developer = self.developer
        for (k, l) in p.layers.enumerated() where l.visible || k == 0 {
            guard let f = p.frame(l.frameID) else { continue }
            let tex: MTLTexture
            if let s = l.stack {
                tex = try stackTexture(l, s, p, isBase: k == 0) { fr in
                    k == 0 && fr.id == bf.id ? bd : try developer.decode(fr.url, raw: raw, maxSide: nil)
                }
            } else if k == 0, let baseDev {
                tex = baseDev
            } else {
                let d = try developer.decode(f.url, raw: raw, maxSide: nil)
                cb = ctx.queue.makeCommandBuffer()!
                let dev = developer.develop(d, p.develop, frame: f, cb)
                cb.commit(); cb.waitUntilCompleted()
                tex = warp(dev, l)
            }
            cb = ctx.queue.makeCommandBuffer()!
            setMask(l.id, masks[l.id])
            blend(cb, acc, tex, l, isBase: k == 0)
            cb.commit(); cb.waitUntilCompleted()
            if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
            progress(tr("Ebene \(k + 1)/\(p.layers.count): \(f.info.fileName)"))
        }
        return acc
    }
}

public enum ExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case tiff16, jpeg, heic, png16
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .tiff16: tr("TIFF 16 Bit")
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .png16: tr("PNG 16 Bit")
        }
    }
    public var fileExtension: String {
        switch self {
        case .tiff16: "tif"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .png16: "png"
        }
    }
    public static func from(extension e: String) -> ExportFormat? { allCases.first { $0.fileExtension == e.lowercased() } }
}

/// Ausgabeschärfung – erst ganz am Ende, passend zum Ziel (klassisch: „erst jetzt für Web oder Druck nachschärfen“).
public enum OutputSharpening: String, CaseIterable, Identifiable, Codable, Sendable {
    case none, screen, print
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: tr("Keine")
        case .screen: tr("Bildschirm / Web")
        case .print: tr("Druck")
        }
    }
}

public enum ExportColorSpace: String, CaseIterable, Identifiable, Codable, Sendable {
    case displayP3, sRGB, adobeRGB
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .displayP3: tr("Display P3")
        case .sRGB: tr("sRGB (Web)")
        case .adobeRGB: tr("Adobe RGB (Druck)")
        }
    }
    var cgSpace: CGColorSpace {
        switch self {
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)!
        case .sRGB: CGColorSpace(name: CGColorSpace.sRGB)!
        case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        }
    }
}

public struct ExportOptions: Sendable {
    public var format = ExportFormat.tiff16
    public var colorSpace = ExportColorSpace.displayP3
    /// Lange Seite in Pixeln; nil = volle Auflösung.
    public var longSide: Int?
    public var jpegQuality = 0.92
    public var sharpening = OutputSharpening.none
    /// Stärke der Ausgabeschärfung, 0,5 = gering, 1 = normal, 1,5 = stark.
    public var sharpenAmount = 1.0
    /// IPTC-Felder (Event, Ort, Stichwörter …) und Aufnahmezeit für die fertige Datei.
    public var metadata: [MetaField: String] = [:]
    public var created: Date?
    public init() {}
}

extension MetalContext {
    /// Textur als CIImage, gedreht und zugeschnitten (Ursprung unten links bei 0, 0).
    public func croppedImage(_ tex: MTLTexture, _ crop: CropRect?) -> CIImage {
        var img = ciImage(of: tex)   // Ursprung oben links, y gespiegelt in CI-Koordinaten
        guard let c = crop else { return img }
        let W = Double(tex.width), H = Double(tex.height)
        // CI-Koordinaten: Ursprung unten links. Drehung im Uhrzeigersinn = negativer Winkel bei y nach oben.
        if c.rotation != 0 {
            let cx = c.centerX * W, cy = (1 - c.centerY) * H
            let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: -c.rotation * .pi / 180).translatedBy(x: -cx, y: -cy)
            img = img.transformed(by: t)
        }
        let r = CGRect(x: c.x * W, y: (1 - c.y - c.height) * H, width: c.width * W, height: c.height * H).integral
        return img.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    /// Kleines Vorschaubild mit Zuschnitt (Fenster-Schnappschüsse).
    public func previewImage(_ tex: MTLTexture, crop: CropRect?, maxSide: Int) -> CGImage? {
        guard let crop else { return previewImage(tex, maxSide: maxSide) }
        var img = croppedImage(tex, crop)
        let s = min(1, Double(maxSide) / Double(max(img.extent.width, img.extent.height, 1)))
        img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        return ciContext.createCGImage(img, from: img.extent.integral, format: .RGBA8,
                                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Schreibt eine Textur (linear) zugeschnitten, ggf. verkleinert, im gewählten Format und Farbraum.
    public func export(_ tex: MTLTexture, crop: CropRect?, options o: ExportOptions, to url: URL) throws {
        var img = croppedImage(tex, crop)
        if let long = o.longSide {
            let s = Double(long) / Double(max(img.extent.width, img.extent.height))
            if s < 1 {
                img = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1])
                img = img.cropped(to: img.extent.integral)
            }
        }
        if o.sharpening != .none {
            // Nach dem Verkleinern schärfen, nur die Helligkeit (keine Farbsäume). Druck: größerer Radius,
            // weil das Papier Details weicher wiedergibt als der Bildschirm.
            let (sharp, radius) = o.sharpening == .screen ? (0.45, 0.8) : (0.7, 1.8)
            let e = img.extent
            img = img.applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": sharp * o.sharpenAmount, "inputRadius": radius]).cropped(to: e)
        }
        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): o.jpegQuality]
        switch o.format {
        case .tiff16:
            try ciContext.writeTIFFRepresentation(of: img, to: url, format: .RGBA16, colorSpace: o.colorSpace.cgSpace)
        case .jpeg:
            try ciContext.writeJPEGRepresentation(of: img, to: url, colorSpace: o.colorSpace.cgSpace, options: quality)
        case .heic:
            try ciContext.writeHEIFRepresentation(of: img, to: url, format: .RGBA8, colorSpace: o.colorSpace.cgSpace, options: quality)
        case .png16:
            try ciContext.writePNGRepresentation(of: img, to: url, format: .RGBA16, colorSpace: o.colorSpace.cgSpace)
        }
        // Fehlende Metadaten sollen den Export nicht scheitern lassen.
        try? XMPSidecar.embed(o.metadata, created: o.created, into: url)
    }
}
