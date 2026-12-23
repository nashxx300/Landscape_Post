import Metal
import simd

// Entrauschen je Ebene. Der RAW-Konverter entrauscht nur das ganze Bild beim Dekodieren; eine Ebene braucht es auf dem
// fertigen Bild und nur in ihrer Maske (Hintergrund glatt, Gefieder unberührt).
//
// Verfahren: Wavelet-Zerlegung ohne Verkleinern (à trous) in Helligkeit und Farbe, Gamma-Raum. Jede Stufe enthält
// Strukturen einer Größe. Was in der Nachbarschaft nicht über das Rauschen hinausragt, wird gedämpft; Kanten ragen weit
// heraus und bleiben. Farbrauschen ist grobfleckig und fällt weniger als Zeichnung auf, deshalb dort stärker und gröber.

/// Muss `DenoiseParams` im Shader entsprechen.
struct DenoiseGPU {
    /// Schwellen Helligkeit, Cb, Cr.
    var threshold = SIMD4<Float>()
    var step: Int32 = 1
    var pad0: Int32 = 0, pad1: Int32 = 0, pad2: Int32 = 0
}

extension LightEngine {
    /// Entrauscht `src` in eine neue Textur. `luma`/`color` 0…100. `scale` = Arbeits- / volle Auflösung: In der
    /// verkleinerten Ansicht fehlen die feinsten Stufen, die übrigen wirken wie im fertigen Bild.
    func denoise(_ cb: MTLCommandBuffer, _ src: MTLTexture, luma: Double, color: Double, scale: Double) -> MTLTexture {
        let w = src.width, h = src.height
        let out = ctx.makeTexture(w, h)
        var a = ctx.makeTexture(w, h), b = ctx.makeTexture(w, h)
        ctx.dispatch(cb, "denoiseBegin", [src, a, out])
        let offset = max(0, -log2(min(max(scale, 1e-3), 1)))
        let steps = max(1, Int((Double(Self.colorNoise.count) - offset).rounded(.up)))
        for l in 0..<steps {
            let at = Double(l) + offset
            // Gekrümmte Kennlinie: unten fein dosierbar, oben kräftig.
            let y = pow(luma / 100, 1.5) * Self.level(Self.lumaNoise, at)
            let c = pow(color / 100, 1.5) * Self.level(Self.colorNoise, at)
            let p = DenoiseGPU(threshold: SIMD4(Float(y), Float(c), Float(c), 0), step: 1 << Int32(l))
            ctx.dispatch(cb, "denoiseBlur", [a, b]) { $0.set(p, 0) }
            ctx.dispatch(cb, "denoiseShrink", [a, b, out]) { $0.set(p, 0) }
            swap(&a, &b)
        }
        ctx.dispatch(cb, "denoiseEnd", [src, a, out])
        return out
    }

    /// Schwellen bei 100, je Stufe (1, 2, 4 … px in voller Auflösung).
    private static let lumaNoise = [0.060, 0.030, 0.014, 0.006, 0.002]
    private static let colorNoise = [0.070, 0.050, 0.032, 0.018, 0.009, 0.004]

    /// Schwelle einer Stufe, zwischen den Stufen linear.
    static func level(_ t: [Double], _ at: Double) -> Double {
        let i = Int(at), f = at - Double(i)
        func v(_ k: Int) -> Double { k < t.count ? t[k] : 0 }
        return v(i) * (1 - f) + v(i + 1) * f
    }
}

enum DenoiseShaders {
    static let source = #"""

// ---------------------------------------------------------------- Entrauschen je Ebene

struct DenoiseParams { float4 threshold; int step; int pad0; int pad1; int pad2; };

inline float3 dnToYCC(float3 rgb) {
    float3 g = toGamma(rgb);
    float y = dot(g, kLuma);
    return float3(y, g.b - y, g.r - y);
}
inline float3 dnToRGB(float3 c) {
    float r = c.z + c.x, b = c.y + c.x;
    float g = (c.x - kLuma.x * r - kLuma.z * b) / kLuma.y;
    return toLinear(float3(r, g, b));
}

kernel void denoiseBegin(texture2d<float, access::read>  src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         texture2d<float, access::write> sum [[texture(2)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(dnToYCC(src.read(gid).rgb), 1.0), gid);
    sum.write(float4(0.0), gid);
}

// B3-Spline 5 × 5 mit Lücken der Weite step.
kernel void denoiseBlur(texture2d<float, access::read>  src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant DenoiseParams &p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    const float k[5] = { 0.0625, 0.25, 0.375, 0.25, 0.0625 };
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float3 s = 0.0;
    for (int j = -2; j <= 2; j++)
        for (int i = -2; i <= 2; i++)
            s += k[i + 2] * k[j + 2] * src.read(uint2(clamp(int2(gid) + int2(i, j) * p.step, int2(0), mx))).rgb;
    dst.write(float4(s, 1.0), gid);
}

// Zeichnung dieser Stufe (fein − weich), gedämpft nach ihrer Stärke in der Nachbarschaft, zur Summe.
kernel void denoiseShrink(texture2d<float, access::read>       fine [[texture(0)]],
                          texture2d<float, access::read>       soft [[texture(1)]],
                          texture2d<float, access::read_write> sum  [[texture(2)]],
                          constant DenoiseParams &p [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= sum.get_width() || gid.y >= sum.get_height()) return;
    int2 mx = int2(fine.get_width(), fine.get_height()) - 1;
    float3 e = 0.0, d = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            uint2 q = uint2(clamp(int2(gid) + int2(i, j) * p.step, int2(0), mx));
            float3 v = fine.read(q).rgb - soft.read(q).rgb;
            if (i == 0 && j == 0) d = v;
            e += v * v;
        }
    e /= 9.0;
    float3 t2 = p.threshold.xyz * p.threshold.xyz;
    float3 keep = clamp(1.0 - t2 / max(e, 1e-9), 0.0, 1.0);
    sum.write(float4(sum.read(gid).rgb + d * keep, 1.0), gid);
}

kernel void denoiseEnd(texture2d<float, access::read>       src  [[texture(0)]],
                       texture2d<float, access::read>       rest [[texture(1)]],
                       texture2d<float, access::read_write> sum  [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= sum.get_width() || gid.y >= sum.get_height()) return;
    sum.write(float4(dnToRGB(sum.read(gid).rgb + rest.read(gid).rgb), src.read(gid).a), gid);
}
"""#
}
