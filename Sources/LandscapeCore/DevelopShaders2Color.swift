import Metal

// Rechenart 2: Dunst, Farbe und Schärfen. Wird nach DevelopShaders (DevParams, rgb2hsv, kLuma, gammaLum)
// und vor DevelopShaders2 an die Bibliothek gehängt.
enum DevelopShaders2Color {
    static let source = #"""

// ---------------------------------------------------------------- Rechenart 2: Dunst

struct DH2Pass { int dx, dy, radius, op; };   // op: 0 Minimum, 1 Maximum, 2 Mittel

kernel void dh2MinChannel(texture2d<float, access::read>  src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float3 c = max(src.read(gid).rgb, 0.0);
    dst.write(float4(min(c.r, min(c.g, c.b))), gid);
}

// Separierbarer Filter (eine Richtung je Durchgang), Rand wird wiederholt.
kernel void dh2Filter(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant DH2Pass &p [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float4 acc = src.read(gid);
    if (p.op == 2) acc = float4(0.0);
    for (int i = -p.radius; i <= p.radius; i++) {
        float4 v = src.read(uint2(clamp(int2(gid) + i * int2(p.dx, p.dy), int2(0), mx)));
        acc = p.op == 0 ? min(acc, v) : (p.op == 1 ? max(acc, v) : acc + v);
    }
    dst.write(p.op == 2 ? acc / float(2 * p.radius + 1) : acc, gid);
}

// Momente für den Guided Filter: (I, p, I², I·p), Führung I = Gamma-Helligkeit, p = Schleier.
kernel void dh2Moments(texture2d<float, access::read>  rgb [[texture(0)]],
                       texture2d<float, access::read>  val [[texture(1)]],
                       texture2d<float, access::write> dst [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float I = pow(dot(max(rgb.read(gid).rgb, 0.0), kLuma), 1.0 / 2.2);
    float p = val.read(gid).r;
    dst.write(float4(I, p, I * I, I * p), gid);
}

kernel void dh2Coef(texture2d<float, access::read>  src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    constant float &eps [[buffer(0)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 m = src.read(gid);
    float a = (m.w - m.x * m.y) / (max(m.z - m.x * m.x, 0.0) + eps);
    dst.write(float4(a, m.y - a * m.x, 0.0, 0.0), gid);
}

kernel void dh2Apply(texture2d<float, access::read>  ab  [[texture(0)]],
                     texture2d<float, access::read>  rgb [[texture(1)]],
                     texture2d<float, access::write> dst [[texture(2)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float I = pow(dot(max(rgb.read(gid).rgb, 0.0), kLuma), 1.0 / 2.2);
    float2 k = ab.read(gid).rg;
    dst.write(float4(max(k.x * I + k.y, 0.0)), gid);
}

// c: linear, nach Belichtung und Tonkurve; amount −1…1; veil (Schleier) und baseT (geglättete EV um Mittelgrau)
// übergibt der Hauptkernel schon mit demselben Ton-Faktor wie c: veil × Belichtung × Tonverstärkung,
// baseT + Belichtung + Tonverschiebung in EV.
inline float3 dehaze2(float3 c, float amount, float veil, float baseT) {
    float mx = max(c.r, max(c.g, c.b)), mn = min(c.r, min(c.g, c.b));
    if (amount < 0.0) {   // weicher Schleier wie in Rechenart 1
        float tb = baseT - 2.4739;   // log2-Helligkeit
        float zone = smoothstep(-5.0, -0.5, tb);
        float ratio = mn / max(max(mx, 0.25), 1e-4);
        float v = min(-amount * 0.65 * zone * mix(0.55, 1.0, ratio), 0.45);
        float air = mix(0.75, 1.0, smoothstep(-1.5, 0.5, tb));
        return (c + v * air) / (1.0 + v);
    }
    // Über Weiß (RAW-Reserve) wird auf den hellsten Kanal normiert: Spitzen werden nicht weiter gespreizt.
    float norm = max(mx, 1.0);
    float3 x = c / norm;
    float Lb = 0.18 * exp2(baseT) / norm;
    float v = max(min(veil / norm, 0.92 * mn / norm), 0.0);
    // Stärke: 0,32 bei 25, 0,54 bei 50, 0,70 bei 100 (mehr macht aus unscharfen Zweigen vor Weiß harte Flecken).
    // Den Rest erledigen die Tonwerte (`hazeStretch`).
    // Dunkler Vordergrund (unter −3,5 EV) bleibt; kräftige Farben (Schleier klein gegen den hellsten Kanal) bekommen
    // weniger. Die Stärke wächst nie mit der Helligkeit des Bildpunkts gegenüber dem Schleier, sonst kippen weiche
    // Verläufe (Ringe um unscharfe Zweige).
    float omega = 0.70 * (1.0 - pow(1.0 - saturate(amount), 2.15)) * smoothstep(-3.5, -0.8, baseT)
                * mix(0.4, 1.0, saturate(v / max(0.92 * mx / norm, 1e-5)));
    float ov = omega * v;
    if (ov <= 1e-6) return c;
    float3 J = max((x - ov) / (1.0 - ov), 0.0);
    // Sättigung mindestens zu 35 % zurücknehmen (Mischung aus Abziehen und Skalieren); bei fast neutralen Tönen,
    // die durch das Abziehen sonst bunt würden (Streifen im Dämmerungshimmel), so weit, dass sie höchstens um
    // 70 % · amount gesättigter werden.
    float Yx = dot(x, kLuma), YJ = dot(J, kLuma);
    if (Yx > 1e-6) {
        float sx = 1.0 - min(x.r, min(x.g, x.b)) / max(max(x.r, max(x.g, x.b)), 1e-6);
        float sJ = 1.0 - min(J.r, min(J.g, J.b)) / max(max(J.r, max(J.g, J.b)), 1e-6);
        float back = sJ - sx > 1e-5 ? clamp((sJ - sx * (1.0 + 0.7 * amount)) / (sJ - sx), 0.35, 1.0) : 0.35;
        J = mix(J, x * (YJ / Yx), back);
    }
    // Verlorene Helligkeit nur teilweise als Faktor zurückgeben: in Mitteltönen zu 72 %, in hellem Dunst zu 35 %,
    // damit sich die Töne dort spreizen. Der Faktor hängt am Schleier, nicht an der Basis des Bildpunkts: innerhalb
    // einer Fläche gleichen Schleiers ist er konstant, der Kontrast bleibt. Deutlich über dem Schleier liegende
    // Töne werden nie aufgehellt (höchstens zum Anteil e). Beides wächst mit der Helligkeit,
    // also keine Tonwertumkehr; Weiß bleibt Weiß.
    float e = 0.72 - 0.37 * smoothstep(0.45, 0.8, veil / norm);
    float G = pow((1.0 - 0.92 * omega * min(v / 0.92, 0.97)) / (1.0 - 0.92 * omega), e);
    float m = max(J.r, max(J.g, J.b));
    float mc = max(x.r, max(x.g, x.b));
    float k = mix(0.93, e, smoothstep(1.2, 2.5, mc / max(v / 0.92, 1e-4)));
    if (m > 1e-6) J *= min(m * G, pow(mc, k) * pow(m, 1.0 - k)) / m;
    return J * norm;
}

// ---------------------------------------------------------------- Rechenart 2: Farbe

// Bandmitten: Rot, Orange, Gelb, Grün, Aqua, Blau, Lila, Magenta. Blau 217 statt 218, damit auch Himmel
// bei 205° noch mindestens 85 % des Reglers bekommt.
constant float kBandHue2[8] = { 0.0, 30.0, 55.0, 100.0, 165.0, 217.0, 268.0, 312.0 };
inline float bandWeight2(int i, float hueDeg) {
    float c = kBandHue2[i];
    float prev = kBandHue2[(i + 7) % 8], next = kBandHue2[(i + 1) % 8];
    float dPrev = fmod(c - prev + 360.0, 360.0), dNext = fmod(next - c + 360.0, 360.0);
    float d = fmod(hueDeg - c + 540.0, 360.0) - 180.0;
    float w = clamp(d < 0.0 ? 1.0 + d / dPrev : 1.0 - d / dNext, 0.0, 1.0);
    return w * w * (3.0 - 2.0 * w);
}

inline float3 color2(float3 c, constant DevParams &p) {
    c = max(c, 0.0);
    float3 hsv = rgb2hsv(pow(c, 1.0 / 2.2));
    float hueDeg = hsv.x * 360.0;
    float dh = 0.0, ds = 0.0, dl = 0.0;
    for (int i = 0; i < 8; i++) {
        float w = bandWeight2(i, hueDeg);
        dh += w * bandValue(p.hue, i);
        ds += w * bandValue(p.sat, i);
        dl += w * bandValue(p.lum, i);
    }
    // Weiches Tor: blasse Töne wirken anteilig mit, Grau bleibt unberührt.
    float gate = 1.0 - exp(-pow(hsv.y / 0.16, 1.2));
    if (abs(dh) > 1e-5) {
        float before = dot(c, kLuma);
        hsv.x = fract(hsv.x + dh * gate * (30.0 / 360.0));
        c = pow(max(hsv2rgb(hsv), 0.0), 2.2);
        float after = dot(c, kLuma);
        if (after > 1e-6) c *= mix(1.0, clamp(before / after, 0.5, 1.8), 0.85);
    }
    // Luminanz mit eigenem, weicherem Tor: blasser Himmel am Horizont geht allmählich mit (kein heller Streifen).
    if (abs(dl) > 1e-5) c *= exp2(dl * (1.0 - exp(-pow(hsv.y / 0.30, 1.3))) * 1.1);

    // Alle Sättigungswünsche in einem Faktor.
    float3 g = pow(c, 1.0 / 2.2);
    float cur = rgb2hsv(g).y;
    float w = (1.0 - pow(saturate(cur), 1.3)) * (1.0 - 0.55 * bandWeight2(1, hueDeg)) * smoothstep(0.01, 0.08, cur);
    float vib = 1.0 + p.vibrance * (p.vibrance > 0.0 ? 1.15 : 0.95) * w;
    // Kontrast und Dunst bringen etwas Farbe mit; bei Dunst wie Dynamik, damit kräftige Farben nicht überziehen.
    float share = 1.0 + 0.12 * p.contrast + max(p.dehaze, 0.0) * (0.1 + 0.2 * w);
    float f = max((1.0 + ds * gate) * (1.0 + p.saturation) * vib * share, 0.0);
    if (f == 1.0) return c;
    float y = dot(g, kLuma);
    float3 chroma = g - y;
    if (f > 1.0) {
        // Weich begrenzen: kein Kanal erreicht 0 (höchstens ein Viertel des kleinsten) oder 1 (bzw. das Maximum).
        float gMax = max(g.r, max(g.g, g.b)), gMin = min(g.r, min(g.g, g.b));
        float lo = 0.25 * gMin, hi = max(gMax, 0.9 + 0.1 * gMax);
        float room = 1e3;
        for (int i = 0; i < 3; i++) {
            if (chroma[i] > 1e-6)       room = min(room, (hi - y) / chroma[i]);
            else if (chroma[i] < -1e-6) room = min(room, (y - lo) / -chroma[i]);
        }
        room = max(room - 1.0, 0.0);
        f = room > 1e-5 ? 1.0 + room * (1.0 - exp(-(f - 1.0) / room)) : 1.0;
    }
    return pow(max(y + chroma * f, 0.0), 2.2);
}

// ---------------------------------------------------------------- Rechenart 2: Schärfen

// src: linear, vor der Belichtung; c: entwickelter Wert. mask: Maskierung (für die Ansicht mode 1).
inline float3 sharpen2(float3 c, texture2d<float, access::sample> src, uint2 gid,
                       constant DevParams &p, float ex, thread float &mask) {
    mask = 1.0;
    if (p.sharpenAmount <= 0.0 && p.mode != 1) return c;
    constexpr sampler lin(coord::pixel, filter::linear, address::clamp_to_edge);
    float sigma = max(p.sharpenRadius, 0.3);
    float stride = max(1.0, sigma / 1.1);
    float k = -0.5 * stride * stride / (sigma * sigma);
    float2 pos = float2(gid) + 0.5;
    float acc = 0.0, ws = 0.0, gx = 0.0, gy = 0.0, center = 0.0;
    for (int j = -3; j <= 3; j++) {
        for (int i = -3; i <= 3; i++) {
            float v = gammaLum(max(src.sample(lin, pos + float2(i, j) * stride).rgb, 0.0) * ex);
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
    // Detail niedrig: kleine Ausschläge (Rauschen) ausblenden und Säume begrenzen.
    float low = 1.0 - saturate(p.sharpenDetail);
    float t = 0.012 * low;
    if (t > 0.0) d *= mix(1.0, d * d / (d * d + t * t), low * low);
    d = mix(d, 0.02 * tanh(d / 0.02), low);
    // Maskieren: ab 0 stetig einblenden, Schwelle wächst mit dem Regler.
    float m = saturate(p.sharpenMasking);
    if (m > 0.0) {
        float hi = 0.02 + 0.12 * m;
        float edge = length(float2(gx, gy)) / 4.0;
        mask = 1.0 - saturate(1.6 * m) * (1.0 - smoothstep(0.06 * m * m, hi, edge));
    }
    float yy = gammaLum(c);
    if (yy > 1e-5 && p.sharpenAmount > 0.0) {
        float rel = clamp(yy / max(center, 1e-4), 0.5, 2.0);
        float y2 = max(yy + p.sharpenAmount * 2.0 * d * rel * mask, 0.0);
        c *= pow(y2 / yy, 2.2);
    }
    return c;
}
"""#
}

/// Muss `DH2Pass` im Shader entsprechen.
private struct DH2Pass { var dx: Int32, dy: Int32, radius: Int32, op: Int32 }

extension Developer {
    private func dh2Filter(_ src: MTLTexture, radius: Int, op: Int32, _ cb: MTLCommandBuffer) -> MTLTexture {
        var cur = src
        for (dx, dy) in [(Int32(1), Int32(0)), (0, 1)] {
            let next = ctx.makeTexture(src.width, src.height, src.pixelFormat)
            let pass = DH2Pass(dx: dx, dy: dy, radius: Int32(radius), op: op)
            ctx.dispatch(cb, "dh2Filter", [cur, next]) { $0.set(pass, 0) }
            cur = next
        }
        return cur
    }

    /// Geglättete Koeffizienten (a, b) eines Guided Filters: legt `value` kantentreu an die Helligkeit an.
    private func guidedCoefficients(_ rgb: MTLTexture, value: MTLTexture, radius: Int, eps: Float,
                                    _ cb: MTLCommandBuffer) -> MTLTexture {
        let moments = ctx.makeTexture(rgb.width, rgb.height, .rgba32Float)
        ctx.dispatch(cb, "dh2Moments", [rgb, value, moments])
        let mean = dh2Filter(moments, radius: radius, op: 2, cb)
        let ab = ctx.makeTexture(rgb.width, rgb.height, .rgba32Float)
        ctx.dispatch(cb, "dh2Coef", [mean, ab]) { $0.set(eps, 0) }
        return dh2Filter(ab, radius: radius, op: 2, cb)
    }

    /// Schleierkarte (r16Float, Größe des linearen Analysebildes): kleinster Kanal, örtliche Öffnung
    /// (Minimum, dann Maximum: Kanten bleiben, wo sie sind, kein Saum am Horizont), kantentreu geglättet.
    func veilTexture(_ rgb: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        let radius = max(1, Int((0.015 * Double(max(rgb.width, rgb.height))).rounded()))
        let minCh = ctx.makeTexture(rgb.width, rgb.height, .r16Float)
        ctx.dispatch(cb, "dh2MinChannel", [rgb, minCh])
        let opened = dh2Filter(dh2Filter(minCh, radius: radius, op: 0, cb), radius: radius, op: 1, cb)
        let ab = guidedCoefficients(rgb, value: opened, radius: radius, eps: 0.01, cb)
        let veil = ctx.makeTexture(rgb.width, rgb.height, .r16Float)
        ctx.dispatch(cb, "dh2Apply", [ab, rgb, veil])
        // Zwei Analyse-Pixel aufweiten: beim Vergrößern bekommt die helle Seite einer Kante sonst zu wenig Schleier
        // (heller Saum). Die dunkle Seite schützt die Begrenzung auf den kleinsten Kanal des Bildpunkts.
        return dh2Filter(veil, radius: 2, op: 1, cb)
    }
}
