// Metal-Kernels der Station „Licht & Farbe“: Einstellungs- und Füllebenen mit Füllmethode, Maske, Blend If.
// Wird an `Shaders.source` angehängt (nach DevelopShaders: nutzt kLuma, rgb2hsv).

enum LightShaders {
    static let source = #"""

// ---------------------------------------------------------------- Licht & Farbe

struct AdjParams {
    float4 color;        // Füll- / Glow-Farbe (linear)
    float4 shape0;       // radial: cx, cy (uv), rx, ry (Bildbreiten) · linear: x0, y0, x1, y1 (uv)
    float4 shape1;       // Winkel (rad), weiche Kante 0…1, Seitenverhältnis h/w, umkehren
    float4 lumRange;     // tief, hoch, Glättung (0…1), an
    float4 hueRange;     // Farbton (0…1), Breite (0…1), –, an
    float4 blendThis;    // 0…1
    float4 blendUnder;
    float4 cbShadows;    // Cyan–Rot, Magenta–Grün, Gelb–Blau (−1…1), Luminanz erhalten
    float4 cbMids;
    float4 cbHighs;
    float4 glow;         // cx, cy (uv), Größe (Bildbreiten), Faktor
    float4 glow2;        // Anzahl, ab Rechenart 3, –, –
    float4 depthRange;   // Tiefenmaske: Schwarzpunkt, Weißpunkt (0…1), Tiefen/Nähe (1) / Lichter/Ferne (0), 1 Helligkeit, 2 KI
    float4 blendThisR; float4 blendThisG; float4 blendThisB;    // Blend If je Kanal
    float4 blendUnderR; float4 blendUnderG; float4 blendUnderB;
    float4 extra0;       // Farbton/Sättigung: Farbton (−0,5…0,5), Sättigung, Helligkeit (−1…1), Färben
                         // Schwarzweiß: Rot, Gelb, Grün · Verlaufsumsetzung: Tiefenfarbe (Gamma)
    float4 extra1;       // Schwarzweiß: Cyan, Blau, Magenta, w = genau · Verlaufsumsetzung: Mittenfarbe, w = Lage
    float4 extra2;       // Verlaufsumsetzung: Lichterfarbe
    float4 extra3;       // Maskendichte (0…1), Blend-If-Kanäle (Bits R, G, B), umkehren samt Bereichen, samt Gemaltem
    float opacity; int mode; int source; int shapeKind;
    // hasPaintMask: 1 = in der Form (vor dem Umkehren), 2 = auf der fertigen Maske
    int hasPaintMask; int view; int skyMode; int subjectMode;   // 0 aus, 1 nur, 2 alles außer; Motiv auch 3 = keins gefunden
};

// Vorzeichenerhaltendes Gamma 2.2 (Werte über 1 = Lichterreserve bleiben erhalten).
inline float3 toGamma(float3 c) { return sign(c) * pow(abs(c), 1.0 / 2.2); }
inline float3 toLinear(float3 g) { return sign(g) * pow(abs(g), 2.2); }
inline float lumG(float3 g) { return dot(g, kLuma); }

inline float softLightD(float b) { return b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b); }
inline float3 colorBurnF(float3 b, float3 s) {
    return select(1.0 - min(1.0, (1.0 - b) / max(s, 1e-5)), select(float3(0.0), float3(1.0), b >= 1.0), s <= 1e-5);
}
inline float3 colorDodgeF(float3 b, float3 s) {
    return select(min(1.0, b / max(1.0 - s, 1e-5)), select(float3(1.0), float3(0.0), b <= 0.0), s >= 1.0 - 1e-5);
}

// Füllmethode im Gamma-Raum auf 0…1; Werte darüber werden um die Änderung verschoben.
inline float3 blendGamma(float3 b0, float3 s, int mode) {
    float3 b = clamp(b0, 0.0, 1.0);
    s = clamp(s, 0.0, 1.0);
    float3 r;
    switch (mode) {
        case 1: r = b * s; break;
        case 2: r = 1.0 - (1.0 - b) * (1.0 - s); break;
        case 3: r = select(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, b < 0.5); break;
        case 4: {
            float3 d = float3(softLightD(b.r), softLightD(b.g), softLightD(b.b));
            r = select(b + (2.0 * s - 1.0) * (d - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), s <= 0.5);
            break;
        }
        case 7: r = abs(b - s); break;
        case 8: r = max(b, s); break;
        case 9: r = min(b, s); break;
        case 10: r = colorBurnF(b, s); break;
        case 11: r = max(b + s - 1.0, 0.0); break;
        case 13: r = colorDodgeF(b, s); break;
        case 14: r = min(b + s, 1.0); break;
        case 16: r = select(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, s < 0.5); break;
        case 17: r = select(colorDodgeF(b, 2.0 * (s - 0.5)), colorBurnF(b, 2.0 * s), s <= 0.5); break;
        case 18: r = clamp(b + 2.0 * s - 1.0, 0.0, 1.0); break;
        case 19: r = select(max(b, 2.0 * s - 1.0), min(b, 2.0 * s), s < 0.5); break;
        case 20: r = select(float3(0.0), float3(1.0), b + s >= 1.0); break;
        case 21: r = b + s - 2.0 * b * s; break;
        case 22: r = max(b - s, 0.0); break;
        case 23: r = select(min(b / max(s, 1e-5), 1.0), float3(1.0), s <= 1e-5); break;
        default: r = s; break;
    }
    return b0 + (r - b);
}

// Nicht trennbare Füllmethoden (Farbton, Sättigung, dunklere/hellere Farbe).
inline float3 clipColorG(float3 c) {
    float L = lumG(c), n = min(c.r, min(c.g, c.b)), x = max(c.r, max(c.g, c.b));
    if (n < 0.0) c = L + (c - L) * L / max(L - n, 1e-5);
    if (x > 1.0) c = L + (c - L) * (1.0 - L) / max(x - L, 1e-5);
    return c;
}
inline float3 setLumG(float3 c, float l) { return clipColorG(c + (l - lumG(c))); }
inline float satG(float3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }
inline float3 setSatG(float3 c, float s) {
    float n = min(c.r, min(c.g, c.b)), x = max(c.r, max(c.g, c.b));
    return x > n ? (c - n) * s / (x - n) : float3(0.0);
}
inline float3 blendNonSeparable(float3 b0, float3 s0, int mode) {
    float3 b = clamp(b0, 0.0, 1.0), s = clamp(s0, 0.0, 1.0), r;
    switch (mode) {
        case 12: r = (s.r + s.g + s.b) < (b.r + b.g + b.b) ? s : b; break;
        case 15: r = (s.r + s.g + s.b) > (b.r + b.g + b.b) ? s : b; break;
        case 24: r = setLumG(setSatG(s, satG(b)), lumG(b)); break;
        default: r = setLumG(setSatG(b, satG(s)), lumG(b)); break;   // 25 Sättigung
    }
    return b0 + (r - b);
}

// Schwarzweiß: Grau = Minimum + Anteile der Primär- und Sekundärfarbe.
inline float blackWhiteG(float3 c, constant AdjParams &p) {
    c = clamp(c, 0.0, 1.0);
    float wR = p.extra0.x, wY = p.extra0.y, wG = p.extra0.z, wC = p.extra1.x, wB = p.extra1.y, wM = p.extra1.z;
    float r = c.r, g = c.g, b = c.b;
    float mn = min(r, min(g, b)), mx = max(r, max(g, b)), md = r + g + b - mn - mx;
    float wMax, wMid;
    // Die mittlere Farbe: bis Rechenart 2 per Vergleich mit der gerundeten Summe `md` – oft traf er nicht, und
    // Gelbtöne bekamen das Gewicht von Magenta (fleckig). Ab Rechenart 3 entscheidet der Vergleich der Kanäle.
    bool exact = p.extra1.w != 0.0;
    if (mx == r) { wMax = wR; wMid = (exact ? g >= b : md == g) ? wY : wM; }
    else if (mx == g) { wMax = wG; wMid = (exact ? r >= b : md == r) ? wY : wC; }
    else { wMax = wB; wMid = (exact ? g >= r : md == g) ? wC : wM; }
    return mn + (md - mn) * wMid + (mx - md) * wMax;
}

// Farbton/Sättigung (Kanal Standard) bzw. Färben.
inline float3 hueSatG(float3 c, constant AdjParams &p) {
    float3 g = clamp(c, 0.0, 1.0);
    float L = p.extra0.z;
    float3 o;
    if (p.extra0.w != 0.0) {
        // Färben: Farbton/Sättigung fest, Helligkeit aus dem Bild.
        float hue = fract(p.extra0.x);
        float sat = clamp(p.extra0.y, 0.0, 1.0);
        float3 tint = hsv2rgb(float3(hue, 1.0, 1.0));
        float l = lumG(g);
        o = setLumG(mix(float3(lumG(tint)), tint, sat), l);
    } else {
        float3 hsv = rgb2hsv(g);
        hsv.x = fract(hsv.x + p.extra0.x);
        float s = p.extra0.y;
        // Entsättigen ab Rechenart 3 zum Grau gleicher Helligkeit, davor zum hellsten Kanal (HSV).
        bool toGrey = s < 0.0 && p.extra1.x != 0.0;
        hsv.y = clamp(s > 0.0 ? hsv.y + (1.0 - hsv.y) * s * hsv.y : hsv.y * (toGrey ? 1.0 : 1.0 + s), 0.0, 1.0);
        o = hsv2rgb(hsv);
        if (toGrey) o = mix(o, float3(lumG(o)), min(-s, 1.0));
    }
    o = L > 0.0 ? mix(o, float3(1.0), L) : o * (1.0 + L);
    return c + (o - g);
}

// Verlaufsumsetzung: Helligkeit → Tiefen-, Mitten-, Lichterfarbe.
inline float3 gradientMapG(float3 c, constant AdjParams &p) {
    float L = clamp(lumG(c), 0.0, 1.0);
    float m = p.extra1.w;
    return L < m ? mix(p.extra0.rgb, p.extra1.rgb, L / m) : mix(p.extra1.rgb, p.extra2.rgb, (L - m) / (1.0 - m));
}

// Rampe für Blend If: 0 unterhalb a, 1 zwischen b und c, 0 oberhalb d (a ≤ b ≤ c ≤ d, 0…1).
inline float blendIfWeight(float v, float4 r) {
    float lo = r.y > r.x ? smoothstep(r.x, r.y, v) : (v >= r.x ? 1.0 : 0.0);
    float hi = r.w > r.z ? 1.0 - smoothstep(r.z, r.w, v) : (v <= r.z ? 1.0 : 0.0);
    return lo * hi;
}

inline float shapeMask(float2 uv, constant AdjParams &p) {
    float asp = p.shape1.z;
    float2 q = float2(uv.x, uv.y * asp);
    float f = clamp(p.shape1.y, 0.001, 1.0);
    if (p.shapeKind == 1) {
        float2 c = float2(p.shape0.x, p.shape0.y * asp);
        float2 d = q - c;
        float ca = cos(p.shape1.x), sa = sin(p.shape1.x);
        d = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y) / max(p.shape0.zw, float2(1e-4));
        return 1.0 - smoothstep(1.0 - f, 1.0, length(d));
    }
    if (p.shapeKind == 2) {
        float2 a = float2(p.shape0.x, p.shape0.y * asp), b = float2(p.shape0.z, p.shape0.w * asp);
        float2 dir = b - a;
        float t = dot(q - a, dir) / max(dot(dir, dir), 1e-8);
        return 1.0 - smoothstep(0.0, 1.0, t);
    }
    if (p.shapeKind == 3) return 0.0;   // Pinsel: nur die gemalte Maske
    return 1.0;
}

inline float glowAlpha(float2 uv, constant AdjParams &p) {
    float asp = p.shape1.z;
    float2 d = float2(uv.x - p.glow.x, (uv.y - p.glow.y) * asp);
    float r = length(d);
    float keep = 1.0;
    float R = p.glow.z;
    int n = int(p.glow2.x);
    for (int i = 0; i < n; i++) {
        // Weicher Pinsel: Gauß-artiger Abfall bis zum Rand.
        float x = r / max(R, 1e-5);
        float a = x < 1.0 ? exp(-x * x * 4.0) * (1.0 - x * x) : 0.0;
        keep *= 1.0 - a;
        R *= p.glow.w;
    }
    return 1.0 - keep;
}

inline float3 colorBalanceG(float3 g, constant AdjParams &p) {
    float L = clamp(lumG(g), 0.0, 1.0);
    float wS = 1.0 - smoothstep(0.0, 0.55, L);
    float wH = smoothstep(0.45, 1.0, L);
    float wM = clamp(1.0 - wS - wH, 0.0, 1.0);
    // Ab Rechenart 3 läuft die Tiefenfarbe zum Schwarz hin weich aus: Schwarz bleibt schwarz.
    if (p.glow2.y != 0.0) wS *= smoothstep(0.0, 0.35, L);
    float3 delta = (wS * p.cbShadows.xyz + wM * p.cbMids.xyz + wH * p.cbHighs.xyz) * 0.25;
    float3 o = g + delta;
    if (p.cbShadows.w != 0.0) o += lumG(g) - lumG(o);
    return o;
}

inline float lutAt(texture2d<float, access::sample> lut, float x, int row) {
    constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
    float xc = clamp(x, 0.0, 1.0);
    float v = lut.sample(s, float2(xc, (float(row) + 0.5) / 4.0)).r;
    return v + (x - xc);   // außerhalb 0…1 mit Steigung 1 weiter
}

// Eine Ebene auf `acc` anwenden. source: 0 = Ergebnis-Textur (lokale Entwicklung, Reparatur),
// 1 = Füllfarbe, 2 = Glow, 3 = Malebene, 4 = Farbbalance, 5 = Kurven-Tabelle.
// view: 0 = Bild, 1 = Maske als Rot-Overlay, 2 = Maske schwarz-weiß.
kernel void adjApply(texture2d<float, access::read_write> acc       [[texture(0)]],
                     texture2d<float, access::read>       res       [[texture(1)]],
                     texture2d<float, access::sample>     paintMask [[texture(2)]],
                     texture2d<float, access::sample>     paint     [[texture(3)]],
                     texture2d<float, access::sample>     lut       [[texture(4)]],
                     texture2d<float, access::sample>     sky       [[texture(5)]],
                     texture2d<float, access::sample>     depth     [[texture(6)]],
                     texture2d<float, access::sample>     subject   [[texture(7)]],
                     constant AdjParams &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(acc.get_width(), acc.get_height());
    float4 below = acc.read(gid);
    float3 bg = toGamma(below.rgb);

    // Maske
    float m = shapeMask(uv, p);
    float pm = p.hasPaintMask != 0 ? clamp(paintMask.sample(lin, uv).r, 0.0, 1.0) : 1.0;
    if (p.hasPaintMask == 1) m = p.shapeKind == 3 ? pm : m * pm;
    if (p.hasPaintMask == 2 && p.shapeKind == 3) m = 1.0;
    if (p.shape1.w != 0.0) m = 1.0 - m;
    float Lb = clamp(lumG(bg), 0.0, 1.0);
    if (p.skyMode != 0) {
        float s = clamp(sky.sample(lin, uv).r, 0.0, 1.0);
        m *= p.skyMode == 1 ? s : 1.0 - s;
    }
    if (p.subjectMode == 1 || p.subjectMode == 2) {
        float s = clamp(subject.sample(lin, uv).r, 0.0, 1.0);
        m *= p.subjectMode == 1 ? s : 1.0 - s;
    }
    if (p.lumRange.w != 0.0) {
        float s = max(p.lumRange.z, 1e-3);
        float r = smoothstep(p.lumRange.x - s, p.lumRange.x, Lb) * (1.0 - smoothstep(p.lumRange.y, p.lumRange.y + s, Lb));
        m *= p.lumRange.w > 1.5 ? 1.0 - r : r;
    }
    if (p.depthRange.w != 0.0) {
        // 1: Luminanzmaske wie Cmd-Klick auf RGB (umgekehrt für Tiefen), 2: KI-Tiefe (z = Nähe, sonst Ferne);
        // dazu Tonwertkorrektur der Maske.
        float v = p.depthRange.w > 1.5 ? clamp(depth.sample(lin, uv).r, 0.0, 1.0) : 1.0 - Lb;
        if (p.depthRange.z == 0.0) v = 1.0 - v;
        m *= clamp((v - p.depthRange.x) / max(p.depthRange.y - p.depthRange.x, 1e-3), 0.0, 1.0);
    }
    if (p.hueRange.w != 0.0) {
        float3 hsv = rgb2hsv(clamp(bg, 0.0, 1.0));
        float d = abs(fract(hsv.x - p.hueRange.x + 0.5) - 0.5);
        float w = max(p.hueRange.y * 0.5, 1e-3);
        float r = (1.0 - smoothstep(w * 0.6, w, d)) * smoothstep(0.04, 0.15, hsv.y);
        m *= p.hueRange.w > 1.5 ? 1.0 - r : r;
    }
    // „Umkehren“ samt Himmel und Bereichen, dann Gemaltes auf der fertigen Maske, danach noch einmal umgekehrt.
    if (p.extra3.z != 0.0) m = 1.0 - m;
    if (p.hasPaintMask == 2) m *= pm;
    if (p.extra3.w != 0.0) m = 1.0 - m;
    if (p.subjectMode == 3) m = 0.0;   // kein Motiv gefunden: nirgends
    // Dichte: Schwarz der Maske wird zu Grau.
    m = 1.0 - (1.0 - m) * p.extra3.x;

    // Reparatur: Maskenansicht zeigt die Striche (paint), nur dort wirkt die Ebene.
    if (p.source == 9) m *= clamp(paint.sample(lin, uv).r, 0.0, 1.0);

    if (p.view == 1) {
        // Rot, wo die Ebene wirkt.
        acc.write(float4(mix(below.rgb, float3(0.8, 0.02, 0.02), 0.5 * m), below.a), gid);
        return;
    }
    if (p.view == 2) { acc.write(float4(float3(pow(m, 2.2)), 1.0), gid); return; }

    // Inhalt der Ebene (Gamma) und seine Abdeckung
    float3 sg; float a = 1.0;
    switch (p.source) {
        case 0: { float4 r = res.read(gid); sg = toGamma(r.rgb); a = r.a; break; }
        case 1: sg = toGamma(p.color.rgb); break;
        case 2: sg = toGamma(p.color.rgb); a = glowAlpha(uv, p); break;
        case 3: { float4 c = paint.sample(lin, uv); sg = toGamma(c.rgb); a = c.a; break; }
        case 4: sg = colorBalanceG(bg, p); break;
        case 6: sg = gradientMapG(bg, p); break;
        case 7: sg = float3(blackWhiteG(bg, p)) + (bg - clamp(bg, 0.0, 1.0)); break;
        case 8: sg = hueSatG(bg, p); break;
        default: {
            float3 g = float3(lutAt(lut, bg.r, 0), lutAt(lut, bg.g, 0), lutAt(lut, bg.b, 0));
            sg = float3(lutAt(lut, g.r, 1), lutAt(lut, g.g, 2), lutAt(lut, g.b, 3));
            break;
        }
    }

    // Füllmethode
    float3 r;
    if (p.mode == 5) {          // Farbe: Farbton/Sättigung der Ebene, Helligkeit von unten
        r = sg + (lumG(bg) - lumG(sg));
    } else if (p.mode == 6) {   // Luminanz
        r = bg + (lumG(sg) - lumG(bg));
    } else if (p.mode == 12 || p.mode == 15 || p.mode == 24 || p.mode == 25) {
        r = blendNonSeparable(bg, sg, p.mode);
    } else {
        r = blendGamma(bg, sg, p.mode);
    }

    // Blend If: Grau und je Kanal, für Ebene und darunterliegende Ebene
    float3 sc = clamp(sg, 0.0, 1.0), bc = clamp(bg, 0.0, 1.0);
    float bi = blendIfWeight(clamp(lumG(sg), 0.0, 1.0), p.blendThis) * blendIfWeight(Lb, p.blendUnder);
    int ch = int(p.extra3.y);
    if (ch & 1) bi *= blendIfWeight(sc.r, p.blendThisR) * blendIfWeight(bc.r, p.blendUnderR);
    if (ch & 2) bi *= blendIfWeight(sc.g, p.blendThisG) * blendIfWeight(bc.g, p.blendUnderG);
    if (ch & 4) bi *= blendIfWeight(sc.b, p.blendThisB) * blendIfWeight(bc.b, p.blendUnderB);

    float alpha = clamp(a * p.opacity * m * bi, 0.0, 1.0);
    acc.write(float4(toLinear(mix(bg, r, alpha)), below.a), gid);
}

// Anpassungsebene: Farbbalance und Tonwerte/Kurve auf das Ergebnis der Entwicklung (in place).
kernel void layerTone(texture2d<float, access::read_write> t   [[texture(0)]],
                      texture2d<float, access::sample>     lut [[texture(1)]],
                      constant AdjParams &p [[buffer(0)]],
                      constant int2 &use [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    float3 g = toGamma(c.rgb);
    if (use.x != 0) g = colorBalanceG(g, p);
    if (use.y != 0) {
        g = float3(lutAt(lut, g.r, 0), lutAt(lut, g.g, 0), lutAt(lut, g.b, 0));
        g = float3(lutAt(lut, g.r, 1), lutAt(lut, g.g, 2), lutAt(lut, g.b, 3));
    }
    t.write(float4(toLinear(g), c.a), gid);
}

// Weißabgleich lokal: Temperatur/Tönung (−1…1) als Kanalverstärkung, Helligkeit bleibt.
kernel void tempTint(texture2d<float, access::read_write> t [[texture(0)]],
                     constant float2 &tt [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    float L = dot(c.rgb, kLuma);
    float3 g = float3(exp2(0.35 * tt.x), exp2(-0.3 * tt.y), exp2(-0.35 * tt.x));
    float3 o = c.rgb * g;
    float Lo = dot(o, kLuma);
    if (Lo > 1e-6) o *= L / Lo;
    t.write(float4(o, c.a), gid);
}

// Malen auf einer Farbebene (Dodge & Burn): Farbe mit Deckkraft über das Vorhandene (Quelle-über).
struct PaintDab { float2 center; float radius; float hardness; float strength; float erase; int2 origin; float4 color; };

kernel void paintDab(texture2d<float, access::read_write> t [[texture(0)]],
                     constant PaintDab &d [[buffer(0)]],
                     uint2 tid [[thread_position_in_grid]]) {
    int2 p = int2(tid) + d.origin;
    if (p.x >= int(t.get_width()) || p.y >= int(t.get_height())) return;
    float dist = length(float2(p) + 0.5 - d.center);
    if (dist > d.radius) return;
    float inner = d.radius * d.hardness;
    float f = d.hardness >= 0.999 ? clamp(d.radius - dist, 0.0, 1.0) : 1.0 - smoothstep(inner, d.radius, dist);
    float k = d.strength * f;
    float4 c = t.read(uint2(p));
    if (d.erase != 0.0) { t.write(float4(c.rgb, c.a * (1.0 - k)), uint2(p)); return; }
    float na = c.a + k * (1.0 - c.a);
    float3 rgb = na > 1e-5 ? (d.color.rgb * k + c.rgb * c.a * (1.0 - k)) / na : d.color.rgb;
    t.write(float4(rgb, na), uint2(p));
}

// Form-Overlay: Umriss einer Ellipse bzw. Verlaufslinien zeichnen (Bearbeitungshilfe).
kernel void shapeOverlay(texture2d<float, access::read_write> acc [[texture(0)]],
                         constant AdjParams &p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
    float W = acc.get_width();
    float2 uv = (float2(gid) + 0.5) / float2(W, acc.get_height());
    float asp = p.shape1.z;
    float2 q = float2(uv.x, uv.y * asp);
    float px = 1.0 / W;
    float lw = max(1.5, W / 1200.0) * px;
    float line = 0.0;
    float pt = 0.0;
    if (p.shapeKind == 1) {
        float2 c = float2(p.shape0.x, p.shape0.y * asp);
        float2 d = q - c;
        float ca = cos(p.shape1.x), sa = sin(p.shape1.x);
        float2 e = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y);
        float2 rr = max(p.shape0.zw, float2(1e-4));
        float k = length(e / rr);
        float inner = 1.0 - clamp(p.shape1.y, 0.0, 1.0);
        // Abstand zur Ellipse näherungsweise über den Gradienten.
        float g = length(e / (rr * rr)) / max(k, 1e-5);
        line = max(step(abs(k - 1.0) / g, lw), 0.5 * step(abs(k - inner) / g, lw * 0.7));
        pt = step(length(d), lw * 4.0);
    } else if (p.shapeKind == 2) {
        float2 a = float2(p.shape0.x, p.shape0.y * asp), b = float2(p.shape0.z, p.shape0.w * asp);
        float2 dir = b - a;
        float len = max(length(dir), 1e-5);
        float2 n = dir / len;
        float da = abs(dot(q - a, n)), db = abs(dot(q - b, n));
        float2 mid = (a + b) * 0.5;
        line = max(step(da, lw), 0.5 * step(db, lw * 0.7));
        pt = max(step(length(q - a), lw * 4.0), step(length(q - b), lw * 4.0));
        // Mittellinie zwischen den Punkten
        float t = dot(q - a, n);
        float side = abs(dot(q - a, float2(-n.y, n.x)));
        if (t > 0.0 && t < len) line = max(line, 0.6 * step(side, lw * 0.5) * step(length(q - mid), len * 0.5));
    } else if (p.source == 2) {
        float2 c = float2(p.glow.x, p.glow.y * asp);
        float r = length(q - c);
        line = step(abs(r - p.glow.z), lw);
        pt = step(r, lw * 4.0);
    }
    float3 col = acc.read(gid).rgb;
    col = mix(col, float3(1.0), max(line * 0.9, pt));
    acc.write(float4(col, 1.0), gid);
}
"""#
}
