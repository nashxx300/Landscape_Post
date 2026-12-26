import Foundation
import Metal
import simd

enum SkyShaders2 {
    static let source = #"""

// ---------------------------------------------------------------- Himmelsmaske ab Rechenart 3 (Kanten)

inline float skyGamma(float3 c) { return pow(clamp(dot(c, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0), 1.0 / 2.2); }

// Helligkeit (Gamma) und größter waagrechter Sprung: Grundlage für feine dunkle Strukturen.
kernel void skyLuma(texture2d<float, access::read>  src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float l = skyGamma(src.read(gid).rgb), g = 0.0;
    for (int k = -2; k <= 2; k += 4) {
        int2 o = int2(k, 0);
        g = max(g, abs(l - skyGamma(src.read(uint2(clamp(int2(gid) + o, int2(0), mx))).rgb)));
    }
    dst.write(float4(l, l, g, 1.0), gid);
}

// Waagrechtes Maximum (mode 1) oder Minimum (mode -1) je Kanal, mode 0 übernimmt den Wert.
kernel void skyMorph(texture2d<float, access::read>  src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant int &radius [[buffer(0)]], constant int3 &mode [[buffer(1)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    int2 mx = int2(src.get_width(), src.get_height()) - 1;
    float3 c = src.read(gid).rgb, hi = c, lo = c;
    for (int i = -radius; i <= radius; i++) {
        float3 q = src.read(uint2(clamp(int2(gid) + int2(i, 0), int2(0), mx))).rgb;
        hi = max(hi, q);
        lo = min(lo, q);
    }
    float3 r = select(select(c, hi, mode > 0), lo, mode < 0);
    dst.write(float4(r, 1.0), gid);
}

// Feine Kante in voller Größe:
// 1. Führungsfilter (coef: Faktoren je Farbe und Absatz): Der Übergang der groben Maske folgt den Bildkanten und
//    wird ohne Bildkante weich. low.r = grobe Maske, low.g = Nähe zur Grenze, low.b = über dem geraden Horizont.
// 2. Schwarz-Zylinderhut (fine.r = Schließung, fine.g = dunkelster Wert, fine.b = Kantenschärfe ringsum): feine,
//    scharfe dunkle Strukturen (Halme, Wedel, Stämme) zählen anteilig als Boden. Gemessen wird nur waagrecht:
//    So zählen aufragende Halme, liegende Wolkenstreifen nicht.
kernel void skyMatte(texture2d<float, access::read>   guide [[texture(0)]],
                     texture2d<float, access::sample> coef  [[texture(1)]],
                     texture2d<float, access::sample> low   [[texture(2)]],
                     texture2d<float, access::sample> fine  [[texture(3)]],
                     texture2d<float, access::write>  dst   [[texture(4)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float3 l = low.sample(lin, uv).rgb;
    float3 c = pow(clamp(guide.read(gid).rgb, 0.0, 1.0), 1.0 / 2.2);
    float4 k = coef.sample(lin, uv);
    float q = saturate(dot(k.rgb, c) + k.a);
    // Nur wo das Bild die Maske trägt (Faktoren groß), wird nachgeschärft; sonst bleibt der Übergang breit.
    q = mix(q, smoothstep(0.1, 0.9, q), smoothstep(0.5, 2.0, length(k.rgb)));
    float m = mix(l.r, q, l.g) * l.b;
    float3 f = fine.sample(lin, uv).rgb;
    float y = skyGamma(guide.read(gid).rgb), hat = f.r - y;
    float dark = smoothstep(0.3, 0.45, hat / max(f.r, 0.05)) * smoothstep(0.05, 0.1, hat)
        * smoothstep(0.18, 0.3, f.b / max(f.r, 0.05));
    float cover = saturate(hat / max(f.r - f.g, 1e-3));
    dst.write(float4(min(m, 1.0 - dark * cover)), gid);
}
"""#
}

/// Regelsuche auf dem Arbeitsbild (liefert sie kein glaubhaftes Himmelsgebiet, ist die Maske leer). Ihr Ergebnis
/// ist einer der Kandidaten in `skyMask2` und Merkmal für das gelernte Netz.
/// 1. Horizont je Spalte (dynamische Programmierung): Kante „oben heller als unten“, darunter wenig Helles.
/// 2. Darüber glatte Zusammenhangsgebiete, getrennt nur durch scharfe Kanten: Wolken haben weiche Ränder und
///    bleiben beim Himmel, Silhouetten (Äste, Kreuz, Gräser, Vogel) sind dunkler und scharf begrenzt.
/// 3. Die feine Kante rechnet danach `skyMatte` in voller Größe: Führungsfilter und feine dunkle Strukturen.
enum SkySearch {
    static let luma = SkyPlane.luma
    static func chroma(_ c: SIMD3<Float>) -> SIMD2<Float> { SIMD2(c.x - c.y, c.z - c.y) }

    /// Grün bis Braungrün, nicht sehr hell: So sieht kein Himmel aus.
    static func isPlant(_ c: SIMD3<Float>) -> Bool { c.y > c.z + 0.06 && c.y > c.x - 0.02 && luma(c) < 0.75 }

    /// Feine Struktur (Gras, Sand, Fels): unter dem Horizont so verräterisch wie Dunkelheit.
    static func roughness(_ L: [Float], _ w: Int, _ h: Int) -> [Bool] {
        var rough = [Bool](repeating: false, count: w * h)
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            let i = y * w + x
            let m = (L[i - 1] + L[i + 1] + L[i - w] + L[i + w]) / 4
            rough[i] = abs(L[i] - m) > 0.012 + 0.035 * m
        } }
        return rough
    }

    /// Horizont je Spalte: Zeile der ersten Bodenzeile (`h` = kein Boden in dieser Spalte).
    static func skyline(_ p: SkyPlane) -> (line: [Int], flat: [Int]?) {
        let w = p.w, h = p.h
        var L = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) { L[i] = luma(p.rgb[i]) }
        let rough = roughness(L, w, h)
        var line = bestPath(horizonScores(p, L, rough: rough), w, h)
        let flat = straightHorizon(L, w, h, rough: rough)
        if let flat {
            for x in 0..<w { line[x] = min(line[x], flat[x]) }
        }
        return (line, flat)
    }

    /// Spaltensummen (mit Nachbarspalten gemittelt) für schnelle Fenstermittel.
    private struct ColumnMeans {
        private let w: Int
        private var sum: [SIMD3<Float>]

        init(_ p: SkyPlane) {
            w = p.w
            sum = [SIMD3<Float>](repeating: .zero, count: p.w * (p.h + 1))
            for x in 0..<p.w {
                let lo = max(0, x - 1), hi = min(p.w - 1, x + 1)
                var acc = SIMD3<Float>.zero
                for y in 0..<p.h {
                    var s = SIMD3<Float>.zero
                    for i in lo...hi { s += p.rgb[y * p.w + i] }
                    acc += s / Float(hi - lo + 1)
                    sum[(y + 1) * p.w + x] = acc
                }
            }
        }

        /// Mittel der Zeilen `a` bis vor `b` in Spalte `x`.
        func callAsFunction(_ x: Int, _ a: Int, _ b: Int) -> SIMD3<Float> { (sum[b * w + x] - sum[a * w + x]) / Float(b - a) }
    }

    /// Wie glaubhaft der Boden je Spalte in jeder Zeile beginnt (`h + 1` Werte je Spalte, spaltenweise hintereinander).
    private static func horizonScores(_ p: SkyPlane, _ L: [Float], rough: [Bool]) -> [Float] {
        let w = p.w, h = p.h, states = h + 1
        let mean = ColumnMeans(p)
        var score = [Float](repeating: 0, count: w * states)
        for x in 0..<w {
            var hist = [Int](repeating: 0, count: 65)
            var next = h
            // Pflanzen über der Linie: Dann liegt sie zu tief.
            var plants = 0
            for y in 0..<h where isPlant(p.rgb[y * w + x]) { plants += 1 }
            for b in stride(from: h - 1, through: 2, by: -1) {
                while next > b {
                    next -= 1
                    // Fach 0 ist „rau“ oder Pflanzengrün: zählt immer mit.
                    let i = next * w + x, plant = isPlant(p.rgb[i])
                    if plant { plants -= 1 }
                    hist[rough[i] || plant ? 0 : 1 + Int(min(max(L[i], 0), 1) * 63)] += 1
                }
                let A = mean(x, max(0, b - 7), b - 1), B = mean(x, min(h - 1, b + 1), min(h, b + 7))
                let ya = luma(A), yb = luma(B)
                // Stufe absolut und relativ (nachts sind alle Werte klein); heller unten zählt wenig.
                let d = ya - yb, step = d > 0 ? d : -0.3 * d
                let edge = 0.4 * min(step / 0.25, 1) + 0.6 * min(step / (ya + yb + 0.05) / 0.25, 1)
                    + min(2 * simd_length(chroma(A) - chroma(B)), 0.6)
                var darker = 0
                let limit = 1 + Int(min(max(ya * 0.9, 0), 1) * 63)
                for k in 0..<limit { darker += hist[k] }
                // Am unteren Rand entscheiden nicht schon wenige Zeilen.
                let below = Float(darker) / Float(max(h - b, h / 10))
                score[x * states + b] = min(edge, 1) * (0.25 + 0.75 * below) + 0.06 * Float(b) / Float(h)
                    - 2 * Float(plants) / Float(h)
            }
            score[x * states + h] = noGroundScore(p, x, top: mean(x, 0, h / 8), bottom: mean(x, h - h / 16, h))
        }
        return score
    }

    /// Kein Boden: nur glaubhaft, wenn die Spalte unten so hell ist wie Himmel.
    private static func noGroundScore(_ p: SkyPlane, _ x: Int, top: SIMD3<Float>, bottom: SIMD3<Float>) -> Float {
        let skyLike = luma(bottom) > 0.45 && luma(bottom) > 0.8 * luma(top)
            && simd_length(chroma(bottom) - chroma(top)) < 0.12
        var all = 0
        for y in 0..<p.h where isPlant(p.rgb[y * p.w + x]) { all += 1 }
        return (skyLike ? 0.55 : 0) - 2 * Float(all) / Float(p.h)
    }

    /// Bester Weg über alle Spalten; Sprünge kosten je Zeile, höchstens aber `jump` (Bäume, Felswände).
    private static func bestPath(_ score: [Float], _ w: Int, _ h: Int) -> [Int] {
        let states = h + 1
        let step: Float = 0.06, jump: Float = 2.5
        var best = Array(score[0..<states])
        var from = [Int32](repeating: 0, count: w * states)
        for x in 1..<w {
            var val = best
            var src = (0..<states).map { Int32($0) }
            for y in 1..<states where val[y - 1] - step > val[y] { val[y] = val[y - 1] - step; src[y] = src[y - 1] }
            for y in stride(from: states - 2, through: 0, by: -1) where val[y + 1] - step > val[y] {
                val[y] = val[y + 1] - step; src[y] = src[y + 1]
            }
            let top = best.indices.max { best[$0] < best[$1] }!
            for y in 0..<states {
                if best[top] - jump > val[y] { val[y] = best[top] - jump; src[y] = Int32(top) }
                from[x * states + y] = src[y]
                best[y] = val[y] + score[x * states + y]
            }
        }
        var line = [Int](repeating: h, count: w)
        var s = best.indices.max { best[$0] < best[$1] }!
        for x in stride(from: w - 1, through: 0, by: -1) {
            line[x] = s
            if x > 0 { s = Int(from[x * states + s]) }
        }
        return line
    }

    /// Gerader Horizont (Meer, Ebene): eine fast waagrechte Linie, an der es über die Breite meist oben heller ist.
    /// Unter ihr gibt es keinen Himmel, auch wenn der Vordergrund eine kräftigere Kante hat.
    static func straightHorizon(_ L: [Float], _ w: Int, _ h: Int, rough: [Bool]) -> [Int]? {
        // Stufe an jeder Stelle: drei Zeilen darüber gegen drei darunter, relativ.
        var step = [Float](repeating: 0, count: w * h)
        for x in 0..<w { for y in 3..<(h - 3) {
            let a = L[(y - 1) * w + x] + L[(y - 2) * w + x] + L[(y - 3) * w + x]
            let b = L[y * w + x] + L[(y + 1) * w + x] + L[(y + 2) * w + x]
            step[y * w + x] = (a - b) / (a + b + 0.15)
        } }
        struct Line { var support: Float, strength: Float, y0: Int, rows: [Int] }
        func above(_ l: Line, _ x: Int) -> Float {
            (L[(l.rows[x] - 1) * w + x] + L[(l.rows[x] - 2) * w + x] + L[(l.rows[x] - 3) * w + x]) / 3
        }
        /// Glattes unter `l` (bis zur Zeile `end`), das heller ist als der Himmel direkt darüber: meist nicht.
        func darkBelow(_ l: Line, to end: (Int) -> Int) -> Bool {
            var bright = 0, all = 0
            for x in stride(from: 0, to: w, by: 4) {
                let sky = above(l, x)
                for y in stride(from: l.rows[x] + 2, to: end(x), by: 3) {
                    if !rough[y * w + x] && L[y * w + x] > sky + 0.04 { bright += 1 }
                    all += 1
                }
            }
            return bright * 8 < all || all == 0
        }
        // Je Höhe die am besten gestützte Neigung.
        var lines: [Line] = []
        for y0 in (h / 8)..<(h - h / 8) {
            var best: Line?
            for k in -6...6 {
                let rows = (0..<w).map { min(max(y0 + Int((Float(k * ($0 - w / 2)) * 0.01).rounded()), 3), h - 4) }
                var hit = 0
                for x in stride(from: 0, to: w, by: 2) where step[rows[x] * w + x] > 0.025 { hit += 1 }
                let support = Float(hit) / Float((w + 1) / 2)
                if support > max(0.65, best?.support ?? 0) { best = Line(support: support, strength: 0, y0: y0, rows: rows) }
            }
            guard var l = best else { continue }
            for x in stride(from: 0, to: w, by: 4) {
                let under = (L[l.rows[x] * w + x] + L[(l.rows[x] + 1) * w + x] + L[(l.rows[x] + 2) * w + x]) / 3
                l.strength += max(0, above(l, x) - under)
            }
            lines.append(l)
        }
        // Horizont ist die bestgestützte Linie, unter der nichts Helles liegt und auch keine viel kräftigere Linie
        // (sonst wäre es eine Wolkenkante) …
        let dark = lines.filter { l in darkBelow(l) { _ in h } }
        let valid = dark.filter { a in !dark.contains { $0.y0 > a.y0 + h / 20 && $0.strength > 1.6 * a.strength } }
        guard var found = valid.max(by: { $0.support < $1.support }) else { return nil }
        // … außer darüber liegt eine viel kräftigere (nasser Sand unter dem Meer).
        if let far = valid.first(where: { $0.y0 < found.y0 && $0.support > 0.75 && $0.strength > 1.6 * found.strength }) {
            found = far
        }
        // Von der Strandkante zur Kimm: knapp darüber eine zweite Linie, dazwischen nichts Helles (Meer).
        let lowest = found.y0
        while let up = lines.last(where: { l in
            l.y0 < found.y0 - 2 && found.y0 - l.y0 <= h / 24 && lowest - l.y0 <= h / 10 && l.support > 0.75
                && darkBelow(l) { found.rows[$0] }
        }) {
            found = up
        }
        return found.rows
    }

    /// Himmel (1) und Boden (0) auf dem Arbeitsbild, dazu der gerade Horizont, falls es einen gibt.
    static func sky(_ p: SkyPlane) -> (mask: [Float], flat: [Int]?) {
        let w = p.w, h = p.h, n = w * h
        let (line, flat) = skyline(p)
        var out = [Float](repeating: 0, count: n)
        let barrier = barriers(p)
        let (comp, regions) = connectedRegions(p, line: line, barrier: barrier)
        guard let main = mainSkyRegion(p, comp: comp, regions, line: line) else { return (out, flat) }
        // Boden unter dem Horizont als Vergleichsfarbe.
        let ground = groundColor(p, line: line)
        let isSky = skyRegions(p, comp: comp, regions, main: main, ground: ground)
        for i in 0..<n where comp[i] >= 0 && isSky[comp[i]] { out[i] = 1 }
        removeSilhouettes(&out, p, comp: comp, main: main, line: line, barrier: barrier, ground: ground)
        assignEdges(&out, p, line: line, barrier: barrier)
        return (out, flat)
    }

    /// Zusammenhängendes Gebiet ohne scharfe Kante.
    private struct Region { var count = 0; var sum = SIMD3<Float>.zero; var top = false }

    /// Scharfe Kanten sperren: Sprung zum Nachbarpixel in Helligkeit (relativ) oder Farbe.
    private static func barriers(_ p: SkyPlane) -> [Bool] {
        let w = p.w, h = p.h
        let logL = p.rgb.map { log(luma($0) + 0.08) }
        let chr = p.rgb.map { chroma($0) }
        var barrier = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            let l = max(0, x - 1) + y * w, r = min(w - 1, x + 1) + y * w
            let u = x + max(0, y - 1) * w, d = x + min(h - 1, y + 1) * w
            let gl = max(abs(logL[r] - logL[l]), abs(logL[d] - logL[u]))
            let gc = max(simd_length(chr[r] - chr[l]), simd_length(chr[d] - chr[u]))
            barrier[i] = gl + 1.5 * gc > 0.3
        } }
        return barrier
    }

    /// Zusammenhangsgebiete über dem Horizont; `comp` ist je Pixel die Nummer des Gebiets (−1 = keines).
    private static func connectedRegions(_ p: SkyPlane, line: [Int], barrier: [Bool]) -> (comp: [Int], regions: [Region]) {
        let w = p.w, h = p.h, n = w * h
        var comp = [Int](repeating: -1, count: n)
        var regions: [Region] = []
        var stack: [Int] = []
        for start in 0..<n where comp[start] < 0 && !barrier[start] && start / w < line[start % w] {
            let id = regions.count
            var r = Region()
            comp[start] = id
            stack.append(start)
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                r.count += 1
                r.sum += p.rgb[i]
                if y == 0 { r.top = true }
                func visit(_ j: Int) {
                    if comp[j] < 0 && !barrier[j] && j / w < line[j % w] { comp[j] = id; stack.append(j) }
                }
                if x > 0 { visit(i - 1) }
                if x < w - 1 { visit(i + 1) }
                if y > 0 { visit(i - w) }
                if y < h - 1 { visit(i + w) }
            }
            regions.append(r)
        }
        return (comp, regions)
    }

    /// Hauptgebiet des Himmels; nil, wenn das Bild keinen glaubhaften Himmel hat.
    private static func mainSkyRegion(_ p: SkyPlane, comp: [Int], _ regions: [Region], line: [Int]) -> Int? {
        let w = p.w, h = p.h, n = w * h
        // Groß und hell (schwarze Baumkronen am oberen Rand zählen wenig).
        let weight = regions.map { Float($0.count) * (0.004 + pow(luma($0.sum / Float($0.count)), 2)) }
        guard let main = weight.indices.max(by: { weight[$0] < weight[$1] }) else { return nil }
        // Kein Himmel: Das größte glatte, helle Gebiet ist winzig oder grün bzw. dunkelbraun (Laub, Fels, Unschärfe).
        var plausible = 0
        for i in 0..<n where comp[i] == main {
            let c = p.rgb[i], y = luma(c)
            if c.y <= c.z + 0.04 ? y > 0.45 || c.x <= c.z + 0.04 : y > 0.6 && c.x >= c.y { plausible += 1 }
        }
        let rough = roughness(p.rgb.map { luma($0) }, w, h)
        var textured = 0, above = 0
        for i in 0..<n where i / w < line[i % w] {
            above += 1
            if rough[i] { textured += 1 }
        }
        let tone = regions[main].sum / Float(regions[main].count)
        let green = tone.y > tone.z + 0.025 && tone.y > tone.x - 0.02 && luma(tone) < 0.6
        guard regions[main].top, regions[main].count > n / 25, plausible * 2 > regions[main].count, !green,
              textured * 5 < above else { return nil }
        return main
    }

    /// Mittlere Farbe unter dem Horizont; nil, wenn nirgends Boden liegt.
    private static func groundColor(_ p: SkyPlane, line: [Int]) -> SIMD3<Float>? {
        var gnd = SIMD3<Float>.zero, gn: Float = 0
        for x in 0..<p.w { for y in min(p.h, line[x] + 2)..<p.h { gnd += p.rgb[y * p.w + x]; gn += 1 } }
        return gn > 0 ? gnd / gn : nil
    }

    /// Welche Gebiete zum Himmel zählen: Vergleich mit der lokalen Himmelsfarbe aus dem Hauptgebiet und dem Boden.
    private static func skyRegions(_ p: SkyPlane, comp: [Int], _ regions: [Region], main: Int,
                                   ground: SIMD3<Float>?) -> [Bool] {
        let bg = localMean(p) { comp[$0] == main ? 1 : 0 }
        var diff = [SIMD4<Float>](repeating: .zero, count: regions.count)
        for i in 0..<(p.w * p.h) where comp[i] >= 0 { diff[comp[i]] += SIMD4(bg[i], 1) }
        return regions.indices.map { k -> Bool in
            if k == main { return true }
            let c = regions[k].sum / Float(regions[k].count), s = SIMD3(diff[k].x, diff[k].y, diff[k].z) / diff[k].w
            let yc = luma(c), ys = luma(s)
            if yc >= ys { return true }
            // Silhouette: deutlich dunkler als der Himmel ringsum und bodenähnlich, oder ganz anders gefärbt (Vogel).
            let dist = simd_length(c - s)
            if dist > 0.25 && simd_length(chroma(c) - chroma(s)) > 0.15 { return false }
            guard let ground else { return yc >= 0.6 * ys && dist < 0.25 }
            return yc >= 0.6 * ys || simd_length(c - ground) > min(0.13, 0.6 * dist)
        }
    }

    /// Silhouetten, in die das Himmelsgebiet durch eine weiche Stelle „ausgelaufen“ ist (Baumkronen): sehr dunkle
    /// Flächen, deren Rand zu gut einem Drittel oder mehr scharf ist. Dunkle Wolken und Nachthimmel haben weiche Ränder.
    private static func removeSilhouettes(_ out: inout [Float], _ p: SkyPlane, comp: [Int], main: Int, line: [Int],
                                          barrier: [Bool], ground: SIMD3<Float>?) {
        let w = p.w, h = p.h, n = w * h
        var skyLumas = (0..<n).filter { comp[$0] == main }.map { luma(p.rgb[$0]) }
        skyLumas.sort()
        let dark = 0.4 * skyLumas[skyLumas.count / 2]
        var seen = [Bool](repeating: false, count: n)
        func isDark(_ i: Int) -> Bool { i / w < line[i % w] && luma(p.rgb[i]) < dark }
        for start in 0..<n where !seen[start] && isDark(start) {
            var pixels = [start], edge = 0, sharp = 0, sum = SIMD3<Float>.zero
            seen[start] = true
            var k = 0
            while k < pixels.count {
                let i = pixels[k], x = i % w, y = i / w
                k += 1
                sum += p.rgb[i]
                func visit(_ j: Int) {
                    if isDark(j) {
                        if !seen[j] { seen[j] = true; pixels.append(j) }
                    } else if j / w < line[j % w] {
                        edge += 1
                        if barrier[i] || barrier[j] { sharp += 1 }
                    }
                }
                if x > 0 { visit(i - 1) }
                if x < w - 1 { visit(i + 1) }
                if y > 0 { visit(i - w) }
                if y < h - 1 { visit(i + w) }
            }
            let like = ground.map { simd_length(sum / Float(pixels.count) - $0) < 0.13 } ?? true
            if like && sharp * 3 > edge { for i in pixels { out[i] = 0 } }
        }
    }

    /// Kantenpixel: nach der näheren lokalen Farbe.
    private static func assignEdges(_ out: inout [Float], _ p: SkyPlane, line: [Int], barrier: [Bool]) {
        let w = p.w, h = p.h
        let sc = localMean(p) { out[$0] > 0.5 ? 1 : 0 }
        let gc = localMean(p) { out[$0] < 0.5 && !barrier[$0] ? 1 : 0 }
        // Zu Boden wird eine Kante nur neben Boden; mitten im Himmel (Wolkenschleier) bleibt sie Himmel.
        var near = [Bool](repeating: false, count: w * h)
        for y in 0..<h { for x in 0..<w where y >= line[x] || (!barrier[y * w + x] && out[y * w + x] < 0.5) {
            for j in max(0, y - 2)...min(h - 1, y + 2) {
                for i in max(0, x - 2)...min(w - 1, x + 2) { near[j * w + i] = true }
            }
        } }
        for i in 0..<(w * h) where barrier[i] && i / w < line[i % w] {
            let c = p.rgb[i]
            out[i] = near[i] && simd_length_squared(c - gc[i]) < simd_length_squared(c - sc[i]) ? 0 : 1
        }
    }

    /// Mittel im Quadrat ±r (laufende Summen, am Rand über die vorhandenen Werte).
    static func boxMean(_ a: [SIMD4<Float>], _ w: Int, _ h: Int, _ r: Int) -> [SIMD4<Float>] {
        var tmp = a, out = a
        var sum = [SIMD4<Float>](repeating: .zero, count: max(w, h) + 1)
        for y in 0..<h {
            for x in 0..<w { sum[x + 1] = sum[x] + a[y * w + x] }
            for x in 0..<w {
                let lo = max(0, x - r), hi = min(w, x + r + 1)
                tmp[y * w + x] = (sum[hi] - sum[lo]) / Float(hi - lo)
            }
        }
        for x in 0..<w {
            for y in 0..<h { sum[y + 1] = sum[y] + tmp[y * w + x] }
            for y in 0..<h {
                let lo = max(0, y - r), hi = min(h, y + r + 1)
                out[y * w + x] = (sum[hi] - sum[lo]) / Float(hi - lo)
            }
        }
        return out
    }

    /// Führungsfilter mit farbiger Führung: je Pixel Faktoren (xyz) und Absatz (w), sodass Faktoren · Farbe + Absatz
    /// die Maske `f` in der Umgebung annähert.
    static func guidedCoefficients(_ g: SkyPlane, _ f: [Float], radius r: Int) -> [SIMD4<Float>] {
        let w = g.w, h = g.h, n = w * h
        let ip = (0..<n).map { SIMD4(g.rgb[$0], f[$0]) }
        let m = boxMean(ip, w, h, r)
        let cross = boxMean(ip.map { SIMD4($0.x * $0.w, $0.y * $0.w, $0.z * $0.w, $0.x * $0.x) }, w, h, r)
        let rest = boxMean(ip.map { SIMD4($0.x * $0.y, $0.x * $0.z, $0.y * $0.y, $0.y * $0.z) }, w, h, r)
        let blue = boxMean(ip.map { SIMD4($0.z * $0.z, 0, 0, 0) }, w, h, r)
        // Kleinere Farbunterschiede (Streuung unter 0,02) gelten als Rauschen.
        let eps: Float = 4e-4
        let ab = (0..<n).map { i -> SIMD4<Float> in
            let u = SIMD3(m[i].x, m[i].y, m[i].z)
            let rr = cross[i].w - u.x * u.x + eps, gg = rest[i].z - u.y * u.y + eps, bb = blue[i].x - u.z * u.z + eps
            let rg = rest[i].x - u.x * u.y, rb = rest[i].y - u.x * u.z, gb = rest[i].w - u.y * u.z
            let sigma = simd_float3x3(SIMD3(rr, rg, rb), SIMD3(rg, gg, gb), SIMD3(rb, gb, bb))
            let a = sigma.inverse * (SIMD3(cross[i].x, cross[i].y, cross[i].z) - u * m[i].w)
            return SIMD4(a, m[i].w - simd_dot(a, u))
        }
        return boxMean(ab, w, h, r)
    }

    /// Farbmittel der ausgewählten Pixel in der Umgebung (auf Viertelgröße gefaltet, σ = 4 % der langen Seite).
    static func localMean(_ p: SkyPlane, weight: (Int) -> Float) -> [SIMD3<Float>] {
        let w = p.w, h = p.h, cw = (w + 3) / 4, ch = (h + 3) / 4
        var acc = [SIMD4<Float>](repeating: .zero, count: cw * ch)
        var all = SIMD4<Float>.zero
        for y in 0..<h { for x in 0..<w {
            let g = weight(y * w + x)
            guard g > 0 else { continue }
            let v = SIMD4(p.rgb[y * w + x], 1) * g
            acc[(y / 4) * cw + x / 4] += v
            all += v
        } }
        let sigma = max(0.7, Float(max(cw, ch)) * 0.04), r = max(1, Int(sigma * 3))
        let k = (-r...r).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        var tmp = acc
        for y in 0..<ch { for x in 0..<cw {
            var s = SIMD4<Float>.zero
            for d in -r...r where x + d >= 0 && x + d < cw { s += k[d + r] * acc[y * cw + x + d] }
            tmp[y * cw + x] = s
        } }
        for y in 0..<ch { for x in 0..<cw {
            var s = SIMD4<Float>.zero
            for d in -r...r where y + d >= 0 && y + d < ch { s += k[d + r] * tmp[(y + d) * cw + x] }
            acc[y * cw + x] = s
        } }
        let g = all.w > 0 ? all / all.w : SIMD4(0.5, 0.5, 0.5, 1)
        var out = [SIMD3<Float>](repeating: .zero, count: w * h)
        for y in 0..<h { for x in 0..<w {
            // Wenig Stützstellen in der Nähe: zum Gesamtmittel hin.
            let a = acc[(y / 4) * cw + x / 4] + 0.5 * g
            out[y * w + x] = SIMD3(a.x, a.y, a.z) / a.w
        } }
        return out
    }
}

extension MetalContext {
    /// Himmelsmaske ab Rechenart 3 (r16Float, weiß = Himmel) in der Größe der Textur, höchstens 4096 px lange Seite.
    /// Kandidaten sind die alte Maske, die Regelsuche und drei Wege durch die gelernten Werte; gewählt wird nach
    /// Merkmalen der ganzen Fläche. Ab Rechenart 4 kennt das Netz auch die Tiefe, und aus ihr kommen vier weitere
    /// Kandidaten. Ohne Tiefenmodell bleibt es bei der Rechenart 3.
    public func skyMask2(_ tex: MTLTexture, process: Int = DevelopSettings.currentProcess) -> MTLTexture {
        let small = readSmall(tex, maxSide: 1600)
        let p = SkyPlane(linear: small.data, w: small.w, h: small.h)
        // Die alte Maske und die Tiefe rechnen nebenher. Das Führungsbild ist doppelt so fein wie die Suche.
        nonisolated(unsafe) var old: MTLTexture!
        nonisolated(unsafe) var rules: MTLTexture!
        nonisolated(unsafe) var g: SkyPlane!
        nonisolated(unsafe) var depth: [Float]?
        DispatchQueue.concurrentPerform(iterations: process >= 4 ? 3 : 2) { part in
            if part == 0 {
                old = autoSkyMask(tex, process: 2)
            } else if part == 1 {
                g = SkyPlane(linear: small.data, w: small.w, h: small.h, side: 2 * SkyPlane.side)
                let coarse = SkySearch.sky(p)
                rules = skyMatte(tex, p, g, coarse.mask, flat: coarse.flat)
            } else {
                depth = skyDepth(tex, p)
            }
        }
        func hard(_ m: MTLTexture) -> [Bool] {
            let s = readSmall(m, maxSide: 768)
            return SkyChoice.hard(s.data.map { $0.x }, s.w, s.h, p.w, p.h)
        }
        let before = hard(old), ruled = hard(rules)
        /// `ready`: fertige Maske; nil heißt, `mask` bekommt noch die feine Kante.
        typealias Chosen = (mask: [Bool], ready: MTLTexture?)
        func finish(_ masks: [(SkyChoice.Source, [Bool])], _ best: Int) -> Chosen {
            // Himmel nur zwischen Ästen: Dafür gibt es keine Linie. Die alte Maske folgt den Ästen einzeln und gilt,
            // wenn ihre Fläche heller ist als der Rest und oben liegt.
            if masks[best].1.lazy.filter({ $0 }).count < p.w * p.h / 100, SkyChoice.isBrightTop(p, before) { return (before, old) }
            return (masks[best].1, masks[best].0 == .rules ? rules : nil)
        }
        // Rechenart 3: Netz und Wahl ohne Tiefe.
        func byImage() -> Chosen {
            let score = SkyNet.learned.score(SkyFeatures.compute(p, prior: ruled))
            let paths = SkyPath.Weights.learned.variants.map {
                SkyChoice.mask(line: SkyPath.line(p, score, $0), p.h, score: score, rules: ruled)
            }
            let masks = [(SkyChoice.Source.old, before), (.rules, ruled)] + paths.map { (.path, $0) }
            return finish(masks, SkyChoice.best(p, score, masks, SkyChoice.learned))
        }
        func byDepth(_ depth: [Float]) -> Chosen {
            // Nachts ist die Rechenart 3 die bessere, solange sie Himmel findet.
            if SkyChoice.isNight(p) {
                let m = byImage()
                if m.mask.lazy.filter({ $0 }).count > m.mask.count / 100 { return m }
            }
            var q = p
            q.depth = depth
            let score = SkyNets.learned.score(SkyFeatures.compute(q, prior: ruled))
            let masks = SkyChoice.candidates(q, score, old: before, rules: ruled, .withDepth)
            return finish(masks, SkyChoice.best(q, score, masks, SkyChoice.learnedWithDepth))
        }
        let chosen = depth.map(byDepth) ?? byImage()
        return chosen.ready ?? skyMatte(tex, p, g, chosen.mask.map { $0 ? 1 : 0 }, flat: nil)
    }

    /// Rohe Tiefe auf dem Raster der Suche, nil ohne Modell. Feste Recheneinheiten ohne Neural Engine: Sonst entscheidet
    /// Core ML je Mac und Auslastung, und die Maske weicht am Rand etwas ab.
    private func skyDepth(_ tex: MTLTexture, _ p: SkyPlane) -> [Float]? {
        guard let model = try? ModelStore.shared.model(.depth, units: .cpuAndGPU), let z = try? depthRaw(tex, model) else { return nil }
        return (0..<(p.w * p.h)).map { i in
            let fx = min(max((Float(i % p.w) + 0.5) * Float(z.w) / Float(p.w) - 0.5, 0), Float(z.w - 1))
            let fy = min(max((Float(i / p.w) + 0.5) * Float(z.h) / Float(p.h) - 0.5, 0), Float(z.h - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, z.w - 1), y1 = min(y0 + 1, z.h - 1)
            let a = fx - Float(x0), b = fy - Float(y0)
            return (z.data[y0 * z.w + x0] * (1 - a) + z.data[y0 * z.w + x1] * a) * (1 - b)
                + (z.data[y1 * z.w + x0] * (1 - a) + z.data[y1 * z.w + x1] * a) * b
        }
    }

    /// Die grobe Maske des Arbeitsbilds in voller Größe: Führungsfilter und feine dunkle Strukturen.
    private func skyMatte(_ tex: MTLTexture, _ p: SkyPlane, _ g: SkyPlane, _ mask: [Float], flat: [Int]?) -> MTLTexture {
        // Führungsfilter: Radius 2 % der langen Seite.
        func at(_ x: Int, _ y: Int) -> Float {
            let fx = min(max((Float(x) + 0.5) * Float(p.w) / Float(g.w) - 0.5, 0), Float(p.w - 1))
            let fy = min(max((Float(y) + 0.5) * Float(p.h) / Float(g.h) - 0.5, 0), Float(p.h - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, p.w - 1), y1 = min(y0 + 1, p.h - 1)
            let tx = fx - Float(x0), ty = fy - Float(y0), m = mask
            return (m[y0 * p.w + x0] * (1 - tx) + m[y0 * p.w + x1] * tx) * (1 - ty)
                + (m[y1 * p.w + x0] * (1 - tx) + m[y1 * p.w + x1] * tx) * ty
        }
        var f = [Float](repeating: 0, count: g.w * g.h)
        for y in 0..<g.h { for x in 0..<g.w { f[y * g.w + x] = at(x, y) } }
        let r = Int((0.02 * Float(max(g.w, g.h))).rounded())
        let coef = SkySearch.guidedCoefficients(g, f, radius: r)
        // Der Führungsfilter wirkt nur nahe der Grenze; unter einem geraden Horizont ist nie Himmel.
        let near = SkySearch.boxMean(f.map { SIMD4($0, 0, 0, 0) }, g.w, g.h, r)
        let low = (0..<(g.w * g.h)).map { i -> SIMD4<Float> in
            let x = min(p.w - 1, (i % g.w) * p.w / g.w), y = (i / g.w) * p.h / g.h
            let above = flat.map { min(1, max(0, Float($0[x] + 4 - y) / 4)) } ?? 1
            return SIMD4(f[i], min(1, max(0, min(near[i].x, 1 - near[i].x)) / 0.1), above, 1)
        }
        func texture(_ a: [SIMD4<Float>]) -> MTLTexture {
            let t = makeTexture(g.w, g.h, .rgba32Float, storage: .shared)
            a.withUnsafeBytes {
                t.replace(region: MTLRegionMake2D(0, 0, g.w, g.h), mipmapLevel: 0, withBytes: $0.baseAddress!,
                          bytesPerRow: g.w * 16)
            }
            return t
        }
        let cb = queue.makeCommandBuffer()!
        let guide = downscale(tex, maxSide: 4096, cb)
        let fine = skyFineStructure(downscale(tex, maxSide: 1536, cb), cb)
        let out = makeTexture(guide.width, guide.height, .r16Float)
        dispatch(cb, "skyMatte", [guide, texture(coef), texture(low), fine, out])
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    /// Waagrecht: Schließung der Helligkeit (r), dunkelster Wert (g) und stärkster Sprung (b) im Umkreis von 1,2 %.
    private func skyFineStructure(_ tex: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        var src = makeTexture(tex.width, tex.height, .rgba16Float)
        dispatch(cb, "skyLuma", [tex, src])
        let wide = Int32((0.012 * Float(max(tex.width, tex.height))).rounded())
        // Erst helle Punkte (Sterne) entfernen, dann schließen.
        let passes: [(Int32, SIMD3<Int32>)] = [
            (3, SIMD3(-1, 0, 0)), (3, SIMD3(1, 0, 0)), (wide, SIMD3(1, -1, 1)), (wide, SIMD3(-1, 0, 0)),
        ]
        for (size, kind) in passes {
            var radius = size, mode = kind
            let dst = makeTexture(tex.width, tex.height, .rgba16Float)
            dispatch(cb, "skyMorph", [src, dst]) {
                $0.setBytes(&radius, length: 4, index: 0)
                $0.setBytes(&mode, length: 16, index: 1)
            }
            src = dst
        }
        return src
    }
}
