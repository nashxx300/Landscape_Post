import Foundation
import simd

// Gelernte Himmelssuche ab Rechenart 3: Merkmale je Pixel, ein kleines Netz, der beste Weg durch die Spalten und
// die Wahl unter mehreren Masken. Ab Rechenart 4 kommt die Tiefe aus dem Tiefenmodell dazu (`SkyPlane.depth`). Ohne
// Metal, damit das Lernprogramm genau dieselbe Datei übersetzt.

/// Arbeitsbild in Gamma-Werten (für die Suche verkleinert, lange Seite 384).
struct SkyPlane {
    static let side = 384
    let w: Int
    let h: Int
    var rgb: [SIMD3<Float>]
    /// Rohe Tiefe je Pixel (0 = unendlich fern, 1 = nah); leer bis Rechenart 3.
    var depth: [Float] = []
    /// Ferner als hier ist für das Tiefenmodell Himmel.
    static let farLimit: Float = 0.004

    init(w: Int, h: Int, rgb: [SIMD3<Float>]) {
        self.w = w
        self.h = h
        self.rgb = rgb
    }

    /// Flächenmittel aus linearen Werten (geht auch bei kleinem Vergrößern), auf der Suchgröße mit 3×3-Median.
    init(linear: [SIMD4<Float>], w sw: Int, h sh: Int, side: Int = SkyPlane.side) {
        let f = Float(side) / Float(max(sw, sh))
        let w = max(8, Int((Float(sw) * f).rounded())), h = max(8, Int((Float(sh) * f).rounded()))
        // Gewichte je Zielpixel: Anteil der überdeckten Quellpixel (getrennt nach Achsen).
        func spans(_ n: Int, _ src: Int) -> [[(Int, Float)]] {
            (0..<n).map { i in
                let a = Float(i) * Float(src) / Float(n), b = Float(i + 1) * Float(src) / Float(n)
                let cover = { (q: Int) in (min(b, Float(q + 1)) - max(a, Float(q))) / (b - a) }
                return (Int(a)..<min(src, Int(b.rounded(.up)))).map { ($0, cover($0)) }
            }
        }
        let xs = spans(w, sw), ys = spans(h, sh)
        var tmp = [SIMD4<Float>](repeating: .zero, count: w * sh)
        for y in 0..<sh { for x in 0..<w {
            var s = SIMD4<Float>.zero
            for (i, g) in xs[x] { s += g * linear[y * sw + i] }
            tmp[y * w + x] = s
        } }
        var small = [SIMD3<Float>](repeating: .zero, count: w * h)
        for y in 0..<h { for x in 0..<w {
            var s = SIMD4<Float>.zero
            for (j, g) in ys[y] { s += g * tmp[j * w + x] }
            let c = simd_clamp(SIMD3(s.x, s.y, s.z), .zero, SIMD3(repeating: 1))
            small[y * w + x] = SIMD3(pow(c.x, 1 / 2.2), pow(c.y, 1 / 2.2), pow(c.z, 1 / 2.2))
        } }
        self.init(w: w, h: h, rgb: side == Self.side ? Self.median(small, w, h) : small)
    }

    static func median(_ a: [SIMD3<Float>], _ w: Int, _ h: Int) -> [SIMD3<Float>] {
        var out = a
        var v = [Float](repeating: 0, count: 9)
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            for c in 0..<3 {
                var n = 0
                for j in -1...1 { for i in -1...1 {
                    // Einfügesortieren: bei neun Werten das Schnellste.
                    let val = a[(y + j) * w + x + i][c]
                    var k = n
                    while k > 0 && v[k - 1] > val { v[k] = v[k - 1]; k -= 1 }
                    v[k] = val
                    n += 1
                } }
                out[y * w + x][c] = v[4]
            }
        } }
        return out
    }

    static func luma(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
}

/// Merkmale je Pixel des Arbeitsbilds.
enum SkyFeatures {
    /// Merkmale je Pixel: 30 aus dem Bild, mit Tiefe fünf mehr.
    static func count(_ p: SkyPlane) -> Int { p.depth.isEmpty ? 30 : 35 }

    /// `count` Werte je Pixel, zeilenweise hintereinander; `prior` ist die Maske der Regelsuche auf demselben Raster.
    static func compute(_ p: SkyPlane, prior: [Bool]) -> [Float] {
        let w = p.w, h = p.h, count = count(p)
        let shared = Shared(p, prior: prior)
        var f = [Float](repeating: 0, count: w * h * count)
        for x in 0..<w { column(x, shared, into: &f) }
        return f
    }

    /// Was vorab über das ganze Bild gerechnet wird und jedes Pixel braucht.
    private struct Shared {
        let p: SkyPlane
        let prior: [Bool]
        let luma: [Float]
        let areas: AreaSums
        /// Kantenstärke nach unten und geodätischer Abstand vom oberen Rand.
        let down, dist: [Float]
        let rank: [Float]
        let top: [SIMD3<Float>]
        let allTop: SIMD3<Float>
        /// Anteil der fernen Pixel und erste nahe Zeile je Spalte (ohne Tiefe 0 und leer).
        let far: Float
        let nearRow: [Int]
        /// Erste Bodenzeile der Regelsuche je Spalte.
        let ruled: [Int]

        init(_ p: SkyPlane, prior: [Bool]) {
            let w = p.w, h = p.h, n = w * h, deep = !p.depth.isEmpty
            let L = p.rgb.map { SkyPlane.luma($0) }
            self.p = p
            self.prior = prior
            luma = L
            areas = AreaSums(p, L)
            let steps = SkyFeatures.edgeSteps(p)
            down = steps.down
            dist = SkyFeatures.distanceFromTop(right: steps.right, down: steps.down, w, h)
            rank = SkyFeatures.lumaRank(L)
            let top = SkyFeatures.topColors(p)
            self.top = top
            allTop = top.reduce(.zero, +) / Float(w)
            far = deep ? Float(p.depth.lazy.filter { $0 < SkyPlane.farLimit }.count) / Float(n) : 0
            nearRow = deep ? (0..<w).map { x in (0..<h).first { p.depth[$0 * w + x] >= SkyPlane.farLimit } ?? h } : []
            ruled = (0..<w).map { x in (0..<h).first { !prior[$0 * w + x] } ?? h }
        }
    }

    /// Summentafeln für Mittel und Streuung in Quadraten.
    private struct AreaSums {
        private let w, h: Int
        private var sum: [SIMD4<Double>]
        private var sq: [Double]

        init(_ p: SkyPlane, _ L: [Float]) {
            w = p.w
            h = p.h
            sum = [SIMD4<Double>](repeating: .zero, count: (w + 1) * (h + 1))
            sq = [Double](repeating: 0, count: (w + 1) * (h + 1))
            for y in 0..<h {
                var row = SIMD4<Double>.zero, rowSq = 0.0
                for x in 0..<w {
                    let i = y * w + x, c = p.rgb[i]
                    row += SIMD4(Double(c.x), Double(c.y), Double(c.z), Double(L[i]))
                    rowSq += Double(L[i]) * Double(L[i])
                    sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row
                    sq[(y + 1) * (w + 1) + x + 1] = sq[y * (w + 1) + x + 1] + rowSq
                }
            }
        }

        /// Farbmittel, Helligkeitsmittel und Streuung im Quadrat ±r um (x, y).
        func box(_ x: Int, _ y: Int, _ r: Int) -> (mean: SIMD3<Float>, luma: Float, dev: Float) {
            let x0 = max(0, x - r), x1 = min(w, x + r + 1), y0 = max(0, y - r), y1 = min(h, y + r + 1)
            let a = y0 * (w + 1), b = y1 * (w + 1), area = Double((x1 - x0) * (y1 - y0))
            let s = (sum[b + x1] - sum[b + x0] - sum[a + x1] + sum[a + x0]) / area
            let q = (sq[b + x1] - sq[b + x0] - sq[a + x1] + sq[a + x0]) / area
            return (SIMD3(Float(s.x), Float(s.y), Float(s.z)), Float(s.w), Float(max(0, q - s.w * s.w).squareRoot()))
        }
    }

    /// Bildkanten: Sprung zum rechten und zum unteren Nachbarn.
    private static func edgeSteps(_ p: SkyPlane) -> (right: [Float], down: [Float]) {
        let w = p.w, h = p.h, n = w * h
        func step(_ i: Int, _ j: Int) -> Float { simd_length(p.rgb[i] - p.rgb[j]) }
        var right = [Float](repeating: 0, count: n), down = [Float](repeating: 0, count: n)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            // Kleine Stufen (Rauschen, Verlauf) kosten fast nichts.
            if x < w - 1 { right[i] = max(0, step(i, i + 1) - 0.02) + 0.0005 }
            if y < h - 1 { down[i] = max(0, step(i, i + w) - 0.02) + 0.0005 }
        } }
        return (right, down)
    }

    /// Geodätischer Abstand vom oberen Rand (wenige Kanten dazwischen = kleiner Abstand).
    private static func distanceFromTop(right: [Float], down: [Float], _ w: Int, _ h: Int) -> [Float] {
        var dist = [Float](repeating: .infinity, count: w * h)
        for x in 0..<w { dist[x] = 0 }
        for _ in 0..<2 {
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x
                if x > 0 { dist[i] = min(dist[i], dist[i - 1] + right[i - 1]) }
                if y > 0 { dist[i] = min(dist[i], dist[i - w] + down[i - w]) }
            } }
            for y in stride(from: h - 1, through: 0, by: -1) { for x in stride(from: w - 1, through: 0, by: -1) {
                let i = y * w + x
                if x < w - 1 { dist[i] = min(dist[i], dist[i + 1] + right[i]) }
                if y < h - 1 { dist[i] = min(dist[i], dist[i + w] + down[i]) }
            } }
        }
        return dist
    }

    /// Helligkeitsrang je Stufe (0…255): Anteil der dunkleren Pixel.
    private static func lumaRank(_ L: [Float]) -> [Float] {
        var hist = [Float](repeating: 0, count: 256)
        for v in L { hist[Int(min(max(v, 0), 1) * 255)] += 1 }
        var rank = hist
        var acc: Float = 0
        for k in 0..<256 { acc += hist[k]; rank[k] = (acc - hist[k] / 2) / Float(L.count) }
        return rank
    }

    /// Farbe am oberen Rand je Spalte (über ±4 Spalten).
    private static func topColors(_ p: SkyPlane) -> [SIMD3<Float>] {
        let w = p.w
        return (0..<w).map { x -> SIMD3<Float> in
            var s = SIMD3<Float>.zero
            var k: Float = 0
            for y in 0..<4 { for i in max(0, x - 4)...min(w - 1, x + 4) { s += p.rgb[y * w + i]; k += 1 } }
            return s / k
        }
    }

    /// Merkmale einer Spalte, von oben nach unten (Rauheit, Kanten und dunkelster Wert laufen mit).
    private static func column(_ x: Int, _ s: Shared, into f: inout [Float]) {
        let p = s.p, L = s.luma, w = p.w, h = p.h, n = w * h, count = count(p), deep = !p.depth.isEmpty
        let small = max(1, w / 96), wide = max(2, w / 32)
        var rough: Float = 0, edges: Float = 0, lowest: Float = 1
        for y in 0..<h {
            let i = y * w + x, c = p.rgb[i], l = L[i]
            let a = s.areas.box(x, y, 1), b = s.areas.box(x, y, small + 1), d = s.areas.box(x, y, wide)
            let around = (L[y * w + max(0, x - 1)] + L[y * w + min(w - 1, x + 1)]
                + L[max(0, y - 1) * w + x] + L[min(h - 1, y + 1) * w + x]) / 4
            rough += abs(l - around) > 0.012 + 0.035 * around ? 1 : 0
            if y > 0 { edges += s.down[i - w] }
            lowest = min(lowest, a.luma)
            let t = c - s.top[x], g = c - s.allTop
            let values: [Float] = [
                c.x, c.y, c.z, l, 4 * (c.x - c.y), 4 * (c.z - c.y),
                10 * a.dev, 10 * b.dev, 5 * d.dev, Float(y) / Float(h),
                2 * t.x, 2 * t.y, 2 * t.z, 2 * simd_length(t), 2 * g.x, 2 * g.y, 2 * g.z,
                s.rank[Int(min(max(l, 0), 1) * 255)], rough / Float(y + 1), 4 * rough / Float(h),
                log(1 + 4 * edges), log(1 + 20 * s.dist[i]), 4 * (l - d.luma), d.mean.x, d.mean.y, d.mean.z,
                4 * (l - lowest),
                10 * s.down[min(i, n - w - 1)], s.prior[i] ? 1 : 0, max(-1, min(1, Float(s.ruled[x] - y) / Float(h) * 8)),
            ]
            for k in values.indices { f[i * count + k] = values[k] }
            guard deep else { continue }
            let z = p.depth[i], o = i * count + values.count
            f[o] = min(1, z * 100)
            f[o + 1] = min(1, z * 12)
            f[o + 2] = z.squareRoot()
            f[o + 3] = s.far
            f[o + 4] = max(-1, min(1, Float(s.nearRow[x] - y) / Float(h) * 8))
        }
    }
}

/// Zweischichtiges Netz: Ausgabe ist die Log-Quote „Himmel“.
struct SkyNet {
    static let hidden = 8
    /// Mittel und Kehrwert der Streuung der Merkmale, dann die Gewichte der drei Schichten (je mit Absatz).
    var mean: [Float]
    var scale: [Float]
    var weights: [Float]

    static func weightCount(features m: Int) -> Int { (m + 1) * hidden + (hidden + 1) * hidden + hidden + 1 }

    /// Log-Quote je Pixel.
    func score(_ f: [Float]) -> [Float] {
        let m = mean.count, k = Self.hidden
        var x = [Float](repeating: 0, count: m), a = [Float](repeating: 0, count: k), b = a
        return (0..<(f.count / m)).map { i in
            for j in 0..<m { x[j] = (f[i * m + j] - mean[j]) * scale[j] }
            return forward(x, &a, &b)
        }
    }

    /// Ein Pixel mit normierten Merkmalen; `a` und `b` erhalten die Zwischenschichten.
    @inline(__always)
    func forward(_ x: [Float], _ a: inout [Float], _ b: inout [Float]) -> Float {
        let m = mean.count, k = Self.hidden
        return weights.withUnsafeBufferPointer { w in
            var p = 0
            for j in 0..<k {
                var s = w[p + m]
                for i in 0..<m { s += w[p + i] * x[i] }
                a[j] = max(s, 0.05 * s)
                p += m + 1
            }
            for j in 0..<k {
                var s = w[p + k]
                for i in 0..<k { s += w[p + i] * a[i] }
                b[j] = max(s, 0.05 * s)
                p += k + 1
            }
            var s = w[p + k]
            for i in 0..<k { s += w[p + i] * b[i] }
            return s
        }
    }
}

/// Mittel mehrerer Netze (Rechenart 4): gleichmäßiger als ein einzelnes.
struct SkyNets {
    var nets: [SkyNet]

    func score(_ f: [Float]) -> [Float] {
        nonisolated(unsafe) var all = [[Float]](repeating: [], count: nets.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: nets.count) { i in
            let s = nets[i].score(f)
            lock.lock(); all[i] = s; lock.unlock()
        }
        return all[0].indices.map { i in all.reduce(0) { $0 + min(max($1[i], -12), 12) } / Float(all.count) }
    }
}

/// Bester Weg durch die Spalten: je Spalte die erste Bodenzeile (0 = kein Himmel, `h` = kein Boden).
enum SkyPath {
    struct Weights {
        /// Kosten je Zeile Höhenunterschied zur Nachbarspalte (ohne senkrechte Kante).
        var smooth: Float = 1.5
        /// Bonus für eine Kante an der Linie, gleich in welche Richtung.
        var edge: Float = 6
        var variants: [Weights] {
            [self, Weights(smooth: smooth, edge: edge, bias: bias + 2), Weights(smooth: smooth, edge: edge, bias: bias - 2)]
        }
        /// Verschiebung der Log-Quote zugunsten (+) oder zulasten des Himmels.
        var bias: Float = 0
    }

    static func line(_ p: SkyPlane, _ score: [Float], _ k: Weights = Weights()) -> [Int] {
        let w = p.w, h = p.h, states = h + 1
        // Werte gelten je Zeile der Höhe 288, damit die Gewichte nicht an der Bildgröße hängen.
        let unit = 288 / Float(h)
        var best = [Float](repeating: 0, count: states)
        var from = [Int32](repeating: 0, count: w * states)
        var cost = [Float](repeating: 0, count: h)
        for x in 0..<w {
            var val = best
            var src = (0..<states).map { Int32($0) }
            if x > 0 {
                // Ein Höhensprung ist nur entlang einer senkrechten Bildkante billig.
                for y in 0..<h {
                    var side: Float = 0
                    for c in max(0, x - 2)..<min(w - 1, x + 1) {
                        side = max(side, simd_length(p.rgb[y * w + c + 1] - p.rgb[y * w + c]))
                    }
                    cost[y] = k.smooth * unit * (1 - 0.8 * min(1, side / 0.15))
                }
                for y in 1..<states where val[y - 1] - cost[y - 1] > val[y] {
                    val[y] = val[y - 1] - cost[y - 1]
                    src[y] = src[y - 1]
                }
                for y in stride(from: h - 1, through: 0, by: -1) where val[y + 1] - cost[y] > val[y] {
                    val[y] = val[y + 1] - cost[y]
                    src[y] = src[y + 1]
                }
            }
            // Summe der Log-Quoten darüber minus darunter (bis auf eine Konstante je Spalte das Doppelte darüber).
            var sum: Float = 0
            for b in 0..<states {
                if b > 0 { sum += (min(max(score[(b - 1) * w + x], -6), 6) + k.bias) * unit }
                var edge: Float = 0
                if b >= 2 && b <= h - 2 {
                    let d = p.rgb[(b - 2) * w + x] + p.rgb[(b - 1) * w + x]
                        - p.rgb[b * w + x] - p.rgb[(b + 1) * w + x]
                    edge = min(1, simd_length(d) / 2 / 0.15)
                }
                from[x * states + b] = src[b]
                best[b] = val[b] + sum + k.edge * edge
            }
        }
        var line = [Int](repeating: h, count: w)
        var s = best.indices.max { best[$0] < best[$1] }!
        for x in stride(from: w - 1, through: 0, by: -1) {
            line[x] = s
            s = Int(from[x * states + s])
        }
        return line
    }
}

/// Wahl unter den Kandidaten (alte Maske, Regelsuche, drei Wege) nach Merkmalen der ganzen Fläche.
enum SkyChoice {
    enum Source { case old, rules, path, depth }

    /// Maske (bis 768 px) als Ja/Nein-Werte auf dem Raster der Suche.
    static func hard(_ m: [Float], _ mw: Int, _ mh: Int, _ w: Int, _ h: Int) -> [Bool] {
        (0..<(w * h)).map { m[($0 / w * mh / h) * mw + ($0 % w) * mw / w] > 0.5 }
    }

    /// Maske eines Wegs. Ein Weg kennt je Spalte nur eine Grenze; Silhouetten (Boden der Regelsuche, den auch das
    /// Netz so sieht) und Himmel zwischen ihnen (den beide klar sehen) kommen aus der Regelsuche.
    static func mask(line: [Int], _ h: Int, score: [Float], rules: [Bool]) -> [Bool] {
        rules.indices.map { i in
            let above = i / line.count < line[i % line.count]
            return above ? rules[i] || score[i] >= 0 : rules[i] && score[i] > 1
        }
    }

    /// Heller als der Rest und (bis auf 2 % des Bilds) in den oberen drei Fünfteln: So liegt Himmel hinter Bäumen,
    /// nicht dunkles Laub oder heller Schnee am Boden.
    static func isBrightTop(_ p: SkyPlane, _ m: [Bool]) -> Bool {
        var sum: Float = 0, rest: Float = 0, count = 0, low = 0
        for i in m.indices {
            guard m[i] else { rest += SkyPlane.luma(p.rgb[i]); continue }
            sum += SkyPlane.luma(p.rgb[i])
            count += 1
            low += i / p.w * 5 > p.h * 3 ? 1 : 0
        }
        guard count * 50 > m.count, count < m.count, low * 50 < m.count else { return false }
        return sum / Float(count) > rest / Float(m.count - count) + 0.08
    }

    /// Nachtaufnahme: um mehr als das Achtfache zu dunkel. Dort sieht das Tiefenmodell oft nichts, und die Suche der
    /// Rechenart 3 (Milchstraße) ist die bessere.
    static func isNight(_ p: SkyPlane) -> Bool {
        let l = p.rgb.map(SkyPlane.luma).sorted()
        let mid = pow(l[l.count / 2], 2.2), top = pow(l[l.count * 95 / 100], 2.2)
        return min(0.18 / max(mid, 1e-5), 0.7 / max(top, 1e-5)) > 8
    }

    /// Die Tiefe irrt, das Netz ist sich beim Himmel aber sicher: Entweder sieht die Tiefe gar keinen Himmel
    /// (Milchstraße, Wolken über Bergen), oder sie hält ein Fünftel des Bilds für nah, das eindeutig Himmel ist.
    /// `path` ist der großzügige Weg des Netzes.
    static func isDepthWrong(_ p: SkyPlane, _ score: [Float], _ path: [Bool]) -> Bool {
        var sky: Float = 0, inSky: Float = 0, inGround: Float = 0, near: Float = 0, far: Float = 0
        for i in path.indices {
            let v = min(max(score[i], -6), 6) / 6
            if p.depth[i] < SkyPlane.farLimit { far += 1 }
            if path[i] { sky += 1; inSky += v; near += p.depth[i] >= 0.01 ? 1 : 0 } else { inGround += v }
        }
        let n = Float(path.count)
        guard sky > 0.15 * n else { return false }
        let apart = inSky / sky - inGround / max(n - sky, 1)
        // Nichts ist fern: Nebel im Wald oder Himmel, den die Tiefe für eine Wand hält. Ohne Boden im Bild (reine
        // Milchstraße) trennt das Netz nichts, hält die Fläche aber klar für Himmel.
        if far < 0.02 * n { return apart > 0.8 || inSky / sky > 0.24 }
        return near > 0.2 * n && apart > 1.15
    }

    /// Alles, was ferner ist als feste Grenzen und als die Grenze, die die Tiefe am besten in zwei Gruppen teilt.
    static func depthMasks(_ p: SkyPlane) -> [[Bool]] {
        var hist = [Double](repeating: 0, count: 200)
        for v in p.depth { hist[min(199, Int(v.squareRoot() * 200))] += 1 }
        let n = Double(p.depth.count), all = hist.indices.reduce(0.0) { $0 + Double($1) * hist[$1] }
        var count = 0.0, sum = 0.0, best = (value: 0.0, at: 0)
        for k in 0..<199 {
            count += hist[k]
            sum += Double(k) * hist[k]
            guard count > 0 && count < n else { continue }
            let v = count * (n - count) * pow(sum / count - (all - sum) / (n - count), 2)
            if v > best.value { best = (v, k + 1) }
        }
        return [0.002, 0.01, 0.03, pow(Float(best.at) / 200, 2)].map { limit in p.depth.map { $0 < limit } }
    }

    /// Masken zur Wahl ab Rechenart 4: alte Maske, Regelsuche, Wege des Netzes und die Tiefe. Irrt die Tiefe, bleiben
    /// die alte Maske, die Regelsuche und der großzügige Weg.
    static func candidates(_ p: SkyPlane, _ score: [Float], old: [Bool], rules: [Bool], _ way: SkyPath.Weights) -> [(Source, [Bool])] {
        let paths = way.variants.map { mask(line: SkyPath.line(p, score, $0), p.h, score: score, rules: rules) }
        if isDepthWrong(p, score, paths[1]) { return [(.old, old), (.rules, rules), (.path, paths[1])] }
        return [(.old, old), (.rules, rules)] + paths.map { (.path, $0) } + depthMasks(p).map { (.depth, $0) }
    }

    /// Helle Löcher über dem Himmel (Anteil am Bild): Über Himmel liegt nur Himmel oder etwas Dunkleres (Äste, Dächer
    /// im Gegenlicht), helle Löcher sind also Wolken.
    static func brightHoles(_ p: SkyPlane, _ m: [Bool]) -> Float {
        var sum: Float = 0, count: Float = 0
        for i in m.indices where m[i] { sum += SkyPlane.luma(p.rgb[i]); count += 1 }
        guard count > 0 else { return 0 }
        let limit = sum / count - 0.15
        var holes = 0
        for x in 0..<p.w {
            var below = false
            for i in stride(from: (p.h - 1) * p.w + x, through: 0, by: -p.w) {
                if m[i] { below = true } else if below && SkyPlane.luma(p.rgb[i]) > limit { holes += 1 }
            }
        }
        return Float(holes) / Float(m.count)
    }

    /// Index der besten Maske.
    static func best(_ p: SkyPlane, _ score: [Float], _ masks: [(Source, [Bool])], _ weights: [Float]) -> Int {
        let values = features(p, score, masks).map { f in zip(weights, f).reduce(0) { $0 + $1.0 * $1.1 } }
        return values.indices.max { values[$0] < values[$1] }!
    }

    /// Je Maske: Fläche, Log-Quoten, Kante ohne Richtung, Rauheit, Farbabstand, Form, Übereinstimmung, Herkunft; mit
    /// Tiefe dazu, was `depthFeatures` liefert.
    static func features(_ p: SkyPlane, _ score: [Float], _ masks: [(Source, [Bool])]) -> [[Float]] {
        let w = p.w, h = p.h, n = w * h
        let rough = (0..<n).map { i -> Float in
            guard i % w + 1 < w && i + w < n else { return 0 }
            return min(1, (simd_length(p.rgb[i] - p.rgb[i + 1]) + simd_length(p.rgb[i] - p.rgb[i + w])) / 0.15)
        }
        return masks.indices.map { k in
            let (source, m) = masks[k]
            var ns: Float = 0, ss: Float = 0, sg: Float = 0, rs: Float = 0, rg: Float = 0
            var cs = SIMD3<Float>.zero, cg = SIMD3<Float>.zero
            var edge: Float = 0, edges: Float = 0, faint: Float = 0
            for i in 0..<n {
                let v = min(max(score[i], -6), 6) / 6
                if m[i] { ns += 1; ss += v; rs += rough[i]; cs += p.rgb[i] } else { sg += v; rg += rough[i]; cg += p.rgb[i] }
                // Kante quer zur Grenze, gleich in welche Richtung
                if i + w < n && m[i] != m[i + w] {
                    let y = i / w, x = i % w
                    let d = simd_length(p.rgb[max(0, y - 1) * w + x] - p.rgb[min(h - 1, y + 2) * w + x])
                    edge += min(1, d / 0.15)
                    faint += d < 0.03 ? 1 : 0
                    edges += 1
                }
            }
            let ng = Float(n) - ns
            let low = (0..<w).map { x in (0..<h).last { m[$0 * w + x] }.map { $0 + 1 } ?? 0 }
            var jag: Float = 0, jump: Float = 0
            for x in 1..<w {
                let d = Float(abs(low[x] - low[x - 1])) / Float(h)
                jag += min(d, 0.03)
                jump = max(jump, d)
            }
            var agree: Float = 0
            for j in masks.indices where j != k { agree += Float(zip(masks[j].1, m).filter { $0 == $1 }.count) }
            let image = [
                ns / Float(n), ns > 0 ? ss / ns : 0, ng > 0 ? sg / ng : 0, (ss - sg) / Float(n),
                edges > 0 ? edge / edges : 0, edges > 0 ? faint / edges : 0,
                ns > 0 ? rs / ns : 0, ng > 0 ? rg / ng : 0,
                ns > 0 && ng > 0 ? simd_length(cs / ns - cg / ng) : 0,
                30 * jag / Float(w), jump, agree / Float(n * max(masks.count - 1, 1)),
                ns < 0.005 * Float(n) ? 1 : 0, source == .old ? 1 : 0, source == .rules ? 1 : 0,
            ]
            return p.depth.isEmpty ? image : image + depthFeatures(p, masks, k)
        }
    }

    /// Je Maske aus der Tiefe: Herkunft, nah im Himmel und im Boden, fern im Boden, mittlere Tiefe beider Seiten,
    /// Tiefensprung an der Grenze, Widersprüche, Fläche gegen Ferne, Abstand zum Weg des Netzes und zur Tiefe, Löcher.
    private static func depthFeatures(_ p: SkyPlane, _ masks: [(Source, [Bool])], _ k: Int) -> [Float] {
        let (source, m) = masks[k], w = p.w, h = p.h, n = Float(m.count)
        let root = p.depth.map { $0.squareRoot() }
        var ns: Float = 0, nearSky: Float = 0, nearGround: Float = 0, farGround: Float = 0
        var meanSky: Float = 0, meanGround: Float = 0, step: Float = 0, edges: Float = 0
        for i in m.indices {
            let z = min(1, p.depth[i] * 20)
            if m[i] {
                ns += 1; nearSky += z; meanSky += root[i]
            } else {
                nearGround += z; meanGround += root[i]; farGround += p.depth[i] < SkyPlane.farLimit ? 1 : 0
            }
            if i + w < m.count && m[i] != m[i + w] {
                let y = i / w, x = i % w
                step += root[min(h - 1, y + 4) * w + x] - root[max(0, y - 3) * w + x]
                edges += 1
            }
        }
        let ng = n - ns
        meanSky = ns > 0 ? meanSky / ns : 0
        meanGround = ng > 0 ? meanGround / ng : 0
        let wrong = ns > 0 ? Float(m.indices.lazy.filter { !m[$0] && root[$0] <= meanSky }.count) : 0
        let far = Float(p.depth.lazy.filter { $0 < SkyPlane.farLimit }.count) / n
        func apart(_ s: Source) -> Float? {
            masks.first { $0.0 == s }.map { Float(zip($0.1, m).lazy.filter { $0 != $1 }.count) / n }
        }
        let toPath = apart(.path) ?? 0, toDepth = apart(.depth) ?? toPath
        return [
            source == .depth ? 1 : 0, ns > 0 ? nearSky / ns : 0, ng > 0 ? nearGround / ng : 0,
            ng > 0 ? farGround / ng : 0, meanSky, meanGround, meanGround - meanSky,
            edges > 0 ? 3 * step / edges : 0, ng > 0 ? wrong / ng : 0,
            ns < 0.005 * n ? min(1, 5 * far) : 0, ns / n - far, abs(ns / n - far),
            toPath, toDepth, max(toPath, toDepth), min(1, 5 * brightHoles(p, m)),
        ]
    }
}
