// Metal-Quelltext, der zur Laufzeit kompiliert wird (braucht keine separate Metal-Toolchain).
// Alle Texturen: Ursprung oben links, lineares (erweitertes) sRGB, Alpha = Abdeckung.

enum Shaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

constant float bw[5] = { 1.0/16.0, 4.0/16.0, 6.0/16.0, 4.0/16.0, 1.0/16.0 };

inline bool outside(uint2 gid, texture2d<float, access::write> t) {
    return gid.x >= t.get_width() || gid.y >= t.get_height();
}

// ---------------------------------------------------------------- Ausrichten

// M bildet Pixelkoordinaten der Referenz auf Pixelkoordinaten des schwebenden Bildes ab.
kernel void warpHomography(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write>  dst [[texture(1)]],
                           constant float3x3 &M             [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    float3 p = M * float3(float(gid.x) + 0.5, float(gid.y) + 0.5, 1.0);
    float2 q = p.xy / p.z;
    float w = src.get_width(), h = src.get_height();
    // 2 px Sicherheitsrand, damit die Randinterpolation nicht in den Stack einfließt.
    bool inside = q.x >= 2.0 && q.y >= 2.0 && q.x <= w - 2.0 && q.y <= h - 2.0;
    float4 c = src.sample(s, q);
    dst.write(float4(c.rgb, inside ? 1.0 : 0.0), gid);
}

// ---------------------------------------------------------------- Pyramiden

kernel void pyrDown(texture2d<float, access::read>  src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float4 acc = 0.0;
    for (int j = -2; j <= 2; j++) {
        for (int i = -2; i <= 2; i++) {
            int2 p = clamp(int2(gid) * 2 + int2(i, j), int2(0), mx);
            acc += bw[i + 2] * bw[j + 2] * src.read(uint2(p));
        }
    }
    dst.write(acc, gid);
}

// Burt-Adelson-Expand: Wert der gröberen Ebene s an der Position p der feineren Ebene.
inline float4 expandAt(texture2d<float, access::read> s, int2 p) {
    int2 mx = int2(s.get_width(), s.get_height()) - 1;
    float4 acc = 0.0;
    float ws = 0.0;
    for (int j = -2; j <= 2; j++) {
        int yy = p.y - j;
        if (yy & 1) continue;
        int sy = clamp(yy / 2, 0, mx.y);
        for (int i = -2; i <= 2; i++) {
            int xx = p.x - i;
            if (xx & 1) continue;
            int sx = clamp(xx / 2, 0, mx.x);
            float w = bw[i + 2] * bw[j + 2];
            acc += w * s.read(uint2(sx, sy));
            ws += w;
        }
    }
    return acc / ws;
}

// ---------------------------------------------------------------- Fokus-Stack

inline float lumAt(texture2d<float, access::read> t, int2 p, int2 mx) {
    float3 c = t.read(uint2(clamp(p, int2(0), mx))).rgb;
    // Wurzel ≈ wahrnehmungsgleichmäßig, damit dunkle Bereiche nicht benachteiligt werden.
    return sqrt(max(dot(c, float3(0.2126, 0.7152, 0.0722)), 0.0));
}

// |Laplace| der Helligkeit als Schärfemaß.
kernel void focusMeasure(texture2d<float, access::read>  src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 p = int2(gid);
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float c = lumAt(src, p, mx);
    float lap = 4.0 * c - lumAt(src, p + int2(1, 0), mx) - lumAt(src, p - int2(1, 0), mx)
                        - lumAt(src, p + int2(0, 1), mx) - lumAt(src, p - int2(0, 1), mx);
    dst.write(float4(abs(lap)), gid);
}

// Separabler Gauß auf einkanaligen Texturen.
kernel void blur1(texture2d<float, access::read>  src [[texture(0)]],
                  texture2d<float, access::write> dst [[texture(1)]],
                  constant int2  &dir    [[buffer(0)]],
                  constant int   &radius [[buffer(1)]],
                  constant float &sigma  [[buffer(2)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float acc = 0.0, ws = 0.0;
    float k = -0.5 / (sigma * sigma);
    for (int i = -radius; i <= radius; i++) {
        float w = exp(float(i * i) * k);
        acc += w * src.read(uint2(clamp(int2(gid) + dir * i, int2(0), mx))).r;
        ws += w;
    }
    dst.write(float4(acc / ws), gid);
}

// Gewicht = Schärfe^p · Abdeckung. Kleiner Sockel, damit flache Bereiche gleichmäßig gemittelt werden.
kernel void focusWeight(texture2d<float, access::read>  measure [[texture(0)]],
                        texture2d<float, access::read>  image   [[texture(1)]],
                        texture2d<float, access::write> dst     [[texture(2)]],
                        constant float &power [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float m = measure.read(gid).r;
    float a = image.read(gid).a;
    dst.write(float4((pow(m, power) + 1e-30) * a), gid);
}

// acc_k += W_k · L_k  mit  L_k = G_k − expand(G_k+1)  (oberste Ebene: L = G).
kernel void accumulateLevel(texture2d<float, access::read>       g     [[texture(0)]],
                            texture2d<float, access::read>       gNext [[texture(1)]],
                            texture2d<float, access::read>       w     [[texture(2)]],
                            texture2d<float, access::read_write> acc   [[texture(3)]],
                            texture2d<float, access::read_write> wsum  [[texture(4)]],
                            constant int &isTop [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 lap = g.read(gid);
    if (isTop == 0) lap -= expandAt(gNext, int2(gid));
    float wt = w.read(gid).r;
    acc.write(acc.read(gid) + wt * float4(lap.rgb, 0.0), gid);
    wsum.write(wsum.read(gid) + wt, gid);
}

// R_k = acc_k / wsum_k + expand(R_k+1)
kernel void collapseLevel(texture2d<float, access::read>  acc     [[texture(0)]],
                          texture2d<float, access::read>  wsum    [[texture(1)]],
                          texture2d<float, access::read>  coarser [[texture(2)]],
                          texture2d<float, access::write> dst     [[texture(3)]],
                          constant int &isTop [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float ws = wsum.read(gid).r;
    float4 v = ws > 0.0 ? acc.read(gid) / ws : float4(0.0);
    if (isTop == 0) v += expandAt(coarser, int2(gid));
    dst.write(float4(v.rgb, 1.0), gid);
}

// ---------------------------------------------------------------- Mittelwert-Stapel

kernel void meanAccumulate(texture2d<float, access::read>       src [[texture(0)]],
                           texture2d<float, access::read_write> acc [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float4 c = src.read(gid);
    acc.write(acc.read(gid) + float4(c.rgb * c.a, c.a), gid);
}

kernel void meanResolve(texture2d<float, access::read>  acc [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 a = acc.read(gid);
    dst.write(a.a > 0.0 ? float4(a.rgb / a.a, 1.0) : float4(0.0, 0.0, 0.0, 1.0), gid);
}

// ---------------------------------------------------------------- Hilfen

kernel void clear(texture2d<float, access::write> dst [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(0.0), gid);
}

// Linear → 8 Bit sRGB-ähnlich (Gamma 2.2) für Vision und Vorschau-PNGs.
kernel void toDisplay8(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float3 c = clamp(src.read(gid).rgb, 0.0, 1.0);
    dst.write(float4(pow(c, 1.0 / 2.2), 1.0), gid);
}

// ---------------------------------------------------------------- Anzeige

struct VOut { float4 pos [[position]]; float2 uv; };

// rot = cos, sin, Breite, Höhe: Bild um seine Mitte drehen (Pixel, y nach unten, positiv = im Uhrzeigersinn).
vertex VOut viewVertex(uint vid [[vertex_id]], constant float4 &xf [[buffer(0)]], constant float4 &rot [[buffer(1)]]) {
    float2 c = float2(vid & 1, vid >> 1);
    float2 g = (c - 0.5) * rot.zw;
    float2 r = float2(rot.x * g.x - rot.y * g.y, rot.y * g.x + rot.x * g.y) / rot.zw;
    VOut o;
    o.pos = float4(float2(r.x * 2.0, -r.y * 2.0) * xf.xy + xf.zw, 0.0, 1.0);
    o.uv = c;
    return o;
}

fragment float4 viewFragment(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float3 c = clamp(tex.sample(s, in.uv).rgb, 0.0, 1.0);
    return float4(c, 1.0);
}
"""#
}
