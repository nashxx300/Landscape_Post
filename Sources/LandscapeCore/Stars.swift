import Foundation
import Metal

// „Sterne entrauschen“: Himmel stark weichzeichnen, feines monochromes Rauschen
// (≈ 2,5 %, gaußverteilt) dazugeben, dann nur die Sterne per „Aufhellen“ zurückholen. Sterne = Punkte, die deutlich
// heller sind als ihre weichgezeichnete Umgebung (klassisch: Tonwertkorrektur + Luminanzmaske auf der Sternebene).
// Ab Rechenart 3 werden Sterne schon vor dem Weichzeichnen ausgenommen (keine farbigen Höfe), schwache Sterne über
// eine leicht geglättete Kopie erkannt (Rauschen mittelt sich heraus) und samt Farbe unverändert übernommen.

/// Regler des Bausteins „Sterne entrauschen“.
public struct StarNoise: Codable, Equatable, Sendable {
    /// Weichzeichnen in Pixeln der vollen Auflösung.
    public var blur = 40.0
    /// Monochromes Rauschen in Prozent (Gamma).
    public var noise = 1.0
    /// Ab welchem Helligkeitsvorsprung vor der Umgebung ein Pixel als Stern gilt (0…100).
    public var threshold = 6.0
    /// Sterne aufhellen (klassisch: Weißpunkt der Sternebene nach links), 0…100.
    public var boost = 20.0
    public init() {}
}

enum StarShaders {
    static let source = #"""

// ---------------------------------------------------------------- Sterne entrauschen

kernel void blurRGBA(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant int2  &dir    [[buffer(0)]],
                     constant int   &radius [[buffer(1)]],
                     constant float &sigma  [[buffer(2)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float4 acc = 0.0; float ws = 0.0;
    float k = -0.5 / (sigma * sigma);
    for (int i = -radius; i <= radius; i++) {
        float w = exp(float(i * i) * k);
        acc += w * src.read(uint2(clamp(int2(gid) + dir * i, int2(0), mx)));
        ws += w;
    }
    dst.write(acc / ws, gid);
}

// Gewichtet weichzeichnen: (rgb·m, m) vorbereiten, nach dem Weichzeichnen durch m teilen (kein Fels im Himmel).
kernel void premulMask(texture2d<float, access::read>   src  [[texture(0)]],
                       texture2d<float, access::sample> mask [[texture(1)]],
                       texture2d<float, access::write>  dst  [[texture(2)]],
                       constant int &invert [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float m = clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    if (invert != 0) m = 1.0 - m;
    m = m * m + 1e-4;   // Kanten stärker ausschließen
    dst.write(float4(src.read(gid).rgb * m, m), gid);
}

kernel void unpremul(texture2d<float, access::read_write> t [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    t.write(float4(c.rgb / max(c.a, 1e-4), 1.0), gid);
}

inline float hash2(uint2 p) {
    uint h = p.x * 374761393u + p.y * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return float(h ^ (h >> 16)) / 4294967295.0;
}

// Gaußverteiltes, monochromes Rauschen (Box-Muller).
inline float starGrain(uint2 gid) {
    float u1 = max(hash2(gid), 1e-6), u2 = hash2(gid + uint2(7919, 104729));
    return sqrt(-2.0 * log(u1)) * cos(6.2831853 * u2);
}

// Sternpixel aus dem Mittel für den Hintergrund nehmen: (rgb, a) = vorbereitete Eingabe, t = Schwelle.
kernel void starExclude(texture2d<float, access::read>  src   [[texture(0)]],
                        texture2d<float, access::read>  small [[texture(1)]],
                        texture2d<float, access::read>  rough [[texture(2)]],
                        texture2d<float, access::write> dst   [[texture(3)]],
                        constant float &t [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float lead = lumG(toGamma(max(small.read(gid).rgb, 0.0))) - lumG(toGamma(max(rough.read(gid).rgb, 0.0)));
    float w = 1.0 - smoothstep(t * 0.25, t * 0.5, lead);
    dst.write(src.read(gid) * (w + 1e-4), gid);
}

// Ab Rechenart 3: Sterne (leicht geglättet deutlich über dem Hintergrund) bleiben, wie sie sind.
kernel void starKeep(texture2d<float, access::read>  src   [[texture(0)]],
                     texture2d<float, access::read>  small [[texture(1)]],
                     texture2d<float, access::read>  soft  [[texture(2)]],
                     texture2d<float, access::write> dst   [[texture(3)]],
                     constant float4 &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    float3 g = toGamma(max(c.rgb, 0.0)), b = toGamma(max(soft.read(gid).rgb, 0.0));
    float lead = lumG(toGamma(max(small.read(gid).rgb, 0.0))) - lumG(b);
    float star = smoothstep(p.y * 0.3, p.y * 0.7, lead);
    float3 s = g + max(lumG(g) - lumG(b), 0.0) * p.z;
    dst.write(float4(toLinear(mix(b + starGrain(gid) * p.x, s, star)), c.a), gid);
}

// p = (Rauschen, Schwelle, Aufhellen, –) in 0…1. Ergebnis = Aufhellen(weich + Rauschen, Sterne).
kernel void starCompose(texture2d<float, access::read>  src  [[texture(0)]],
                        texture2d<float, access::read>  soft [[texture(1)]],
                        texture2d<float, access::write> dst  [[texture(2)]],
                        constant float4 &p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    float3 g = toGamma(max(c.rgb, 0.0)), b = toGamma(max(soft.read(gid).rgb, 0.0));
    float3 base = b + starGrain(gid) * p.x;
    float lead = lumG(g) - lumG(b);
    float star = smoothstep(p.y, p.y * 2.0 + 0.02, lead);
    float3 s = g + (g - b) * p.z;
    float3 o = mix(base, max(base, s), star);
    dst.write(float4(toLinear(o), c.a), gid);
}
"""#
}

extension LightEngine {
    func starTexture(_ cb: MTLCommandBuffer, _ acc: MTLTexture, _ a: Adjustment) -> MTLTexture {
        let w = acc.width, h = acc.height
        let src = ctx.makeTexture(w, h)
        ctx.encodeCopy(cb, acc, to: src)
        let sigma = Float(max(1, a.stars.blur / fullScale / 2))
        let t1 = ctx.makeTexture(w, h), soft = ctx.makeTexture(w, h)
        // Mit Himmelsmaske: nur Himmelspixel mitteln, sonst blutet dunkler Fels als Hof in den Himmel.
        var input = src
        if a.mask.skyEnabled {
            let pre = ctx.makeTexture(w, h)
            ctx.dispatch(cb, "premulMask", [src, skyTexture(acc), pre]) { $0.set(Int32(a.mask.skyInvert ? 1 : 0), 0) }
            input = pre
        }
        func blur(_ from: MTLTexture, _ to: MTLTexture, sigma: Float) {
            let r = Int32((sigma * 3).rounded(.up))
            ctx.dispatch(cb, "blurRGBA", [from, t1]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(r, 1); e.set(sigma, 2) }
            ctx.dispatch(cb, "blurRGBA", [t1, to]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(r, 1); e.set(sigma, 2) }
        }
        blur(input, soft, sigma: sigma)
        if a.mask.skyEnabled { ctx.dispatch(cb, "unpremul", [soft]) }
        let out = ctx.makeTexture(w, h)
        let p = SIMD4<Float>(Float(a.stars.noise / 100), Float(a.stars.threshold / 100), Float(a.stars.boost / 100), 0)
        if a.process < 3 {
            ctx.dispatch(cb, "starCompose", [src, soft, out]) { $0.set(p, 0) }
        } else {
            // Kaum geglättet (etwa 1 px der vollen Auflösung): Punkte bleiben, Rauschen mittelt sich heraus.
            let small = ctx.makeTexture(w, h), clean = ctx.makeTexture(w, h), background = ctx.makeTexture(w, h)
            blur(src, small, sigma: Float(max(0.6, 1.2 / fullScale)))
            ctx.dispatch(cb, "starExclude", [input, small, soft, clean]) { $0.set(p.y, 0) }
            blur(clean, background, sigma: sigma)
            ctx.dispatch(cb, "unpremul", [background])
            ctx.dispatch(cb, "starKeep", [src, small, background, out]) { $0.set(p, 0) }
        }
        return out
    }
}
