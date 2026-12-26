// Metal-Kernels der RAW-Entwicklung (Station 2). Wird an `Shaders.source` angehängt.
// Eingabe: lineares (erweitertes) sRGB aus CIRAWFilter mit Lichterreserve über 1,0.

enum DevelopShaders {
    static let source = #"""

// ---------------------------------------------------------------- Entwicklung

struct DevParams {
    float exposure, contrast, highlights, shadows;
    float whites, blacks, clarity, dehaze;
    float vibrance, saturation, sharpenAmount, sharpenRadius;
    float sharpenDetail, sharpenMasking, vignette, shadowsByBlack;
    float4 hue[2];
    float4 sat[2];
    float4 lum[2];
    int mode;          // 0 = Bild, 1 = Schärfungsmaske (Schwarz-Weiß)
    int pad1, pad2, pad3;
};

constant float3 kLuma = float3(0.2126, 0.7152, 0.0722);
constant float kMid = -2.4739;  // log2(0.18)

// log2-Helligkeit als Grundlage für die Basisschichten (Pyramide).
kernel void logLuminance(texture2d<float, access::read>  src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float l = dot(max(src.read(gid).rgb, 0.0), kLuma);
    dst.write(float4(log2(max(l, 1e-6))), gid);
}

inline float sigmoid(float x) { return 1.0 / (1.0 + exp(-x)); }

// Streng monotones, weich begrenztes lokales Detail (Ableitung überall > 0).
// Im Gegensatz zu d * exp(-d^2) fällt diese Funktion für große |d| niemals ab und erzeugt
// daher keinerlei Tonwertumkehr (keine grauen Löcher/Solarisation in hellen Wolken) und keine Halos.
inline float softDetail(float d, float s) {
    return d / sqrt(1.0 + (d * d) / (s * s));
}

// Sanftes filmisches Rolloff nur für verbleibende Spitzenlichter nahe/über 1,0.
inline float3 filmicShoulder(float3 c, float knee) {
    float m = max(c.r, max(c.g, c.b));
    if (m <= knee) return c;
    float headroom = 1.0 - knee;
    float x = (m - knee) / max(headroom, 1e-4);
    float compressed = knee + headroom * (x / (1.0 + x));
    return c * (compressed / max(m, 1e-6));
}

inline float3 rgb2hsv(float3 c) {
    float mx = max(c.r, max(c.g, c.b)), mn = min(c.r, min(c.g, c.b));
    float d = mx - mn;
    float h = 0.0;
    if (d > 1e-6) {
        if (mx == c.r)      h = fmod((c.g - c.b) / d + 6.0, 6.0);
        else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
        else                h = (c.r - c.g) / d + 4.0;
    }
    return float3(h / 6.0, mx > 1e-6 ? d / mx : 0.0, mx);
}

inline float3 hsv2rgb(float3 c) {
    float3 k = fmod(float3(5.0, 3.0, 1.0) + c.x * 6.0, 6.0);
    return c.z - c.z * c.y * clamp(min(k, 4.0 - k), 0.0, 1.0);
}

// Gewicht der acht HSL-Bänder (Rot, Orange, Gelb, Grün, Aqua, Blau, Lila, Magenta) für einen Farbton.
constant float kBandHue[8] = { 0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 270.0, 300.0 };
inline float bandWeight(int i, float hueDeg) {
    float c = kBandHue[i];
    float prev = kBandHue[(i + 7) % 8], next = kBandHue[(i + 1) % 8];
    float dPrev = fmod(c - prev + 360.0, 360.0), dNext = fmod(next - c + 360.0, 360.0);
    float d = fmod(hueDeg - c + 540.0, 360.0) - 180.0;   // −180…180
    float w = d < 0.0 ? 1.0 + d / dPrev : 1.0 - d / dNext;
    w = clamp(w, 0.0, 1.0);
    return w * w * (3.0 - 2.0 * w);
}

inline float bandValue(constant float4 *a, int i) { return i < 4 ? a[0][i] : a[1][i - 4]; }

inline float gammaLum(float3 c) { return pow(max(dot(c, kLuma), 0.0), 1.0 / 2.2); }

// Farbmatrix je Bildpunkt (Zeilen r, g, b): Vorschau eines anderen Weißabgleichs, solange neu dekodiert wird.
struct ColorMatrix { float4 r, g, b; };

kernel void colorMatrix(texture2d<float, access::read>  src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant ColorMatrix &m [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 c = src.read(gid);
    dst.write(float4(dot(m.r.rgb, c.rgb), dot(m.g.rgb, c.rgb), dot(m.b.rgb, c.rgb), c.a), gid);
}

kernel void lumaOut(texture2d<float, access::read>  src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(float4(dot(max(src.read(gid).rgb, 0.0), kLuma)), gid);
}

kernel void develop(texture2d<float, access::read>   src     [[texture(0)]],
                    texture2d<float, access::sample> toneLvl [[texture(1)]],
                    texture2d<float, access::sample> clarLvl [[texture(2)]],
                    texture2d<float, access::write>  dst     [[texture(3)]],
                    constant DevParams &p [[buffer(0)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5) / size;
    float3 c = max(src.read(gid).rgb, 0.0);

    // 1. Belichtung
    float ex = exp2(p.exposure);
    c *= ex;
    float L = dot(c, kLuma);
    float maxC = max(c.r, max(c.g, c.b));
    float Llog = log2(max(L, 1e-6));

    // 2. Mehrskalige lokale Struktur (streng monoton über softDetail, ohne Tonwertumkehr/Krater in Wolken):
    //    clarBlur (~0,4 % Bildbreite) liefert feine Wolken-/Felszeichnung, baseBlur (~1,5 %) mittlere Plastizität.
    float baseBlur = toneLvl.sample(lin, uv).r + p.exposure;
    float clarBlur = clarLvl.sample(lin, uv).r + p.exposure;
    float fineDet  = softDetail(Llog - clarBlur, 0.38);
    float edgeGate = 1.0 / (1.0 + ((Llog - baseBlur) / 0.70) * ((Llog - baseBlur) / 0.70));
    float medDet   = softDetail(clarBlur - baseBlur, 0.42) * edgeGate;
    float structDet = fineDet + 0.55 * medDet;

    float tPix = Llog - kMid;
    float tPeak = log2(max(maxC, 1e-6)) - kMid;
    // Nur bei echten Spitzenlichtern (maxC > 0,78) den hellsten Kanal mitberücksichtigen,
    // damit blauer Himmel (maxC ≈ 0,45) nicht fälschlich als Lichter-Bereich abgedunkelt wird.
    float peakBlend = smoothstep(0.78, 1.25, maxC);
    float tHi = mix(tPix, max(tPix, tPeak - 0.15), peakBlend);

    // 3. Lichter:
    //    Greift erst oberhalb der oberen Mitteltöne (tHi > 0,50 EV ≈ L > 0,25) sanft und streng monoton ein.
    //    Helle Wolken bleiben weiß (werden nicht grau) und gewinnen durch hiStruct feine 3D-Innenzeichnung.
    float xHi = max(tHi - 0.50, 0.0);
    float phiHi = (xHi * xHi) / (xHi + 1.45);
    float wHiPos = smoothstep(0.0, 2.2, tHi);
    //    Zusätzlich eine weiche Schulter ab Mittelgrau (sättigt bei ~0,35 EV), damit −100 helle Flächen spürbar
    //    zurückholt statt nur die obersten Lichter: −50 entspricht etwa dem früheren −100.
    float xHiS = max(tHi, 0.0);
    float hiShoulder = (xHiS * xHiS) / (xHiS * xHiS + 0.9);
    float hiDelta = p.highlights < 0.0 ? (p.highlights * (0.78 * phiHi + 0.35 * hiShoulder))
                                       : (p.highlights * 0.85 * wHiPos);
    float wHiStruct = smoothstep(0.30, 1.55, tHi);
    float hiStruct = (p.highlights < 0.0 ? -p.highlights : 0.0) * wHiStruct * (0.90 * fineDet + 0.60 * medDet);

    // 4. Tiefen:
    //    Hebt dunkle Bereiche unterhalb von Mittelgrau monoton und begrenzt an (ohne Sensorrauschen/Banding
    //    im tiefsten Schwarz hochzuziehen) und erhält lokalen Schattenkontrast nur oberhalb der Rauschgrenze.
    float xSh = max(0.20 - tPix, 0.0);
    float deepFade = smoothstep(-10.5, -5.5, tPix);
    float phiSh = ((xSh * xSh) / (xSh * xSh * 0.32 + 2.2)) * deepFade;
    float wSh = (1.0 - smoothstep(-2.4, 0.25, tPix)) * deepFade;
    float wShStruct = wSh * smoothstep(-6.0, -2.5, tPix);
    float shDelta = p.shadows >= 0.0 ? (p.shadows * 0.78 * phiSh) : (p.shadows * 1.15 * wSh);
    float shStruct = (p.shadows > 0.0 ? p.shadows : 0.0) * wShStruct * (0.28 * fineDet + 0.14 * medDet);

    // 5. Kontrast (filmische S-Kurve um Mittelgrau)
    float cDelta = p.contrast * 0.38 * tPix * exp(-tPix * tPix / 16.0);

    // 6. Weiß und Schwarz (gezielte Weiß-/Schwarzpunkt-Führung)
    float wWh = smoothstep(-0.20, 2.4, tHi);
    float whDelta = p.whites * 0.85 * wWh;
    float wBl = (1.0 - smoothstep(-3.8, -0.25, tPix)) * deepFade;
    float blDelta = p.blacks * 0.95 * wBl;

    // 7. Klarheit (mehrskalige Struktur ohne Halos)
    float midW = exp(-tPix * tPix / (2.0 * 2.6 * 2.6));
    float clarDelta = p.clarity * (0.75 * fineDet + 0.45 * medDet) * midW;

    float outLog = Llog + cDelta + hiDelta + shDelta + whDelta + blDelta + hiStruct + shStruct + clarDelta;
    float toneGain = exp2(outLog - Llog);
    c *= toneGain;

    // 8. Kanal-Rekonstruktion nur in tatsächlich übersteuerten RAW-Spitzenlichtern (maxC > 1,05)
    if (p.highlights < 0.0 && maxC > 1.05) {
        float clipW = smoothstep(1.05, 2.0, maxC) * (-p.highlights);
        float LpostClip = dot(c, kLuma);
        c = mix(c, float3(LpostClip), clamp(clipW * 0.25, 0.0, 0.35));
    }

    // 9. Wahrnehmungsgerechte Farbsättigungs-Nachführung für Kontrast und aufgehellte Tiefen
    //    (Lichter bleiben farblich neutral, damit weiße Wolken nicht blaugrau verfärben).
    float Lpost = dot(c, kLuma);
    if (Lpost > 1e-6) {
        float chromaComp = 1.0 - p.contrast * 0.14
                         + (p.shadows > 0.0 ? p.shadows * 0.12 * wShStruct : 0.0);
        c = max(mix(float3(Lpost), c, clamp(chromaComp, 0.75, 1.25)), 0.0);
    }

    // 10. Dunst entfernen:
    //     Zieht atmosphärischen Schleier gegen eine helle Himmels-Referenz ab (statt gegen lokale Helligkeit,
    //     damit auch glatte Wolken/Himmel Tiefe und Kontrast gewinnen) und verstärkt mehrskalige Struktur.
    if (p.dehaze != 0.0) {
        float hazeZone = smoothstep(-5.0, -0.5, baseBlur);
        float curMax = max(c.r, max(c.g, c.b));
        float curMin = min(c.r, min(c.g, c.b));
        float darkRatio = curMin / max(max(curMax, 0.25), 1e-4);
        float veil = clamp(p.dehaze * 0.65 * hazeZone * mix(0.55, 1.0, darkRatio), -0.45, 0.72);
        float airlight = mix(0.75, 1.0, smoothstep(-1.5, 0.5, baseBlur));
        c = max((c - veil * airlight) / max(1.0 - veil, 0.20), 0.0);
        c *= exp2(p.dehaze * 0.85 * hazeZone * (fineDet + 0.80 * medDet));
    }

    // 11. Farbe: HSL-Bänder, Dynamik, Sättigung (wahrnehmungsgleichmäßig im Gamma-Raum, Helligkeit geschützt)
    float3 g = pow(max(c, 0.0), 1.0 / 2.2);
    float3 hsv = rgb2hsv(g);
    float hueDeg = hsv.x * 360.0;
    float dh = 0.0, ds = 0.0, dl = 0.0;
    for (int i = 0; i < 8; i++) {
        float w = bandWeight(i, hueDeg);
        dh += w * bandValue(p.hue, i);
        ds += w * bandValue(p.sat, i);
        dl += w * bandValue(p.lum, i);
    }
    // Weiches Sättigungs-Tor: verhindert harte dunkle Ränder an Wolkenkanten im blauen Himmel.
    float satGate = smoothstep(0.02, 0.22, hsv.y);
    if (abs(dh) > 1e-5 || abs(ds) > 1e-5) {
        hsv.x = fract(hsv.x + dh * satGate * (30.0 / 360.0));
        float s = hsv.y * (1.0 + ds * satGate);
        hsv.y = clamp(s, 0.0, 1.0);
        float lumBefore = dot(c, kLuma);
        c = pow(max(hsv2rgb(hsv), 0.0), 2.2);
        float lumAfter = dot(c, kLuma);
        if (lumAfter > 1e-6) {
            // Sanfte Luminanzkorrektur, damit stark gesättigtes Blau nicht künstlich übersteuert.
            c *= mix(1.0, clamp(lumBefore / lumAfter, 0.5, 1.8), 0.85);
        }
    }
    if (abs(dl) > 1e-5) {
        c *= exp2(dl * satGate * 1.1);
    }

    // Dynamik (Vibrance) und Sättigung im wahrnehmungsgerechten Luminanz-Chroma-Raum:
    // schont Hauttöne und bereits kräftige Farben, verhindert Kanal-Clipping.
    if (abs(p.vibrance) > 1e-5 || abs(p.saturation) > 1e-5) {
        float3 gp = pow(max(c, 0.0), 1.0 / 2.2);
        float yg = dot(gp, kLuma);
        float3 chroma = gp - yg;
        float curSat = rgb2hsv(gp).y;
        float skin = bandWeight(1, hueDeg);
        float vibWeight = (1.0 - pow(clamp(curSat, 0.0, 1.0), 1.3)) * (1.0 - 0.55 * skin) * smoothstep(0.01, 0.08, curSat);
        float satFactor = (1.0 + p.vibrance * 1.15 * vibWeight) * (1.0 + p.saturation);
        gp = max(yg + chroma * satFactor, 0.0);
        c = pow(gp, 2.2);
    }

    // Sanftes filmisches Rolloff nur für verbleibende Spitzenlichter nahe 1,0 (keine Abdunkelung weißer Wolken).
    c = filmicShoulder(c, 0.95);

    // 6. Schärfen: Unscharfmaskierung der Helligkeit, Detail dämpft große Ausschläge (Halos),
    //    Maskieren beschränkt auf Kanten (Sobel), damit Himmel und Wasser glatt bleiben.
    float mask = 1.0;
    if (p.sharpenAmount > 0.0 || p.mode == 1) {
        int2 mx = int2(src.get_width(), src.get_height()) - 1;
        float sigma = max(p.sharpenRadius, 0.3);
        float k = -0.5 / (sigma * sigma);
        float acc = 0.0, ws = 0.0, gx = 0.0, gy = 0.0;
        float center = 0.0;
        for (int j = -3; j <= 3; j++) {
            for (int i = -3; i <= 3; i++) {
                float v = gammaLum(src.read(uint2(clamp(int2(gid) + int2(i, j), int2(0), mx))).rgb * ex);
                float w = exp(float(i * i + j * j) * k);
                acc += w * v; ws += w;
                if (abs(i) <= 1 && abs(j) <= 1) {
                    float sw = (i == 0 || j == 0) ? 2.0 : 1.0;
                    gx += float(i) * sw * v;
                    gy += float(j) * sw * v;
                }
                if (i == 0 && j == 0) center = v;
            }
        }
        float d = center - acc / ws;
        float detail = p.sharpenDetail;
        d = mix(clamp(d, -0.015, 0.015), d, detail);
        float edge = length(float2(gx, gy)) / 4.0;
        float m0 = p.sharpenMasking * 0.12;
        mask = p.sharpenMasking > 0.0 ? smoothstep(m0, m0 + 0.03, edge) : 1.0;
        float yy = gammaLum(c);
        if (yy > 1e-5) {
            float y2 = max(yy + p.sharpenAmount * 2.0 * d * mask, 0.0);
            c *= pow(y2 / yy, 2.2);
        }
    }

    // 7. Vignette (negativ = Ränder dunkler)
    if (p.vignette != 0.0) {
        float2 q = (uv - 0.5) * 2.0;
        q.x *= size.x / size.y;
        float r2 = dot(q, q) / (1.0 + (size.x / size.y) * (size.x / size.y));
        c *= exp2(p.vignette * 1.5 * smoothstep(0.1, 1.0, r2));
    }

    if (p.mode == 1) c = float3(mask);
    dst.write(float4(c, 1.0), gid);
}
"""#
}
