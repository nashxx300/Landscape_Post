import Compression
import CoreGraphics
import Foundation
import Metal
import simd

// „Entfernen (Inhalt)“: setzt die Fläche aus echten Stücken der Umgebung zusammen (PatchMatch mit Abstimmung über
// mehrere Größenstufen, nach Wexler/Barnes/Newson). Gerechnet wird einmal in einem Fenster um den Strich; heraus kommt
// je Zelle ein Versatz zur Quelle. Dieser Plan steht im Projekt, damit Vorschau und Export dasselbe zeigen, und die
// Pixel selbst werden beim Rendern in voller Auflösung kopiert.

/// Füllplan eines Strichs: Raster über `box` (normiert), je Zelle der Versatz zur Quelle in Zellen.
public struct RepairFill: Codable, Equatable, Sendable {
    /// Lage im Bild: x0, y0, x1, y1 (normiert).
    public var box: [Double]
    public var width: Int
    public var height: Int
    /// Int16-Paare (dx, dy) zeilenweise, gepackt; `RepairFill.none` = hier gibt es keinen Versatz.
    public var data: Data
    /// Wofür der Plan gerechnet wurde (Strich, Rand, Versuch). Passt er nicht mehr, rechnet der Editor neu.
    public var key: String

    static let none = Int16.min
    static let maxSide = 1024

    init(box: [Double], width: Int, height: Int, offsets: [Int16], key: String) {
        self.box = box; self.width = width; self.height = height; self.key = key
        let raw = offsets.withUnsafeBytes { Data($0) }
        data = (try? (raw as NSData).compressed(using: .lzfse) as Data) ?? Data()
    }

    /// Entpackte Versätze; nil, wenn die Angaben nicht zusammenpassen (z. B. verfälschte Projektdatei).
    func offsets() -> [Int16]? {
        guard isPlausible else { return nil }
        // In einen Puffer fester Größe entpacken: Eine präparierte Datei kann sich so nicht aufblähen.
        var out = [Int16](repeating: 0, count: width * height * 2 + 1)
        let size = width * height * 4
        let got = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress, let q = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, size + 1, q, src.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard got == size else { return nil }
        out.removeLast()
        return out
    }

    /// Platzhalter: Der Plan wird noch gerechnet, solange bleibt die Stelle unverändert.
    public static let pending = RepairFill(box: [], width: 0, height: 0, offsets: [], key: "")
    public var isPending: Bool { width == 0 }

    var isPlausible: Bool {
        width > 0 && height > 0 && width <= Self.maxSide && height <= Self.maxSide && data.count <= 8 << 20
            && box.count == 4 && box.allSatisfy { $0.isFinite && $0 >= -0.01 && $0 <= 1.01 } && box[2] > box[0] && box[3] > box[1]
    }
}

extension RepairStroke {
    /// Kennung der Angaben, von denen der Füllplan abhängt (über Programmstarts hinweg gleich).
    public var fillKey: String {
        var h: UInt64 = 0xcbf29ce484222325
        func add(_ v: UInt64) { h = (h ^ v) &* 0x100000001b3; h ^= h >> 29 }
        for p in points { for c in p { add(c.bitPattern) } }
        add(radius.bitPattern); add((expand ?? 0).bitPattern); add(UInt64(bitPattern: Int64(variant ?? 0)))
        if let d = maskData { add(UInt64(d.count)); for b in d { add(UInt64(b)) } }
        return String(h, radix: 16)
    }
    /// „Entfernen (Inhalt)“ ohne passenden Füllplan. Alte Projekte ganz ohne Plan bleiben, wie sie waren.
    public var needsFill: Bool { mode == .inpaint && fill != nil && fill?.key != fillKey }

    /// Anderer Versuch für „Entfernen (Inhalt)“; Striche aus älteren Projekten bekommen dabei erstmals einen Plan.
    public mutating func tryVariant(_ v: Int) {
        variant = v
        if fill == nil { fill = .pending }
    }
}

enum ContentFillShaders {
    static let source = #"""

// ---------------------------------------------------------------- Entfernen (Inhalt)

struct FillParams { int radius; int jump; uint seed; float vertical; int2 size; float minKnown; float sharp; float texture; float border; float known; float pad; };

static inline uint fillHash(uint x) { x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16; return x; }

// Fenster aus dem Bild holen: Mittel über die Zellfläche, Gamma-Werte (Abstände wie gesehen); a = 1 bekannt, 0 Loch.
kernel void fillCrop(texture2d<float, access::sample> src  [[texture(0)]],
                     texture2d<float, access::sample> mask [[texture(1)]],
                     texture2d<float, access::write>  dst  [[texture(2)]],
                     constant float4 &box [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 cell = (box.zw - box.xy) / float2(dst.get_width(), dst.get_height());
    float3 sum = float3(0.0);
    float m = 0.0;
    for (int y = 0; y < 6; y++) for (int x = 0; x < 6; x++) {
        float2 uv = box.xy + (float2(gid) + (float2(x, y) + 0.5) / 6.0) * cell;
        sum += clamp(src.sample(lin, uv).rgb, 0.0, 8.0);
        m = max(m, mask.sample(lin, uv).r);
    }
    dst.write(float4(pow(sum / 36.0, 1.0 / 2.2), m > 0.01 ? 0.0 : 1.0), gid);
}

// Struktur: wie stark sich benachbarte Zellen unterscheiden (waagrecht, senkrecht), gemittelt über die Umgebung.
kernel void fillTexture(texture2d<float, access::read>  known [[texture(0)]],
                        texture2d<float, access::write> dst   [[texture(1)]],
                        constant int &reach [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(known.get_width(), known.get_height()) - 1;
    const float3 L = float3(0.3, 0.59, 0.11);
    float2 s = float2(0.0); float n = 0.0;
    for (int y = -reach; y <= reach; y++) for (int x = -reach; x <= reach; x++) {
        int2 q = int2(gid) + int2(x, y);
        if (any(q < 0) || any(q >= mx)) continue;
        float4 c = known.read(uint2(q)), r = known.read(uint2(q + int2(1, 0))), u = known.read(uint2(q + int2(0, 1)));
        if (c.a < 0.5 || r.a < 0.5 || u.a < 0.5) continue;
        s += abs(float2(dot(r.rgb - c.rgb, L), dot(u.rgb - c.rgb, L))); n += 1.0;
    }
    dst.write(float4(n > 0.0 ? s / n : float2(0.0), 0.0, 1.0), gid);
}

// Halbe Größe: nur bekannte Pixel mitteln; bekannt ist eine Zelle nur, wenn alle vier es sind.
kernel void fillHalf(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float3 s = float3(0.0); float n = 0.0, all = 1.0;
    for (int k = 0; k < 4; k++) {
        float4 c = src.read(uint2(min(int2(gid) * 2 + int2(k & 1, k >> 1), mx)));
        s += c.rgb * c.a; n += c.a; all = min(all, c.a);
    }
    dst.write(float4(n > 0.0 ? s / n : float3(0.0), all), gid);
}

// r = 1: Ausschnitt um den Pixel ist ganz bekannt (taugt als Quelle), g = 1: Ausschnitt berührt das Loch (Ziel).
kernel void fillAreas(texture2d<float, access::read>  known [[texture(0)]],
                      texture2d<float, access::write> dst   [[texture(1)]],
                      constant FillParams &P [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 p = int2(gid);
    bool inside = p.x >= P.radius && p.y >= P.radius && p.x < P.size.x - P.radius && p.y < P.size.y - P.radius;
    bool hit = false;
    for (int y = -P.radius; y <= P.radius; y++) for (int x = -P.radius; x <= P.radius; x++) {
        int2 q = p + int2(x, y);
        if (any(q < 0) || any(q >= P.size)) continue;
        if (known.read(uint2(q)).a < 0.5) hit = true;
    }
    dst.write(float4(inside && !hit ? 1.0 : 0.0, hit ? 1.0 : 0.0, 0, 0), gid);
}

// Abstand jeder Zelle zum Rand des Lochs (Jump Flooding): zuerst Keime, dann mit halbierter Sprungweite.
kernel void fillSeeds(texture2d<float, access::read>  known [[texture(0)]],
                      texture2d<float, access::write> dst   [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    dst.write(known.read(gid).a > 0.5 ? float4(float2(gid), 0.0, 1.0) : float4(0.0, 0.0, 1e6, 0.0), gid);
}
kernel void fillFlood(texture2d<float, access::read>  src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant int &jump [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 size = int2(dst.get_width(), dst.get_height());
    float4 best = src.read(gid);
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int2 n = int2(gid) + int2(x, y) * jump;
        if (any(n < 0) || any(n >= size)) continue;
        float4 v = src.read(uint2(n));
        if (v.a < 0.5) continue;
        float d = length(v.xy - float2(gid));
        if (best.a < 0.5 || d < best.z) best = float4(v.xy, d, 1.0);
    }
    dst.write(best, gid);
}

static inline float fillDistance(texture2d<float, access::read> cur, texture2d<float, access::read> tx, int2 p, int2 q, constant FillParams &P, float limit) {
    float sum = 0.0, n = 0.0;
    for (int y = -P.radius; y <= P.radius; y++) {
        for (int x = -P.radius; x <= P.radius; x++) {
            int2 a = p + int2(x, y);
            if (any(a < 0) || any(a >= P.size)) continue;
            float4 c = cur.read(uint2(a));
            if (c.a <= 0.0) continue;
            float3 d = c.rgb - cur.read(uint2(q + int2(x, y))).rgb;
            float2 t = tx.read(uint2(a)).rg - tx.read(uint2(q + int2(x, y))).rg;
            sum += c.a * (dot(d, d) + P.texture * dot(t, t)); n += c.a;
        }
    }
    float side = float(2 * P.radius + 1);
    if (n < P.minKnown * side * side) return 1e9;
    // Wiese, Wasser, Fels werden mit der Entfernung feiner: Quellen auf ähnlicher Höhe bevorzugen.
    float dy = float(q.y - p.y) / float(P.size.y);
    return sum / n + P.vertical * dy * dy;
}

// Zuordnung verbessern: Vorschläge der Nachbarn (Sprungweite) und zufällige Suche in kleiner werdenden Kreisen.
kernel void fillMatch(texture2d<float, access::read>  cur   [[texture(0)]],
                      texture2d<float, access::read>  areas [[texture(1)]],
                      texture2d<float, access::read>  nnf   [[texture(2)]],
                      texture2d<float, access::read>  tx    [[texture(3)]],
                      texture2d<float, access::write> dst   [[texture(4)]],
                      constant FillParams &P [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 p = int2(gid);
    if (areas.read(gid).g < 0.5) { dst.write(float4(float2(p), 0.0, 1.0), gid); return; }
    float4 old = nnf.read(gid);
    int2 best = int2(old.xy);
    float bestD = 1e9;
    bool have = old.a > 0.5;
    if (have) bestD = fillDistance(cur, tx, p, best, P, bestD);
    for (int k = 0; k < 8; k++) {
        int2 d = int2(k < 3 ? -1 : k < 5 ? 0 : 1, k < 3 ? k - 1 : k == 3 ? -1 : k == 4 ? 1 : k - 6) * P.jump;
        int2 n = p + d;
        if (any(n < 0) || any(n >= P.size)) continue;
        float4 v = nnf.read(uint2(n));
        if (v.a < 0.5) continue;
        int2 q = int2(v.xy) - d;
        if (any(q < 0) || any(q >= P.size) || areas.read(uint2(q)).r < 0.5) continue;
        float D = fillDistance(cur, tx, p, q, P, bestD);
        if (D < bestD) { bestD = D; best = q; have = true; }
    }
    uint h = fillHash(gid.x * 1973u + gid.y * 9277u + P.seed * 26699u);
    float reach = float(max(P.size.x, P.size.y));
    int tries = have ? 0 : -12;   // ohne Zuordnung erst einmal überall suchen
    while (reach >= 1.0) {
        h = fillHash(h + 0x9e3779b9u); float rx = float(h & 0xffffu) / 65535.0 * 2.0 - 1.0;
        h = fillHash(h + 0x9e3779b9u); float ry = float(h & 0xffffu) / 65535.0 * 2.0 - 1.0;
        int2 q = (have ? best : p) + int2(float2(rx, ry) * reach);
        if (tries >= 0) reach *= 0.5; else tries++;
        if (any(q < 0) || any(q >= P.size) || areas.read(uint2(q)).r < 0.5) continue;
        float D = fillDistance(cur, tx, p, q, P, bestD);
        if (D < bestD || !have) { bestD = D; best = q; have = true; }
    }
    dst.write(float4(float2(best), bestD, have ? 1.0 : 0.0), gid);
}

// Lochpixel neu bestimmen: alle Ausschnitte, die ihn überdecken, stimmen mit ihrer Quelle ab. Wer näher am Rand
// liegt, zählt mehr: So wächst das Bild von außen nach innen und passt an den Rand.
kernel void fillVote(texture2d<float, access::read>  cur   [[texture(0)]],
                     texture2d<float, access::read>  known [[texture(1)]],
                     texture2d<float, access::read>  nnf   [[texture(2)]],
                     texture2d<float, access::read>  depth [[texture(3)]],
                     texture2d<float, access::read>  tx0   [[texture(4)]],
                     texture2d<float, access::write> txOut [[texture(5)]],
                     texture2d<float, access::write> dst   [[texture(6)]],
                     constant FillParams &P [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 k = known.read(gid);
    if (k.a > 0.5) { dst.write(float4(k.rgb, P.known), gid); txOut.write(tx0.read(gid), gid); return; }
    int2 p = int2(gid);
    float low = 1e9, mean = 0.0, n = 0.0;
    for (int y = -P.radius; y <= P.radius; y++) for (int x = -P.radius; x <= P.radius; x++) {
        int2 c = p + int2(x, y);
        if (any(c < 0) || any(c >= P.size)) continue;
        float4 v = nnf.read(uint2(c));
        if (v.a < 0.5 || v.z > 1e8) continue;
        low = min(low, v.z); mean += v.z; n += 1.0;
    }
    if (n < 0.5) { dst.write(float4(cur.read(gid).rgb, 0.0), gid); txOut.write(float4(0.0), gid); return; }
    float sigma = max(mean / n * P.sharp, 1e-6), here = depth.read(gid).z;
    float3 sum = float3(0.0); float2 tsum = float2(0.0); float w = 0.0;
    for (int y = -P.radius; y <= P.radius; y++) for (int x = -P.radius; x <= P.radius; x++) {
        int2 o = int2(x, y), c = p + o;
        if (any(c < 0) || any(c >= P.size)) continue;
        float4 v = nnf.read(uint2(c));
        if (v.a < 0.5 || v.z > 1e8) continue;
        int2 q = int2(v.xy) - o;
        if (any(q < 0) || any(q >= P.size)) continue;
        float g = exp(-(v.z - low) / sigma) * pow(P.border, here - depth.read(uint2(c)).z);
        sum += known.read(uint2(q)).rgb * g; tsum += tx0.read(uint2(q)).rg * g; w += g;
    }
    txOut.write(float4(tsum / max(w, 1e-9), 0.0, 1.0), gid);
    dst.write(float4(sum / max(w, 1e-9), 1.0), gid);
}

// Zuordnung auf die doppelte Größe übertragen.
kernel void fillGrow(texture2d<float, access::read>  coarse [[texture(0)]],
                     texture2d<float, access::read>  areas  [[texture(1)]],
                     texture2d<float, access::write> dst    [[texture(2)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    if (areas.read(gid).g < 0.5) { dst.write(float4(float2(gid), 0.0, 1.0), gid); return; }
    int2 half_ = min(int2(gid) / 2, int2(coarse.get_width(), coarse.get_height()) - 1);
    float4 v = coarse.read(uint2(half_));
    int2 q = int2(v.xy) * 2 + int2(gid) % 2;
    bool ok = v.a > 0.5 && all(q >= 0) && all(q < int2(dst.get_width(), dst.get_height())) && areas.read(uint2(q)).r > 0.5;
    dst.write(float4(float2(ok ? q : int2(gid)), 0.0, ok ? 1.0 : 0.0), gid);
}

// Ergebnis: je Zelle der Versatz des besten Ausschnitts, der sie überdeckt.
kernel void fillPick(texture2d<float, access::read>  areas [[texture(0)]],
                     texture2d<float, access::read>  nnf   [[texture(1)]],
                     texture2d<float, access::read>  cur   [[texture(2)]],
                     texture2d<float, access::write> dst   [[texture(3)]],
                     constant FillParams &P [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 p = int2(gid);
    if (areas.read(gid).g < 0.5) { dst.write(float4(0.0), gid); return; }
    float3 want = cur.read(gid).rgb;
    float best = 1e9; int2 off = int2(0); bool have = false;
    for (int y = -P.radius; y <= P.radius; y++) for (int x = -P.radius; x <= P.radius; x++) {
        int2 o = int2(x, y), c = p + o;
        if (any(c < 0) || any(c >= P.size) || areas.read(uint2(c)).g < 0.5) continue;
        float4 v = nnf.read(uint2(c));
        int2 q = int2(v.xy) - o;
        if (v.a < 0.5 || any(q < 0) || any(q >= P.size)) continue;
        // Farbe wie abgestimmt, sonst der Ausschnitt, der am besten passt und in dessen Mitte die Zelle liegt.
        float3 e = cur.read(uint2(q)).rgb - want;
        float d = dot(e, e) + v.z * 0.5 + 1e-5 * float(x * x + y * y);
        if (d < best) { best = d; off = q - p; have = true; }
    }
    dst.write(float4(float2(off), best, have ? 1.0 : 0.0), gid);
}

// ---- Rendern

// Farbe aus der Quelle; an Nähten zwischen zwei Stücken über eine Zelle überblendet. a = 0: hier gibt es keinen Plan.
static inline float4 fillCopy(texture2d<float, access::sample> cur, texture2d<float, access::read> plan, constant float4 &box, float2 uv) {
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 size = float2(cur.get_width(), cur.get_height());
    float2 n = float2(plan.get_width(), plan.get_height());
    float2 cell = (box.zw - box.xy) / n;
    float2 g = (uv - box.xy) / cell - 0.5;
    float2 f = fract(g);
    int2 i = int2(floor(g));
    float3 sum = float3(0.0); float w = 0.0;
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1), c = i + o;
        if (any(c < 0) || any(c >= int2(n))) continue;
        float4 v = plan.read(uint2(c));
        if (v.a < 0.5) continue;
        float g2 = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
        float2 off = round(v.xy * cell * size) / size;   // ganze Pixel: die Kopie bleibt scharf
        sum += cur.sample(lin, uv + off).rgb * g2; w += g2;
    }
    return w > 1e-4 ? float4(sum / w, 1.0) : float4(0.0);
}

// Unterschied am Rand (Bild − Kopie), damit Helligkeit und Farbe innen weich angeglichen werden.
kernel void fillDiff(texture2d<float, access::sample> cur  [[texture(0)]],
                     texture2d<float, access::read>   mask [[texture(1)]],
                     texture2d<float, access::read>   plan [[texture(2)]],
                     texture2d<float, access::write>  dst  [[texture(3)]],
                     constant float4 &box [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    if (mask.read(gid).r >= 0.01) { dst.write(float4(0.0), gid); return; }
    float4 s = fillCopy(cur, plan, box, uv);
    if (s.a < 0.5) { dst.write(float4(0.0), gid); return; }
    float3 t = cur.sample(lin, uv).rgb, d = t - s.rgb;
    float3 dg = sign(t) * pow(abs(t), 1.0 / 2.2) - sign(s.rgb) * pow(abs(s.rgb), 1.0 / 2.2);
    float w = exp(-dot(dg, dg) / (2.0 * 0.12 * 0.12)) + 1e-4;
    dst.write(float4(d * w, w), gid);
}

kernel void fillCompose(texture2d<float, access::sample> cur    [[texture(0)]],
                        texture2d<float, access::read>   mask   [[texture(1)]],
                        texture2d<float, access::read>   plan   [[texture(2)]],
                        texture2d<float, access::read>   filled [[texture(3)]],
                        texture2d<float, access::write>  dst    [[texture(4)]],
                        constant float4 &box [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float4 c = cur.sample(lin, uv);
    // Auch der weiche Pinselrand wird fast ganz ersetzt, sonst bleibt dort ein Schleier vom Objekt stehen.
    float m = smoothstep(0.01, 0.3, mask.read(gid).r);
    if (m <= 0.0) { dst.write(c, gid); return; }
    float4 s = fillCopy(cur, plan, box, uv);
    if (s.a < 0.5) { dst.write(c, gid); return; }
    dst.write(float4(mix(c.rgb, max(s.rgb + filled.read(gid).rgb, 0.0), m), c.a), gid);
}
"""#
}

struct FillParams {
    var radius: Int32, jump: Int32 = 1, seed: UInt32 = 0, vertical: Float
    var size: SIMD2<Int32>, minKnown: Float = 0, sharp: Float = 1, texture: Float = 30, border: Float = 1.3, known: Float = 4, pad: Float = 0
}

extension LightEngine {
    /// Rechnet den Füllplan für einen Strich auf dem Bild `tex` (Stand unter der Reparaturebene). nil, wenn nichts zu
    /// füllen ist oder rundherum zu wenig Bild übrig bleibt. `earlier` = Striche, die davor schon auf der Ebene sind.
    /// Dauert einen Moment, nicht auf dem Hauptthread aufrufen.
    public func contentFill(for s: RepairStroke, in below: MTLTexture, after earlier: [RepairStroke] = []) -> RepairFill? {
        let (tex, mask) = fillInput(for: s, in: below, after: earlier)
        guard let hole = maskBounds(mask) else { return nil }
        let variant = s.variant ?? 0
        let window = FillWindow(hole: hole, imageWidth: Double(tex.width), imageHeight: Double(tex.height), variant: variant)
        let solver = FillSolver(ctx, radius: variant % 4 == 1 ? 4 : 3)
        solver.prepare(tex, mask, window)
        // Grob mehrere Anläufe, der stimmigste gewinnt; „Anderer Versuch“ nimmt andere Startwerte.
        let start = UInt32(truncatingIfNeeded: 7 + variant * 7919)
        let last = solver.known.count - 1
        var best = (0..<6).map { solver.solve(last, from: nil, seed: start &+ UInt32($0) * 1009) }
            .map { ($0, energy($0)) }.min { $0.1 < $1.1 }!.0
        for level in stride(from: last - 1, through: 0, by: -1) {
            best = solver.solve(level, from: best.nnf, seed: start &+ UInt32(level) * 101)
        }
        return plan(solver.offsets(of: best), window, key: s.fillKey)
    }

    /// Bild mit den früheren Strichen und die Maske dieses Strichs (beides unter der Sperre).
    private func fillInput(for s: RepairStroke, in below: MTLTexture,
                           after earlier: [RepairStroke]) -> (tex: MTLTexture, mask: MTLTexture) {
        lock.lock(); defer { lock.unlock() }
        var tex = below
        if !earlier.isEmpty {
            var a = Adjustment(kind: .repair); a.repairs = earlier
            let cb = ctx.queue.makeCommandBuffer()!
            tex = repairTexture(cb, below, a)
            cb.commit(); cb.waitUntilCompleted()
        }
        return (tex, strokeMask(s, tex.width, tex.height))
    }

    /// Fenster um das Loch, in dem gerechnet wird: Lage im Bild und Größe in Zellen.
    private struct FillWindow {
        let imageWidth, imageHeight: Double
        let box: CGRect
        let width, height: Int
        /// Größte Ausdehnung des Lochs in Zellen.
        let holeCells: Double

        init(hole: CGRect, imageWidth: Double, imageHeight: Double, variant: Int) {
            self.imageWidth = imageWidth
            self.imageHeight = imageHeight
            let extent = max(hole.width, hole.height)
            // Das Loch wird höchstens 220 Zellen groß; kleine Stellen rechnen in Bildpixeln.
            let scale = min(1, 220 / extent)
            let reach = max(extent * [1.2, 1.2, 0.7, 2.0][variant % 4], 60 / scale)
            var box = hole.insetBy(dx: -reach, dy: -reach)
            box = box.intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            self.box = box
            width = min(RepairFill.maxSide, max(16, Int((box.width * scale).rounded())))
            height = min(RepairFill.maxSide, max(16, Int((box.height * scale).rounded())))
            holeCells = extent * scale
        }

        /// Das Fenster normiert: x0, y0, x1, y1.
        var normalized: SIMD4<Float> {
            SIMD4(Float(box.minX / imageWidth), Float(box.minY / imageHeight),
                  Float(box.maxX / imageWidth), Float(box.maxY / imageHeight))
        }
    }

    /// Die PatchMatch-Rechnung eines Fensters: Größenstufen und der laufende Command-Buffer.
    private final class FillSolver {
        private let ctx: MetalContext
        private let radius: Int32
        private var cb: MTLCommandBuffer
        /// Bekanntes Bild und seine Struktur je Größenstufe (0 = fein).
        private(set) var known: [MTLTexture] = []
        private var textures: [MTLTexture] = []
        /// Ausdehnung des Lochs in Zellen auf der gröbsten Stufe.
        private var holeCells = 0.0

        init(_ ctx: MetalContext, radius: Int32) {
            self.ctx = ctx
            self.radius = radius
            cb = ctx.queue.makeCommandBuffer()!
        }

        private func flush() { cb.commit(); cb.waitUntilCompleted(); cb = ctx.queue.makeCommandBuffer()! }

        /// Holt das Fenster aus dem Bild und legt die Größenstufen an.
        func prepare(_ tex: MTLTexture, _ mask: MTLTexture, _ window: FillWindow) {
            let nbox = window.normalized
            known = [ctx.makeTexture(window.width, window.height, .rgba32Float)]
            ctx.dispatch(cb, "fillCrop", [tex, mask, known[0]]) { $0.set(nbox, 0) }
            // Stufen, bis das Loch nur noch wenige Zellen misst.
            holeCells = window.holeCells
            while holeCells > 14, min(known.last!.width, known.last!.height) > 28 {
                let p = known.last!
                known.append(ctx.makeTexture((p.width + 1) / 2, (p.height + 1) / 2, .rgba32Float))
                ctx.dispatch(cb, "fillHalf", [p, known.last!])
                holeCells /= 2
            }
            // Struktur auf jeder Stufe aus dem bekannten Bild; der Umkreis wächst mit der Stufe nicht mit.
            textures = known.map { k -> MTLTexture in
                let t = ctx.makeTexture(k.width, k.height, .rgba32Float)
                ctx.dispatch(cb, "fillTexture", [k, t]) { $0.set(Int32(2), 0) }
                return t
            }
            flush()
        }

        /// Eine Stufe rechnen; `from` = Zuordnung der gröberen Stufe (nil = ganz von vorn).
        func solve(_ level: Int, from coarse: MTLTexture?, seed start: UInt32) -> Solution {
            let k = known[level], tx0 = textures[level]
            func tex() -> MTLTexture { ctx.makeTexture(k.width, k.height, .rgba32Float) }
            var seed = start
            var params = FillParams(radius: radius, vertical: 0.1, size: SIMD2(Int32(k.width), Int32(k.height)))
            let areas = ctx.makeTexture(k.width, k.height, .rgba16Float)
            ctx.dispatch(cb, "fillAreas", [k, areas]) { $0.set(params, 0) }
            let depth = borderDistance(k)
            var nnf = tex(), nnf2 = tex(), cur = tex(), cur2 = tex(), tx = tex(), tx2 = tex()
            if let coarse {
                ctx.dispatch(cb, "fillGrow", [coarse, areas, nnf])
                ctx.dispatch(cb, "fillVote", [k, k, nnf, depth, tx0, tx, cur]) { $0.set(params, 0) }
            } else {
                // Gröbste Stufe: von außen nach innen wachsen, am Anfang ist nur der Rand bekannt.
                ctx.fill(nnf, white: false)
                ctx.dispatch(cb, "fillVote", [k, k, nnf, depth, tx0, tx, cur]) { $0.set(params, 0) }
            }
            let rounds = coarse == nil ? Int(holeCells / 2) + 14 : max(5, 4 + level * 2)
            for r in 0..<rounds {
                params.minKnown = coarse == nil && r < rounds - 8 ? 0.25 : 0
                params.sharp = r < rounds - 2 ? 1 : 0.3
                for jump in [Int32(8), 4, 2, 1] where jump < 8 || r == 0 {
                    params.jump = jump; seed &+= 1; params.seed = seed
                    ctx.dispatch(cb, "fillMatch", [cur, areas, nnf, tx, nnf2]) { $0.set(params, 0) }
                    swap(&nnf, &nnf2)
                }
                ctx.dispatch(cb, "fillVote", [cur, k, nnf, depth, tx0, tx2, cur2]) { $0.set(params, 0) }
                swap(&cur, &cur2); swap(&tx, &tx2)
                if level == 0 || r % 4 == 3 { flush() }
            }
            flush()
            return Solution(nnf: nnf, image: cur, areas: areas, params: params)
        }

        /// Abstand jeder Zelle zum Rand des Lochs (Jump Flooding).
        private func borderDistance(_ k: MTLTexture) -> MTLTexture {
            func tex() -> MTLTexture { ctx.makeTexture(k.width, k.height, .rgba32Float) }
            var depth = tex()
            ctx.dispatch(cb, "fillSeeds", [k, depth])
            var step = Int32(1)
            while Int(step) * 2 < max(k.width, k.height) { step *= 2 }
            while step >= 1 {
                let t = tex()
                ctx.dispatch(cb, "fillFlood", [depth, t]) { $0.set(step, 0) }
                depth = t; step /= 2
            }
            return depth
        }

        /// Je Zelle der Versatz zur Quelle (a = 1 gültig), auf die CPU geholt.
        func offsets(of best: Solution) -> [SIMD4<Float>] {
            let w = known[0].width, h = known[0].height
            let pick = ctx.makeTexture(w, h, .rgba32Float), shared = ctx.makeTexture(w, h, .rgba32Float, storage: .shared)
            ctx.dispatch(cb, "fillPick", [best.areas, best.nnf, best.image, pick]) { $0.set(best.params, 0) }
            ctx.encodeCopy(cb, pick, to: shared)
            cb.commit(); cb.waitUntilCompleted()
            var px = [SIMD4<Float>](repeating: .zero, count: w * h)
            px.withUnsafeMutableBytes { shared.getBytes($0.baseAddress!, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
            return px
        }
    }

    /// Schneidet die Versätze auf den belegten Teil zu (nur er wird gespeichert); nil, wenn keiner gültig ist.
    private func plan(_ px: [SIMD4<Float>], _ window: FillWindow, key: String) -> RepairFill? {
        let w = window.width, h = window.height, box = window.box
        let W = window.imageWidth, H = window.imageHeight
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where px[y * w + x].w > 0.5 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0, y1 >= y0 else { return nil }
        let cw = x1 - x0 + 1, ch = y1 - y0 + 1
        var out = [Int16](repeating: RepairFill.none, count: cw * ch * 2)
        for y in 0..<ch {
            for x in 0..<cw {
                let v = px[(y + y0) * w + x + x0]
                guard v.w > 0.5 else { continue }
                out[(y * cw + x) * 2] = Int16(v.x); out[(y * cw + x) * 2 + 1] = Int16(v.y)
            }
        }
        let sx = box.width / Double(w), sy = box.height / Double(h)
        return RepairFill(box: [(box.minX + Double(x0) * sx) / W, (box.minY + Double(y0) * sy) / H,
                                (box.minX + Double(x1 + 1) * sx) / W, (box.minY + Double(y1 + 1) * sy) / H],
                          width: cw, height: ch, offsets: out, key: key)
    }

    private struct Solution { var nnf, image, areas: MTLTexture; var params: FillParams }

    /// Mittlerer Unterschied der Zielausschnitte zu ihrer Quelle (kleiner = stimmiger).
    private func energy(_ s: Solution) -> Float {
        let w = s.nnf.width, h = s.nnf.height
        let shared = ctx.makeTexture(w, h, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.encodeCopy(cb, s.nnf, to: shared)
        cb.commit(); cb.waitUntilCompleted()
        var px = [SIMD4<Float>](repeating: .zero, count: w * h)
        px.withUnsafeMutableBytes { shared.getBytes($0.baseAddress!, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        var sum: Float = 0, n: Float = 0
        for y in 0..<h { for x in 0..<w {
            let v = px[y * w + x]
            if v.w < 0.5 { sum += 1; n += 1 } else if v.x != Float(x) || v.y != Float(y) { sum += min(v.z, 1); n += 1 }
        } }
        return n > 0 ? sum / n : .infinity
    }

    /// Umfang der Maske in Pixeln (nil = leer).
    private func maskBounds(_ mask: MTLTexture) -> CGRect? {
        let w = mask.width, h = mask.height
        let shared = ctx.makeTexture(w, h, .r16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.encodeCopy(cb, mask, to: shared)
        cb.commit(); cb.waitUntilCompleted()
        var px = [Float16](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { shared.getBytes($0.baseAddress!, bytesPerRow: w * 2, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        px.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w where p[y * w + x] > 0.01 {
                    if x < x0 { x0 = x }; if x > x1 { x1 = x }
                    if y < y0 { y0 = y }; y1 = y
                }
            }
        }
        return x1 < x0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// Füllplan als Textur (Versatz in Zellen, a = 1 gültig), zwischengespeichert.
    func planTexture(_ f: RepairFill) -> MTLTexture? {
        var hs = Hasher()
        hs.combine(allBytes: f.data); hs.combine(f.width); hs.combine(f.height)
        let key = hs.finalize()
        if let t = fillPlans[key] { return t }
        guard let o = f.offsets() else { return nil }
        var px = [SIMD4<Float>](repeating: .zero, count: f.width * f.height)
        for i in 0..<px.count where o[i * 2] != RepairFill.none { px[i] = SIMD4(Float(o[i * 2]), Float(o[i * 2 + 1]), 0, 1) }
        let t = ctx.makeTexture(f.width, f.height, .rgba32Float, storage: .shared)
        px.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, f.width, f.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: f.width * 16) }
        if fillPlans.count > 64 { fillPlans.removeAll() }
        fillPlans[key] = t
        return t
    }
}
