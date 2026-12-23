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
    /// Maske verfeinern (Tonwert, Dichte, verkleinern/erweitern, weiche Kante), nicht destruktiv.
    public var maskAdjust: MaskAdjust?
    /// Lokale Verformung nach der Homographie (Ersatz für „Verformen“ von Hand).
    public var localWarp: LocalWarp?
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

    /// Gibt Speicher frei (z. B. beim Verlassen der Station).
    public func purge() {
        lock.lock(); defer { lock.unlock() }
        decoded = [:]
        alignedCache = [:]
        nightMasks = [:]
    }

    // MARK: Aufbauen

    /// Richtet aus, sortiert die Fokusreihe nach Bildwinkel und berechnet Masken. Liefert das
    /// geänderte Projekt (Rollen, Ebenen); die Masken liegen danach in `masks`. Hält die Sperre nicht (dauert lange):
    /// Der Aufrufer sorgt dafür, dass solange nichts anderes auf die Engine zugreift.
    /// `keepPainted`: gemalte Masken und Ebeneneinstellungen der Ebenen übernehmen, die es schon gab (außer
    /// Fokusmasken, die von allen Fokusebenen abhängen) – beim Hinzufügen oder Weglassen von Aufnahmen.
    public func build(_ project: Project, keepPainted: Bool = false, progress: (String) -> Void = { _ in }) throws -> Project {
        var p = project
        let used = p.frames.filter { $0.role != .unused }
        // Ohne Basis bei einer Belichtungsreihe im Stapel (HDR): die mittlere Belichtung als Bezug. Die erste
        // Aufnahme war aus der Hand oft anders ausgerichtet, und das Ergebnis bekam ihren Ausschnitt.
        let evs = used.compactMap(\.info.exposureValue)
        let hdrSeries = used.count >= 2 && used.allSatisfy { $0.role == .stack } && evs.count == used.count
            && (evs.max()! - evs.min()!) > 0.6
        let middle = hdrSeries ? used.sorted { $0.info.exposureValue! < $1.info.exposureValue! }[used.count / 2] : nil
        guard let ref = used.first(where: { $0.role == .base }) ?? middle ?? used.first else {
            throw LPError.message(tr("Keine Aufnahmen in der Variante"))
        }
        let raw = p.develop.rawParams
        let t0 = Date()
        let panoFrames = used.filter { $0.role == .pano }
        if panoFrames.count >= 2 { return try buildPano(p, panoFrames, progress: progress) }
        let starFrames = used.filter { $0.role == .stars }
        if starFrames.count >= 2 { return try buildNight(p, stars: starFrames, progress: progress) }

        // 1. Entwickeln, kleine Kopien für Vision (bei Belichtungsreihen Helligkeit an Referenz angleichen)
        let refEV = ref.info.exposureValue ?? 0
        var dev: [UUID: MTLTexture] = [:]
        var small: [UUID: CGImage] = [:]
        for (n, f) in used.enumerated() {
            let d = try image(for: f, raw)
            let cb = ctx.queue.makeCommandBuffer()!
            let t = developer.develop(d, p.develop, frame: f, cb)
            let evDelta = (f.info.exposureValue ?? refEV) - refEV
            let alignTex: MTLTexture
            if abs(evDelta) >= 0.3 {
                var af = f
                af.adjust.exposure += evDelta
                alignTex = developer.develop(d, p.develop, frame: af, cb)
            } else {
                alignTex = t
            }
            let s8 = ctx.display8(ctx.downscale(alignTex, maxSide: StackPipeline.alignMaxSide, cb), cb)
            cb.commit(); cb.waitUntilCompleted()
            dev[f.id] = t
            small[f.id] = ctx.cgImage(fromShared8: s8)
            progress(tr("Entwickelt \(n + 1)/\(used.count): \(f.info.fileName)"))
        }
        let refTex = dev[ref.id]!
        let rw = refTex.width, rh = refTex.height

        // 2. Ausrichten auf die vorläufige Referenz (normierte Koordinaten)
        var norm: [UUID: simd_float3x3] = [ref.id: matrix_identity_float3x3]
        // Bildelemente einer Montage zeigen etwas anderes: nicht ausrichten, sie werden frei platziert.
        for f in used where f.id != ref.id && f.role != .element {
            guard let a = small[ref.id], let b = small[f.id] else { continue }
            let t = dev[f.id]!
            do {
                let v = try Aligner.visionWarp(reference: a, floating: b)
                let px = Aligner.fullResMatrix(v, small: (a.width, a.height), full: (rw, rh))
                norm[f.id] = Self.normalize(px, from: (rw, rh), to: (t.width, t.height))
                progress(tr("Ausgerichtet: \(f.info.fileName)"))
            } catch {
                // Vision gibt bei großem Versatz (Reihe aus der Hand) und sehr verschiedenen Belichtungen auf:
                // dann über Merkmalspunkte, die auch sagen, ob das Ergebnis trägt.
                let long = Double(max(f.info.width, f.info.height, 1))
                let focal = (f.info.focalPixelsLongSide ?? long * 0.8) * Double(max(a.width, a.height)) / long
                let ga = Aligner.gray(a).map { Float($0) / 255 }, gb = Aligner.gray(b).map { Float($0) / 255 }
                if let (h, n) = PanoramaAligner.pairHomography(GrayImage(w: a.width, h: a.height, v: ga),
                                                               GrayImage(w: b.width, h: b.height, v: gb), focalGuess: Float(focal)) {
                    let s = simd_float3x3(diagonal: SIMD3(Float(rw) / Float(a.width), Float(rh) / Float(a.height), 1))
                    norm[f.id] = Self.normalize(s * h * s.inverse, from: (rw, rh), to: (t.width, t.height))
                    progress(tr("Ausgerichtet über \(n) Merkmalspunkte: \(f.info.fileName)"))
                } else {
                    progress(tr("Ausrichten fehlgeschlagen: \(f.info.fileName) – bleibt unausgerichtet"))
                    norm[f.id] = matrix_identity_float3x3
                }
            }
        }

        // 3. Fokusreihe: größter Bildwinkel = kleinster Maßstab Basis→Aufnahme kommt nach unten.
        func scale(_ m: simd_float3x3) -> Float { sqrt(abs(m[0][0] * m[1][1] - m[0][1] * m[1][0])) }
        var focus = used.filter { $0.role.isFocusMember }.sorted { scale(norm[$0.id]!) < scale(norm[$1.id]!) }
        // Bisherige Basis behalten, wenn keine Aufnahme spürbar weiter ist: Bei mehreren Aufnahmen auf unendlich
        // unterscheidet sich der Maßstab nur im Rauschen der Ausrichtung, die Basis sprang sonst bei jedem Aufbau.
        var newBase = focus.first ?? ref
        if ref.role.isFocusMember, scale(norm[newBase.id]!) > 0.999 {
            newBase = ref
            focus = [ref] + focus.filter { $0.id != ref.id }  // Basis liegt unten
        }
        let toNew = norm[newBase.id]!.inverse
        for k in norm.keys { norm[k] = norm[k]! * toNew }
        let elements = used.filter { $0.role == .element }
        if let b = dev[newBase.id] {
            for f in elements {
                let t = dev[f.id]!
                norm[f.id] = Self.elementPlacement(base: (b.width, b.height), element: (t.width, t.height))
            }
        }
        for i in p.frames.indices where p.frames[i].role.isFocusMember {
            p.frames[i].role = p.frames[i].id == newBase.id ? .base : .focus
        }
        if newBase.id != ref.id {
            progress(tr("Basis gewechselt (größter Bildwinkel): \(newBase.info.fileName)"))
        }

        // 4. Ebenen von unten nach oben: Fokusreihe bzw. Basis, Stapel, Wasser/Wellen, Belichtungen (Himmel),
        //    Sonnenstern und Sterne. Klassisch liegen die dunklen Himmelsbelichtungen oben.
        //    Bei Time-Blend / Zeitscheiben: alle Aufnahmen chronologisch von Tag nach Nacht.
        let stackFrames = used.filter { $0.role == .stack }
        let stackIsBase = focus.isEmpty && newBase.role == .stack && stackFrames.count >= 2
        let exposures = used.filter { $0.role == .exposure }
        let timeBlendFrames = used.filter { $0.role == .timeBlend }
        let isTimeBlend = !timeBlendFrames.isEmpty

        func layer(_ f: Frame) -> Layer {
            var l = Layer(frameID: f.id)
            l.homography = norm[f.id]!
            return l
        }

        if isTimeBlend {
            var allTime = ([newBase] + timeBlendFrames).sorted {
                switch ($0.info.date, $1.info.date) {
                case let (a?, b?) where a != b: return a < b
                default: return $0.info.fileName.localizedStandardCompare($1.info.fileName) == .orderedAscending
                }
            }
            if p.timeBlend.reverseOrder { allTime.reverse() }
            newBase = allTime.first!
            p.layers = allTime.map(layer)
        } else {
            let moments = used.filter { $0.role == .water || $0.role == .wave || (stackFrames.count < 2 && $0.role == .stack) }
            let tops = used.filter { $0.role == .sunstar || $0.role == .stars }
            var stackLayer: Layer?
            if stackFrames.count >= 2 {
                let members = (stackIsBase ? [newBase] + stackFrames.filter { $0.id != newBase.id } : stackFrames)
                var l = Layer(frameID: members[0].id)
                l.stack = LayerStack(members: members.map { f in
                    var m = StackMember(frameID: f.id)
                    var tl = Layer(frameID: f.id)
                    tl.homography = norm[f.id]!
                    m.matrix = tl.matrix
                    return m
                })
                // Unterschiedliche Belichtungen im Stapel: HDR statt Mittelwert vorschlagen.
                let evs = members.compactMap(\.info.exposureValue)
                if let lo = evs.min(), let hi = evs.max(), hi - lo > 0.6 { l.stack?.mode = .hdr }
                stackLayer = l
            }
            let bottom = stackIsBase ? [stackLayer!] : (focus.isEmpty ? [newBase] : focus).map(layer)
            p.layers = bottom + (stackIsBase ? [] : [stackLayer].compactMap { $0 }) + moments.map(layer)
                + exposures.map(layer) + tops.map(layer)
        }
        // Bildelemente ganz oben, gleich zum Platzieren (Handlage) und freigestellt.
        for f in elements {
            var l = layer(f)
            l.element = true
            l.cutout = true
            l.manual = ManualAlign()
            p.layers.append(l)
        }
        // Manuell ausgerichtete Ebenen behalten ihre Lage, solange die Basis dieselbe Aufnahme ist (die Matrix
        // bezieht sich auf sie). Wechselt die Basis, gilt wieder die Automatik.
        if project.layers.first?.frameID == p.layers.first?.frameID {
            var kept = 0
            for k in p.layers.indices.dropFirst() where p.layers[k].stack == nil {
                guard let old = project.layers.first(where: { $0.frameID == p.layers[k].frameID && $0.stack == nil && $0.manual != nil })
                else { continue }
                p.layers[k].matrix = old.matrix
                p.layers[k].nudge = old.nudge
                p.layers[k].localWarp = old.localWarp
                p.layers[k].manual = old.manual
                kept += 1
            }
            if kept > 0 { progress(kept == 1 ? tr("Manuelle Ausrichtung beibehalten: 1 Ebene") : tr("Manuelle Ausrichtung beibehalten: \(kept) Ebenen")) }
        } else if project.layers.contains(where: { $0.manual != nil }) {
            progress(tr("Basis gewechselt – manuelle Ausrichtung verworfen, Automatik gilt"))
        }
        let baseTex = dev[newBase.id]!
        width = baseTex.width; height = baseTex.height
        let bd = try image(for: newBase, raw)
        fullBaseWidth = Double(bd.width) / Double(bd.scale)
        maskSize = (width, height)
        let oldMasks = masks
        masks = [:]
        alignedCache = [:]
        // Freistellung der Bildelemente: von einem früheren Aufbau übernehmen, sonst per Vision.
        let oldCutouts = cutouts
        cutouts = [:]
        for l in p.layers where l.element == true {
            if let old = project.layers.first(where: { $0.frameID == l.frameID && $0.element == true }) {
                if old.cutout == false { p.layers[p.layers.firstIndex { $0.id == l.id }!].cutout = false; continue }
                if let c = oldCutouts[old.id] { cutouts[l.id] = c; continue }
            }
            if let m = try subjectCutout(dev[l.frameID]!) {
                cutouts[l.id] = m
                progress(tr("Motiv freigestellt: \(p.frame(l.frameID)!.info.fileName)"))
            } else {
                progress(tr("Kein Motiv erkannt: \(p.frame(l.frameID)!.info.fileName) – mit der Maske freilegen"))
            }
        }

        // 5. Ausgerichtete Arbeitskopien (Stapel: zusammengerechnet)
        var aligned: [UUID: MTLTexture] = [:]
        for (k, l) in p.layers.enumerated() {
            if let s = l.stack {
                progress(tr("Stapel: \(s.members.count) Aufnahmen …"))
                aligned[l.id] = try stackTexture(l, s, p, isBase: k == 0) { try image(for: $0, raw) }
            } else {
                aligned[l.id] = warp(dev[l.frameID]!, l)
            }
        }
        dev = [:]

        // 6. Time-Blend Masken oder Fokusmasken
        if isTimeBlend {
            generateTimeBlendMasks(&p)
            progress(tr("Time-Blend Masken berechnet (\(p.layers.count) Zeitebenen)"))
        } else {
            // Fokusmasken aus Schärfegewichten: m_k = w_k / Σ_{j≤k} w_j ergibt mit „Normal“ übereinander
            // genau die gewichtete Fusion Σ w_k·Bild_k – aber jede Maske bleibt einzeln nachmalbar.
            let focusLayers = p.layers.prefix(stackIsBase ? 1 : max(focus.count, 1))
            if focusLayers.count > 1 {
                let cb = ctx.queue.makeCommandBuffer()!
                let sum = ctx.makeTexture(width, height, .r32Float)
                ctx.dispatch(cb, "clear", [sum])
                let measure = ctx.makeTexture(width, height, .r32Float)
                let tmp = ctx.makeTexture(width, height, .r32Float)
                let weight = ctx.makeTexture(width, height, .r32Float)
                // Schärfe leicht glätten, Gewichte danach deutlich glätten (keine Sprenkel, weiche Übergänge).
                let long = Float(max(width, height))
                let s1 = max(1.5, long / 1500), s2 = max(2, long / 800)
                func blur(_ t: MTLTexture, _ sigma: Float) {
                    let r = Int32((sigma * 3).rounded(.up))
                    ctx.dispatch(cb, "blur1", [t, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(r, 1); e.set(sigma, 2) }
                    ctx.dispatch(cb, "blur1", [tmp, t]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(r, 1); e.set(sigma, 2) }
                }
                let floorBoost = baseWeightFloor(aligned[focusLayers.first!.id]!, sigma: s1)
                for (k, l) in focusLayers.enumerated() {
                    let img = aligned[l.id]!
                    focusMeasure(img, into: measure, tmp: tmp, cb)
                    blur(measure, s1)
                    ctx.dispatch(cb, "focusWeightFloor", [measure, img, weight]) {
                        $0.set(SIMD3<Float>(12, 0.01, k == 0 ? floorBoost : 0), 0)
                    }
                    blur(weight, s2)
                    let m = ctx.makeTexture(width, height, .r16Float)
                    ctx.dispatch(cb, "focusMaskStep", [weight, sum, m]) { $0.set(Int32(k == 0 ? 1 : 0), 0) }
                    if k > 0 {
                        masks[l.id] = m
                        p.layers[k].hasMask = true
                    }
                }
                cb.commit(); cb.waitUntilCompleted()
                progress(tr("Fokusmasken berechnet (\(focusLayers.count) Ebenen)"))
            }

            // 7. Belichtungen: Himmelsmaske aus dem Fokus-Ergebnis, nur für eine Belichtung – die hellste, deren Himmel
            //    nicht ausgefressen ist (Z50-Stativreihe: sonst gewann die oberste, am Horizont noch weiße Aufnahme).
            //    Ist die Himmelsmaske leer oder unglaubwürdig, wie früher für alle Belichtungen: helle Bereiche, die mit
            //    dem oberen Rand verbunden sind. Die Helligkeit allein griff auch dunstige Waldhänge am Horizont (graue
            //    Flecken) und hellte bzw. dunkelte über den Grauwert im Vordergrund mit ab.
            //    Alle anderen Ebenen: schwarze Maske.
            if p.layers.count > focusLayers.count {
                var sky: MTLTexture?, connected: MTLTexture?
                var skyLayer: UUID?, skyGate: MTLTexture?
                if !exposures.isEmpty {
                    let partial = renderLayers(p, upTo: focusLayers.count, aligned: aligned)
                    let m = ctx.autoSkyMask(partial)
                    let candidates = p.layers.filter { $0.stack == nil && p.frame($0.frameID)?.role == .exposure }
                    let cb = ctx.queue.makeCommandBuffer()!
                    let lum = ctx.makeTexture(width, height, .r16Float)
                    if let (pick, skyLuma) = skyExposure(candidates, skyMask: m, base: partial, p, aligned: aligned) {
                        ctx.dispatch(cb, "lumaOut", [aligned[pick]!, lum])
                        let gate = ctx.makeTexture(width, height, .r16Float)
                        ctx.dispatch(cb, "highlightMask", [lum, gate]) { e in e.set(SIMD2<Float>(0.3 * skyLuma, 0.5 * skyLuma), 0) }
                        sky = m
                        skyGate = gate
                        skyLayer = pick
                        progress(tr("Himmel aus \(p.frame(p.layers.first { $0.id == pick }!.frameID)!.info.fileName)"))
                    } else {
                        ctx.dispatch(cb, "lumaOut", [partial, lum])
                        let tmp = ctx.makeTexture(width, height, .r16Float)
                        let sigma = max(2, Float(max(width, height)) / 500)
                        let r = Int32((sigma * 3).rounded(.up))
                        ctx.dispatch(cb, "blur1", [lum, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(r, 1); e.set(sigma, 2) }
                        ctx.dispatch(cb, "blur1", [tmp, lum]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(r, 1); e.set(sigma, 2) }
                        let h = ctx.makeTexture(width, height, .r16Float)
                        ctx.dispatch(cb, "highlightMask", [lum, h]) { e in e.set(SIMD2<Float>(0.25, 0.78), 0) }
                        sky = h
                    }
                    cb.commit(); cb.waitUntilCompleted()
                    if skyLayer == nil, let sky { connected = skyConnectivity(sky) }
                }
                let cb = ctx.queue.makeCommandBuffer()!
                for i in p.layers.indices.dropFirst(focusLayers.count) where p.layers[i].element != true {
                    let m = ctx.makeTexture(width, height, .r16Float)
                    if let skyLayer, p.layers[i].id == skyLayer, let sky, let skyGate {
                        let b = cb.makeBlitCommandEncoder()!
                        b.copy(from: skyGate, to: m)
                        b.endEncoding()
                        ctx.dispatch(cb, "maskMultiply", [m, sky], grid: m)
                        p.layers[i].blend = .multiBand
                    } else if skyLayer == nil, p.layers[i].stack == nil, p.frame(p.layers[i].frameID)?.role == .exposure,
                              let sky, let connected {
                        let b = cb.makeBlitCommandEncoder()!
                        b.copy(from: sky, to: m)
                        b.endEncoding()
                        ctx.dispatch(cb, "maskMultiply", [m, connected], grid: m)
                        p.layers[i].blend = .multiBand
                        var adj = MaskAdjust(); adj.feather = 8
                        p.layers[i].maskAdjust = adj
                    } else {
                        ctx.dispatch(cb, "clear", [m])  // schwarze Maske: per Pinsel einblenden
                    }
                    masks[p.layers[i].id] = m
                    p.layers[i].hasMask = true
                }
                cb.commit(); cb.waitUntilCompleted()
            }
        }
        if keepPainted, project.layers.first?.frameID == p.layers.first?.frameID {
            var kept = 0
            for k in p.layers.indices.dropFirst() where p.layers[k].stack == nil {
                // Neue Rolle (z. B. Fokusschritt → Bildelement): die alte Maske passt nicht mehr.
                guard p.frame(p.layers[k].frameID)?.role.isFocusMember != true,
                      p.frame(p.layers[k].frameID)?.role == project.frame(p.layers[k].frameID)?.role,
                      let old = project.layers.first(where: { $0.frameID == p.layers[k].frameID && $0.stack == nil }) else { continue }
                if old.hasMask, let m = oldMasks[old.id], m.width == width, m.height == height {
                    masks[p.layers[k].id] = m
                    p.layers[k].hasMask = true
                    kept += 1
                }
                p.layers[k].opacity = old.opacity
                p.layers[k].blend = old.blend
                p.layers[k].visible = old.visible
                p.layers[k].curves = old.curves
                p.layers[k].maskAdjust = old.maskAdjust
            }
            if kept > 0 { progress(tr("Gemalte Masken übernommen: \(kept)")) }
        }
        for l in p.layers { alignedCache[l.id] = (alignKey(l, p), aligned[l.id]!) }
        // Sterne: Himmel des Bildes darunter als Maske (klassisch liegt die Sternenaufnahme mit Himmelsauswahl oben).
        for l in p.layers where l.stack == nil && p.frame(l.frameID)?.role == .stars {
            try applySkyMask(p, layer: l.id, foreground: false)
            progress(tr("Himmelsmaske für die Sterne: \(p.frame(l.frameID)!.info.fileName)"))
        }
        progress(String(format: tr("Ebenen aufgebaut in %.1f s"), Date().timeIntervalSince(t0)))
        return p
    }

    /// Berechnet die Masken für einen Time-Blend oder Zeitscheiben neu (z. B. bei Winkel-, Weichheits- oder Modusänderung).
    public func generateTimeBlendMasks(_ p: inout Project) {
        withLock {
            let total = p.layers.count
            guard total > 1, width > 0, height > 0 else { return }
            let cb = ctx.queue.makeCommandBuffer()!

            let angleRad = Float(p.timeBlend.angleDegrees * .pi / 180.0)
            let feather = Float(p.timeBlend.feather / 100.0)
            let style: Int32
            switch p.timeBlend.style {
            case .smoothGradient: style = 0
            case .verticalSlices: style = 1
            case .diagonalSlices: style = 2
            case .horizontalSlices: style = 3
            case .radialSlices: style = 4
            }
            let gap = Float(p.timeBlend.gapWidth / Double(max(width, 1)))

            for k in 1..<total {
                let lid = p.layers[k].id
                let m = ctx.makeTexture(width, height, .r16Float)
                let gpu = TimeBlendParamsGPU(angleRad: angleRad,
                                             stepIndex: Int32(k),
                                             totalSteps: Int32(total),
                                             feather: feather,
                                             style: style,
                                             gap: gap)
                ctx.dispatch(cb, "timeBlendMask", [m], grid: m) { $0.set(gpu, 0) }
                masks[lid] = m
                p.layers[k].hasMask = true
            }
            cb.commit()
            cb.waitUntilCompleted()
        }
    }

    /// Schärfemaß für die Fokusmasken: |Laplace| der leicht geglätteten Helligkeit (σ = 1 px, siehe `sqrtLuma`).
    /// `tmp` einkanalig in Bildgröße.
    func focusMeasure(_ img: MTLTexture, into out: MTLTexture, tmp: MTLTexture, _ cb: MTLCommandBuffer) {
        let lum = ctx.makeTexture(img.width, img.height, .r32Float)
        ctx.dispatch(cb, "sqrtLuma", [img, lum])
        ctx.dispatch(cb, "blur1", [lum, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(Int32(3), 1); e.set(Float(1), 2) }
        ctx.dispatch(cb, "blur1", [tmp, lum]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(Int32(3), 1); e.set(Float(1), 2) }
        ctx.dispatch(cb, "laplaceAbs", [lum, out])
    }

    /// Grundgewicht der Basis für die Fokusmasken. In Flächen ohne Zeichnung (unscharfer Hintergrund, glatter
    /// Himmel) misst jede Aufnahme nur Rauschen; dort bleibt die Basis, statt die Aufnahmen zufällig zu mischen
    /// (sichtbar als graues Muster in den Masken und als Doppelkanten).
    func baseWeightFloor(_ img: MTLTexture, sigma: Float) -> Float {
        let cb = ctx.queue.makeCommandBuffer()!
        let m = ctx.makeTexture(img.width, img.height, .r32Float)
        let tmp = ctx.makeTexture(img.width, img.height, .r32Float)
        let shared = ctx.makeTexture(img.width, img.height, .r32Float, storage: .shared)
        focusMeasure(img, into: m, tmp: tmp, cb)
        let r = Int32((sigma * 3).rounded(.up))
        ctx.dispatch(cb, "blur1", [m, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(r, 1); e.set(sigma, 2) }
        ctx.dispatch(cb, "blur1", [tmp, m]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(r, 1); e.set(sigma, 2) }
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: m, to: shared)
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        let all = ctx.readFloats(shared)
        var v = stride(from: 0, to: all.count, by: 7).map { all[$0].x }
        guard !v.isEmpty else { return 0 }
        v.sort()
        // Rauschgrund: das 10. Perzentil (glatte Flächen gibt es in fast jedem Bild). Bis zum Dreifachen davon
        // ist eine Fläche „ohne Zeichnung“; dort hat die Basis das zwanzigfache Gewicht.
        let t = 3 * v[v.count / 10]
        return 20 * pow((t + 0.01) * 20, 12)
    }

    /// Belichtung für den Himmel: die hellste (kleinster EV), in deren Himmel höchstens 0,5 % ausgefressen sind,
    /// sonst die dunkelste, mit dem Median der Himmelshelligkeit (Gamma 2,2). nil, wenn die Himmelsmaske kaum
    /// Himmel enthält (unter 2 % des Bildes) oder unglaubwürdig ist: In der oberen Bildhälfte ist der „Boden“
    /// der Basis heller als der Himmel (Sonnenaufgang: das orange Glühen hielt die Erkennung für Boden).
    func skyExposure(_ layers: [Layer], skyMask: MTLTexture, base: MTLTexture, _ p: Project,
                     aligned: [UUID: MTLTexture]) -> (UUID, Float)? {
        guard !layers.isEmpty else { return nil }
        let side = 256
        let sky = ctx.readSmall(skyMask, maxSide: side)
        let isSky = sky.data.map { $0.x > 0.5 }
        let skyCount = isSky.filter { $0 }.count
        guard Double(skyCount) >= 0.02 * Double(isSky.count) else { return nil }
        func luma(_ c: SIMD4<Float>) -> Float { max(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z, 0) }
        let b = ctx.readSmall(base, maxSide: side)
        guard b.data.count == isSky.count else { return nil }
        var sum: (sky: Float, nSky: Float, gnd: Float, nGnd: Float) = (0, 0, 0, 0)
        for k in 0..<(b.w * b.h / 2) {
            if isSky[k] { sum.sky += luma(b.data[k]); sum.nSky += 1 } else { sum.gnd += luma(b.data[k]); sum.nGnd += 1 }
        }
        if sum.nSky > 0, sum.nGnd > 0, sum.gnd / sum.nGnd > sum.sky / sum.nSky { return nil }
        let ev = { (l: Layer) in p.frame(l.frameID)?.info.exposureValue ?? 0 }
        let byBrightness = layers.sorted { ev($0) < ev($1) }
        let imgs = byBrightness.map { l in aligned[l.id].map { ctx.readSmall($0, maxSide: side).data } ?? [] }
        // Entwickelt wird linear mit Spielraum über 1; Weiß = höchste Helligkeit aller Himmelsaufnahmen (gleiche
        // Kamera). Helligkeit statt Kanal: Nach dem Weißabgleich enden die Kanäle bei verschiedenen Werten.
        let white = imgs.joined().map(luma).max() ?? 1
        var result: (UUID, Float)?
        for (l, img) in zip(byBrightness, imgs) where img.count == isSky.count {
            var clipped = 0
            var lum: [Float] = []
            for (k, s) in isSky.enumerated() where s {
                let y = luma(img[k])
                if y >= 0.98 * white { clipped += 1 }
                lum.append(pow(y, 1 / 2.2))
            }
            lum.sort()
            result = (l.id, lum[lum.count / 2])
            if Double(clipped) <= 0.005 * Double(skyCount) { break }
        }
        return result
    }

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
        } else if let w = l.localWarp, let field = fieldTexture(w) {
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
        h.combine(try? JSONEncoder().encode(f.adjustments))
        h.combine(Developer.frameLayerKey?(f) ?? 0)
    }

    func alignKey(_ l: Layer, _ p: Project) -> Int {
        var h = Hasher()
        h.combine(l.matrix); h.combine(l.nudge)
        if let man = l.manual { h.combine(try? JSONEncoder().encode(man)) }
        h.combine(l.id == p.layers.first?.id)
        h.combine(l.cutout)
        if let c = cutouts[l.id] { h.combine(ObjectIdentifier(c)) }
        if let w = l.localWarp { h.combine(w.dx); h.combine(w.dy); h.combine(w.cols) }
        let ids = l.stack.map { s in s.members.filter(\.included).map(\.frameID) } ?? [l.frameID]
        for id in ids {
            if let f = p.frame(id) { h.combine(f.adjust.exposure); h.combine(f.adjust.shadows); h.combine(f.adjust.highlights); combineLayers(&h, f) }
        }
        if let s = l.stack { h.combine(try? JSONEncoder().encode(s)) }
        if let pn = l.pano { h.combine(try? JSONEncoder().encode(pn)) }
        if let pn = l.pano { for m in pn.members { if let f = p.frame(m.frameID) { h.combine(f.adjust.exposure); h.combine(f.adjust.shadows); h.combine(f.adjust.highlights); combineLayers(&h, f) } } }
        h.combine(try? JSONEncoder().encode(p.develop))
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
        let m = mask != nil && l.hasMask && !isBase ? effectiveMask(cb, mask!, l.maskAdjust) : nil
        let params = BlendParamsGPU(opacity: Float(isBase ? 1 : l.opacity),
                                    mode: isBase ? 0 : l.blend.gpu,
                                    hasMask: m != nil ? 1 : 0)
        let src = curvedTexture(cb, tex, l)
        if !isBase && l.blend == .multiBand {
            multiBandBlend(cb, acc: acc, src: src, mask: m, params: params)
            return
        }
        ctx.dispatch(cb, "layerBlend", [acc, src, m ?? src], grid: acc) { $0.set(params, 0) }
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
        let blit = cb.makeBlitCommandEncoder()!
        blit.copy(from: out, to: acc)
        blit.endEncoding()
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
        // Flächenanteil nur neu berechnen, wenn sich Ausrichtung oder Sichtbarkeit geändert haben.
        let key = mats.description
        if coverageCache?.key != key {
            let n = 256
            let valid = validGrid(p, n: n)
            coverageCache = (key, Double(valid.filter { $0 }.count) / Double(n * n))
        }
        let covered = coverageCache?.covered ?? 1
        guard covered < 1, !mats.isEmpty else { return (tex, 1) }
        let out = ctx.makeTexture(tex.width, tex.height, tex.pixelFormat)
        let cb = ctx.queue.makeCommandBuffer()!
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: tex, to: out)
        b.endEncoding()
        ctx.dispatch(cb, "dimUncovered", [out], grid: out) { e in
            var m = mats
            e.setBytes(&m, length: MemoryLayout<simd_float3x3>.stride * m.count, index: 0)
            e.set(Int32(m.count), 1)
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
