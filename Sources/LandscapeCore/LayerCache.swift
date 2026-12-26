import Foundation
import Metal

// Schnelles Neurechnen beim Malen: Unter der bearbeiteten Ebene ändert sich nichts (Zwischenspeicher), die Ebenen
// darüber lassen sich – solange sie „Normal“ gemischt werden – zu einer vormultiplizierten Ebene zusammenfassen:
// X' = S.rgb + (1 − S.a) · X. Ein Pinselstrich kostet so drei Mischschritte statt einen pro Ebene.

enum LayerCacheShaders {
    static let source = #"""

// ---------------------------------------------------------------- Zwischenspeicher beim Malen

// Ebene vormultipliziert über S legen (S beginnt transparent schwarz).
kernel void layerOverPremul(texture2d<float, access::read_write> S     [[texture(0)]],
                            texture2d<float, access::read>       layer [[texture(1)]],
                            texture2d<float, access::sample>     mask  [[texture(2)]],
                            constant BlendParams &p [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= S.get_width() || gid.y >= S.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float4 l = layer.read(gid);
    float a = l.a * p.opacity;
    if (p.hasMask != 0) {
        float2 uv = (float2(gid) + 0.5) / float2(S.get_width(), S.get_height());
        a *= clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    }
    float4 s = S.read(gid);
    S.write(float4(l.rgb * a + (1.0 - a) * s.rgb, a + (1.0 - a) * s.a), gid);
}

kernel void applyOver(texture2d<float, access::read_write> acc [[texture(0)]],
                      texture2d<float, access::read>       S   [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 s = S.read(gid), c = acc.read(gid);
    acc.write(float4(s.rgb + (1.0 - s.a) * c.rgb, max(c.a, s.a)), gid);
}
"""#
}

extension CompositeEngine {
    /// Zustand einer Ebene für den Zwischenspeicher: Einstellungen, Ausrichtung, Maskeninhalt.
    func layerState(_ l: Layer, _ p: Project) -> Int {
        var h = Hasher()
        h.combine(settings: l)
        h.combine(alignKey(l, p))
        h.combine(maskRev[l.id] ?? 0)
        h.combine(masks[l.id].map(ObjectIdentifier.init))
        return h.finalize()
    }

    func renderCached(_ p: Project, _ textures: [MTLTexture], _ k: Int) throws -> MTLTexture {
        let states = p.layers.map { layerState($0, p) }
        func key(_ r: Range<Int>) -> Int {
            var h = Hasher()
            h.combine(width); h.combine(height); h.combine(maskGeneration); h.combine(r.lowerBound)
            for i in r { h.combine(states[i]) }
            return h.finalize()
        }
        let first = p.layers[0]
        // 1. Alles unter der Ebene
        let pk = key(0..<k)
        let acc: MTLTexture
        if let c = prefixCache, c.key == pk {
            acc = ctx.copy(c.tex)
        } else {
            acc = ctx.makeTexture(width, height)
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "clear", [acc])
            for i in 0..<k where p.layers[i].visible || i == 0 {
                blend(cb, acc, textures[i], p.layers[i], isBase: p.layers[i].id == first.id)
            }
            cb.commit(); cb.waitUntilCompleted()
            prefixCache = (pk, ctx.copy(acc))
        }
        let cb = ctx.queue.makeCommandBuffer()!
        // 2. Die bearbeitete Ebene
        if p.layers[k].visible { blend(cb, acc, textures[k], p.layers[k], isBase: false) }
        // 3. Darüber: zusammengefasst, wenn alle „Normal“; sonst einzeln
        let above = Array(p.layers.indices.dropFirst(k + 1)).filter { p.layers[$0].visible }
        if !above.isEmpty {
            // Zusammenfassen geht nur, solange keine Ebene vom Bild darunter abhängt.
            if above.allSatisfy({ p.layers[$0].blend == .normal && !p.layers[$0].dependsOnBelow }) {
                let sk = key((k + 1)..<p.layers.count)
                let S: MTLTexture
                if let c = suffixCache, c.key == sk {
                    S = c.tex
                } else {
                    S = ctx.makeTexture(width, height)
                    ctx.dispatch(cb, "clear", [S])
                    for i in above {
                        let l = p.layers[i]
                        let m = l.hasMask ? masks[l.id].map { effectiveMask(cb, $0, l.maskAdjust) } : nil
                        let src = curvedTexture(cb, textures[i], l)
                        let params = BlendParamsGPU(opacity: Float(l.opacity), mode: 0, hasMask: m != nil ? 1 : 0)
                        ctx.dispatch(cb, "layerOverPremul", [S, src, m ?? src], grid: S) { $0.set(params, 0) }
                    }
                    suffixCache = (sk, S)
                }
                ctx.dispatch(cb, "applyOver", [acc, S], grid: acc)
            } else {
                for i in above { blend(cb, acc, textures[i], p.layers[i], isBase: false) }
            }
        }
        cb.commit(); cb.waitUntilCompleted()
        if let e = cb.error { throw LPError.message(tr("GPU-Fehler: \(e.localizedDescription)")) }
        return acc
    }
}
