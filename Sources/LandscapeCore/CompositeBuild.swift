import CoreGraphics
import Foundation
import Metal
import simd

// Aufbau einer Variante: Bezug wählen, entwickeln, ausrichten, Fokusreihe ordnen, Ebenen anordnen, Handarbeit
// übernehmen, freistellen, ausgerichtete Kopien rechnen und Masken berechnen.

/// Ergebnis des Anordnens: unterste Aufnahme und wie viele Ebenen von unten zur Fokusreihe zählen.
private struct LayerPlan {
    var base: Frame
    var stackIsBase: Bool
    var focusCount: Int
}

/// Himmelsmaske für die Belichtungen über der Fokusreihe.
private struct ExposureSky {
    var sky: MTLTexture?
    /// Ohne passende Belichtung: nur die mit dem oberen Rand verbundenen hellen Bereiche.
    var connected: MTLTexture?
    /// Die eine Belichtung, aus der der Himmel kommt, mit ihrem Helligkeitstor.
    var layer: UUID?
    var gate: MTLTexture?
}

extension CompositeEngine {

    // MARK: Aufbauen

    /// Richtet aus, sortiert die Fokusreihe nach Bildwinkel und berechnet Masken. Liefert das
    /// geänderte Projekt (Rollen, Ebenen); die Masken liegen danach in `masks`. Hält die Sperre nicht (dauert lange):
    /// Der Aufrufer sorgt dafür, dass solange nichts anderes auf die Engine zugreift.
    /// `keepPainted`: gemalte Masken und Ebeneneinstellungen der Ebenen übernehmen, die es schon gab (außer
    /// Fokusmasken, die von allen Fokusebenen abhängen) – beim Hinzufügen oder Weglassen von Aufnahmen.
    public func build(_ project: Project, keepPainted: Bool = false, progress: (String) -> Void = { _ in }) throws -> Project {
        var p = project
        let used = p.frames.filter { $0.role != .unused }
        let ref = try referenceFrame(used)
        let raw = p.develop.rawParams
        let t0 = Date()
        let panoFrames = used.filter { $0.role == .pano }
        if panoFrames.count >= 2 { return try buildPano(p, panoFrames, progress: progress) }
        let starFrames = used.filter { $0.role == .stars }
        if starFrames.count >= 2 { return try buildNight(p, stars: starFrames, progress: progress) }

        // 1. Entwickeln
        var (dev, small) = try developFrames(used, ref: ref, p, progress: progress)
        // 2. Ausrichten auf die vorläufige Referenz
        var norm = alignFrames(used, to: ref, textures: dev, small: small, progress: progress)
        // 3. Fokusreihe ordnen
        let (newBase, focus) = orderFocusSeries(&p, used, ref: ref, matrices: &norm, textures: dev, progress: progress)
        // 4. Ebenen anordnen, Handarbeit übernehmen
        let plan = arrangeLayers(&p, used, base: newBase, focus: focus, matrices: norm)
        keepManualAlignment(&p, from: project, progress: progress)
        keepMeshWarp(&p, from: project, progress: progress)
        width = dev[plan.base.id]!.width; height = dev[plan.base.id]!.height
        let bd = try image(for: plan.base, raw)
        fullBaseWidth = Double(bd.width) / Double(bd.scale)
        maskSize = (width, height)
        let oldMasks = masks
        masks = [:]
        alignedCache = [:]
        let oldCutouts = cutouts
        cutouts = [:]
        try cutOutElements(&p, from: project, old: oldCutouts, textures: dev, progress: progress)

        // 5. Ausgerichtete Arbeitskopien
        let aligned = try alignedCopies(p, textures: dev, progress: progress)
        // Für die Anzeige die unverzerrte Basis wie `alignedTexture`: `warp` lässt sie am Rand (2 px) durchscheinend.
        let plainBase = p.layers.first.flatMap { l in
            l.stack == nil && l.matrix == Layer.identity && l.nudge == [0, 0] ? dev[l.frameID].map { (l.id, $0) } : nil
        }
        dev = [:]

        // 6. Time-Blend Masken oder Fokusmasken, 7. Belichtungen
        if used.contains(where: { $0.role == .timeBlend }) {
            generateTimeBlendMasks(&p)
            progress(tr("Time-Blend Masken berechnet (\(p.layers.count) Zeitebenen)"))
        } else {
            let focusCount = p.layers.prefix(plan.focusCount).count
            if focusCount > 1 { buildFocusMasks(&p, count: focusCount, aligned: aligned, progress: progress) }
            if p.layers.count > focusCount {
                let sky = used.contains(where: { $0.role == .exposure })
                    ? findExposureSky(p, focusCount: focusCount, aligned: aligned, progress: progress) : ExposureSky()
                buildUpperMasks(&p, focusCount: focusCount, sky: sky)
            }
        }
        if keepPainted, project.layers.first?.frameID == p.layers.first?.frameID {
            keepPaintedLayers(&p, from: project, masks: oldMasks, progress: progress)
        }
        for l in p.layers { alignedCache[l.id] = (alignKey(l, p), aligned[l.id]!) }
        if let (id, tex) = plainBase, let l = p.layers.first, l.id == id { alignedCache[id] = (alignKey(l, p), tex) }
        // Sterne: Himmel des Bildes darunter als Maske (klassisch liegt die Sternenaufnahme mit Himmelsauswahl oben).
        for l in p.layers where l.stack == nil && p.frame(l.frameID)?.role == .stars {
            try applySkyMask(p, layer: l.id, foreground: false)
            progress(tr("Himmelsmaske für die Sterne: \(p.frame(l.frameID)!.info.fileName)"))
        }
        progress(String(format: tr("Ebenen aufgebaut in %.1f s"), Date().timeIntervalSince(t0)))
        return p
    }

    /// Die Aufnahme, auf die zunächst ausgerichtet wird.
    private func referenceFrame(_ used: [Frame]) throws -> Frame {
        // Ohne Basis bei einer Belichtungsreihe im Stapel (HDR): die mittlere Belichtung als Bezug. Die erste
        // Aufnahme war aus der Hand oft anders ausgerichtet, und das Ergebnis bekam ihren Ausschnitt.
        let evs = used.compactMap(\.info.exposureValue)
        let hdrSeries = used.count >= 2 && used.allSatisfy { $0.role == .stack } && evs.count == used.count
            && (evs.max()! - evs.min()!) > 0.6
        let middle = hdrSeries ? used.sorted { $0.info.exposureValue! < $1.info.exposureValue! }[used.count / 2] : nil
        guard let ref = used.first(where: { $0.role == .base }) ?? middle ?? used.first else {
            throw LPError.message(tr("Keine Aufnahmen in der Variante"))
        }
        return ref
    }

    /// Entwickelt jede Aufnahme und dazu eine kleine Kopie für Vision (bei Belichtungsreihen Helligkeit an die
    /// Referenz angeglichen).
    private func developFrames(_ used: [Frame], ref: Frame, _ p: Project, progress: (String) -> Void)
        throws -> (textures: [UUID: MTLTexture], small: [UUID: CGImage]) {
        let raw = p.develop.rawParams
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
        return (dev, small)
    }

    /// Ausrichtung jeder Aufnahme auf die Referenz (normierte Koordinaten).
    private func alignFrames(_ used: [Frame], to ref: Frame, textures: [UUID: MTLTexture], small: [UUID: CGImage],
                             progress: (String) -> Void) -> [UUID: simd_float3x3] {
        var norm: [UUID: simd_float3x3] = [ref.id: matrix_identity_float3x3]
        let refSize = (textures[ref.id]!.width, textures[ref.id]!.height)
        // Bildelemente einer Montage zeigen etwas anderes: nicht ausrichten, sie werden frei platziert.
        for f in used where f.id != ref.id && f.role != .element {
            guard let a = small[ref.id], let b = small[f.id] else { continue }
            let t = textures[f.id]!
            norm[f.id] = alignFrame(f, reference: a, floating: b, refSize: refSize, size: (t.width, t.height), progress: progress)
        }
        return norm
    }

    private func alignFrame(_ f: Frame, reference a: CGImage, floating b: CGImage, refSize: (Int, Int), size: (Int, Int),
                            progress: (String) -> Void) -> simd_float3x3 {
        let (rw, rh) = refSize
        do {
            let v = try Aligner.visionWarp(reference: a, floating: b)
            let px = Aligner.fullResMatrix(v, small: (a.width, a.height), full: (rw, rh))
            let m = Self.normalize(px, from: (rw, rh), to: size)
            progress(tr("Ausgerichtet: \(f.info.fileName)"))
            return m
        } catch {
            // Vision gibt bei großem Versatz (Reihe aus der Hand) und sehr verschiedenen Belichtungen auf:
            // dann über Merkmalspunkte, die auch sagen, ob das Ergebnis trägt.
            let long = Double(max(f.info.width, f.info.height, 1))
            let focal = (f.info.focalPixelsLongSide ?? long * 0.8) * Double(max(a.width, a.height)) / long
            let ga = Aligner.gray(a).map { Float($0) / 255 }, gb = Aligner.gray(b).map { Float($0) / 255 }
            if let (h, n) = PanoramaAligner.pairHomography(GrayImage(w: a.width, h: a.height, v: ga),
                                                           GrayImage(w: b.width, h: b.height, v: gb), focalGuess: Float(focal)) {
                let s = simd_float3x3(diagonal: SIMD3(Float(rw) / Float(a.width), Float(rh) / Float(a.height), 1))
                let m = Self.normalize(s * h * s.inverse, from: (rw, rh), to: size)
                progress(tr("Ausgerichtet über \(n) Merkmalspunkte: \(f.info.fileName)"))
                return m
            }
            progress(tr("Ausrichten fehlgeschlagen: \(f.info.fileName) – bleibt unausgerichtet"))
            return matrix_identity_float3x3
        }
    }

    /// Größter Bildwinkel = kleinster Maßstab Basis→Aufnahme kommt nach unten. Setzt die Rollen Basis/Fokus,
    /// bezieht alle Matrizen auf die neue Basis und platziert die Bildelemente.
    private func orderFocusSeries(_ p: inout Project, _ used: [Frame], ref: Frame, matrices norm: inout [UUID: simd_float3x3],
                                  textures: [UUID: MTLTexture], progress: (String) -> Void) -> (base: Frame, focus: [Frame]) {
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
        if let b = textures[newBase.id] {
            for f in used where f.role == .element {
                let t = textures[f.id]!
                norm[f.id] = Self.elementPlacement(base: (b.width, b.height), element: (t.width, t.height))
            }
        }
        for i in p.frames.indices where p.frames[i].role.isFocusMember {
            p.frames[i].role = p.frames[i].id == newBase.id ? .base : .focus
        }
        if newBase.id != ref.id {
            progress(tr("Basis gewechselt (größter Bildwinkel): \(newBase.info.fileName)"))
        }
        return (newBase, focus)
    }

    private func makeLayer(_ f: Frame, _ norm: [UUID: simd_float3x3]) -> Layer {
        var l = Layer(frameID: f.id)
        l.homography = norm[f.id]!
        return l
    }

    /// Ebenen von unten nach oben: Fokusreihe bzw. Basis, Stapel, Wasser/Wellen, Belichtungen (Himmel),
    /// Sonnenstern und Sterne. Klassisch liegen die dunklen Himmelsbelichtungen oben.
    /// Bei Time-Blend / Zeitscheiben: alle Aufnahmen chronologisch von Tag nach Nacht.
    private func arrangeLayers(_ p: inout Project, _ used: [Frame], base: Frame, focus: [Frame],
                               matrices norm: [UUID: simd_float3x3]) -> LayerPlan {
        let stackFrames = used.filter { $0.role == .stack }
        let stackIsBase = focus.isEmpty && base.role == .stack && stackFrames.count >= 2
        var plan = LayerPlan(base: base, stackIsBase: stackIsBase, focusCount: stackIsBase ? 1 : max(focus.count, 1))
        let timeBlendFrames = used.filter { $0.role == .timeBlend }
        if !timeBlendFrames.isEmpty {
            let allTime = chronological([base] + timeBlendFrames, reversed: p.timeBlend.reverseOrder)
            plan.base = allTime.first!
            p.layers = allTime.map { makeLayer($0, norm) }
        } else {
            let exposures = used.filter { $0.role == .exposure }
            let moments = used.filter { $0.role == .water || $0.role == .wave || (stackFrames.count < 2 && $0.role == .stack) }
            let tops = used.filter { $0.role == .sunstar || $0.role == .stars }
            var stacked: Layer?
            if stackFrames.count >= 2 {
                let members = (stackIsBase ? [base] + stackFrames.filter { $0.id != base.id } : stackFrames)
                stacked = stackLayer(members, norm)
            }
            let bottom = stackIsBase ? [stacked!] : (focus.isEmpty ? [base] : focus).map { makeLayer($0, norm) }
            p.layers = bottom + (stackIsBase ? [] : [stacked].compactMap { $0 }) + moments.map { makeLayer($0, norm) }
                + exposures.map { makeLayer($0, norm) } + tops.map { makeLayer($0, norm) }
        }
        // Bildelemente ganz oben, gleich zum Platzieren (Handlage) und freigestellt.
        for f in used where f.role == .element {
            var l = makeLayer(f, norm)
            l.element = true
            l.cutout = true
            l.manual = ManualAlign()
            p.layers.append(l)
        }
        return plan
    }

    private func chronological(_ frames: [Frame], reversed: Bool) -> [Frame] {
        var sorted = frames.sorted {
            switch ($0.info.date, $1.info.date) {
            case let (a?, b?) where a != b: return a < b
            default: return $0.info.fileName.localizedStandardCompare($1.info.fileName) == .orderedAscending
            }
        }
        if reversed { sorted.reverse() }
        return sorted
    }

    private func stackLayer(_ members: [Frame], _ norm: [UUID: simd_float3x3]) -> Layer {
        var l = Layer(frameID: members[0].id)
        l.stack = LayerStack(members: members.map { f in
            var m = StackMember(frameID: f.id)
            m.matrix = makeLayer(f, norm).matrix
            return m
        })
        // Unterschiedliche Belichtungen im Stapel: HDR statt Mittelwert vorschlagen.
        let evs = members.compactMap(\.info.exposureValue)
        if let lo = evs.min(), let hi = evs.max(), hi - lo > 0.6 { l.stack?.mode = .hdr }
        return l
    }

    // MARK: Handarbeit übernehmen

    /// Manuell ausgerichtete Ebenen behalten ihre Lage, solange die Basis dieselbe Aufnahme ist (die Matrix
    /// bezieht sich auf sie). Wechselt die Basis, gilt wieder die Automatik.
    private func keepManualAlignment(_ p: inout Project, from project: Project, progress: (String) -> Void) {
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
    }

    /// Das Gitter ist Handarbeit: Es überlebt den Neuaufbau auch bei Automatik, solange die Basis dieselbe ist.
    private func keepMeshWarp(_ p: inout Project, from project: Project, progress: (String) -> Void) {
        if project.layers.first?.frameID == p.layers.first?.frameID {
            var kept = 0
            for k in p.layers.indices.dropFirst() {
                guard let old = project.layers.first(where: {
                    $0.frameID == p.layers[k].frameID && ($0.stack == nil) == (p.layers[k].stack == nil) && $0.meshWarp != nil
                }) else { continue }
                p.layers[k].meshWarp = old.meshWarp
                kept += 1
            }
            if kept > 0 { progress(kept == 1 ? tr("Verformung von Hand beibehalten: 1 Ebene") : tr("Verformung von Hand beibehalten: \(kept) Ebenen")) }
        } else if project.layers.contains(where: { $0.meshWarp != nil }) {
            progress(tr("Basis gewechselt – Verformung von Hand verworfen"))
        }
    }

    /// Gemalte Masken und Ebeneneinstellungen der Ebenen, die es vor dem Neuaufbau schon gab.
    private func keepPaintedLayers(_ p: inout Project, from project: Project, masks oldMasks: [UUID: MTLTexture],
                                   progress: (String) -> Void) {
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
            p.layers[k].curveBelow = old.curveBelow
            p.layers[k].curveRange = old.curveRange
            p.layers[k].blendIf = old.blendIf
            p.layers[k].maskAdjust = old.maskAdjust
        }
        // Eine Kurve „diese und alle darunter“ liegt typischerweise auf der obersten Fokusebene: ebenfalls behalten.
        for k in p.layers.indices where p.layers[k].stack == nil {
            guard let old = project.layers.first(where: { $0.frameID == p.layers[k].frameID && $0.stack == nil }),
                  old.curveBelow == true else { continue }
            p.layers[k].curves = old.curves
            p.layers[k].curveBelow = true
            p.layers[k].curveRange = old.curveRange
        }
        if kept > 0 { progress(tr("Gemalte Masken übernommen: \(kept)")) }
    }

    // MARK: Freistellen, ausgerichtete Kopien

    /// Freistellung der Bildelemente: von einem früheren Aufbau übernehmen, sonst per Vision.
    private func cutOutElements(_ p: inout Project, from project: Project, old oldCutouts: [UUID: MTLTexture],
                                textures: [UUID: MTLTexture], progress: (String) -> Void) throws {
        for l in p.layers where l.element == true {
            if let old = project.layers.first(where: { $0.frameID == l.frameID && $0.element == true }) {
                if old.cutout == false { p.layers[p.layers.firstIndex { $0.id == l.id }!].cutout = false; continue }
                if let c = oldCutouts[old.id] { cutouts[l.id] = c; continue }
            }
            if let m = try subjectCutout(textures[l.frameID]!) {
                cutouts[l.id] = m
                progress(tr("Motiv freigestellt: \(p.frame(l.frameID)!.info.fileName)"))
            } else {
                progress(tr("Kein Motiv erkannt: \(p.frame(l.frameID)!.info.fileName) – mit der Maske freilegen"))
            }
        }
    }

    /// Ausgerichtete Arbeitskopie je Ebene (Stapel: zusammengerechnet).
    private func alignedCopies(_ p: Project, textures: [UUID: MTLTexture], progress: (String) -> Void) throws -> [UUID: MTLTexture] {
        let raw = p.develop.rawParams
        var aligned: [UUID: MTLTexture] = [:]
        for (k, l) in p.layers.enumerated() {
            if let s = l.stack {
                progress(tr("Stapel: \(s.members.count) Aufnahmen …"))
                aligned[l.id] = try stackTexture(l, s, p, isBase: k == 0) { try image(for: $0, raw) }
            } else {
                aligned[l.id] = warp(textures[l.frameID]!, l)
            }
        }
        return aligned
    }

    // MARK: Masken

    /// Fokusmasken aus Schärfegewichten: m_k = w_k / Σ_{j≤k} w_j ergibt mit „Normal“ übereinander genau die
    /// gewichtete Fusion Σ w_k·Bild_k – aber jede Maske bleibt einzeln nachmalbar.
    private func buildFocusMasks(_ p: inout Project, count: Int, aligned: [UUID: MTLTexture], progress: (String) -> Void) {
        let focusLayers = p.layers.prefix(count)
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
            ctx.blur(cb, t, tmp: tmp, radius: Int32((sigma * 3).rounded(.up)), sigma: sigma)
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
        progress(tr("Fokusmasken berechnet (\(count) Ebenen)"))
    }

    /// Himmelsmaske aus dem Fokus-Ergebnis, nur für eine Belichtung – die hellste, deren Himmel nicht ausgefressen
    /// ist (Stativreihe: sonst gewann die oberste, am Horizont noch weiße Aufnahme). Ist die Himmelsmaske leer
    /// oder unglaubwürdig, wie früher für alle Belichtungen: helle Bereiche, die mit dem oberen Rand verbunden sind.
    /// Die Helligkeit allein griff auch dunstige Waldhänge am Horizont (graue Flecken) und hellte bzw. dunkelte über
    /// den Grauwert im Vordergrund mit ab.
    private func findExposureSky(_ p: Project, focusCount: Int, aligned: [UUID: MTLTexture],
                                 progress: (String) -> Void) -> ExposureSky {
        var found = ExposureSky()
        let partial = renderLayers(p, upTo: focusCount, aligned: aligned)
        let m = ctx.autoSkyMask(partial, process: p.develop.process ?? 1)
        let candidates = p.layers.filter { $0.stack == nil && p.frame($0.frameID)?.role == .exposure }
        let cb = ctx.queue.makeCommandBuffer()!
        let lum = ctx.makeTexture(width, height, .r16Float)
        if let (pick, skyLuma) = skyExposure(candidates, skyMask: m, base: partial, p, aligned: aligned) {
            ctx.dispatch(cb, "lumaOut", [aligned[pick]!, lum])
            let gate = ctx.makeTexture(width, height, .r16Float)
            ctx.dispatch(cb, "highlightMask", [lum, gate]) { e in e.set(SIMD2<Float>(0.3 * skyLuma, 0.5 * skyLuma), 0) }
            found.sky = m
            found.gate = gate
            found.layer = pick
            progress(tr("Himmel aus \(p.frame(p.layers.first { $0.id == pick }!.frameID)!.info.fileName)"))
        } else {
            found.sky = brightAreas(partial, lum: lum, cb)
        }
        cb.commit(); cb.waitUntilCompleted()
        if found.layer == nil, let sky = found.sky { found.connected = skyConnectivity(sky) }
        return found
    }

    /// Helle Bereiche der weichgezeichneten Helligkeit (`lum` nimmt sie auf).
    private func brightAreas(_ img: MTLTexture, lum: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        ctx.dispatch(cb, "lumaOut", [img, lum])
        let tmp = ctx.makeTexture(width, height, .r16Float)
        let sigma = max(2, Float(max(width, height)) / 500)
        ctx.blur(cb, lum, tmp: tmp, radius: Int32((sigma * 3).rounded(.up)), sigma: sigma)
        let h = ctx.makeTexture(width, height, .r16Float)
        ctx.dispatch(cb, "highlightMask", [lum, h]) { e in e.set(SIMD2<Float>(0.25, 0.78), 0) }
        return h
    }

    /// Masken aller Ebenen über der Fokusreihe: Belichtungen nach dem Himmel, alle anderen schwarz.
    private func buildUpperMasks(_ p: inout Project, focusCount: Int, sky found: ExposureSky) {
        let cb = ctx.queue.makeCommandBuffer()!
        for i in p.layers.indices.dropFirst(focusCount) where p.layers[i].element != true {
            let m = ctx.makeTexture(width, height, .r16Float)
            if let skyLayer = found.layer, p.layers[i].id == skyLayer, let sky = found.sky, let skyGate = found.gate {
                ctx.encodeCopy(cb, skyGate, to: m)
                ctx.dispatch(cb, "maskMultiply", [m, sky], grid: m)
                p.layers[i].blend = .multiBand
            } else if found.layer == nil, p.layers[i].stack == nil, p.frame(p.layers[i].frameID)?.role == .exposure,
                      let sky = found.sky, let connected = found.connected {
                ctx.encodeCopy(cb, sky, to: m)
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
        ctx.blur(cb, lum, tmp: tmp, radius: 3, sigma: 1)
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
        ctx.blur(cb, m, tmp: tmp, radius: r, sigma: sigma)
        ctx.encodeCopy(cb, m, to: shared)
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
}
