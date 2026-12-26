import Foundation
import Metal

// HDR-Merge (Belichtungsreihe zu einem Bild zusammenfügen). Die Aufnahmen werden
// vor der Entwicklung linear auf die Helligkeit der Referenz gebracht (Faktor 2^(EV_i − EV_ref) aus Zeit, Blende und
// ISO), mit einem Gewicht gemittelt, das ausgefressene und fast schwarze Pixel meidet, und dann einmal entwickelt.
// Fehlen einer Aufnahme die Belichtungsdaten, misst `measuredGains` den Faktor an den Bildern. Gemessen wird sonst
// nicht: Wo sich weit auseinanderliegende Belichtungen nur im Streulicht um eine helle Stelle überlappen (Höhle),
// lag die Messung um ein Vielfaches daneben; bei sauberen Reihen stimmte sie mit den EXIF-Werten überein.
// Lichter über 1 bleiben erhalten; „Lichter“/„Tiefen“ in Station 2 holen den Umfang zurück.

enum HDRShaders {
    static let source = #"""

// ---------------------------------------------------------------- HDR

// p = (Faktor k zur Referenz-EV, Clipping-Schwelle der Aufnahme, Clipping-Schwelle Deghost-Ref, k_deghostRef)
kernel void hdrAccumulate(texture2d<float, access::read>       src [[texture(0)]],
                          texture2d<float, access::read_write> acc [[texture(1)]],
                          texture2d<float, access::read>       ref [[texture(2)]],
                          constant float4 &p [[buffer(0)]],
                          constant float &faded [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 c = src.read(gid);
    if (c.a < 0.5) return;
    float mx = max3(c.r, c.g, c.b);
    float L = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
    // Hut-Gewicht: gut belichtet zählt, ausgefressen und Rauschen kaum; in tiefen Schatten gewinnt die hellste
    // Aufnahme (kleinstes p.x), in ausgefressenen Lichtern (Sonne) die dunkelste (größtes p.x).
    float shadowSockel = (1.0 - smoothstep(0.1 * p.y, 0.5 * p.y, mx)) * (1e-5 / max(p.x, 1e-3));
    float highSockel   = smoothstep(0.5 * p.y, 0.9 * p.y, mx) * (1e-4 * p.x);
    float w = smoothstep(0.002, 0.03, L) * (1.0 - smoothstep(0.8 * p.y, 0.98 * p.y, mx))
            + shadowSockel + highSockel;
    // Ab Rechenart 3 bleicht das Dekodieren Werte über Weiß aus: die echte Farbe hat dann eine dunklere Aufnahme.
    if (faded > 0.5) w *= 1.0 - 0.99 * smoothstep(1.0, 1.5, mx);
    // Deghosting nur im sauber belichteten Vordergrund/Mittelton der hellsten Referenzaufnahme
    // (weich ausgeblendet ab 25 % bis 55 %, damit helle Wolken/Himmel nahtlos HDR-gemischt bleiben).
    if (abs(p.x - p.w) > 1e-4) {
        float4 r = ref.read(gid);
        if (r.a > 0.5) {
            float rMx = max3(r.r, r.g, r.b);
            float rL = dot(r.rgb, float3(0.2126, 0.7152, 0.0722));
            float midMask = 1.0 - smoothstep(0.25 * p.z, 0.55 * p.z, rMx);
            if (midMask > 0.01 && rL > 0.01) {
                float3 refScaled = r.rgb * p.w;
                float diff = length(c.rgb * p.x - refScaled) / max(rL * p.w, 0.04);
                float reject = smoothstep(0.30, 0.70, diff) * midMask;
                w *= (1.0 - reject);
            }
        }
    }
    acc.write(acc.read(gid) + float4(c.rgb * p.x * w, w), gid);
}

kernel void hdrResolve(texture2d<float, access::read>  acc [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 a = acc.read(gid);
    dst.write(a.a > 0.0 ? float4(a.rgb / a.a, 1.0) : float4(0.0), gid);
}
"""#
}

extension CompositeEngine {
    func hdrTexture(_ l: Layer, _ members: [StackMember], _ p: Project, isBase: Bool,
                    decode: (Frame) throws -> DecodedImage) throws -> MTLTexture {
        guard let refFrame = p.frame(l.frameID) else { throw LPError.message(tr("HDR: Referenz fehlt")) }
        let memberFrames = members.compactMap { p.frame($0.frameID) }
        // Mittlere Belichtung als Zielhelligkeit (nicht die dunkelste Aufnahme), damit das Ergebnis ausgewogen bleibt.
        let sortedByEV = memberFrames.sorted { ($0.info.exposureValue ?? 0) < ($1.info.exposureValue ?? 0) }
        let midFrame = sortedByEV.isEmpty ? refFrame : sortedByEV[sortedByEV.count / 2]
        let refEV = midFrame.info.exposureValue ?? (refFrame.info.exposureValue ?? 0)
        // Hellste Aufnahme als Deghosting-Referenz für den Vordergrund (sauberste Tiefen, z. B. Personen).
        let deghostFrame = sortedByEV.first ?? refFrame
        let acc = ctx.makeTexture(width, height, .rgba32Float)
        var cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "clear", [acc])
        cb.commit()
        var scale: Float = 1
        func clipThreshold(_ tex: MTLTexture) -> Float {
            let small = ctx.readSmall(tex, maxSide: 256)
            return max(small.data.map { max($0.x, max($0.y, $0.z)) }.max() ?? 1, 0.05)
        }
        let deghostDec = try decode(deghostFrame)
        scale = deghostDec.scale
        let deghostMember = members.first(where: { $0.frameID == deghostFrame.id })
        var deghostTL = Layer(frameID: deghostFrame.id)
        deghostTL.matrix = deghostMember?.matrix ?? [1, 0, 0, 0, 1, 0, 0, 0, 1]
        deghostTL.nudge = l.nudge
        let warpField = isBase ? nil : l.effectiveWarp
        deghostTL.localWarp = warpField
        let deghostLin = placed(deghostDec.texture, deghostTL, p)
        let deghostClip = clipThreshold(deghostDec.texture)
        let gains = memberFrames.allSatisfy({ $0.info.exposureValue != nil })
            ? [:] : try measuredGains(members, mid: midFrame, l, p, isBase: isBase, decode: decode)
        func gain(_ f: Frame) -> Float {
            gains[f.id] ?? Float(pow(2, (f.info.exposureValue ?? refEV) - refEV + f.adjust.exposure - midFrame.adjust.exposure))
        }
        let deghostK = gain(deghostFrame)
        let darkestK = memberFrames.map { gain($0) }.max() ?? 1

        for m in members {
            guard let f = p.frame(m.frameID) else { continue }
            let lin: MTLTexture
            let clip: Float
            if f.id == deghostFrame.id {
                lin = deghostLin
                clip = deghostClip
            } else {
                let d = try decode(f)
                if f.id == midFrame.id { scale = d.scale }
                var tl = Layer(frameID: m.frameID)
                tl.matrix = m.matrix
                tl.nudge = l.nudge
                tl.localWarp = warpField
                lin = placed(d.texture, tl, p)
                clip = clipThreshold(d.texture)
            }
            let k = gain(f)
            cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "hdrAccumulate", [lin, acc, deghostLin], grid: acc) {
                $0.set(SIMD4<Float>(k, clip, deghostClip, deghostK), 0)
                $0.set(Float((p.develop.process ?? 1) >= 3 && p.hasReserve && k < darkestK * 0.9 ? 1 : 0), 1)
            }
            cb.commit(); cb.waitUntilCompleted()
        }
        return try developMerged(acc, scale: scale, frame: midFrame, p)
    }

    /// Das Verschieben lässt einen 2 px breiten Rand weg. Liegen alle Aufnahmen unverschoben (Stativ), bliebe er
    /// im Ergebnis schwarz: ab Rechenart 3 werden unverschobene Aufnahmen direkt übernommen.
    private func placed(_ tex: MTLTexture, _ t: Layer, _ p: Project) -> MTLTexture {
        if (p.develop.process ?? 1) >= 3, t.matrix == Layer.identity, t.nudge == [0, 0], t.localWarp == nil,
           tex.width == width, tex.height == height {
            return tex
        }
        return warp(tex, t)
    }

    /// Summen normieren und wie eine Aufnahme entwickeln.
    private func developMerged(_ acc: MTLTexture, scale: Float, frame: Frame, _ p: Project) throws -> MTLTexture {
        let merged = ctx.makeTexture(width, height)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "hdrResolve", [acc, merged])
        let img = developer.prepare(merged, scale: scale, reserve: p.hasReserve,
                                    process: p.develop.process ?? 1, veil: p.develop.dehaze != 0, cb)
        // Die Faktoren sind relativ zur mittleren Belichtung; deren Korrektur (Angleichen) gilt für das Ergebnis.
        let out = developer.develop(img, p.develop, frame: frame, cb)
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return out
    }

    /// Helligkeitsfaktor je Aufnahme zur mittleren Belichtung, gemessen dort, wo beide ausgerichtet übereinander
    /// liegen und gut belichtet sind (Median der Verhältnisse, robust gegen Bewegung). Nur für Aufnahmen ohne
    /// Belichtungsdaten; fehlt eine Aufnahme hier, gilt der Faktor aus den EXIF-Daten.
    func measuredGains(_ members: [StackMember], mid: Frame, _ l: Layer, _ p: Project, isBase: Bool,
                       decode: (Frame) throws -> DecodedImage) throws -> [UUID: Float] {
        let warpField = isBase ? nil : l.effectiveWarp
        func sample(_ m: StackMember) throws -> (lum: [Float], clip: Float)? {
            guard let f = p.frame(m.frameID) else { return nil }
            let d = try decode(f)
            var tl = Layer(frameID: m.frameID)
            tl.matrix = m.matrix
            tl.nudge = l.nudge
            tl.localWarp = warpField
            let s = ctx.readSmall(warp(d.texture, tl), maxSide: 512)
            let clip = max(s.data.map { max($0.x, $0.y, $0.z) }.max() ?? 1, 0.05)
            // Ränder, die die Aufnahme nach dem Ausrichten nicht abdeckt, und ausgefressene Pixel zählen nicht.
            return (s.data.map { c in c.w > 0.99 && max(c.x, c.y, c.z) < 0.8 * clip ? 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z : -1 },
                    clip)
        }
        guard let midMember = members.first(where: { $0.frameID == mid.id }), let ref = try sample(midMember) else { return [:] }
        var out: [UUID: Float] = [mid.id: 1]
        for m in members where m.frameID != mid.id {
            guard let s = try sample(m), s.lum.count == ref.lum.count else { continue }
            var ratios: [Float] = []
            for i in ref.lum.indices where ref.lum[i] > 0.02 * ref.clip && s.lum[i] > 0.02 * s.clip {
                ratios.append(log2(ref.lum[i] / s.lum[i]))
            }
            guard ratios.count >= 300 else { continue }
            ratios.sort()
            out[m.frameID] = pow(2, ratios[ratios.count / 2])
        }
        return out
    }
}
