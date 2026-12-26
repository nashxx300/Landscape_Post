import Foundation

// Rechenart 2 der Entwicklung: Analysebilder, Tonwert-Tabellen, Schulter für die Lichterreserve.
// Wird nach `DevelopShaders` und `DevelopShaders2Color` an die Bibliothek angehängt.

/// Weiche Schulter auf dem hellsten Kanal: y = x bis `knee`, darüber logarithmisch bis 1,0 bei `max`.
/// Alles außerhalb der Entwicklung bleibt so bei 0…1; Ebenen holen die Reserve mit der Umkehrung zurück.
enum Shoulder {
    static let knee: Float = 0.9
    /// Höchster linearer Wert bei RAW (Reserve).
    static let reserveMax: Float = 8
    /// Krümmung, bei der die Steigung am Knie 1 ist (Halbierung).
    static func curve(max m: Float) -> Float {
        var lo = -9.0, hi = 14.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2, a = exp(mid)
            if Double(1 - knee) * a / log1p(a * Double(m - knee)) < 1 { lo = mid } else { hi = mid }
        }
        return Float(exp((lo + hi) / 2))
    }
    static let reserveCurve = curve(max: reserveMax)
}

/// Muss `ShoulderParams` im Shader entsprechen.
struct ShoulderGPU {
    var max = Shoulder.reserveMax, curve = Shoulder.reserveCurve
    var reserve: Int32 = 0, pad: Int32 = 0
}

enum DevelopShaders2 {
    static let source = #"""

// ---------------------------------------------------------------- Entwicklung, Rechenart 2

struct ShoulderParams { float max; float curve; int reserve; int pad; };

constant float kWhiteT = 2.4739;    // t des Werts 1,0 (t = log2(L / 0,18))
constant float kKnee = 0.9;
constant int kLutN = 1024;
constant float kLutLo = -14.0, kLutHi = 7.0;

inline float3 shoulderCompress(float3 c, float M, float a) {
    float m = max(c.r, max(c.g, c.b));
    if (m <= kKnee) return c;
    float y = kKnee + (1.0 - kKnee) * log(1.0 + a * (min(m, M) - kKnee)) / log(1.0 + a * (M - kKnee));
    // Selbst auf half runden: das Schreiben in rgba16Float schneidet sonst ab, und nahe 1 zählt jede Stufe,
    // wenn eine Ebene die Schulter wieder zurückrechnet.
    return float3(half3(c * (y / m)));
}

// Umkehrung von `shoulderCompress` (Ebenen rechnen wieder auf den linearen Werten).
kernel void shoulderExpand(texture2d<float, access::read_write> t [[texture(0)]],
                           constant ShoulderParams &s [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    float m = max(c.r, max(c.g, c.b));
    if (m <= kKnee) return;
    float u = (min(m, 1.0) - kKnee) / (1.0 - kKnee);
    float x = kKnee + (exp(u * log(1.0 + s.curve * (s.max - kKnee))) - 1.0) / s.curve;
    t.write(float4(c.rgb * (x / m), c.a), gid);
}

// ---------------------------------------------------------------- Farbe über Weiß (Rechenart 3, beim Dekodieren)

// Hellster Kanal als log2, für das weichgezeichnete Gewicht.
kernel void highlightPeak(texture2d<float, access::read>  src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float3 c = src.read(gid).rgb;
    dst.write(float4(log2(max(max(c.r, max(c.g, c.b)), 0.25))), gid);
}

// full = log2 des Werts, ab dem die volle Wirkung gilt (nahe der Übersteuerungsgrenze).
kernel void highlightFade(texture2d<float, access::read_write> t [[texture(0)]],
                          texture2d<float, access::sample> area [[texture(1)]],
                          constant float &full [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= t.get_width() || gid.y >= t.get_height()) return;
    float4 c = t.read(gid);
    float m = max(c.r, max(c.g, c.b));
    if (m <= 1.0) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(t.get_width(), t.get_height());
    // Stärke und Zielfarbe kommen aus der Umgebung (kein harter Rand), wirken aber nur auf selbst helle Punkte
    // (kein Hof um Äste und Gräser).
    float b = area.sample(lin, uv).r;
    float w = smoothstep(1.0, 1.25, m) * smoothstep(full - 2.0, full - 1.4, b);
    if (w <= 0.0) return;
    // Wie eine Filmkurve je Kanal: der mittlere hebt sich früh, der kleinste wenig und spät (Orange → Gelb → Weiß).
    // Nur anheben, was darunter liegt: blasser Himmel behält seine Farbe.
    float u = smoothstep(full - 1.8, full - 0.5, b);
    float3 r = c.rgb / m;
    // Lage zwischen kleinstem (0) und hellstem Kanal (1): so bleibt die Zuordnung beim Kanaltausch stetig.
    float low = min(r.r, min(r.g, r.b));
    float3 place = (r - low) / max(1.0 - low, 0.05);
    float3 target = mix(float3(mix(0.08, 0.3, u)), float3(mix(0.42, 0.67, u)), smoothstep(0.05, 0.45, place));
    // Rosa und Violett (auch der kleinste Kanal stark) bleiben, nur Orange und Rot wandern Richtung Gelb.
    target = mix(target, r, smoothstep(0.32, 0.5, low));
    float3 n = mix(r, max(r, target), w);
    // Kein Lila zum Kern hin: in warmem Licht bleibt Grün über Blau.
    if (n.r > n.b) n.g = max(n.g, mix(n.g, mix(n.b, n.r, 0.1), w * u));
    n *= m;
    // Helligkeit bleibt: sonst würde der Rand heller als der ganz übersteuerte Kern.
    n *= dot(max(c.rgb, 0.0), kLuma) / max(dot(max(n, 0.0), kLuma), 1e-6);
    t.write(float4(n, c.a), gid);
}

// ---------------------------------------------------------------- Analysebilder

// Verkleinern um höchstens den Faktor 2 (vier bilineare Abgriffe).
kernel void analysisShrink(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write>  dst [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(dst.get_width(), dst.get_height());
    float4 acc = 0.0;
    for (int j = 0; j < 2; j++)
        for (int i = 0; i < 2; i++)
            acc += src.sample(lin, (float2(gid) + float2(0.25 + 0.5 * i, 0.25 + 0.5 * j)) / size);
    dst.write(acc * 0.25, gid);
}

kernel void analysisLog(texture2d<float, access::read>  src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float l = dot(max(src.read(gid).rgb, 0.0), kLuma);
    dst.write(float4(log2(max(l, 1e-6)) - kMid), gid);
}

kernel void guidedMoments(texture2d<float, access::read>  src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float t = src.read(gid).r;
    dst.write(float4(t, t * t, 0.0, 0.0), gid);
}

struct BoxParams { int2 step; int radius; int pad; };

kernel void guidedBox(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant BoxParams &b [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float4 acc = 0.0;
    for (int i = -b.radius; i <= b.radius; i++)
        acc += src.read(uint2(clamp(int2(gid) + i * b.step, int2(0), mx)));
    dst.write(acc / float(2 * b.radius + 1), gid);
}

// a = var / (var + eps): an Kanten (var > eps) folgt die Basis dem Bild (kein Saum), in Flächen dem Mittel.
kernel void guidedCoeffs(texture2d<float, access::read>  src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant float &eps [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float2 m = src.read(gid).rg;
    float var = max(m.y - m.x * m.x, 0.0);
    // Gewichtet ablegen (a·w, b·w, w) mit w = var + eps: beim Mitteln zählen die Fenster über Kanten mehr als die
    // flachen daneben, sonst zöge deren Mittel als Saum über die Kante.
    dst.write(float4(var, m.x * eps, var + eps, 0.0), gid);
}

kernel void guidedPack(texture2d<float, access::read>  tone [[texture(0)]],
                       texture2d<float, access::read>  clar [[texture(1)]],
                       texture2d<float, access::write> dst  [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float3 t = tone.read(gid).rgb, c = clar.read(gid).rgb;
    dst.write(float4(t.xy / t.z, c.xy / c.z), gid);
}

// Spitze und Dunstboden der auf höchstens 64 px verkleinerten Helligkeit: hellste Fläche (kein einzelnes Glanzlicht)
// und die Helligkeit, unter der nur 3 % der Flächen liegen. Dazu das Schwarz des Motivs für „Tiefen“: 10 % ohne
// reines Schwarz, damit ein Rahmen oder wenige dunkle Äste nicht zählen.
kernel void analysisPeak(texture2d<float, access::read>  src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x != 0 || gid.y != 0) return;
    const int bins = 128;
    int hist[128] = {};
    float m = -20.0;
    for (uint y = 0; y < src.get_height(); y++)
        for (uint x = 0; x < src.get_width(); x++) {
            float t = src.read(uint2(x, y)).r;
            m = max(m, t);
            hist[clamp(int((t + 10.0) * 8.0), 0, bins - 1)]++;
        }
    int need = int(src.get_width() * src.get_height()) * 3 / 100, i = 0;
    for (int sum = hist[0]; sum <= need && i < bins - 1; ) sum += hist[++i];
    int rest = int(src.get_width() * src.get_height()) - hist[0], j = 1;
    for (int sum = hist[1]; sum <= rest / 10 && j < bins - 1; ) sum += hist[++j];
    // Zwischen den Stufen anteilig, sonst springt die Wirkung zwischen ähnlichen Bildern.
    int below = 0;
    for (int k = 1; k < j; k++) below += hist[k];
    float black = (float(j) + float(rest / 10 - below) / float(max(hist[j], 1))) / 8.0 - 10.0;
    dst.write(float4(m, min((float(i) + 0.5) / 8.0 - 10.0, m), min(black, m), 0.0), gid);
}

// ---------------------------------------------------------------- Tonwert-Tabellen

// A: Lichter und Tiefen (an der Basis ausgewertet, lokaler Kontrast bleibt).
// Ab Rechenart 3 (byBlack) richtet sich „Tiefen“ plus bei tiefem Schwarz F nach dem Bild statt nach fester Lage
// und darf dort bis 3 EV öffnen.
inline float toneA(float t, float h, float s, float P, float F, bool byBlack) {
    float d = 0.0;
    if (h < 0.0) {
        float u = clamp((t - 0.1) / (P - 0.1), 0.0, 1.0);
        d += h * ((P - kWhiteT + 0.10) * u * u + 0.6 * 6.75 * u * u * (1.0 - u));
    } else {
        d += h * (0.45 * smoothstep(0.0, 1.7, t) - 0.25 * smoothstep(1.7, kWhiteT, t));
    }
    // k: 0 = normaler Umfang (wie Rechenart 2), 1 = Gegenlicht mit tiefem Vordergrund.
    float k = byBlack && s > 0.0 ? smoothstep(6.0, 7.8, -F) : 0.0;
    float G = clamp(F, -9.0, -6.0);
    // Obere Grenze rückt nach unten (dunkle Wolken gehen kaum mit), die untere folgt dem Schwarz des Bildes.
    float upper = smoothstep(mix(-3.2, -6.0, k), mix(0.2, -0.6, k), t);
    float lower = smoothstep(mix(-8.5, G - 4.5, k), mix(-4.0, G - 1.5, k), t);
    float amount = 1.5 + 1.5 * k * smoothstep(6.5, 8.5, -F);
    d += s * (1.0 - upper) * mix(0.2, 1.0, lower) * (s > 0.0 ? amount : 1.1);
    return t + d;
}

// B: Kontrast, Weiß- und Schwarzpunkt (je Bildpunkt auf dem Ergebnis von A).
inline float toneB(float t, float c, float wh, float bl) {
    float d = 0.0;
    if (t > 0.0) {
        float x = min(t / kWhiteT, 1.0);
        d += c * 1.4 * x * (1.0 - x);
    } else {
        d -= c * 0.75 * (-t / 3.0) * exp(1.0 + t / 3.0);
    }
    d += wh * (wh > 0.0 ? 0.8 : 0.65) * smoothstep(0.75, kWhiteT, t);
    d += bl * (bl < 0.0 ? 2.0 : 1.3) * (1.0 - smoothstep(-7.0, -2.6, t));
    return t + d;
}

// Dunst entfernen: Liegt der dunkelste Teil des Bildes (Boden F) angehoben, wandert er nach unten; Weiß bleibt.
// Nie mehr als ein Anteil des Umfangs bis zur Spitze P, damit gleichmäßige Flächen nicht absaufen.
inline float hazeStretch(float t, float amount, float F, float P) {
    float range = min(P, kWhiteT) - F;
    if (amount <= 0.0 || range < 0.05) return 0.0;
    float depth = amount * min(2.2, 0.6 * min(max(F + 4.5, 0.0), range));
    return -depth * (1.0 - smoothstep(F, F + min(2.6, range), t));
}

// Mindeststeigung 0,08, von t = 0 nach außen neu aufsummiert: keine Tonwertumkehr in keiner Kombination.
inline void makeMonotone(thread float *v) {
    const float minStep = 0.08 * (kLutHi - kLutLo) / float(kLutN - 1);
    const int i0 = 682;    // t = 0
    float prev = v[i0];
    for (int i = i0 + 1; i < kLutN; i++) {
        float raw = v[i];
        v[i] = v[i - 1] + max(raw - prev, minStep);
        prev = raw;
    }
    prev = v[i0];
    for (int i = i0 - 1; i >= 0; i--) {
        float raw = v[i];
        v[i] = v[i + 1] - max(prev - raw, minStep);
        prev = raw;
    }
}

inline float lutArray(thread const float *v, float t) {
    float f = clamp((t - kLutLo) / (kLutHi - kLutLo) * float(kLutN - 1), 0.0, float(kLutN - 1));
    int i = min(int(f), kLutN - 2);
    return mix(v[i], v[i + 1], f - float(i));
}

// Außerhalb der Tabelle mit Steigung 1 weiter.
inline float lutRead(texture2d<float, access::read> lut, uint row, float t) {
    float tc = clamp(t, kLutLo, kLutHi);
    float f = (tc - kLutLo) / (kLutHi - kLutLo) * float(kLutN - 1);
    int i = min(int(f), kLutN - 2);
    return mix(lut.read(uint2(i, row)).r, lut.read(uint2(i + 1, row)).r, f - float(i)) + (t - tc);
}

// Zeile 0 = A, Zeile 1 = B, Zeile 2 = Schulter (Höchstwert, Krümmung). Ein Thread rechnet alles.
kernel void toneLUT(texture2d<float, access::read>  peak [[texture(0)]],
                    texture2d<float, access::write> lut  [[texture(1)]],
                    constant DevParams &p [[buffer(0)]],
                    constant ShoulderParams &s [[buffer(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (gid.x != 0 || gid.y != 0) return;
    float P = clamp(peak.read(uint2(0)).r + p.exposure, kWhiteT, kWhiteT + 3.0);
    float v[1024];
    float F = peak.read(uint2(0)).b + p.exposure;
    for (int i = 0; i < kLutN; i++) {
        float t = mix(kLutLo, kLutHi, float(i) / float(kLutN - 1));
        v[i] = toneA(t, p.highlights, p.shadows, P, F, p.shadowsByBlack > 0.5);
    }
    makeMonotone(v);
    for (int i = 0; i < kLutN; i++) lut.write(float4(v[i]), uint2(i, 0));
    float aW = lutArray(v, kWhiteT);
    float haze = max(p.dehaze, 0.0), floorT = lutArray(v, peak.read(uint2(0)).g + p.exposure);
    float peakT = lutArray(v, peak.read(uint2(0)).r + p.exposure);
    for (int i = 0; i < kLutN; i++) {
        float t = mix(kLutLo, kLutHi, float(i) / float(kLutN - 1));
        v[i] = toneB(t, p.contrast + 0.4 * haze, p.whites, p.blacks - 0.3 * haze) + hazeStretch(t, haze, floorT, peakT);
    }
    makeMonotone(v);
    for (int i = 0; i < kLutN; i++) lut.write(float4(v[i]), uint2(i, 1));
    float M = s.max, a = s.curve;
    if (s.reserve == 0) {
        // Ohne Reserve nur so viel Schulter, wie Belichtung und Regler über Weiß hinausschieben.
        M = exp2(clamp(p.exposure + lutArray(v, aW) - kWhiteT, 0.0, 3.0));
        a = 0.0;
        if (M > 1.001) {
            float lo = -9.0, hi = 14.0;
            for (int i = 0; i < 40; i++) {
                float mid = 0.5 * (lo + hi), x = exp(mid);
                if ((1.0 - kKnee) * x < log(1.0 + x * (M - kKnee))) lo = mid; else hi = mid;
            }
            a = exp(0.5 * (lo + hi));
        }
    }
    lut.write(float4(M), uint2(0, 2));
    lut.write(float4(a), uint2(1, 2));
}

// ---------------------------------------------------------------- Entwickeln

kernel void develop2(texture2d<float, access::sample> src  [[texture(0)]],
                     texture2d<float, access::sample> base [[texture(1)]],   // aT, bT, aC, bC
                     texture2d<float, access::sample> band [[texture(2)]],   // Helligkeit der Analyse (t)
                     texture2d<float, access::read>   lut  [[texture(3)]],
                     texture2d<float, access::sample> veil [[texture(4)]],
                     texture2d<float, access::write>  dst  [[texture(5)]],
                     constant DevParams &p [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5) / size;
    float3 c = max(src.read(gid).rgb, 0.0);

    // 1. Belichtung (in der Analyse eine reine Verschiebung)
    float ex = exp2(p.exposure);
    float tRaw = log2(max(dot(c, kLuma), 1e-6)) - kMid;
    c *= ex;
    float tPix = tRaw + p.exposure;
    float maxC = max(c.r, max(c.g, c.b));
    float4 ab = base.sample(lin, uv);
    float baseT = ab.x * tRaw + ab.y + p.exposure;
    // Kräftig gefärbte Spitzenlichter: der hellste Kanal zählt mit.
    float off = (max(tPix, log2(max(maxC, 1e-6)) - kMid - 0.15) - tPix) * smoothstep(0.78, 1.25, maxC);

    // 2. Ton A (Lichter, Tiefen) an der Basis, Ton B (Kontrast, Weiß, Schwarz) am Bildpunkt
    float tA = baseT + off;
    float t1 = tPix + lutRead(lut, 0, tA) - tA;
    float tB = t1 + off;
    float outT = t1 + lutRead(lut, 1, tB) - tB;
    float toneEV = outT - tPix;

    // 3. Ein gemeinsames Strukturbudget für Klarheit und Dunst (nur aus der Analyse, kein Pixelrauschen)
    //    Nach unten schwächer: unter etwa −1 kehrte sich feine Zeichnung um.
    float g = 1.9 * tanh((p.clarity * (p.clarity > 0.0 ? 1.6 : 0.85) + max(p.dehaze, 0.0) * 0.45) / 1.9);
    if (g != 0.0) {
        float I = band.sample(lin, uv).r;
        float toneBase = ab.x * I + ab.y, clarBase = ab.z * I + ab.w;
        float gate = (I - toneBase) / 0.70;
        float Df = softDetail(I - clarBase, 0.38);
        float Dm = softDetail(clarBase - toneBase, 0.42) / (1.0 + gate * gate);
        float midW = exp(-tPix * tPix / (2.0 * 2.6 * 2.6));
        outT += g * (0.9 * Df + 0.5 * Dm) * midW;
    }
    c *= exp2(outT - tPix);

    // Übersteuerte RAW-Spitzen beim Zurückholen etwas entfärben.
    if (p.highlights < 0.0 && maxC > 1.05) {
        float clipW = smoothstep(1.05, 2.0, maxC) * (-p.highlights);
        c = mix(c, float3(dot(c, kLuma)), clamp(clipW * 0.25, 0.0, 0.35));
    }

    // 4. Dunst, 5. Farbe, 6. Schärfen
    if (p.dehaze != 0.0)
        // Der Schleier geht durch dieselben Tonwerte wie das Bild, sonst hinge die Stärke an Lichtern und Tiefen.
        c = dehaze2(c, p.dehaze, veil.sample(lin, uv).r * ex * exp2(toneEV), baseT + toneEV);
    c = color2(c, p);
    float mask = 1.0;
    if (p.sharpenAmount > 0.0 || p.mode == 1) c = sharpen2(c, src, gid, p, ex, mask);

    // 7. Vignette
    if (p.vignette != 0.0) {
        float2 q = (uv - 0.5) * 2.0;
        q.x *= size.x / size.y;
        float r2 = dot(q, q) / (1.0 + (size.x / size.y) * (size.x / size.y));
        c *= exp2(p.vignette * 1.5 * smoothstep(0.1, 1.0, r2));
    }

    // 8. Schulter zuletzt
    if (p.mode == 1) {
        c = float3(mask);
    } else {
        c = max(c, 0.0);
        float M = lut.read(uint2(0, 2)).r;
        c = M > 1.001 ? shoulderCompress(c, M, lut.read(uint2(1, 2)).r) : min(c, 1.0);
    }
    dst.write(float4(c, 1.0), gid);
}
"""#
}
