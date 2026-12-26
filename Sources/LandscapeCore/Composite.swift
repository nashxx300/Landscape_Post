import CoreGraphics
import Foundation
import Metal
import simd

public enum BlendMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal
    /// Zum Prüfen der Ausrichtung: deckungsgleiche Bereiche werden schwarz.
    case difference
    /// Nur hellere Pixel übernehmen (Sterne auf entrauschten Himmel).
    case lighten
    /// Nur dunklere Pixel übernehmen.
    case darken
    /// Mehrband-Überblendung (Laplace-Pyramide): Helligkeit weich, Details scharf – ideal für Belichtungsreihen.
    case multiBand
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .normal: tr("Normal")
        case .difference: tr("Differenz")
        case .lighten: tr("Aufhellen")
        case .darken: tr("Abdunkeln")
        case .multiBand: tr("Mehrband (Weich)")
        }
    }
    var gpu: Int32 { Int32(Self.allCases.firstIndex(of: self)!) }
}

/// Eine Ebene im Stapel: eine entwickelte, ausgerichtete Aufnahme mit Maske.
public struct Layer: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var frameID: UUID
    public var opacity = 1.0
    public var visible = true
    public var blend = BlendMode.normal
    /// Homographie in normierten Koordinaten (0…1, oben links): Basis → diese Aufnahme. Spaltenweise.
    public var matrix: [Float] = Layer.identity
    /// Feinverschiebung in Pixeln der vollen Auflösung (Pfeiltasten in der Differenz-Ansicht).
    public var nudge: [Double] = [0, 0]
    /// Hat eine gemalte/berechnete Maske; sonst ganz sichtbar.
    public var hasMask = false
    /// Stapel-Ebene (Mittelwert/Median/Maximum mehrerer Aufnahmen); `frameID` ist dann die Referenz.
    public var stack: LayerStack?
    /// Gradationskurve nur für diese Ebene (Schnittmaske), z. B. gegen dunkle Säume.
    public var curves: Curves?
    /// Die Kurve wirkt auf diese und alle Ebenen darunter (auf das Zwischenergebnis); nil = nur diese Ebene.
    public var curveBelow: Bool?
    /// Tonbereich der Kurve (vier Werte wie ein Blend-If-Regler, 0…255); nil = alle Töne.
    public var curveRange: [Double]?
    /// „Blend If“ der Ebene (nur über der Basis); nil = alle Töne.
    public var blendIf: BlendIf?
    /// Maske verfeinern (Tonwert, Dichte, verkleinern/erweitern, weiche Kante), nicht destruktiv.
    public var maskAdjust: MaskAdjust?
    /// Lokale Verformung nach der Homographie (Ersatz für „Verformen“ von Hand).
    public var localWarp: LocalWarp?
    /// Verformung von Hand (Gitter), zusätzlich zur Automatik; siehe `effectiveWarp`.
    public var meshWarp: MeshWarp?
    /// Panorama-Ebene (nur als Basis): Aufnahmen mit Drehung, Projektion.
    public var pano: LayerPano?
    /// Handkorrektur der Lage („Manuell“); nil = Automatik.
    public var manual: ManualAlign?
    /// Bildelement einer Montage: frei platziert, deckt nur einen Teil des Bildes ab (zählt nicht für den Zuschnitt).
    public var element: Bool?
    /// Motiv freigestellt: Die Freistellmaske (in Koordinaten der Aufnahme) wandert mit der Lage der Ebene.
    public var cutout: Bool?

    public init(frameID: UUID) { self.frameID = frameID }

    static let identity: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]

    public var homography: simd_float3x3 {
        get { simd_float3x3(columns: (SIMD3(matrix[0], matrix[1], matrix[2]), SIMD3(matrix[3], matrix[4], matrix[5]),
                                      SIMD3(matrix[6], matrix[7], matrix[8]))) }
        set { matrix = [newValue[0][0], newValue[0][1], newValue[0][2], newValue[1][0], newValue[1][1], newValue[1][2],
                        newValue[2][0], newValue[2][1], newValue[2][2]] }
    }
}

public struct Brush: Sendable, Equatable {
    /// Radius in Pixeln der vollen Auflösung.
    public var radius: Double = 300
    /// 0 = weich, 1 = hart.
    public var hardness: Double = 0
    /// Deckkraft pro Tupfer, 0…1.
    public var opacity: Double = 1
    /// true = Weiß (Ebene sichtbar machen), false = Schwarz (wegmalen).
    public var white = true
    public init() {}
}

public enum CompositeView: Equatable, Sendable {
    case composite
    /// Maske der Ebene als Rot-Overlay über dem Ergebnis.
    case maskOverlay(UUID)
    /// Maske der Ebene schwarz-weiß (Alt-Klick).
    case maskOnly(UUID)
    /// Differenz der Ebene zum Bild darunter, verstärkt (Ausrichtung prüfen).
    case difference(UUID)
    /// Nur diese Ebene, ohne Maske (Quelle des Momentpinsels).
    case source(UUID)
    /// Ausrichten prüfen: Ebene im Vergleich zur Basis.
    case align(UUID, AlignCompare)
}

/// GPU-Parameter, müssen `BlendParams` / `DabParams` in CompositeShaders entsprechen.
struct BlendParamsGPU { var opacity: Float; var mode: Int32; var hasMask: Int32; var pad: Int32 = 0 }
struct DabParamsGPU {
    var center: SIMD2<Float>; var radius: Float; var hardness: Float
    var strength: Float; var target: Float; var origin: SIMD2<Int32>
}
struct TimeBlendParamsGPU {
    var angleRad: Float; var stepIndex: Int32; var totalSteps: Int32
    var feather: Float; var style: Int32; var gap: Float
}

/// Baut und rendert den Ebenenstapel in Arbeitsauflösung (lange Seite ≤ `workSide`), malt Masken,
/// speichert Masken im Projektpaket. Export in voller Auflösung nutzt dieselben Masken (hochskaliert).
public final class CompositeEngine: @unchecked Sendable {
    /// Schützt Masken und Zwischenspeicher: Gerendert wird im Hintergrund, gemalt im Hauptthread. Jede öffentliche
    /// Methode hält sie (rekursiv, weil die Methoden einander aufrufen). Reihenfolge, falls beide nötig sind:
    /// erst `CompositeEngine`, dann `LightEngine` (das Composite rechnet Ebenen der Aufnahmen über die LightEngine).
    let lock = NSRecursiveLock()
    /// Mehrere Zugriffe am Stück, ohne dass ein Rendern im Hintergrund dazwischenkommt.
    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    let ctx: MetalContext
    public let developer: Developer
    public let workSide: Int?

    /// Arbeitsgröße der Basis.
    public internal(set) var width = 0, height = 0
    var decoded: [UUID: DecodedImage] = [:]                         // frameID
    var alignedCache: [UUID: (key: Int, tex: MTLTexture)] = [:]     // layerID
    /// Himmelsmasken der Himmelsstapel in Aufnahme-Koordinaten (frameID der Referenz).
    var nightMasks: [UUID: MTLTexture] = [:]
    /// Gültige Bildfläche für Zuschnitt (ändert sich beim Ziehen nicht).
    var validCache: (key: Int, grid: [Bool])?
    public internal(set) var masks: [UUID: MTLTexture] = [:] {       // layerID, r16Float
        didSet { maskGeneration += 1 }
    }
    /// Zählt Änderungen an Maskeninhalten (Malen, Füllen) je Ebene – für den Zwischenspeicher beim Malen.
    var maskRev: [UUID: Int] = [:]
    var maskGeneration = 0
    /// Freistellmasken der Bildelemente in Koordinaten ihrer Aufnahme (layerID, r16Float).
    public internal(set) var cutouts: [UUID: MTLTexture] = [:]
    /// Composite unter der bearbeiteten Ebene und die darüberliegenden Ebenen (vormultipliziert, nur „Normal“).
    var prefixCache: (key: Int, tex: MTLTexture)?
    var suffixCache: (key: Int, tex: MTLTexture)?
    /// Zwischenspeicher beim Malen; aus = immer alles neu rechnen (Gegenprobe in Tests).
    public var useLayerCache = true
    var curveLUTs: [Int: MTLTexture] = [:]
    var fields: [Int: MTLTexture] = [:]
    var maskSize: (Int, Int) = (0, 0)

    /// `workSide` nil = volle Auflösung (Export).
    public init(workSide: Int? = 4096, developer: Developer = Developer(), context: MetalContext = .shared) {
        self.workSide = workSide
        self.developer = developer
        self.ctx = context
    }

    // MARK: Dekodieren

    func image(for f: Frame, _ raw: RawParams) throws -> DecodedImage {
        if let d = decoded[f.id], d.raw == raw { return d }
        let d = try developer.decode(f.url, raw: raw, maxSide: workSide)
        decoded[f.id] = d
        return d
    }

    func setSize(_ w: Int, _ h: Int) { width = w; height = h }

    /// Pixelmatrix (Basis-Pixel → Aufnahme-Pixel) in normierte Koordinaten.
    static func normalize(_ m: simd_float3x3, from a: (Int, Int), to b: (Int, Int)) -> simd_float3x3 {
        let da = simd_float3x3(diagonal: SIMD3(Float(a.0), Float(a.1), 1))
        let db = simd_float3x3(diagonal: SIMD3(1 / Float(b.0), 1 / Float(b.1), 1))
        return db * m * da
    }

    /// Normierte Matrix + Feinverschiebung → Pixelmatrix für Zielgröße (Basis) und Quellgröße (Aufnahme).
    func pixelMatrix(_ l: Layer, base: (Int, Int), src: (Int, Int), fullBaseWidth: Double) -> simd_float3x3 {
        var m = l.homography
        // Feinverschiebung in Basis-Pixeln voller Auflösung: verschiebt den Inhalt um (dx, dy).
        let s = Float(1 / fullBaseWidth)
        let shift = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0),
                                            SIMD3(-Float(l.nudge[0]) * s, -Float(l.nudge[1]) * s * Float(base.0) / Float(base.1), 1)))
        m = m * shift
        // Handkorrektur: Ausgabe-Pixel zuerst an den Ort vor der Korrektur zurückführen (normiert).
        if let man = l.manual, !man.isIdentity {
            let W = fullBaseWidth, H = fullBaseWidth * Double(base.1) / Double(base.0)
            let n = simd_double3x3(diagonal: SIMD3(1 / W, 1 / H, 1)), ni = simd_double3x3(diagonal: SIMD3(W, H, 1))
            let inv = (n * man.matrix(width: W, height: H) * ni).inverse
            let f = simd_float3x3(columns: (SIMD3(Float(inv[0][0]), Float(inv[0][1]), Float(inv[0][2])),
                                            SIMD3(Float(inv[1][0]), Float(inv[1][1]), Float(inv[1][2])),
                                            SIMD3(Float(inv[2][0]), Float(inv[2][1]), Float(inv[2][2]))))
            m = m * f
        }
        let nb = simd_float3x3(diagonal: SIMD3(1 / Float(base.0), 1 / Float(base.1), 1))
        let ds = simd_float3x3(diagonal: SIMD3(Float(src.0), Float(src.1), 1))
        return ds * m * nb
    }

    /// Breite der Basis in voller Auflösung (für Pinselgröße und Feinverschiebung).
    public internal(set) var fullBaseWidth: Double = 0
    /// Volle Auflösung / Arbeitsauflösung.
    public var fullScale: Double { width > 0 && fullBaseWidth > 0 ? fullBaseWidth / Double(width) : 1 }

    func warp(_ tex: MTLTexture, _ l: Layer, keepAlpha: Bool = false) -> MTLTexture {
        let out = ctx.makeTexture(width, height)
        let m = pixelMatrix(l, base: (width, height), src: (tex.width, tex.height),
                            fullBaseWidth: fullBaseWidth > 0 ? fullBaseWidth : Double(width))
        let cb = ctx.queue.makeCommandBuffer()!
        if l.element == true, l.cutout != false, let c = cutouts[l.id] {
            ctx.dispatch(cb, "warpHomographyCutout", [tex, c, out]) { $0.set(m, 0) }
        } else if keepAlpha {
            ctx.dispatch(cb, "warpHomographyAlpha", [tex, out]) { $0.set(m, 0) }
        } else if let w = l.effectiveWarp, let field = fieldTexture(w) {
            ctx.dispatch(cb, "warpHomographyField", [tex, field, out]) { $0.set(m, 0) }
        } else {
            ctx.dispatch(cb, "warpHomography", [tex, out]) { $0.set(m, 0) }
        }
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    /// Ebenen der Aufnahme (Entwickeln) samt Malstand.
    private func combineLayers(_ h: inout Hasher, _ f: Frame) {
        guard !f.adjustments.isEmpty else { return }
        h.combine(settings: f.adjustments)
        h.combine(Developer.frameLayerKey?(f) ?? 0)
    }

    /// Alles an einer Aufnahme, was ihre entwickelte Fassung ändert.
    private func combineFrame(_ h: inout Hasher, _ f: Frame) {
        h.combine(f.adjust.exposure)
        h.combine(f.adjust.shadows)
        h.combine(f.adjust.highlights)
        h.combine(f.adjust.whites)
        h.combine(f.adjust.blacks)
        combineLayers(&h, f)
    }

    func alignKey(_ l: Layer, _ p: Project) -> Int {
        var h = Hasher()
        h.combine(l.matrix); h.combine(l.nudge)
        if let man = l.manual { h.combine(settings: man) }
        h.combine(l.id == p.layers.first?.id)
        h.combine(l.cutout)
        if let c = cutouts[l.id] { h.combine(ObjectIdentifier(c)) }
        if let w = l.localWarp { h.combine(w.dx); h.combine(w.dy); h.combine(w.cols) }
        if l.hasMesh, let m = l.meshWarp { h.combine("mesh"); h.combine(m.dx); h.combine(m.dy); h.combine(m.cols) }
        let ids = l.stack.map { s in s.members.filter(\.included).map(\.frameID) } ?? [l.frameID]
        for id in ids {
            if let f = p.frame(id) { combineFrame(&h, f) }
        }
        if let s = l.stack { h.combine(settings: s) }
        if let pn = l.pano { h.combine(settings: pn) }
        if let pn = l.pano { for m in pn.members { if let f = p.frame(m.frameID) { combineFrame(&h, f) } } }
        h.combine(settings: p.develop)
        return h.finalize()
    }

    // MARK: Rendern

    /// Entwickelte, ausgerichtete Ebene (aus dem Cache, wenn sich nichts geändert hat).
    func alignedTexture(_ l: Layer, _ p: Project) throws -> MTLTexture {
        let key = alignKey(l, p)
        if let c = alignedCache[l.id], c.key == key { return c.tex }
        guard let f = p.frame(l.frameID) else { throw LPError.message(tr("Ebene ohne Aufnahme")) }
        if let pano = l.pano {
            let raw = p.develop.rawParams
            let d = try image(for: f, raw)
            let (w, h, _) = Self.panoCanvas(pano, srcWidth: d.width, maxSide: workSide)
            width = w; height = h
            fullBaseWidth = Double(Self.panoCanvas(pano, srcWidth: f.info.width, maxSide: nil).0)
            let out = try panoTexture(l, pano, p) { try image(for: $0, raw) }
            alignedCache[l.id] = (key, out)
            return out
        }
        let d = try image(for: f, p.develop.rawParams)
        if let s = l.stack {
            let isBase = l.id == p.layers.first?.id
            if isBase {
                width = d.width; height = d.height
                fullBaseWidth = Double(d.width) / Double(d.scale)
            }
            let raw = p.develop.rawParams
            let out = try stackTexture(l, s, p, isBase: isBase) { try image(for: $0, raw) }
            alignedCache[l.id] = (key, out)
            return out
        }
        let cb = ctx.queue.makeCommandBuffer()!
        let t = developer.develop(d, p.develop, frame: f, cb)
        cb.commit(); cb.waitUntilCompleted()
        let isBase = l.id == p.layers.first?.id
        if isBase {
            width = t.width; height = t.height
            fullBaseWidth = Double(d.width) / Double(d.scale)
        }
        let out = isBase && l.matrix == Layer.identity && l.nudge == [0, 0] ? t : warp(t, l)
        alignedCache[l.id] = (key, out)
        return out
    }

    func renderLayers(_ p: Project, upTo n: Int, aligned: [UUID: MTLTexture]) -> MTLTexture {
        let acc = ctx.makeTexture(width, height)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        for l in p.layers.prefix(n) where l.visible {
            blend(cb, acc, aligned[l.id]!, l, isBase: l.id == p.layers.first?.id)
        }
        cb.commit(); cb.waitUntilCompleted()
        return acc
    }

    func blend(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ tex: MTLTexture, _ l: Layer, isBase: Bool) {
        let mask = masks[l.id]
        var m = mask != nil && l.hasMask && !isBase ? effectiveMask(cb, mask!, l.maskAdjust) : nil
        // „Blend If“: Gewicht vorab als Maske (mit der vorhandenen multipliziert), damit auch Mehrband sie nutzt.
        if !isBase, let b = l.blendIf, !b.isDefault { m = blendIfMask(cb, layer: tex, below: acc, b, mask: m) }
        let params = BlendParamsGPU(opacity: Float(isBase ? 1 : l.opacity),
                                    mode: isBase ? 0 : l.blend.gpu,
                                    hasMask: m != nil ? 1 : 0)
        let src = curvedTexture(cb, tex, l)
        if !isBase && l.blend == .multiBand {
            multiBandBlend(cb, acc: acc, src: src, mask: m, params: params)
        } else {
            ctx.dispatch(cb, "layerBlend", [acc, src, m ?? src], grid: acc) { $0.set(params, 0) }
        }
        curveAllBelow(cb, acc, l)
    }

    /// Mehrband-Überblendung (Laplace-Pyramide): weiche Übergänge bei Helligkeit/Farbe ohne Halos, scharfe Details.
    private func multiBandBlend(_ cb: MTLCommandBuffer, acc: MTLTexture, src: MTLTexture, mask: MTLTexture?, params: BlendParamsGPU) {
        let w = acc.width, h = acc.height
        let msk0 = ctx.makeTexture(w, h, .r16Float)
        ctx.dispatch(cb, "mbInitMask", [src, mask ?? src, msk0], grid: msk0) { $0.set(params, 0) }
        var accPyr = [acc], srcPyr = [src], mskPyr = [msk0]
        for _ in 0..<6 {
            let pw = accPyr.last!.width, ph = accPyr.last!.height
            if pw <= 8 || ph <= 8 { break }
            let nw = max(1, (pw + 1) / 2), nh = max(1, (ph + 1) / 2)
            let aNext = ctx.makeTexture(nw, nh, .rgba16Float)
            let sNext = ctx.makeTexture(nw, nh, .rgba16Float)
            let mNext = ctx.makeTexture(nw, nh, .r16Float)
            ctx.dispatch(cb, "mbDownsample", [accPyr.last!, aNext], grid: aNext)
            ctx.dispatch(cb, "mbDownsample", [srcPyr.last!, sNext], grid: sNext)
            ctx.dispatch(cb, "mbDownsample", [mskPyr.last!, mNext], grid: mNext)
            accPyr.append(aNext); srcPyr.append(sNext); mskPyr.append(mNext)
        }
        let L = accPyr.count - 1
        var out = ctx.makeTexture(accPyr[L].width, accPyr[L].height, .rgba16Float)
        ctx.dispatch(cb, "mbCoarseBlend", [accPyr[L], srcPyr[L], mskPyr[L], out], grid: out)
        for k in stride(from: L - 1, through: 0, by: -1) {
            let next = ctx.makeTexture(accPyr[k].width, accPyr[k].height, .rgba16Float)
            ctx.dispatch(cb, "mbReconstruct", [accPyr[k], accPyr[k + 1], srcPyr[k], srcPyr[k + 1], mskPyr[k], out, next], grid: next)
            out = next
        }
        ctx.encodeCopy(cb, out, to: acc)
    }

    /// Rendert den Stapel. Bei Größenänderung (erstes Rendern nach dem Laden) wird `width/height` gesetzt.
    public func render(_ p: Project, view: CompositeView = .composite, editing: UUID? = nil) throws -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        guard let first = p.layers.first else { throw LPError.message(tr("Keine Ebenen")) }
        let base = try alignedTexture(first, p)
        width = base.width; height = base.height
        let textures = try p.layers.map { try alignedTexture($0, p) }
        if view == .composite, useLayerCache, let id = editing, let k = p.layers.firstIndex(where: { $0.id == id }), k > 0 {
            return try renderCached(p, textures, k)
        }
        let acc = ctx.makeTexture(width, height)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        for (l, t) in zip(p.layers, textures) where l.visible || l.id == first.id {
            blend(cb, acc, t, l, isBase: l.id == first.id)
        }
        switch view {
        case .composite: break
        case .difference(let id):
            if let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 {
                cb.commit(); cb.waitUntilCompleted()
                let below = try renderBelow(p, i)
                let cb2 = ctx.queue.makeCommandBuffer()!
                ctx.dispatch(cb2, "diffView", [below, curvedTexture(cb2, textures[i], p.layers[i])], grid: below) { $0.set(Float(2), 0) }
                cb2.commit(); cb2.waitUntilCompleted()
                return below
            }
        case .source(let id):
            if let i = p.layers.firstIndex(where: { $0.id == id }) {
                ctx.dispatch(cb, "sourceView", [curvedTexture(cb, textures[i], p.layers[i]), acc])
            }
        case .align(let id, let cmp):
            if let i = p.layers.firstIndex(where: { $0.id == id }) {
                renderAlignCompare(cb, acc, base: textures[0], layer: textures[i], cmp, gain: exposureGain(p, layer: i))
            }
        case .maskOverlay(let id), .maskOnly(let id):
            let only: Int32 = { if case .maskOnly = view { return 1 } else { return 0 } }()
            if let m = masks[id], let l = p.layers.first(where: { $0.id == id }) {
                let e = effectiveMask(cb, m, l.maskAdjust)
                ctx.dispatch(cb, "maskView", [acc, e], grid: acc) { $0.set(only, 0) }
            }
        }
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return acc
    }

    /// Kleine Vorschau der wirksamen Maske (mit „Maske verfeinern“) und ihr mittlerer Wert (0 = Ebene unsichtbar,
    /// 1 = ganz sichtbar) – für die Ebenenliste. nil, wenn die Ebene keine Maske hat.
    public func maskSummary(_ l: Layer, maxSide: Int = 64) -> (image: CGImage?, coverage: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let m = masks[l.id] else { return nil }
        let cb = ctx.queue.makeCommandBuffer()!
        let e = effectiveMask(cb, m, l.maskAdjust)
        cb.commit(); cb.waitUntilCompleted()
        let s = ctx.readSmall(e, maxSide: maxSide)
        guard !s.data.isEmpty else { return nil }
        let values: [Float] = s.data.map { v in max(0, min(1, v.x)) }
        var bytes: [UInt8] = values.map { v in UInt8(v * 255) }
        let mean = Double(values.reduce(0, +)) / Double(values.count)
        let img = bytes.withUnsafeMutableBytes { buf -> CGImage? in
            CGContext(data: buf.baseAddress, width: s.w, height: s.h, bitsPerComponent: 8, bytesPerRow: s.w,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        return (img, mean)
    }

    /// Dunkelt in der Ansicht die Ränder ab, die nicht von allen sichtbaren Ebenen abgedeckt sind (dort scheint
    /// sonst die Basis als heller oder dunkler Rahmen durch; beim Export fallen sie weg). Liefert eine Kopie,
    /// weil `render` zwischengespeicherte Texturen zurückgeben kann, und den abgedeckten Flächenanteil.
    private var coverageCache: (key: String, covered: Double)?

    public func dimUncovered(_ tex: MTLTexture, _ p: Project) -> (MTLTexture, Double) {
        lock.lock(); defer { lock.unlock() }
        guard p.layers.count > 1, p.layers.first?.pano == nil else { return (tex, 1) }
        let mats = p.layers.enumerated().filter { $0.offset == 0 || $0.element.visible }
            .flatMap { coverageMatrices($0.element, isBase: $0.offset == 0) }
        let meshes = p.layers.dropFirst().filter { $0.visible && $0.hasMesh }
        // Flächenanteil nur neu berechnen, wenn sich Ausrichtung oder Sichtbarkeit geändert haben.
        var key = mats.description
        for l in meshes { key += "\(l.meshWarp!)\(l.localWarp?.dx.hashValue ?? 0)\(l.localWarp?.dy.hashValue ?? 0)" }
        let n = 256
        if coverageCache?.key != key {
            let valid = validGrid(p, n: n)
            coverageCache = (key, Double(valid.filter { $0 }.count) / Double(n * n))
        }
        let covered = coverageCache?.covered ?? 1
        guard covered < 1, !mats.isEmpty else { return (tex, 1) }
        let out = ctx.makeTexture(tex.width, tex.height, tex.pixelFormat)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.encodeCopy(cb, tex, to: out)
        if meshes.isEmpty {
            ctx.dispatch(cb, "dimUncovered", [out], grid: out) { e in
                var m = mats
                e.setBytes(&m, length: MemoryLayout<simd_float3x3>.stride * m.count, index: 0)
                e.set(Int32(m.count), 1)
            }
        } else {
            // Mit Gitter reichen die Matrizen nicht: das Raster des gültigen Bereichs abdunkeln.
            let grid = ctx.makeTexture(n, n, .r32Float, storage: .shared)
            validGrid(p, n: n).map { $0 ? Float(1) : 0 }.withUnsafeBytes {
                grid.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4)
            }
            ctx.dispatch(cb, "dimUncoveredGrid", [out, grid], grid: out)
        }
        cb.commit(); cb.waitUntilCompleted()
        return (out, covered)
    }

    /// Zeichnet den Zuschnitt in eine gerenderte Textur (Export-Vorschau).
    public func drawCrop(_ tex: MTLTexture, _ c: CropRect) {
        lock.lock(); defer { lock.unlock() }
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "cropOverlay", [tex]) {
            $0.set(SIMD4<Float>(Float(c.x), Float(c.y), Float(c.width), Float(c.height)), 0)
            $0.set(Float(c.rotation * .pi / 180), 1)
        }
        cb.commit(); cb.waitUntilCompleted()
    }

    // MARK: Malen

    /// Stellt eine Maske bereit (weiß = sichtbar), falls die Ebene noch keine hat.
    public func ensureMask(_ id: UUID, white: Bool = true) -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        if let m = masks[id] { return m }
        let m = ctx.makeTexture(width, height, .r16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, white ? "fillOne" : "clear", [m])
        cb.commit(); cb.waitUntilCompleted()
        masks[id] = m
        return m
    }

    /// Malt Tupfer an den Punkten (Arbeitspixel der Basis). Der Radius des Pinsels gilt in voller Auflösung.
    public func paint(_ id: UUID, points: [CGPoint], brush: Brush) {
        lock.lock(); defer { lock.unlock() }
        maskRev[id, default: 0] += 1
        let m = ensureMask(id)
        let k = Double(m.width) / Double(max(width, 1))   // Maske kann eine andere Auflösung haben
        ctx.paintMask(m, points: points.map { CGPoint(x: $0.x * k, y: $0.y * k) },
                      radius: Float(brush.radius / fullScale * k), brush: brush)
    }

    /// Kopie einer Maske (für Rückgängig).
    public func snapshotMask(_ id: UUID) -> MTLTexture? { withLock { masks[id].map(ctx.copy) } }

    public func setMask(_ id: UUID, _ t: MTLTexture?) { withLock { masks[id] = t } }

    /// Maske invertieren oder ganz füllen.
    public func fillMask(_ id: UUID, white: Bool) {
        lock.lock(); defer { lock.unlock() }
        maskRev[id, default: 0] += 1
        let m = ensureMask(id)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, white ? "fillOne" : "clear", [m])
        cb.commit(); cb.waitUntilCompleted()
    }

    public func invertMask(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        maskRev[id, default: 0] += 1
        let m = ensureMask(id)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "invertMask", [m])
        cb.commit(); cb.waitUntilCompleted()
    }

    // MARK: Masken speichern

    /// Masken als komprimierte Float16-Rohdaten im Projektpaket (`masks/<ebene>.mask`).
    public func saveMasks(_ p: Project, to package: URL) throws {
        lock.lock(); defer { lock.unlock() }
        let dir = try ForeignFiles.writableFolder("masks", in: package)
        let keep = Set(p.layers.filter(\.hasMask).map { $0.id.uuidString + ".mask" })
            .union(p.layers.filter { cutouts[$0.id] != nil }.map { $0.id.uuidString + ".cutout" })
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
        for l in p.layers where l.hasMask {
            guard let m = masks[l.id] else { continue }
            try ctx.saveMask8(m, to: dir.appendingPathComponent(l.id.uuidString + ".mask"))
        }
        for l in p.layers {
            guard let c = cutouts[l.id] else { continue }
            try ctx.saveMask8(c, to: dir.appendingPathComponent(l.id.uuidString + ".cutout"))
        }
    }

    public func loadMasks(_ p: Project, from package: URL) {
        lock.lock(); defer { lock.unlock() }
        masks = [:]
        for l in p.layers where l.hasMask {
            masks[l.id] = ctx.loadMask8(package.appendingPathComponent("masks/\(l.id.uuidString).mask"))
        }
        cutouts = [:]
        for l in p.layers where l.element == true {
            cutouts[l.id] = ctx.loadMask8(package.appendingPathComponent("masks/\(l.id.uuidString).cutout"))
        }
    }
}
