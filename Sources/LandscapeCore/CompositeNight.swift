import Foundation
import Metal
import simd

// Milchstraße als Variante: Vordergrund und Himmel als zwei Ebenen (Verfahren: siehe NightSky.swift).

/// Die mittlere Sternaufnahme, auf die alle anderen bezogen werden.
private struct NightReference {
    let frame: Frame
    let texture: MTLTexture
    let night: (mask: MTLTexture, grid: StarSkyGrid, luma: LumaPlane, stars: [Star])
    /// Himmelsmaske der Aufnahme.
    let starMask: MTLTexture
    /// Sterne sicher im Himmel.
    let stars: [Star]
    /// Horizont sicher genug, um Aufnahmen darüber abzugleichen.
    var reliable: Bool { night.grid.contrast >= 4 && night.grid.groundColumns >= 0.5 }
}

extension CompositeEngine {

    // MARK: Milchstraße

    /// Vordergrund unten (angeleuchtete Aufnahme oder ungerichteter Mittelwert), Himmel oben als Stapel, auf die
    /// Sterne ausgerichtet, mit Himmelsmaske aus der Sterndichte.
    func buildNight(_ project: Project, stars allStars: [Frame], progress: (String) -> Void) throws -> Project {
        var p = project
        let t0 = Date()
        // 0. Angeleuchteter Vordergrund?
        var starFrames = allStars
        if !p.frames.contains(where: { $0.role == .base }) && starFrames.count >= 3 {
            try takeLitForeground(&p, &starFrames, progress: progress)
        }
        guard starFrames.count >= 2 else { throw LPError.message(tr("Milchstraße: mindestens zwei Sternaufnahmen nötig")) }
        let ordered = starFrames.sorted { ($0.info.date ?? .distantPast, $0.info.fileName) < ($1.info.date ?? .distantPast, $1.info.fileName) }
        let r = ordered.count / 2
        // 1. Himmelsmaske und Sterne der Referenz (mittlere Aufnahme: kleinste Drehung zu allen anderen)
        let ref = try nightReference(ordered[r], p, progress: progress)
        // 2. Jede Aufnahme über die Sterne ausrichten
        let (norm, failed) = try alignStars(ordered, around: r, to: ref, p, progress: progress)

        // 3. Ebenen: Vordergrund, darüber der Himmel
        let used = p.frames.filter { $0.role != .unused }
        let lit = used.filter { $0.role == .base }
        let ground = groundLayer(lit: lit.first, stacked: used.filter { $0.role == .stack }, ordered: ordered)
        var layerMask = ref.starMask
        var toRef = matrix_identity_float3x3
        if let b = lit.first, isOtherMoment(b, than: ref.frame) {
            (toRef, layerMask) = try alignForeground(b, to: ref, p, progress: progress)
        }
        var sky = skyStackLayer(ref.frame, ordered, matrices: norm, toRef: toRef, failed: failed)
        if layerMask !== ref.starMask, let b = lit.first {
            // Andere Aufnahmezeit: Im weichen Maskenrand scheint sonst die dunkle Silhouette der Nachtaufnahme als
            // Saum durch (klassisch: Maske verkleinern). Nachjustierbar unter „Maske verfeinern“.
            var adj = MaskAdjust()
            adj.choke = (Double(max(b.info.width, b.info.height)) / 4000).rounded()
            sky.maskAdjust = adj
        }
        p.layers = [ground, sky]
        try renderNightLayers(p, ground: ground, sky: sky.id, skyMask: layerMask, progress: progress)
        progress(String(format: tr("Milchstraße aufgebaut in %.1f s"), Date().timeIntervalSince(t0)))
        return p
    }

    private func developFrame(_ f: Frame, _ p: Project) throws -> MTLTexture {
        let d = try image(for: f, p.develop.rawParams)
        let cb = ctx.queue.makeCommandBuffer()!
        let t = developer.develop(d, p.develop, frame: f, cb)
        cb.commit(); cb.waitUntilCompleted()
        return t
    }

    /// Angeleuchteter Vordergrund: unten viel heller als bei den anderen, der Himmel kaum. Wird zur Basis.
    private func takeLitForeground(_ p: inout Project, _ starFrames: inout [Frame], progress: (String) -> Void) throws {
        let parts = try starFrames.map { f -> (top: Float, bottom: Float) in
            let s = ctx.readSmall(try developFrame(f, p), maxSide: 256)
            func mean(_ rows: Range<Int>) -> Float {
                var sum: Float = 0
                for y in rows { for x in 0..<s.w { let c = s.data[y * s.w + x]; sum += 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z } }
                return sum / Float(max(1, rows.count * s.w))
            }
            return (mean(0..<(s.h * 2 / 5)), mean((s.h * 4 / 5)..<s.h))
        }
        let medBottom = parts.map(\.bottom).sorted()[parts.count / 2], medTop = parts.map(\.top).sorted()[parts.count / 2]
        if let k = parts.indices.max(by: { parts[$0].bottom < parts[$1].bottom }),
           parts[k].bottom > 3 * max(medBottom, 1e-5), parts[k].top < 1.6 * max(medTop, 1e-5),
           let i = p.frames.firstIndex(where: { $0.id == starFrames[k].id }) {
            p.frames[i].role = .base
            progress(tr("Angeleuchteter Vordergrund erkannt: \(starFrames[k].info.fileName)"))
            starFrames.remove(at: k)
        }
    }

    private func nightReference(_ f: Frame, _ p: Project, progress: (String) -> Void) throws -> NightReference {
        let texture = try developFrame(f, p)
        let process = p.develop.process ?? 1
        let night = ctx.nightSkyMask(texture)
        // Sterne und Raster zum Ausrichten kommen aus der Sterndichte; die Maske selbst ab Rechenart 3 aus `skyMask2`.
        let starMask = process >= 3 ? ctx.skyMask2(texture, process: process) : night.mask
        nightMasks[f.id] = starMask
        let stars = night.stars.filter { night.grid.isSureSky($0.x, $0.y) }
        progress(tr("Himmel erkannt: \(stars.count) Sterne in \(f.info.fileName)"))
        return NightReference(frame: f, texture: texture, night: night, starMask: starMask, stars: stars)
    }

    /// Richtet von der Referenz (Stelle `r`) nach außen aus, Startwert ist jeweils die Nachbaraufnahme.
    private func alignStars(_ ordered: [Frame], around r: Int, to ref: NightReference, _ p: Project,
                            progress: (String) -> Void) throws -> (matrices: [UUID: simd_float3x3], failed: Set<UUID>) {
        var norm: [UUID: simd_float3x3] = [ref.frame.id: matrix_identity_float3x3]
        var failed = Set<UUID>()
        let size = (ref.night.luma.w, ref.night.luma.h)
        for side in [Array((r + 1)..<ordered.count), Array((0..<r).reversed())] {
            var guess = matrix_identity_float3x3
            for k in side {
                let f = ordered[k]
                let lum = ctx.lumaPlane(try developFrame(f, p))
                let st = StarDetector.detect(lum, k: 6) { ref.night.grid.isSureSky($0, $1) }
                do {
                    let res = try StarAligner.align(ref: ref.stars, flt: st, size: size, initial: guess)
                    guess = res.matrix
                    norm[f.id] = Self.normalize(res.matrix, from: size, to: size)
                    progress(String(format: tr("Sterne ausgerichtet: %@ (%d Paare, Rest %.2f px)"), f.info.fileName, res.matches, res.rms))
                } catch {
                    failed.insert(f.id)
                    norm[f.id] = matrix_identity_float3x3
                    progress(tr("Sterne nicht ausgerichtet: \(f.info.fileName) – \(error.localizedDescription) (bleibt abgewählt)"))
                }
            }
        }
        return (norm, failed)
    }

    /// Die angeleuchtete Aufnahme, sonst ein ungerichteter Stapel.
    private func groundLayer(lit: Frame?, stacked: [Frame], ordered: [Frame]) -> Layer {
        if let b = lit { return Layer(frameID: b.id) }
        let members = stacked.count >= 2 ? stacked : ordered
        var ground = Layer(frameID: members[0].id)
        ground.stack = LayerStack(members: members.map { StackMember(frameID: $0.id) })
        return ground
    }

    /// Vordergrund aus anderer Zeit (Blaue Stunde) oder mit anderer Belichtung.
    private func isOtherMoment(_ b: Frame, than ref: Frame) -> Bool {
        let dt = b.info.date.flatMap { d in ref.info.date.map { abs(d.timeIntervalSince($0)) } }
        let dEV = abs((b.info.exposureValue ?? 0) - (ref.info.exposureValue ?? 0))
        return dt == nil || dt! > 120 || dEV > 1
    }

    /// Himmelsmaske aus dem Vordergrund selbst (dort ist der Himmel hell, die Kante sauber); ist das Stativ
    /// dazwischen verrutscht, Lage über den Horizont.
    private func alignForeground(_ b: Frame, to ref: NightReference, _ p: Project,
                                 progress: (String) -> Void) throws -> (toRef: simd_float3x3, layerMask: MTLTexture) {
        let bt = try developFrame(b, p)
        let bm = ctx.autoSkyMask(bt, process: p.develop.process ?? 1)
        // Blaue Stunde: deren eigene Maske (heller Himmel, saubere Kante). Nachts angeleuchtet: angestrahlte
        // Bäume sähen dort wie Himmel aus – dann die Maske der Sternaufnahme.
        let nightBase = ctx.isNightSky(bt)
        progress(tr("Vordergrund aus anderer Zeit: \(b.info.fileName)") + (nightBase ? tr(" (Nacht)") : tr(" (Dämmerung, eigene Himmelsmaske)")))
        // Lage Vordergrund → Sternaufnahme: Mit sicherem Horizont die Verschiebung der Horizontlinien (unabhängig
        // von Licht und Farbe, genau auf ≈ 1 px), sonst Vision.
        let shift = ref.reliable ? ctx.horizonShift(ref: ref.starMask, base: bm) : nil
        var toRef = matrix_identity_float3x3
        if let sh = shift {
            toRef = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(Float(sh.dx), Float(sh.dy), 1)))
        } else if let v = visionAlignment(bt, to: ref.texture, progress: progress) {
            toRef = v
        }
        let c = toRef * SIMD3<Float>(0.5, 0.5, 1)
        progress(String(format: tr("Vordergrund ausgerichtet: Bildmitte %+.1f / %+.1f px"),
                        (Double(c.x / c.z) - 0.5) * Double(b.info.width), (Double(c.y / c.z) - 0.5) * Double(b.info.height)))
        // Masken: Himmelsebene in Vordergrund-Koordinaten, Gewichte des Stapels in Sternaufnahme-Koordinaten.
        let layerMask = nightBase && ref.reliable ? ctx.warpedMask(ref.starMask, toRef) : bm
        if !ref.reliable { nightMasks[ref.frame.id] = ctx.warpedMask(bm, toRef.inverse) }
        return (toRef, layerMask)
    }

    /// Normierte Abbildung `tex` → `target` per Vision; nil, wenn Vision aufgibt.
    private func visionAlignment(_ tex: MTLTexture, to target: MTLTexture, progress: (String) -> Void) -> simd_float3x3? {
        do {
            let cb = ctx.queue.makeCommandBuffer()!
            let sa = ctx.display8(ctx.downscale(tex, maxSide: StackPipeline.alignMaxSide, cb), cb)
            let sb = ctx.display8(ctx.downscale(target, maxSide: StackPipeline.alignMaxSide, cb), cb)
            cb.commit(); cb.waitUntilCompleted()
            let a = ctx.cgImage(fromShared8: sa), c = ctx.cgImage(fromShared8: sb)
            let v = try Aligner.visionWarp(reference: a, floating: c)
            let px = Aligner.fullResMatrix(v, small: (a.width, a.height), full: (tex.width, tex.height))
            return Self.normalize(px, from: (tex.width, tex.height), to: (target.width, target.height))
        } catch {
            progress(tr("Vordergrund: Vision-Ausrichtung fehlgeschlagen"))
            return nil
        }
    }

    /// Stapel der Sternaufnahmen, auf die Referenz ausgerichtet; nicht ausgerichtete bleiben abgewählt.
    private func skyStackLayer(_ ref: Frame, _ ordered: [Frame], matrices norm: [UUID: simd_float3x3],
                               toRef: simd_float3x3, failed: Set<UUID>) -> Layer {
        var sky = Layer(frameID: ref.id)
        var st = LayerStack(members: ([ref] + ordered.filter { $0.id != ref.id }).map { f in
            var m = StackMember(frameID: f.id)
            var tl = Layer(frameID: f.id)
            tl.homography = norm[f.id]! * toRef
            m.matrix = tl.matrix
            m.included = !failed.contains(f.id)
            return m
        })
        st.mode = st.includedCount >= 3 ? .clipped : .mean
        st.skyOnly = true
        sky.stack = st
        sky.hasMask = true
        return sky
    }

    /// Rechnet beide Ebenen und legt die Maske der Himmelsebene an.
    private func renderNightLayers(_ p: Project, ground: Layer, sky: UUID, skyMask: MTLTexture,
                                   progress: (String) -> Void) throws {
        let baseFrame = p.frame(ground.frameID)!
        let bd = try image(for: baseFrame, p.develop.rawParams)
        width = bd.width; height = bd.height
        fullBaseWidth = Double(bd.width) / Double(bd.scale)
        maskSize = (width, height)
        masks = [:]
        alignedCache = [:]
        for l in p.layers {
            progress(l.stack.map { tr("Stapel: \($0.includedCount) Aufnahmen (\($0.mode.title)) …") } ?? tr("Vordergrund: \(baseFrame.info.fileName)"))
            _ = try alignedTexture(l, p)
        }
        // Himmelsmaske der Himmelsebene (aus der Referenz bzw. dem Vordergrund aus anderer Zeit)
        let m = ctx.makeTexture(width, height, .r16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "fillOne", [m])
        ctx.dispatch(cb, "maskMultiply", [m, skyMask], grid: m)
        cb.commit(); cb.waitUntilCompleted()
        masks[sky] = m
    }

    /// Maske der Himmelsebene einer Milchstraße-Variante (für Himmel-Masken in „Licht & Farbe“), sonst nil.
    public func compositeSkyMask(_ p: Project) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        guard let l = p.layers.first(where: { $0.stack?.skyOnly == true }), l.visible else { return nil }
        return masks[l.id]
    }

    /// Himmelsmaske in Aufnahme-Koordinaten für einen Himmelsstapel (aus der Referenz, zwischengespeichert).
    func nightMask(_ ref: Frame, _ p: Project, decode: (Frame) throws -> DecodedImage) throws -> MTLTexture {
        if let m = nightMasks[ref.id] { return m }
        let d = try decode(ref)
        let cb = ctx.queue.makeCommandBuffer()!
        let t = developer.develop(d, p.develop, frame: ref, cb)
        cb.commit(); cb.waitUntilCompleted()
        let process = p.develop.process ?? 1
        let m = process >= 3 ? ctx.skyMask2(t, process: process) : ctx.nightSkyMask(t).mask
        nightMasks[ref.id] = m
        return m
    }
}
