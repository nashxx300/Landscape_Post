import CoreImage
import Metal
import simd

/// Einstellungen, die schon beim RAW-Dekodieren wirken (Änderung = neu dekodieren).
public struct RawParams: Hashable, Sendable {
    public var temperature: Double?
    public var tint: Double?
    public var lensCorrection = true
    public var noiseReduction: Double?
    /// Rechenart: bestimmt, welche Analysebilder das Dekodieren mitrechnet.
    public var process = DevelopSettings.currentProcess
}

extension DevelopSettings {
    public var rawParams: RawParams {
        RawParams(temperature: temperature, tint: tint, lensCorrection: lensCorrection, noiseReduction: noiseReduction,
                  process: process ?? 1)
    }
}

/// Eine dekodierte Aufnahme (linear, mit Lichterreserve) samt den Hilfsbildern für die Entwicklung.
public final class DecodedImage: @unchecked Sendable {
    public let url: URL
    public let scale: Float
    public let raw: RawParams
    public let texture: MTLTexture
    /// Aus RAW dekodiert: Werte über 1,0 sind Lichterreserve.
    public let reserve: Bool
    /// Rechenart 1: log2-Helligkeit, Ebene 0 = volle Größe, jede weitere halb so groß (sonst leer).
    let pyramid: [MTLTexture]
    let toneLevel: Int
    let clarityLevel: Int
    /// Rechenart 2 (sonst nil).
    let analysis: Analysis?
    /// Weißabgleich der Aufnahme (nur RAW).
    public let asShotTemperature: Double?
    public let asShotTint: Double?

    init(url: URL, scale: Float, raw: RawParams, texture: MTLTexture, reserve: Bool, maps: Developer.Maps,
         asShotTemperature: Double?, asShotTint: Double?) {
        self.url = url; self.scale = scale; self.raw = raw; self.texture = texture; self.reserve = reserve
        (pyramid, toneLevel, clarityLevel, analysis) = maps
        self.asShotTemperature = asShotTemperature; self.asShotTint = asShotTint
    }

    public var width: Int { texture.width }
    public var height: Int { texture.height }
}

/// GPU-Parameter, muss exakt `DevParams` in DevelopShaders entsprechen.
struct DevParamsGPU {
    var exposure: Float = 0, contrast: Float = 0, highlights: Float = 0, shadows: Float = 0
    var whites: Float = 0, blacks: Float = 0, clarity: Float = 0, dehaze: Float = 0
    var vibrance: Float = 0, saturation: Float = 0, sharpenAmount: Float = 0, sharpenRadius: Float = 1
    var sharpenDetail: Float = 0.25, sharpenMasking: Float = 0, vignette: Float = 0, shadowsByBlack: Float = 0
    var hue0 = SIMD4<Float>(), hue1 = SIMD4<Float>()
    var sat0 = SIMD4<Float>(), sat1 = SIMD4<Float>()
    var lum0 = SIMD4<Float>(), lum1 = SIMD4<Float>()
    var mode: Int32 = 0, pad1: Int32 = 0, pad2: Int32 = 0, pad3: Int32 = 0
}

public enum DevelopOutput: Int32, Sendable {
    case image = 0
    /// Schwarz-Weiß-Ansicht der Schärfungsmaske (Alt-Ansicht).
    case sharpenMask = 1
}

public final class Developer: @unchecked Sendable {
    let ctx: MetalContext

    public init(context: MetalContext = .shared) { ctx = context }

    // MARK: Dekodieren

    /// Dekodiert eine Datei. `maxSide` begrenzt die lange Seite (Vorschau); nil = volle Auflösung, höchstens aber
    /// so groß, wie eine Metal-Textur sein kann.
    public func decode(_ url: URL, raw: RawParams, maxSide: Int? = nil) throws -> DecodedImage {
        guard url.isFileURL else { throw LPError.cannotLoad(url) }
        try ImageLoader.checkSize(url)
        let limit = Float(min(maxSide ?? ForeignFiles.maxTexture, ForeignFiles.maxTexture))
        var image: CIImage
        var asShot: (Double?, Double?) = (nil, nil)
        var scale: Float = 1
        // Nur RAW: Grundbelichtung der Datei für die Farbe über Weiß.
        var baselineExposure: Float?
        let isRaw = ImageLoader.rawExtensions.contains(url.pathExtension.lowercased())
        if isRaw {
            let f = try ImageLoader.rawFilter(url)
            asShot = (Double(f.neutralTemperature), Double(f.neutralTint))
            scale = min(1, limit / Float(max(f.nativeSize.width, f.nativeSize.height)))
            f.scaleFactor = scale
            // Lichterreserve über 1,0 linear behalten (ohne Apples interne EDR-Tonwertkompression bei 2,0).
            f.extendedDynamicRangeAmount = 1
            if let t = raw.temperature { f.neutralTemperature = Float(t) }
            if let t = raw.tint { f.neutralTint = Float(t) }
            if f.isLensCorrectionSupported { f.isLensCorrectionEnabled = raw.lensCorrection }
            if let nr = raw.noiseReduction, f.isLuminanceNoiseReductionSupported {
                f.luminanceNoiseReductionAmount = Float(nr / 100)
            }
            baselineExposure = f.baselineExposure
            guard let out = f.outputImage else { throw LPError.cannotLoad(url) }
            image = out
        } else {
            guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw LPError.cannotLoad(url)
            }
            let long = Float(max(img.extent.width, img.extent.height, 1))
            guard long.isFinite else { throw LPError.cannotLoad(url) }
            scale = min(1, limit / long)
            image = scale < 1 ? img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale]) : img
            if raw.temperature != nil || raw.tint != nil {
                // Wie beim RAW: Die eingestellte Temperatur wird neutral, höhere Werte machen das Bild also wärmer.
                image = image.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: raw.temperature ?? 6500, y: raw.tint ?? 0),
                    "inputTargetNeutral": CIVector(x: 6500, y: 0)])
            }
        }
        let e = image.extent
        image = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        // Eine beschädigte Datei kann ein leeres oder unendliches Bild liefern; Metal bräche beim Anlegen der Textur ab.
        guard e.minX.isFinite, e.minY.isFinite, e.width.isFinite, e.height.isFinite, e.width >= 1, e.height >= 1 else { throw LPError.cannotLoad(url) }
        let w = min(Int(e.width.rounded(.down)), ForeignFiles.maxTexture), h = min(Int(e.height.rounded(.down)), ForeignFiles.maxTexture)
        image = image.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))

        let tex = ctx.makeTexture(w, h)
        let cb = ctx.queue.makeCommandBuffer()!
        try ctx.render(image, into: tex, cb)
        if let be = baselineExposure, raw.process >= 3 { fadeHighlights(tex, baselineExposure: be, cb) }
        let maps = maps(tex, process: raw.process, veil: true, cb)
        cb.commit(); cb.waitUntilCompleted()
        if let err = cb.error { throw LPError.message(tr("GPU-Fehler: \(err.localizedDescription)")) }
        return DecodedImage(url: url, scale: scale, raw: raw, texture: tex, reserve: isRaw, maps: maps,
                            asShotTemperature: asShot.0, asShotTint: asShot.1)
    }

    typealias Maps = (pyramid: [MTLTexture], toneLevel: Int, clarityLevel: Int, analysis: Analysis?)

    /// Die Hilfsbilder, die die Rechenart braucht.
    func maps(_ tex: MTLTexture, process: Int, veil: Bool, _ cb: MTLCommandBuffer) -> Maps {
        if process >= 2 { return ([], 0, 0, analysis(tex, veil: veil, cb)) }
        let (pyr, tl, cl) = luminancePyramid(tex, cb)
        return (pyr, tl, cl, nil)
    }

    /// log2-Helligkeitspyramide für Lichter/Tiefen und Klarheit (Rechenart 1).
    func luminancePyramid(_ tex: MTLTexture, _ cb: MTLCommandBuffer) -> ([MTLTexture], Int, Int) {
        let long = Float(max(tex.width, tex.height))
        // Basisschicht ≈ 1,5 % der Bildbreite (Lichter/Tiefen), Klarheit ≈ 0,4 %.
        let toneLevel = max(1, Int(log2(0.015 * long).rounded()))
        let clarityLevel = max(1, Int(log2(0.004 * long).rounded()))
        var pyr = [ctx.makeTexture(tex.width, tex.height, .r16Float)]
        ctx.dispatch(cb, "logLuminance", [tex, pyr[0]])
        while pyr.count <= toneLevel {
            let prev = pyr.last!
            let next = ctx.makeTexture((prev.width + 1) / 2, (prev.height + 1) / 2, .r16Float)
            ctx.dispatch(cb, "pyrDown", [prev, next])
            pyr.append(next)
        }
        return (pyr, toneLevel, clarityLevel)
    }

    /// Bereits entwickeltes Bild (z. B. das Composite) für eine weitere Entwicklung vorbereiten.
    /// `scale` = Arbeitsauflösung / volle Auflösung (für Radien).
    /// `reserve` = Werte über 1,0 sind Lichterreserve aus RAW; `veil` = „Dunst entfernen“ wird gebraucht.
    func prepare(_ tex: MTLTexture, scale: Float, reserve: Bool = false, process: Int = DevelopSettings.currentProcess,
                 veil: Bool = false, _ cb: MTLCommandBuffer) -> DecodedImage {
        DecodedImage(url: URL(fileURLWithPath: "/"), scale: scale, raw: RawParams(process: process), texture: tex,
                     reserve: reserve, maps: maps(tex, process: process, veil: veil, cb),
                     asShotTemperature: nil, asShotTint: nil)
    }

    // MARK: Weißabgleich-Vorschau

    /// Muss `ColorMatrix` in DevelopShaders entsprechen.
    struct ColorMatrixGPU { var r = SIMD4<Float>(), g = SIMD4<Float>(), b = SIMD4<Float>() }

    /// Näherung für einen anderen Weißabgleich ohne neues Dekodieren: Farbmatrix auf das dekodierte Bild.
    /// Ein Reglerschritt dekodiert das RAW sonst jedes Mal neu (rund 0,3 s), und so lange stünde das Bild.
    /// Je näher der Weißabgleich von `img` am gewünschten liegt, desto genauer (500 K Abstand: unter 2 %
    /// Abweichung); das genau dekodierte Bild ersetzt die Näherung, sobald es fertig ist.
    public func rebalanced(_ img: DecodedImage, to raw: RawParams) -> DecodedImage {
        // Ohne Vorgabe: wie aufgenommen, bei JPEG/TIFF 6500 K (siehe `decode`).
        func neutral(_ r: RawParams) -> CIVector {
            CIVector(x: r.temperature ?? img.asShotTemperature ?? 6500, y: r.tint ?? img.asShotTint ?? 0)
        }
        let from = neutral(img.raw), to = neutral(raw)
        guard from != to else { return img }
        // Matrix aus Core Image ablesen: die drei Grundfarben durch denselben Filter schicken.
        var px: [Float] = [1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1]
        let unit = CIImage(bitmapData: Data(bytes: &px, count: 48), bytesPerRow: 48, size: CGSize(width: 3, height: 1),
                           format: .RGBAf, colorSpace: MetalContext.linearSpace)
            .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": to, "inputTargetNeutral": from])
        ctx.ciContext.render(unit, toBitmap: &px, rowBytes: 48, bounds: CGRect(x: 0, y: 0, width: 3, height: 1),
                             format: .RGBAf, colorSpace: MetalContext.linearSpace)
        let m = ColorMatrixGPU(r: SIMD4(px[0], px[4], px[8], 0), g: SIMD4(px[1], px[5], px[9], 0),
                               b: SIMD4(px[2], px[6], px[10], 0))
        let tex = ctx.makeTexture(img.width, img.height)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "colorMatrix", [img.texture, tex]) { $0.set(m, 0) }
        let maps = maps(tex, process: raw.process, veil: true, cb)
        cb.commit()
        return DecodedImage(url: img.url, scale: img.scale, raw: raw, texture: tex, reserve: img.reserve, maps: maps,
                            asShotTemperature: img.asShotTemperature, asShotTint: img.asShotTint)
    }

    /// Farbe über Weiß warm auslaufen lassen: Am Sensor läuft zuerst ein Kanal über, die Schulter macht den Sprung
    /// im Farbverhältnis sonst als harten Rand um die Sonne sichtbar. Die Übersteuerungsgrenze sinkt mit der
    /// Grundbelichtung der Datei (Kamera mit Lichterschutz: früher). Bis 1,0 und in der Helligkeit unverändert.
    func fadeHighlights(_ tex: MTLTexture, baselineExposure: Float, _ cb: MTLCommandBuffer) {
        let full = simd_clamp(1.35 + baselineExposure, 0.6, 1.8)
        let area = highlightArea(tex, cb)
        ctx.dispatch(cb, "highlightFade", [tex, area], grid: tex) { $0.set(full, 0) }
    }

    /// Hellster Kanal der Umgebung, immer aus 256 Bildpunkten lange Seite (≈ 1,5 % Radius, unabhängig von der Auflösung).
    private func highlightArea(_ tex: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        let long = max(tex.width, tex.height), target = min(256, long)
        var t = ctx.makeTexture(tex.width, tex.height, .r16Float)
        ctx.dispatch(cb, "highlightPeak", [tex, t])
        func shrink(_ w: Int, _ h: Int) {
            let out = ctx.makeTexture(w, h, .r16Float)
            ctx.dispatch(cb, "analysisShrink", [t, out])
            t = out
        }
        while max(t.width, t.height) / 2 >= target { shrink(max(1, t.width / 2), max(1, t.height / 2)) }
        let w = max(1, (tex.width * target + long / 2) / long), h = max(1, (tex.height * target + long / 2) / long)
        if t.width != w || t.height != h { shrink(w, h) }
        struct Box { var step: SIMD2<Int32>; var radius: Int32; var pad: Int32 = 0 }
        for step in [SIMD2<Int32>(1, 0), SIMD2(0, 1), SIMD2(1, 0), SIMD2(0, 1)] {
            let out = ctx.makeTexture(w, h, .r16Float)
            ctx.dispatch(cb, "guidedBox", [t, out]) { $0.set(Box(step: step, radius: 3), 0) }
            t = out
        }
        return t
    }

    /// Bestimmt Temperatur (Kelvin) und Tönung für einen gemessenen linearen RGB-Wert, sodass dieser neutralgrau wird.
    public static func whiteBalance(for rgb: SIMD3<Float>, current: (temperature: Double, tint: Double),
                                    context: MetalContext = .shared) -> (temperature: Double, tint: Double)? {
        let peak = max(rgb.x, max(rgb.y, rgb.z))
        guard peak > 1e-4 else { return nil }
        let norm = rgb / peak
        let target = CIVector(x: current.temperature, y: current.tint)

        func residual(mired: Double, tint: Double) -> (Double, Double) {
            var px: [Float] = [norm.x, norm.y, norm.z, 1]
            let img = CIImage(bitmapData: Data(bytes: &px, count: 16), bytesPerRow: 16, size: CGSize(width: 1, height: 1),
                              format: .RGBAf, colorSpace: MetalContext.linearSpace)
                .applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: 1e6 / mired, y: tint),
                    "inputTargetNeutral": target
                ])
            context.ciContext.render(img, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                     format: .RGBAf, colorSpace: MetalContext.linearSpace)
            let r = max(Double(px[0]), 1e-5), g = max(Double(px[1]), 1e-5), b = max(Double(px[2]), 1e-5)
            return (log(r / g), log(b / g))
        }

        let minMired = 1e6 / 12000.0, maxMired = 1e6 / 2000.0
        var mired = min(max(1e6 / max(current.temperature, 1), minMired), maxMired)
        var tint = min(max(current.tint, -150), 150)

        for _ in 0..<8 {
            let f = residual(mired: mired, tint: tint)
            if hypot(f.0, f.1) < 1e-4 { break }
            let dm = mired + 10 <= maxMired ? 10.0 : -10.0
            let dt = tint + 5 <= 150 ? 5.0 : -5.0
            let fm = residual(mired: mired + dm, tint: tint)
            let ft = residual(mired: mired, tint: tint + dt)
            let j00 = (fm.0 - f.0) / dm, j01 = (ft.0 - f.0) / dt
            let j10 = (fm.1 - f.1) / dm, j11 = (ft.1 - f.1) / dt
            let det = j00 * j11 - j01 * j10
            guard abs(det) > 1e-12 else { break }
            let stepM = (-f.0 * j11 + f.1 * j01) / det
            let stepT = (-j00 * f.1 + j10 * f.0) / det
            let nextM = min(max(mired + stepM, minMired), maxMired)
            let nextT = min(max(tint + stepT, -150), 150)
            if abs(nextM - mired) < 1e-3 && abs(nextT - tint) < 1e-3 { mired = nextM; tint = nextT; break }
            mired = nextM; tint = nextT
        }
        return (1e6 / mired, tint)
    }

    // MARK: Entwickeln

    static func gpuParams(_ s: DevelopSettings, _ a: FrameAdjust, scale: Float, view: DevelopOutput) -> DevParamsGPU {
        var p = DevParamsGPU()
        p.exposure = Float(s.exposure + a.exposure)
        p.contrast = Float(s.contrast / 100)
        p.highlights = Float((s.highlights + a.highlights) / 100)
        p.shadows = Float((s.shadows + a.shadows) / 100)
        // Serie + Aufnahme zusammen nie über ±100 (sonst Tonwertumkehr).
        if !s.isLegacy {
            p.highlights = min(max(p.highlights, -1), 1)
            p.shadows = min(max(p.shadows, -1), 1)
        }
        p.whites = Float((s.whites + a.whites) / 100)
        p.blacks = Float((s.blacks + a.blacks) / 100)
        if !s.isLegacy {
            if a.whites != 0 { p.whites = min(max(p.whites, -1), 1) }
            if a.blacks != 0 { p.blacks = min(max(p.blacks, -1), 1) }
        }
        p.clarity = Float(s.clarity / 100)
        p.dehaze = Float(s.dehaze / 100)
        p.vibrance = Float(s.vibrance / 100)
        p.saturation = Float(s.saturation / 100)
        p.sharpenAmount = Float(s.sharpen.amount / 100)
        p.sharpenRadius = Float(s.sharpen.radius) * scale
        p.sharpenDetail = Float(s.sharpen.detail / 100)
        p.sharpenMasking = Float(s.sharpen.masking / 100)
        p.vignette = Float(s.vignette / 100)
        p.shadowsByBlack = (s.process ?? 1) >= 3 ? 1 : 0
        func v(_ a: [Double], _ o: Int) -> SIMD4<Float> {
            SIMD4(Float(a[o] / 100), Float(a[o + 1] / 100), Float(a[o + 2] / 100), Float(a[o + 3] / 100))
        }
        p.hue0 = v(s.hsl.hue, 0); p.hue1 = v(s.hsl.hue, 4)
        p.sat0 = v(s.hsl.saturation, 0); p.sat1 = v(s.hsl.saturation, 4)
        p.lum0 = v(s.hsl.luminance, 0); p.lum1 = v(s.hsl.luminance, 4)
        p.mode = view.rawValue
        return p
    }

    /// Rechnet die Ebenen einer Aufnahme (Entwickeln) auf die entwickelte Textur; setzt die App,
    /// weil dort die gemalten Masken liegen. `frameLayerKey` ändert sich, wenn sich daran etwas ändert.
    nonisolated(unsafe) public static var frameLayers: ((MTLCommandBuffer, MTLTexture, Frame, DecodedImage) -> Void)?
    nonisolated(unsafe) public static var frameLayerKey: ((Frame) -> Int)?

    /// Entwicklung einer Aufnahme der Serie samt ihrer Ebenen.
    public func develop(_ img: DecodedImage, _ s: DevelopSettings, frame f: Frame, _ cb: MTLCommandBuffer) -> MTLTexture {
        let t = develop(img, s, f.adjust, cb)
        if f.adjustments.contains(where: \.visible) {
            var f = f
            f.adjustments = f.adjustments.stamped(process: s.process ?? 1, reserve: img.reserve)
            Self.frameLayers?(cb, t, f, img)
        }
        return t
    }

    /// Entwickelt in eine (neue oder übergebene) rgba16Float-Textur gleicher Größe.
    @discardableResult
    public func develop(_ img: DecodedImage, _ s: DevelopSettings, _ a: FrameAdjust = FrameAdjust(),
                        view: DevelopOutput = .image, into out: MTLTexture? = nil, _ cb: MTLCommandBuffer) -> MTLTexture {
        let dst = out ?? ctx.makeTexture(img.width, img.height)
        let p = Self.gpuParams(s, a, scale: img.scale, view: view)
        guard s.isLegacy else {
            encodeDevelop2(img, p, into: dst, cb)
            return dst
        }
        var pyr = (img.pyramid, img.toneLevel, img.clarityLevel)
        if img.pyramid.isEmpty { pyr = luminancePyramid(img.texture, cb) }
        ctx.dispatch(cb, "develop", [img.texture, pyr.0[pyr.1], pyr.0[pyr.2], dst]) {
            $0.set(p, 0)
        }
        return dst
    }

    /// Synchron entwickeln (CLI, Export).
    public func developSync(_ img: DecodedImage, _ s: DevelopSettings, _ a: FrameAdjust = FrameAdjust(),
                            view: DevelopOutput = .image) -> MTLTexture {
        let cb = ctx.queue.makeCommandBuffer()!
        let t = develop(img, s, a, view: view, cb)
        cb.commit(); cb.waitUntilCompleted()
        return t
    }

    // MARK: Angleichen

    /// Helligkeitswerte einer verkleinerten Entwicklung (lange Seite ≤ 512), für Statistik auf der CPU.
    func luminanceSample(_ img: DecodedImage, _ s: DevelopSettings, _ a: FrameAdjust) -> [Float] {
        let cb = ctx.queue.makeCommandBuffer()!
        let dev = develop(img, s, a, cb)
        let small = ctx.downscale(dev, maxSide: 512, cb)
        let out = ctx.makeTexture(small.width, small.height, .r32Float, storage: .shared)
        ctx.dispatch(cb, "lumaOut", [small, out])
        cb.commit(); cb.waitUntilCompleted()
        var buf = [Float](repeating: 0, count: out.width * out.height)
        out.getBytes(&buf, bytesPerRow: out.width * 4, from: MTLRegionMake2D(0, 0, out.width, out.height), mipmapLevel: 0)
        return buf
    }

    /// Passt eine Aufnahme an die Basis an („Angleichen“): Belichtung so, dass die gut belichteten
    /// Bereiche gleich hell sind, Tiefen so, dass die dunklen Töne übereinstimmen. Bei dunkleren
    /// Belichtungen (Himmel) werden zusätzlich die Lichter so weit gesenkt, dass die Bereiche, die in
    /// der Basis ausgefressen sind, Zeichnung behalten – genau dafür wurde die Aufnahme gemacht.
    /// Beide Bilder sollten ungefähr deckungsgleich sein (Stativ).
    public func match(_ other: DecodedImage, to base: DecodedImage, settings s: DevelopSettings,
                      baseAdjust: FrameAdjust, keepHighlights: Bool, current: FrameAdjust = FrameAdjust()) -> FrameAdjust {
        let b = luminanceSample(base, s, baseAdjust)
        // Weiß und Schwarz setzt nur die Hand: behalten und beim Messen mitrechnen.
        var kept = FrameAdjust()
        kept.whites = current.whites; kept.blacks = current.blacks
        var adj = kept
        let sample = { (a: FrameAdjust) in self.luminanceSample(other, s, a) }
        let o0 = sample(adj)
        guard b.count == o0.count else { return adj }
        var o = o0
        // 1. Belichtung, 2. Tiefen, 3. Lichter.
        guard matchExposure(&adj, &o, to: b, sample) else { return kept }
        matchShadows(&adj, &o, to: b, sample)
        if keepHighlights { limitHighlights(&adj, b, o0, sample) }
        adj.exposure = (adj.exposure * 100).rounded() / 100
        return adj
    }

    /// Belichtung: Median der log-Verhältnisse über Pixel, die in beiden weder abgesoffen noch ausgefressen sind.
    /// Gemessen wird am entwickelten Bild, und dort wirkt der Regler nicht eins zu eins (Tonwerte, lokaler Kontrast):
    /// nachmessen und nachführen, bis der Rest klein ist. false, wenn zu wenig vergleichbare Pixel da sind.
    private func matchExposure(_ adj: inout FrameAdjust, _ o: inout [Float], to b: [Float],
                               _ sample: (FrameAdjust) -> [Float]) -> Bool {
        for _ in 0..<4 {
            var ratios: [Float] = []
            for i in b.indices where b[i] > 0.01 && b[i] < 0.8 && o[i] > 0.002 && o[i] < 0.8 {
                ratios.append(log2(b[i] / o[i]))
            }
            guard ratios.count > 100 else { return false }
            let rest = Double(median(&ratios))
            adj.exposure = min(max(adj.exposure + rest, -5), 5)
            o = sample(adj)
            if abs(rest) < 0.03 { break }
        }
        return true
    }

    /// Tiefen: Median der dunklen Töne angleichen (Bisektion, Tiefen wirkt monoton). Fast schwarze Stellen zählen nicht
    /// mit: Sie sind in der dunkleren Aufnahme abgesoffen und lassen sich mit keinem Wert einholen.
    private func matchShadows(_ adj: inout FrameAdjust, _ o: inout [Float], to b: [Float], _ sample: (FrameAdjust) -> [Float]) {
        let darkIdx = b.indices.filter { b[$0] > 0.01 && b[$0] < 0.18 }
        guard darkIdx.count > 100 else { return }
        var target = darkIdx.map { log2(b[$0]) }
        let tq = median(&target)
        var lo = -100.0, hi = 100.0
        for _ in 0..<10 {
            adj.shadows = (lo + hi) / 2
            o = sample(adj)
            var v = darkIdx.map { log2(max(o[$0], 1e-6)) }
            if median(&v) < tq { lo = adj.shadows } else { hi = adj.shadows }
        }
        adj.shadows = ((lo + hi) / 2).rounded()
        // Am Anschlag: nicht erreichbar, dann lieber gar nicht an den Tiefen drehen.
        if abs(adj.shadows) >= 99 { adj.shadows = 0 }
        // Tiefen verschieben auch die Mitten: Belichtung noch einmal nachführen.
        o = sample(adj)
        _ = matchExposure(&adj, &o, to: b, sample)
    }

    /// Lichter: Bereiche, die in der Basis ausgefressen sind, unter 0,9 halten.
    private func limitHighlights(_ adj: inout FrameAdjust, _ b: [Float], _ o0: [Float], _ sample: (FrameAdjust) -> [Float]) {
        // Nur dort, wo die andere Aufnahme selbst noch Zeichnung hat (die Sonne bleibt ausgefressen).
        let clipped = b.indices.filter { b[$0] >= 0.9 && o0[$0] < 0.85 }
        guard clipped.count > 50 else { return }
        var lo = -100.0, hi = 0.0
        adj.highlights = 0
        var o = sample(adj)
        var v = clipped.map { o[$0] }
        guard quantile(&v, 0.98) > 0.9 else { return }
        for _ in 0..<8 {
            adj.highlights = (lo + hi) / 2
            o = sample(adj)
            v = clipped.map { o[$0] }
            if quantile(&v, 0.98) > 0.9 { hi = adj.highlights } else { lo = adj.highlights }
        }
        adj.highlights = lo.rounded()
    }

    func median(_ v: inout [Float]) -> Float { quantile(&v, 0.5) }
    func quantile(_ v: inout [Float], _ q: Double) -> Float {
        v.sort()
        return v[min(v.count - 1, max(0, Int(Double(v.count - 1) * q)))]
    }
}
