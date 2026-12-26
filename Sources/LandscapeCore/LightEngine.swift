import CoreGraphics
import Foundation
import Metal
import simd

public enum LightView: Equatable, Sendable {
    case result
    /// Maske der Ebene als Rot-Overlay, rot = hier wirkt sie (Bausteine darüber werden nicht angewendet).
    case maskOverlay(UUID)
    /// Maske schwarz-weiß.
    case maskOnly(UUID)
    /// Bild, das bei der Ebene ankommt (für die Pipette; in einer Gruppe das Bild innerhalb der Gruppe).
    case below(UUID)
}

/// Muss `AdjParams` in LightShaders entsprechen.
struct AdjParamsGPU {
    var color = SIMD4<Float>(), shape0 = SIMD4<Float>(), shape1 = SIMD4<Float>()
    var lumRange = SIMD4<Float>(), hueRange = SIMD4<Float>()
    var blendThis = SIMD4<Float>(0, 0, 1, 1), blendUnder = SIMD4<Float>(0, 0, 1, 1)
    var cbShadows = SIMD4<Float>(), cbMids = SIMD4<Float>(), cbHighs = SIMD4<Float>()
    var glow = SIMD4<Float>(), glow2 = SIMD4<Float>()
    var depthRange = SIMD4<Float>()
    /// Blend If je Kanal R, G, B.
    var blendThisR = SIMD4<Float>(0, 0, 1, 1), blendThisG = SIMD4<Float>(0, 0, 1, 1), blendThisB = SIMD4<Float>(0, 0, 1, 1)
    var blendUnderR = SIMD4<Float>(0, 0, 1, 1), blendUnderG = SIMD4<Float>(0, 0, 1, 1), blendUnderB = SIMD4<Float>(0, 0, 1, 1)
    /// Inhalt der Einstellungsebenen (Farbton/Sättigung, Schwarzweiß, Verlaufsumsetzung), siehe `params`.
    var extra0 = SIMD4<Float>(), extra1 = SIMD4<Float>(), extra2 = SIMD4<Float>()
    /// x = Maskendichte (0…1), y = Blend-If-Kanäle aktiv (Bitmaske R=1, G=2, B=4).
    var extra3 = SIMD4<Float>(1, 0, 0, 0)
    var opacity: Float = 1
    var mode: Int32 = 0, source: Int32 = 0, shapeKind: Int32 = 0
    var hasPaintMask: Int32 = 0, view: Int32 = 0, skyMode: Int32 = 0, subjectMode: Int32 = 0
}

/// Rendert die Bausteine von Station 4 auf ein Composite, hält gemalte Masken und Malebenen.
/// Arbeitet in jeder Auflösung: Formen sind normiert, Maltexturen werden beim Mischen skaliert.
public final class LightEngine: @unchecked Sendable {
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
    let developer: Developer

    /// Gemalte Masken (r16Float) und Malebenen (rgba16Float) je Baustein.
    public private(set) var paintMasks: [UUID: MTLTexture] = [:]
    public private(set) var paints: [UUID: MTLTexture] = [:]
    /// Zählt Malvorgänge je Baustein (für den Zwischenspeicher).
    private var revisions: [UUID: Int] = [:]
    private var luts: [UUID: (key: Int, tex: MTLTexture)] = [:]
    /// Strichmasken der Reparatur je Strich und Größe.
    var strokeMasks: [Int: MTLTexture] = [:]
    var fillPlans: [Int: MTLTexture] = [:]
    /// Ergebnis aller Bausteine unter dem gerade bearbeiteten: Regler ziehen rechnet nur ab dort.
    /// `base` wird festgehalten: sonst kann eine neue Textur an derselben Adresse einen falschen Treffer erzeugen.
    private(set) var prefix: (key: Int, index: Int, tex: MTLTexture, base: MTLTexture)?
    /// Größe der zuletzt gerenderten Arbeitsfläche.
    public private(set) var width = 0, height = 0
    /// Volle Auflösung / Arbeitsauflösung (Pinselradius gilt in voller Auflösung).
    public var fullScale = 1.0

    private lazy var dummy1 = ctx.makeTexture(1, 1, .r16Float)
    /// Composite ohne Bausteine (Grundlage der Himmelsmaske) und die zwischengespeicherte Maske.
    var skyBase: MTLTexture?
    /// Hintergrund-Schätzung je Baustein „Lichtverschmutzung“, aus dem Bild an seiner Stelle im Stapel.
    var backgroundFits: [UUID: BgCoefGPU] = [:]
    private var skyCache: (base: MTLTexture, process: Int, tex: MTLTexture)?
    /// Rechenart des Bausteins, der gerade kodiert wird (die Himmelsmaske hängt davon ab).
    private var skyProcess = DevelopSettings.currentProcess
    /// Zuletzt gesuchter Himmel gefunden? nil, solange keine Ebene ihn braucht oder die Maske von außen kommt.
    public var skyFound: Bool? {
        withLock {
            guard skyMaskOverride == nil, let c = skyCache else { return nil }
            if let f = skyFoundCache, f.tex === c.tex { return f.found }
            let v = ctx.readSmall(c.tex, maxSide: 128).data
            let found = v.reduce(0) { $0 + $1.x } > 0.002 * Float(v.count)
            skyFoundCache = (c.tex, found)
            return found
        }
    }
    private var skyFoundCache: (tex: MTLTexture, found: Bool)?
    /// KI-Tiefe zum Bild `base` (das Bild wird gehalten, damit der Vergleich eindeutig bleibt).
    var depthCache: (base: MTLTexture, tex: MTLTexture)?
    /// Motivmaske zum Bild `base`; `tex` nil = kein Motiv gefunden (auch das wird gemerkt, Vision ist langsam).
    var subjectCache: (base: MTLTexture, tex: MTLTexture?)?
    /// Mit weiteren Tieren gesucht (ab Rechenart 3)? nil = Maske von außen, gilt für beide Rechenarten.
    private var subjectCacheAnimals: Bool?
    /// Zuletzt gesuchtes Motiv gefunden? nil, solange keine Ebene eines braucht.
    public var subjectFound: Bool? { withLock { subjectCache.map { $0.tex != nil } } }
    /// Fertige Himmelsmaske statt der automatischen (Milchstraße: die Maske der Himmelsebene aus „Kombinieren“).
    public var skyMaskOverride: MTLTexture?
    /// Schon bekannte Motivmaske statt der automatischen Suche (Vorschau der Schnellbearbeitung).
    public var subjectMaskOverride: MTLTexture?
    private lazy var dummy4 = ctx.makeTexture(1, 1, .rgba16Float)

    public init(developer: Developer = Developer(), context: MetalContext = .shared) {
        self.developer = developer
        self.ctx = context
    }

    /// Größe der Arbeitsfläche setzen (sonst beim ersten `apply`), damit vorher gemalt werden kann.
    public func setSize(_ w: Int, _ h: Int) { withLock { width = w; height = h } }

    // MARK: Rendern

    /// Wendet die Bausteine auf `base` an (base bleibt unverändert). `editing` = gerade bearbeiteter
    /// Baustein: Alles darunter wird zwischengespeichert. `showShape` zeichnet dessen Form ein.
    /// `skySource` = Bild, aus dem die Himmelsmaske entsteht (Standard: `base`).
    public func apply(_ base: MTLTexture, _ adjs: [Adjustment], view: LightView = .result,
                      editing: UUID? = nil, showShape: Bool = false, skySource: MTLTexture? = nil) throws -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        width = base.width; height = base.height
        skyBase = skySource ?? base
        let stop: Stop? = {
            switch view {
            case .result: nil
            case .maskOverlay(let id): Stop(id: id, view: 1)
            case .maskOnly(let id): Stop(id: id, view: 2)
            case .below(let id): Stop(id: id, view: -1)
            }
        }()
        let nodes = adjs.tree
        // Zwischenspeicher: alles unter dem obersten Knoten, der die bearbeitete Ebene enthält.
        let editIndex = editing.flatMap { id in nodes.firstIndex { $0.contains(id) } } ?? 0
        var startIndex = 0
        var acc: MTLTexture
        let key = prefixKey(base, nodes.prefix(editIndex).flatMap(\.all))
        if editIndex > 0, let c = prefix, c.key == key, c.index == editIndex, c.base === base {
            acc = ctx.copy(c.tex)
            startIndex = editIndex
        } else {
            acc = ctx.copy(base)
            if editIndex > 0 {
                var cb = ctx.queue.makeCommandBuffer()!
                _ = try render(nodes.prefix(editIndex), &acc, &cb, stop: nil)
                cb.commit(); cb.waitUntilCompleted()
                prefix = (key, editIndex, ctx.copy(acc), base)
                startIndex = editIndex
            }
        }
        var cb = ctx.queue.makeCommandBuffer()!
        _ = try render(nodes[startIndex...], &acc, &cb, stop: stop)
        if showShape, let id = editing, let a = adjs.first(where: { $0.id == id }) {
            var p = params(a, view: 0)
            if a.kind == .glow { p.source = 2; p.shapeKind = 0 }
            ctx.dispatch(cb, "shapeOverlay", [acc]) { $0.set(p, 0) }
        }
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return acc
    }

    /// Wo das Rendern anhält: Maskenansicht (view 1/2) oder Bild vor der Ebene (−1).
    struct Stop { let id: UUID; let view: Int32 }

    /// Rendert Knoten in place auf `acc`. Eine Gruppe rendert ihre Ebenen auf eine Kopie und mischt das Ergebnis
    /// mit ihrer Maske, Deckkraft und Füllmethode ein. Liefert `true`, wenn bei `stop` angehalten wurde – dann
    /// zeigt `acc` die Maskenansicht bzw. das Bild vor der Ebene.
    private func render<C: Collection>(_ nodes: C, _ acc: inout MTLTexture, _ cb: inout MTLCommandBuffer,
                                       stop: Stop?) throws -> Bool where C.Element == LayerNode {
        for n in nodes {
            let a = n.adjustment
            let holdsStop = stop.map { n.contains($0.id) } ?? false
            guard a.visible || holdsStop else { continue }
            if let st = stop, a.id == st.id {
                if st.view < 0 { return true }
                readback(a, acc, &cb)
                // Reparatur: Die Maske liegt über dem ausgebesserten Bild, sonst stünde das Entfernte wieder da.
                if a.kind == .repair, a.visible { try encode(cb, acc, a, view: 0) }
                try encode(cb, acc, a, view: st.view)
                return true
            }
            switch n {
            case .layer:
                readback(a, acc, &cb)
                try encode(cb, acc, a, view: 0)
            case .group(_, let kids):
                var inner = ctx.makeTexture(acc.width, acc.height, acc.pixelFormat)
                ctx.encodeCopy(cb, acc, to: inner)
                if try render(kids, &inner, &cb, stop: stop) { acc = inner; return true }
                try encode(cb, acc, a, view: 0, groupResult: inner)
            }
        }
        return false
    }

    /// Ebenen einer Aufnahme in einen laufenden Command Buffer kodieren (wirkt in place auf `tex`).
    /// Eigene Größe und Zwischenspeicher, dieselben gemalten Masken; die Himmelsmaske entsteht aus
    /// `skySource` (dem dekodierten Bild, das schon fertig ist). `scale` = Arbeits- / volle Auflösung.
    public func encodeFrame(_ cb: MTLCommandBuffer, _ tex: MTLTexture, _ adjs: [Adjustment],
                            skySource: MTLTexture, scale: Double) throws {
        lock.lock(); defer { lock.unlock() }
        let e = LightEngine(developer: developer, context: ctx)
        e.paintMasks = paintMasks
        e.paints = paints
        e.width = tex.width; e.height = tex.height
        e.fullScale = 1 / max(scale, 1e-6)
        e.skyBase = skySource
        e.depthCache = depthCache
        e.subjectCache = subjectCache
        e.subjectCacheAnimals = subjectCacheAnimals
        e.subjectMaskOverride = subjectMaskOverride
        var acc = tex, buf = cb
        _ = try e.render(adjs.tree, &acc, &buf, stop: nil)
        depthCache = e.depthCache
        subjectCache = e.subjectCache
        subjectCacheAnimals = e.subjectCacheAnimals
    }

    /// Maske eines Bausteins wurde von außen geändert (zählt wie ein Strich).
    func bumpRevision(_ id: UUID) { revisions[id, default: 0] += 1 }

    /// Malstand eines Bausteins (zählt jeden Strich).
    public func revision(_ id: UUID) -> Int { withLock { revisions[id] ?? 0 } }

    private func prefixKey(_ base: MTLTexture, _ adjs: [Adjustment]) -> Int {
        var h = Hasher()
        h.combine(ObjectIdentifier(base))
        for a in adjs {
            h.combine(settings: a)
            h.combine(revisions[a.id] ?? 0)
            h.combine(a.process); h.combine(a.reserve)
        }
        return h.finalize()
    }

    func params(_ a: Adjustment, view: Int32) -> AdjParamsGPU {
        var p = AdjParamsGPU()
        let m = a.mask
        p.opacity = Float(a.opacity)
        p.mode = a.blend.gpu
        p.shapeKind = m.shape.gpu
        p.view = view
        if m.shape == .linear {
            p.shape0 = SIMD4(Float(m.startX), Float(m.startY), Float(m.endX), Float(m.endY))
        } else {
            p.shape0 = SIMD4(Float(m.centerX), Float(m.centerY), Float(m.radiusX), Float(m.radiusY))
        }
        let aspect = Float(height) / Float(max(width, 1))
        p.shape1 = SIMD4(Float(m.angle * .pi / 180), Float(m.feather / 100), aspect, m.invert ? 1 : 0)
        p.lumRange = SIMD4(Float(m.lumLow / 100), Float(m.lumHigh / 100), Float(m.lumSmooth / 100), m.lumEnabled ? (m.lumSubtract ? 2 : 1) : 0)
        p.hueRange = SIMD4(Float(m.hue / 360), Float(m.hueWidth / 360), 0, m.hueEnabled ? (m.hueSubtract ? 2 : 1) : 0)
        p.skyMode = m.skyEnabled ? (m.skyInvert ? 2 : 1) : 0
        p.depthRange = SIMD4(Float(m.depthBlack / 255), Float(m.depthWhite / 255), m.depthShadows ? 1 : 0, m.depthEnabled ? (m.depthAI ? 2 : 1) : 0)
        func v(_ x: [Double]) -> SIMD4<Float> { SIMD4(Float(x[0] / 255), Float(x[1] / 255), Float(x[2] / 255), Float(x[3] / 255)) }
        let bi = a.blendIf
        p.blendThis = v(bi.thisLayer)
        p.blendUnder = v(bi.underlying)
        p.blendThisR = v(bi.thisRGB[0]); p.blendThisG = v(bi.thisRGB[1]); p.blendThisB = v(bi.thisRGB[2])
        p.blendUnderR = v(bi.underRGB[0]); p.blendUnderG = v(bi.underRGB[1]); p.blendUnderB = v(bi.underRGB[2])
        let rgbOn = (1...3).reduce(0) { $0 | (bi.isSet($1) ? 1 << ($1 - 1) : 0) }
        p.extra3 = SIMD4(Float(min(max(m.density / 100, 0), 1)), Float(rgbOn), m.invertRanges ? 1 : 0, m.invertPainted ? 1 : 0)
        p.hasPaintMask = a.hasPaintMask && paintMasks[a.id] != nil ? (m.paintLast ? 2 : 1) : 0
        let cb = a.colorBalance
        func c3(_ x: [Double]) -> SIMD4<Float> { SIMD4(Float(x[0] / 100), Float(x[1] / 100), Float(x[2] / 100), cb.preserveLuminosity ? 1 : 0) }
        p.cbShadows = c3(cb.shadows); p.cbMids = c3(cb.midtones); p.cbHighs = c3(cb.highlights)
        let g = a.glow
        p.glow = SIMD4(Float(g.centerX), Float(g.centerY), Float(g.size), Float(g.spread))
        p.glow2 = SIMD4(Float(g.count), a.process >= 3 ? 1 : 0, 0, 0)
        switch a.kind {
        case .glow: p.color = SIMD4(Float(g.color[0]), Float(g.color[1]), Float(g.color[2]), 1)
        default: p.color = SIMD4(Float(a.fillColor[0]), Float(a.fillColor[1]), Float(a.fillColor[2]), 1)
        }
        switch a.kind {
        case .hueSat:
            let h = a.hueSat
            p.extra0 = SIMD4(Float(h.hue / 360), Float(h.saturation / 100), Float(h.lightness / 100), h.colorize ? 1 : 0)
            p.extra1.x = a.process >= 3 ? 1 : 0
        case .blackWhite:
            let w = a.blackWhite.weights.map { Float($0 / 100) }
            p.extra0 = SIMD4(w[0], w[1], w[2], 0)
            p.extra1 = SIMD4(w[3], w[4], w[5], a.process >= 3 ? 1 : 0)
        case .gradientMap:
            // Farben im Gamma-Raum, Reihenfolge Tiefen → Lichter (umgekehrt getauscht).
            var c = a.gradientMap.colors.map { col in SIMD4(col.map { Float(pow(max($0, 0), 1 / 2.2)) } + [0]) }
            if a.gradientMap.reverse { c.reverse() }
            c[1].w = Float(min(max(a.gradientMap.midpoint / 100, 0.05), 0.95))
            p.extra0 = c[0]; p.extra1 = c[1]; p.extra2 = c[2]
        default: break
        }
        return p
    }

    /// Bausteine, die das Bild an ihrer Stelle im Stapel auswerten (Lichtverschmutzung): bisherige Arbeit abschließen,
    /// auswerten, mit neuem Command Buffer weiter.
    private func readback(_ a: Adjustment, _ acc: MTLTexture, _ cb: inout MTLCommandBuffer) {
        guard a.kind == .skyBackground else { return }
        skyProcess = a.process
        cb.commit(); cb.waitUntilCompleted()
        backgroundFits[a.id] = backgroundFit(acc, a)
        cb = ctx.queue.makeCommandBuffer()!
    }

    /// Kodiert einen Baustein in den Command Buffer (wirkt in place auf `acc`).
    func encode(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment, view: Int32,
                groupResult: MTLTexture? = nil) throws {
        var p = params(a, view: view)
        var res: MTLTexture = dummy4
        skyProcess = a.process
        let lut: MTLTexture = dummy1
        var paint: MTLTexture = dummy4
        switch a.kind {
        case .local, .colorBalance, .curves, .levels:
            res = layerResult(cb, acc, a, p)
            p.source = 0
        case .dodgeBurn:
            guard let t = paints[a.id] else {
                if view == 0 { return }
                p.source = 1; p.opacity = 0; break
            }
            paint = t
            p.source = 3
        case .glow:
            p.source = 2
        case .vignette, .skyGradient, .depthMask:
            p.source = 1
        case .repair where view != 0:
            paint = strokesTexture(cb, acc, a)
            p.source = 9
        case .repair:
            res = repairTexture(cb, acc, a)
            p.source = 0
        case .stars:
            res = starTexture(cb, acc, a)
            p.source = 0
        case .skyBackground:
            res = backgroundTexture(cb, acc, a)
            p.source = 0
        case .starReduce:
            res = starReduceTexture(cb, acc, a)
            p.source = 0
        case .group:
            res = groupResult ?? dummy4   // Maskenansicht: Inhalt wird nicht gelesen
            p.source = 0
        case .solidColor:
            p.source = 1
        case .gradientMap:
            p.source = 6
        case .blackWhite:
            p.source = 7
        case .hueSat:
            p.source = 8
        }
        let sky = a.mask.skyEnabled ? skyTexture(acc) : dummy1
        var depth = dummy1
        if a.mask.depthEnabled && a.mask.depthAI {
            // Ohne Modell wirkt die Tiefe nicht (statt einer leeren Maske).
            if let d = depthTexture() { depth = d } else { p.depthRange.w = 0 }
        }
        var subject = dummy1
        if a.mask.subjectEnabled {
            if let s = subjectTexture(moreAnimals: a.process >= 3) {
                subject = s
                p.subjectMode = a.mask.subjectInvert ? 2 : 1
            } else {
                p.subjectMode = 3
            }
        }
        ctx.dispatch(cb, "adjApply", [acc, res, paintMasks[a.id] ?? dummy1, paint, lut, sky, depth, subject], grid: acc) { $0.set(p, 0) }
    }

    /// Himmelsmaske des Composites (aus dem Bild ohne Bausteine; wird zwischengespeichert).
    func skyTexture(_ acc: MTLTexture) -> MTLTexture {
        if let o = skyMaskOverride { return o }
        guard let base = skyBase else { return dummy1 }
        // Alle Rechenarten vor 3 haben dieselbe Maske.
        let process = max(skyProcess, 2)
        if let c = skyCache, c.base === base, c.process == process { return c.tex }
        let t = ctx.autoSkyMask(base, process: process)
        skyCache = (base, process, t)
        return t
    }

    /// Maske des Hauptmotivs (aus demselben Bild wie die Himmelsmaske; wird zwischengespeichert). Immer aus derselben
    /// Größe gerechnet, damit Vorschau und Export dasselbe Motiv finden.
    /// Ab Rechenart 3 kommen weitere Tiere dazu (`moreAnimals`), davor wie früher nur das Hauptmotiv.
    func subjectTexture(moreAnimals: Bool) -> MTLTexture? {
        if let subjectMaskOverride { return subjectMaskOverride }
        guard let base = skyBase else { return nil }
        if let c = subjectCache, c.base === base, subjectCacheAnimals ?? moreAnimals == moreAnimals { return c.tex }
        let t = ((try? ctx.subjectMask(base, maxSide: 2048, moreAnimals: moreAnimals)) ?? nil)
            .map { ctx.refineMask($0, guide: base) }
        subjectCache = (base, t)
        subjectCacheAnimals = moreAnimals
        return t
    }

    /// KI-Tiefenkarte des Composites (aus demselben Bild wie die Himmelsmaske; wird zwischengespeichert).
    /// nil, wenn das Modell nicht installiert ist.
    func depthTexture() -> MTLTexture? {
        guard let base = skyBase else { return nil }
        if let c = depthCache, c.base === base { return c.tex }
        guard let t = try? ctx.depthMap(base) else { return nil }
        depthCache = (base, t)
        return t
    }

    /// Lokale Entwicklung: dieselbe Entwicklung wie in Station 2, angewendet auf das Composite.
    private func developLocal(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let l = a.local, legacy = a.process < 2
        // Rechenart 2: Die Ebene rechnet auf den linearen Werten samt Reserve; die Schulter kommt danach wieder.
        let reserve = !legacy && a.reserve && !l.isDenoiseOnly
        var acc = acc
        if reserve {
            let t = ctx.makeTexture(acc.width, acc.height)
            ctx.encodeCopy(cb, acc, to: t)
            ctx.dispatch(cb, "shoulderExpand", [t]) { $0.set(ShoulderGPU(), 0) }
            acc = t
        }
        let src: MTLTexture
        if l.noise > 0 || l.colorNoise > 0 {
            // Zuerst: Schärfen und Aufhellen sollen kein Rauschen verstärken.
            // Ab Rechenart 3 wirkt schon 25 sichtbar, und 100 lässt Zeichnung stehen (früher: kaum bzw. alles glatt).
            let luma = a.process >= 3 ? 63 * pow(l.noise / 100, 0.37) : l.noise
            src = denoise(cb, acc, luma: luma, color: l.colorNoise, scale: 1 / fullScale)
            if l.isDenoiseOnly { return src }
        } else {
            src = ctx.makeTexture(acc.width, acc.height)
            ctx.encodeCopy(cb, acc, to: src)
        }
        // Weißabgleich: bei Rechenart 2 wie im Hintergrund vor der Entwicklung.
        let temp = SIMD2<Float>(Float(l.temperature / 100), Float(l.tint / 100))
        let hasTemp = l.temperature != 0 || l.tint != 0
        if hasTemp && !legacy { ctx.dispatch(cb, "tempTint", [src]) { $0.set(temp, 0) } }
        let img = developer.prepare(src, scale: Float(1 / fullScale), reserve: reserve, process: a.process,
                                    veil: l.dehaze != 0, cb)
        var s = DevelopSettings()
        s.process = a.process
        s.exposure = l.exposure; s.contrast = l.contrast; s.highlights = l.highlights; s.shadows = l.shadows
        s.whites = l.whites; s.blacks = l.blacks; s.clarity = l.clarity; s.dehaze = l.dehaze
        s.vibrance = l.vibrance; s.saturation = l.saturation; s.hsl = l.hsl; s.sharpen = l.sharpen
        let out = developer.develop(img, s, FrameAdjust(), cb)
        if hasTemp && legacy { ctx.dispatch(cb, "tempTint", [out]) { $0.set(temp, 0) } }
        return out
    }

    /// Anpassungsebene: Entwicklung (Belichtung … Sättigung, Farbmischer), dann Farbbalance, Tonwerte und Kurve.
    /// Nur was vom Nullwert abweicht, wird gerechnet.
    private func layerResult(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment, _ p: AdjParamsGPU) -> MTLTexture {
        let out: MTLTexture
        if a.local.isZero {
            out = ctx.makeTexture(acc.width, acc.height)
            ctx.encodeCopy(cb, acc, to: out)
        } else {
            out = developLocal(cb, acc, a)
        }
        let useCB = !a.colorBalance.isZero, useLUT = !(a.curves.isIdentity && a.levels.isIdentity)
        if useCB || useLUT {
            let lut = useLUT ? lutTexture(a) : dummy1
            ctx.dispatch(cb, "layerTone", [out, lut], grid: out) {
                $0.set(p, 0)
                $0.set(SIMD2<Int32>(useCB ? 1 : 0, useLUT ? 1 : 0), 1)
            }
        }
        return out
    }

    /// Tonwerte und Kurve als eine Tabelle (erst Tonwerte, dann Kurve).
    private func lutTexture(_ a: Adjustment) -> MTLTexture {
        var h = Hasher()
        h.combine(a.curves.points)
        h.combine(settings: a.levels)
        let key = h.finalize()
        if let c = luts[a.id], c.key == key { return c.tex }
        let n = 1024
        let cur = a.curves.lut(n), lev = a.levels.lut(n)
        var rows = cur
        if !a.levels.isIdentity {
            rows[0] = lev[0].map { x in
                let f = min(max(Double(x), 0), 1) * Double(n - 1)
                let i = min(Int(f), n - 2), t = Float(f - Double(i))
                return cur[0][i] * (1 - t) + cur[0][i + 1] * t
            }
        }
        let t = ctx.makeTexture(n, 4, .r32Float, storage: .shared)
        for (r, row) in rows.enumerated() {
            row.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, r, n, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4) }
        }
        luts[a.id] = (key, t)
        return t
    }

    // MARK: Malen

    /// Gemalte Maske bereitstellen; neue Masken starten weiß (Pinsel-Form: schwarz).
    public func ensurePaintMask(_ a: Adjustment) -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        if let m = paintMasks[a.id] { return m }
        let m = ctx.makeTexture(width, height, .r16Float)
        ctx.fill(m, white: a.mask.shape != .brush)
        paintMasks[a.id] = m
        return m
    }

    /// Verwirft eine entfernte gemalte Maske, damit ein neuer Strich nicht die alten Striche zurückholt.
    public func resetPaintMask(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        paintMasks[id] = nil
        revisions[id, default: 0] += 1
    }

    public func ensurePaint(_ id: UUID) -> MTLTexture {
        lock.lock(); defer { lock.unlock() }
        if let t = paints[id] { return t }
        let t = ctx.makeTexture(width, height, .rgba16Float)
        ctx.fill(t, white: false)
        paints[id] = t
        return t
    }

    /// Malt in die Maske des Bausteins. Punkte in Pixeln der Arbeitsfläche.
    public func paintMask(_ a: Adjustment, points: [CGPoint], brush: Brush) {
        lock.lock(); defer { lock.unlock() }
        let m = ensurePaintMask(a)
        let k = Double(m.width) / Double(max(width, 1))
        ctx.paintMask(m, points: points.map { CGPoint(x: $0.x * k, y: $0.y * k) },
                      radius: Float(brush.radius / fullScale * k), brush: brush)
        revisions[a.id, default: 0] += 1
    }

    /// Malt Farbe in die Malebene (Dodge & Burn). `color` linear; `erase` = Radiergummi.
    public func paintColor(_ id: UUID, points: [CGPoint], brush: Brush, color: SIMD3<Float>, erase: Bool) {
        lock.lock(); defer { lock.unlock() }
        let t = ensurePaint(id)
        let k = Double(t.width) / Double(max(width, 1))
        ctx.paintColor(t, points: points.map { CGPoint(x: $0.x * k, y: $0.y * k) },
                       radius: Float(brush.radius / fullScale * k), hardness: brush.hardness, opacity: brush.opacity,
                       color: color, erase: erase)
        revisions[id, default: 0] += 1
    }

    public func fillPaintMask(_ a: Adjustment, white: Bool) {
        lock.lock(); defer { lock.unlock() }
        ctx.fill(ensurePaintMask(a), white: white)
        revisions[a.id, default: 0] += 1
    }

    // MARK: Rückgängig

    public struct Snapshot: @unchecked Sendable {
        public let mask: MTLTexture?
        public let paint: MTLTexture?
    }

    public func snapshot(_ id: UUID) -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(mask: paintMasks[id].map(ctx.copy), paint: paints[id].map(ctx.copy))
    }

    public func restore(_ id: UUID, _ s: Snapshot) {
        lock.lock(); defer { lock.unlock() }
        paintMasks[id] = s.mask
        paints[id] = s.paint
        revisions[id, default: 0] += 1
    }

    /// Kopiert Maltexturen auf einen duplizierten Baustein.
    public func duplicateTextures(from: UUID, to: UUID) {
        lock.lock(); defer { lock.unlock() }
        if let m = paintMasks[from] { paintMasks[to] = ctx.copy(m) }
        if let t = paints[from] { paints[to] = ctx.copy(t) }
    }

    /// Setzt Kopien von gemerkten Maltexturen auf einen Baustein (Anpassungen von einem anderen Bild übertragen).
    public func insertCopy(_ s: Snapshot, as id: UUID) {
        lock.lock(); defer { lock.unlock() }
        paintMasks[id] = s.mask.map(ctx.copy)
        paints[id] = s.paint.map(ctx.copy)
        revisions[id, default: 0] += 1
    }

    /// Engine für den Export in voller Auflösung mit denselben Maltexturen (werden beim Mischen skaliert).
    public func exportCopy() -> LightEngine {
        lock.lock(); defer { lock.unlock() }
        let e = LightEngine(developer: developer, context: ctx)
        e.paintMasks = paintMasks
        e.paints = paints
        e.fullScale = 1
        e.skyMaskOverride = skyMaskOverride
        e.subjectMaskOverride = subjectMaskOverride
        return e
    }

    // MARK: Speichern

    public func save(_ adjs: [Adjustment], to package: URL) throws {
        lock.lock(); defer { lock.unlock() }
        let dir = try ForeignFiles.writableFolder("light", in: package)
        var keep = Set<String>()
        for a in adjs {
            if a.hasPaintMask, let m = paintMasks[a.id] {
                let n = a.id.uuidString + ".mask"
                try ctx.saveMask8(m, to: dir.appendingPathComponent(n)); keep.insert(n)
            }
            if let t = paints[a.id] {
                let n = a.id.uuidString + ".paint"
                try ctx.saveRGBA16(t, to: dir.appendingPathComponent(n)); keep.insert(n)
            }
        }
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }

    public func load(_ adjs: [Adjustment], from package: URL) {
        lock.lock(); defer { lock.unlock() }
        paintMasks = [:]; paints = [:]
        let dir = package.appendingPathComponent("light")
        for a in adjs {
            if a.hasPaintMask { paintMasks[a.id] = ctx.loadMask8(dir.appendingPathComponent(a.id.uuidString + ".mask")) }
            if a.kind.hasPaint { paints[a.id] = ctx.loadRGBA16(dir.appendingPathComponent(a.id.uuidString + ".paint")) }
        }
    }

    // MARK: Hilfen

    /// Hellster Bereich des Bildes (normiert), als Startpunkt für Glow.
    public func brightestPoint(_ tex: MTLTexture) -> CGPoint { ctx.brightestPoint(tex) }
}

extension LightEngine {
    /// Farbwert (linear) eines Pixels, Punkt in Pixeln der Textur (Pipette).
    public func pixel(_ tex: MTLTexture, _ p: CGPoint) -> SIMD3<Float> {
        lock.lock(); defer { lock.unlock() }
        let x = min(max(Int(p.x), 0), tex.width - 1), y = min(max(Int(p.y), 0), tex.height - 1)
        let cb = ctx.queue.makeCommandBuffer()!
        // 5×5 mitteln: rauschfreier Messwert.
        let x0 = max(0, x - 2), y0 = max(0, y - 2)
        let w = min(5, tex.width - x0), h = min(5, tex.height - y0)
        let region = ctx.makeTexture(w, h, .rgba16Float, storage: .shared)
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: x0, y: y0, z: 0),
               sourceSize: MTLSize(width: w, height: h, depth: 1), to: region, destinationSlice: 0, destinationLevel: 0,
               destinationOrigin: MTLOrigin())
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        var buf = [Float16](repeating: 0, count: w * h * 4)
        region.getBytes(&buf, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var s = SIMD3<Float>()
        for i in 0..<(w * h) { s += SIMD3(Float(buf[i * 4]), Float(buf[i * 4 + 1]), Float(buf[i * 4 + 2])) }
        return s / Float(w * h)
    }
}
