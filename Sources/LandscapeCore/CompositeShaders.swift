// Metal-Kernels für Ebenen, Masken und Pinsel (Station 3). Wird an `Shaders.source` angehängt.

enum CompositeShaders {
    static let source = #"""

// ---------------------------------------------------------------- Ebenen

struct BlendParams { float opacity; int mode; int hasMask; int pad; };

// acc = mix(acc, ebene, maske · deckkraft · abdeckung). mode 1 = Differenz.
kernel void layerBlend(texture2d<float, access::read_write> acc   [[texture(0)]],
                       texture2d<float, access::read>       layer [[texture(1)]],
                       texture2d<float, access::sample>     mask  [[texture(2)]],
                       constant BlendParams &p [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float4 l = layer.read(gid);
    float a = l.a * p.opacity;
    if (p.hasMask != 0) {
        float2 uv = (float2(gid) + 0.5) / float2(acc.get_width(), acc.get_height());
        a *= clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    }
    float4 c = acc.read(gid);
    float3 src = p.mode == 1 ? abs(c.rgb - l.rgb) : p.mode == 2 ? max(c.rgb, l.rgb) : p.mode == 3 ? min(c.rgb, l.rgb) : l.rgb;
    acc.write(float4(mix(c.rgb, src, a), max(c.a, a)), gid);
}

// Mehrband-Überblendung (Laplace-Pyramide): 2× Downsampling mit 4×4-Zeltfilter (für Farbe und Maske).
kernel void mbDownsample(texture2d<float, access::sample> src [[texture(0)]],
                         texture2d<float, access::write>  dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 inv = 1.0 / float2(src.get_width(), src.get_height());
    float2 uv = (float2(gid) * 2.0 + 1.0) * inv;
    float4 s = src.sample(lin, uv + float2(-0.5, -0.5) * inv) * 0.25
             + src.sample(lin, uv + float2( 0.5, -0.5) * inv) * 0.25
             + src.sample(lin, uv + float2(-0.5,  0.5) * inv) * 0.25
             + src.sample(lin, uv + float2( 0.5,  0.5) * inv) * 0.25;
    dst.write(s, gid);
}

// Effektive Maske für Ebene 0 der Mehrband-Pyramide.
kernel void mbInitMask(texture2d<float, access::read>   layer [[texture(0)]],
                       texture2d<float, access::sample> mask  [[texture(1)]],
                       texture2d<float, access::write>  dst   [[texture(2)]],
                       constant BlendParams &p [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float a = layer.read(gid).a * p.opacity;
    if (p.hasMask != 0) {
        float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
        a *= clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    }
    dst.write(float4(a, 0, 0, 1), gid);
}

// Gröbste Pyramidenstufe: direkte gewichtete Mischung.
kernel void mbCoarseBlend(texture2d<float, access::read>  acc [[texture(0)]],
                          texture2d<float, access::read>  src [[texture(1)]],
                          texture2d<float, access::read>  msk [[texture(2)]],
                          texture2d<float, access::write> dst [[texture(3)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float4 a = acc.read(gid), s = src.read(gid);
    float m = clamp(msk.read(gid).r, 0.0, 1.0);
    dst.write(float4(mix(a.rgb, s.rgb, m), max(a.a, m)), gid);
}

// Rekonstruktion pro Band: niedrige Frequenzen aus der gröberen Stufe, hohe Frequenzen lokal über die Maske gemischt.
kernel void mbReconstruct(texture2d<float, access::read>   accFine   [[texture(0)]],
                          texture2d<float, access::sample> accCoarse [[texture(1)]],
                          texture2d<float, access::read>   srcFine   [[texture(2)]],
                          texture2d<float, access::sample> srcCoarse [[texture(3)]],
                          texture2d<float, access::read>   mskFine   [[texture(4)]],
                          texture2d<float, access::sample> outCoarse [[texture(5)]],
                          texture2d<float, access::write>  dst       [[texture(6)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float4 a = accFine.read(gid), s = srcFine.read(gid);
    float3 dAcc = a.rgb - accCoarse.sample(lin, uv).rgb;
    float3 dSrc = s.rgb - srcCoarse.sample(lin, uv).rgb;
    float m = clamp(mskFine.read(gid).r, 0.0, 1.0);
    float3 rgb = max(outCoarse.sample(lin, uv).rgb + mix(dAcc, dSrc, m), 0.0);
    dst.write(float4(rgb, max(a.a, m)), gid);
}

// Maskenansicht: only = 0 → Rot-Overlay auf verdeckten Bereichen, 1 → Maske schwarz-weiß.
kernel void maskView(texture2d<float, access::read_write> acc  [[texture(0)]],
                     texture2d<float, access::sample>     mask [[texture(1)]],
                     constant int &only [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(acc.get_width(), acc.get_height());
    float m = clamp(mask.sample(lin, uv).r, 0.0, 1.0);
    float3 c = acc.read(gid).rgb;
    // Anzeige erwartet linear: Maskenwert als Grauwert so umrechnen, dass 50 % auch mittelgrau aussieht.
    float3 o = only != 0 ? float3(pow(m, 2.2)) : mix(c, float3(0.8, 0.02, 0.02), 0.5 * (1.0 - m));
    acc.write(float4(o, 1.0), gid);
}

// Zuschnitt-Vorschau: außerhalb abdunkeln, Rahmen und Drittel-Linien zeichnen. rect = x, y, w, h (normiert).
kernel void cropOverlay(texture2d<float, access::read_write> acc [[texture(0)]],
                        constant float4 &rect [[buffer(0)]],
                        constant float &angle [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float2 size = float2(acc.get_width(), acc.get_height());
    float2 a = rect.xy * size, b = (rect.xy + rect.zw) * size;
    // Gedrehter Zuschnitt: Bildpunkt in das Koordinatensystem des Rahmens drehen (Bild im Uhrzeigersinn gedreht).
    float2 mid = (a + b) * 0.5;
    float2 rel = float2(gid) + 0.5 - mid;
    float ca = cos(angle), sa = sin(angle);
    float2 p = mid + float2(ca * rel.x - sa * rel.y, sa * rel.x + ca * rel.y);
    float3 c = acc.read(gid).rgb;
    bool inside = p.x >= a.x && p.y >= a.y && p.x <= b.x && p.y <= b.y;
    if (!inside) { acc.write(float4(c * 0.15, 1.0), gid); return; }
    float lw = max(1.0, size.x / 1500.0);
    float2 d = min(p - a, b - p);
    float2 t = (p - a) / (b - a);
    float thirds = min(min(abs(t.x - 1.0 / 3.0), abs(t.x - 2.0 / 3.0)) * (b.x - a.x),
                       min(abs(t.y - 1.0 / 3.0), abs(t.y - 2.0 / 3.0)) * (b.y - a.y));
    if (min(d.x, d.y) < lw * 2.0) c = float3(1.0);
    else if (thirds < lw * 0.5) c = mix(c, float3(1.0), 0.35);
    acc.write(float4(c, 1.0), gid);
}

// Ränder, die nicht alle sichtbaren Ebenen abdecken (Versatz nach dem Ausrichten), abdunkeln: Sie fallen beim
// Export weg. mats = normierte Matrizen Basis → Aufnahme (wie `validGrid`), pixelgenau statt Raster.
kernel void dimUncovered(texture2d<float, access::read_write> acc [[texture(0)]],
                         constant float3x3 *mats [[buffer(0)]],
                         constant int &count [[buffer(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(acc.get_width(), acc.get_height());
    bool inside = true;
    for (int k = 0; k < count && inside; k++) {
        float3 r = mats[k] * float3(uv, 1.0);
        float2 q = r.xy / r.z;
        inside = q.x >= 0.002 && q.y >= 0.002 && q.x <= 0.998 && q.y <= 0.998;
    }
    if (inside) return;
    float3 c = acc.read(gid).rgb;
    // Abgedunkelt mit feinen Schräglinien, damit es nicht wie ein Bildinhalt aussieht.
    bool hatch = fmod(float(gid.x + gid.y), 24.0) < 2.0;
    acc.write(float4(hatch ? c * 0.55 : c * 0.3, 1.0), gid);
}

// Wie dimUncovered, aber nach dem Raster von `validGrid` (von Hand verformte Ebenen).
kernel void dimUncoveredGrid(texture2d<float, access::read_write> acc  [[texture(0)]],
                             texture2d<float, access::read>       grid [[texture(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(acc.get_width(), acc.get_height());
    if (grid.read(uint2(uv * float2(grid.get_width() - 1, grid.get_height() - 1) + 0.5)).r > 0.5) return;
    float3 c = acc.read(gid).rgb;
    bool hatch = fmod(float(gid.x + gid.y), 24.0) < 2.0;
    acc.write(float4(hatch ? c * 0.55 : c * 0.3, 1.0), gid);
}

// ---------------------------------------------------------------- Masken

// Schärfemaß in zwei Schritten (dazwischen Gauß σ = 1): Helligkeit (Wurzel wie lumAt), dann |Laplace|.
// Direkt auf Pixelebene maß der Laplace in verzerrten Ebenen das Interpolationsmuster mit: Wo ein Pixel genau auf
// ein Originalpixel fällt, bleibt das Rauschen voll erhalten – im glatten Himmel ein Punktgitter in der Maske.
kernel void sqrtLuma(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(sqrt(max(dot(src.read(gid).rgb, float3(0.2126, 0.7152, 0.0722)), 0.0))), gid);
}

kernel void laplaceAbs(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 p = int2(gid), mx = int2(src.get_width(), src.get_height()) - 1;
    float c = src.read(gid).r;
    float lap = 4.0 * c - src.read(uint2(clamp(p + int2(1, 0), int2(0), mx))).r
                        - src.read(uint2(clamp(p - int2(1, 0), int2(0), mx))).r
                        - src.read(uint2(clamp(p + int2(0, 1), int2(0), mx))).r
                        - src.read(uint2(clamp(p - int2(0, 1), int2(0), mx))).r;
    dst.write(float4(abs(lap)), gid);
}

// Gewicht = (Schärfe + Rauschboden)^p · Abdeckung. Der Boden sorgt dafür, dass in flachen, unscharfen
// Bereichen (Himmel, Bokeh) gemittelt wird statt zufällig nach Rauschen zu wählen.
kernel void focusWeightFloor(texture2d<float, access::read>  measure [[texture(0)]],
                             texture2d<float, access::read>  image   [[texture(1)]],
                             texture2d<float, access::write> dst     [[texture(2)]],
                             constant float3 &powerFloor [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float m = measure.read(gid).r;
    float a = image.read(gid).a;
    // z: Grundgewicht der Basis – wo keine Aufnahme deutlich schärfer ist (unscharfer Hintergrund, Himmel),
    // gewinnt die Basis, statt dass das Rauschen zufällig zwischen den Aufnahmen hin- und herschaltet.
    dst.write(float4(pow((m + powerFloor.y) * 20.0, powerFloor.x) * a + powerFloor.z), gid);
}

// Schritt k der Fokusmasken: sum += w_k; maske_k = w_k / sum.
kernel void focusMaskStep(texture2d<float, access::read>       weight [[texture(0)]],
                          texture2d<float, access::read_write> sum    [[texture(1)]],
                          texture2d<float, access::write>      mask   [[texture(2)]],
                          constant int &isFirst [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, mask)) return;
    float w = weight.read(gid).r;
    float s = sum.read(gid).r + w;
    sum.write(float4(s), gid);
    mask.write(float4(s > 0.0 ? w / s : (isFirst != 0 ? 1.0 : 0.0)), gid);
}

// Belichtungsvorschlag: weiß, wo das Bild hell ist (Himmel), weicher Übergang.
kernel void highlightMask(texture2d<float, access::read>  lum [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          constant float2 &range [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float g = pow(max(lum.read(gid).r, 0.0), 1.0 / 2.2);
    dst.write(float4(smoothstep(range.x, range.y, g)), gid);
}

kernel void copyMask8(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(clamp(src.read(gid).r, 0.0, 1.0)), gid);
}

kernel void fillOne(texture2d<float, access::write> dst [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(1.0), gid);
}

kernel void invertMask(texture2d<float, access::read_write> m [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= m.get_width() || gid.y >= m.get_height()) return;
    m.write(float4(1.0 - m.read(gid).r), gid);
}

// ---------------------------------------------------------------- Pinsel

struct DabParams { float2 center; float radius; float hardness; float strength; float target; int2 origin; };

kernel void brushDab(texture2d<float, access::read_write> m [[texture(0)]],
                     constant DabParams &d [[buffer(0)]],
                     uint2 tid [[thread_position_in_grid]]) {
    int2 p = int2(tid) + d.origin;
    if (p.x >= int(m.get_width()) || p.y >= int(m.get_height())) return;
    float dist = length(float2(p) + 0.5 - d.center);
    if (dist > d.radius) return;
    // Härte 1: volle Wirkung bis zum Rand (1 px Kantenglättung); Härte 0: Gauß-artiger Abfall zur Mitte.
    float inner = d.radius * d.hardness;
    float f = d.hardness >= 0.999 ? clamp(d.radius - dist, 0.0, 1.0)
                                  : 1.0 - smoothstep(inner, d.radius, dist);
    float v = m.read(uint2(p)).r;
    m.write(float4(v + (d.target - v) * d.strength * f), uint2(p));
}

// ---------------------------------------------------------------- Time-Blend & Zeitscheiben

struct TimeBlendParams {
    float angleRad;
    int stepIndex;
    int totalSteps;
    float feather;
    int style;      // 0 = smooth, 1 = vertical, 2 = diagonal, 3 = horizontal, 4 = radial
    float gap;      // normiert
};

kernel void timeBlendMask(texture2d<float, access::write> dst [[texture(0)]],
                          constant TimeBlendParams &p [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float w = float(dst.get_width());
    float h = float(dst.get_height());
    float2 uv = (float2(gid) + 0.5) / float2(w, h);

    float m = 0.0;
    if (p.style == 0) {
        // Fließender linearer Verlauf
        float2 rel = uv - float2(0.5);
        float ca = cos(p.angleRad), sa = sin(p.angleRad);
        float u = (ca * rel.x + sa * rel.y) + 0.5;
        float t = float(p.stepIndex) / float(p.totalSteps);
        float hw = max(0.001, (p.feather * 0.5) / float(p.totalSteps));
        m = smoothstep(t - hw, t + hw, u);
    } else {
        // Zeitscheiben (Slices)
        float u = 0.0;
        if (p.style == 1) {
            u = uv.x;
        } else if (p.style == 2) {
            float2 rel = uv - float2(0.5);
            float ca = cos(p.angleRad), sa = sin(p.angleRad);
            u = (ca * rel.x + sa * rel.y) + 0.5;
        } else if (p.style == 3) {
            u = uv.y;
        } else if (p.style == 4) {
            float2 rel = uv - float2(0.5);
            float phi = atan2(rel.y, rel.x);
            if (phi < 0.0) phi += 6.28318530718;
            u = phi / 6.28318530718;
        }

        float u0 = float(p.stepIndex) / float(p.totalSteps);
        float u1 = float(p.stepIndex + 1) / float(p.totalSteps);
        float halfGap = p.gap * 0.5;
        float fw = max(0.0001, (p.feather * 0.02) / float(p.totalSteps));

        float left = smoothstep(u0 + halfGap - fw, u0 + halfGap + fw, u);
        float right = 1.0 - smoothstep(u1 - halfGap - fw, u1 - halfGap + fw, u);
        m = left * right;
    }
    dst.write(float4(clamp(m, 0.0, 1.0)), gid);
}

kernel void nightLightsExtract(texture2d<float, access::read>  night [[texture(0)]],
                               texture2d<float, access::write> dst   [[texture(1)]],
                               constant float &intensity [[buffer(0)]],
                               uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float4 c = night.read(gid);
    float lum = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
    float m = smoothstep(0.4, 0.85, lum) * intensity;
    dst.write(float4(clamp(m, 0.0, 1.0)), gid);
}
"""#
}
