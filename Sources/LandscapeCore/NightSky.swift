import Foundation
import Metal
import simd

// Milchstraße (nach dem Vorbild von Starry Landscape Stacker / Starry Sky Stacker):
// 1. Sterne finden (lokale Maxima über dem Himmelshintergrund, Schwerpunkt auf Bruchteile eines Pixels),
// 2. Himmel und Vordergrund trennen: Wo Sterne sind, ist Himmel. Die grobe Horizontlinie kommt aus der
//    Sterndichte, die Kante (Bäume, Kreuz, Grat) entscheidet danach jedes Pixel über die lokale Farbe,
// 3. jede Aufnahme über die Sterne auf die Referenz ausrichten (Homographie: Die Erddrehung ist für ein
//    verzeichnungsfreies Objektiv eine reine Kameradrehung),
// 4. Himmel mit den ausgerichteten Aufnahmen stapeln – nur Himmelspixel jeder Aufnahme zählen, damit der
//    mitgedrehte Vordergrund keinen dunklen Saum über den Horizont legt; Satelliten und Flugzeuge fallen als
//    Ausreißer heraus. Den Vordergrund ohne Ausrichtung stapeln (oder eine angeleuchtete Aufnahme nehmen).

public struct Star: Sendable, Equatable {
    public var x: Float
    public var y: Float
    public var flux: Float
}

/// Helligkeit einer Aufnahme als Graustufen (linear) für die Sternsuche.
public struct LumaPlane: Sendable {
    public var w: Int
    public var h: Int
    public var v: [Float]
}

public enum StarDetector {
    static let block = 32

    /// Sterne als lokale Maxima mehr als `k` Rauschbreiten über dem Hintergrund (Blockmedian), hellste zuerst.
    /// `accept` filtert nach Position (z. B. nur Himmel).
    /// `isolated`: nur Punkte, deren Umgebung (Ring im Abstand 3–4 px) fast auf Hintergrundniveau liegt – trennt
    /// Sterne von Gras, Felskörnung und Ästen im Vordergrund (für die Himmelserkennung).
    public static func detect(_ img: LumaPlane, k: Float = 6, maxStars: Int = .max, isolated: Bool = false,
                              accept: ((Float, Float) -> Bool)? = nil) -> [Star] {
        let w = img.w, h = img.h, v = img.v
        let B = block
        let bw = (w + B - 1) / B, bh = (h + B - 1) / B
        var bg = [Float](repeating: 0, count: bw * bh), sg = bg
        var buf: [Float] = []
        buf.reserveCapacity(B * B / 4)
        for by in 0..<bh {
            for bx in 0..<bw {
                buf.removeAll(keepingCapacity: true)
                for y in stride(from: by * B, to: min(h, by * B + B), by: 2) {
                    for x in stride(from: bx * B, to: min(w, bx * B + B), by: 2) { buf.append(v[y * w + x]) }
                }
                buf.sort()
                let m = buf[buf.count / 2]
                for i in buf.indices { buf[i] = abs(buf[i] - m) }
                buf.sort()
                bg[by * bw + bx] = m
                sg[by * bw + bx] = max(1.4826 * buf[buf.count / 2], 1e-5)
            }
        }
        // Hintergrund und Rauschen bilinear zwischen den Blockmitten.
        func interp(_ a: [Float], _ x: Int, _ y: Int) -> Float {
            let fx = min(max((Float(x) + 0.5) / Float(B) - 0.5, 0), Float(bw - 1))
            let fy = min(max((Float(y) + 0.5) / Float(B) - 0.5, 0), Float(bh - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, bw - 1), y1 = min(y0 + 1, bh - 1)
            let tx = fx - Float(x0), ty = fy - Float(y0)
            let top = a[y0 * bw + x0] * (1 - tx) + a[y0 * bw + x1] * tx
            let bot = a[y1 * bw + x0] * (1 - tx) + a[y1 * bw + x1] * tx
            return top * (1 - ty) + bot * ty
        }
        var stars: [Star] = []
        let r = isolated ? 4 : 2
        let ring: [(Int, Int)] = (-4...4).flatMap { j in (-4...4).map { (i: $0, j: j) } }
            .filter { let d = $0.i * $0.i + $0.j * $0.j; return d >= 9 && d <= 16 }.map { ($0.i, $0.j) }
        for y in r..<(h - r) {
            // Blockwerte je Zeile nur alle 8 px neu interpolieren (ändern sich langsam).
            var cbg: Float = 0, csg: Float = 0
            for x in r..<(w - r) {
                if (x - r) % 8 == 0 { cbg = interp(bg, x, y); csg = interp(sg, x, y) }
                let c = v[y * w + x]
                let rv = c - cbg
                guard rv > k * csg else { continue }
                var isMax = true
                outer: for j in -r...r {
                    let row = (y + j) * w
                    for i in -r...r where i != 0 || j != 0 {
                        let n = v[row + x + i]
                        // Gleich helle Nachbarn: nur der erste (oben links) zählt.
                        if n > c || (n == c && (j < 0 || (j == 0 && i < 0))) { isMax = false; break outer }
                    }
                }
                guard isMax else { continue }
                if isolated {
                    var hi: Float = 0, sum: Float = 0
                    for (i, j) in ring {
                        let q = v[(y + j) * w + x + i] - cbg
                        hi = max(hi, q); sum += max(q, 0)
                    }
                    if hi > 0.5 * rv || sum / Float(ring.count) > 0.15 * rv { continue }
                }
                var sx: Float = 0, sy: Float = 0, sw: Float = 0
                for j in -2...2 {
                    for i in -2...2 {
                        let q = max(v[(y + j) * w + x + i] - cbg, 0)
                        sx += q * Float(i); sy += q * Float(j); sw += q
                    }
                }
                guard sw > 0 else { continue }
                let s = Star(x: Float(x) + 0.5 + sx / sw, y: Float(y) + 0.5 + sy / sw, flux: sw)
                if let accept, !accept(s.x, s.y) { continue }
                stars.append(s)
            }
        }
        stars.sort { $0.flux > $1.flux }
        return stars.count > maxStars ? Array(stars.prefix(maxStars)) : stars
    }
}

public enum StarAligner {
    public struct Result: Sendable {
        /// Referenz-Pixel → Pixel der Aufnahme.
        public var matrix: simd_float3x3
        public var matches: Int
        /// Mittlerer Restfehler der Sterne in Pixeln.
        public var rms: Float
    }

    static func apply(_ m: simd_double3x3, _ x: Float, _ y: Float) -> SIMD2<Double> {
        let p = m * SIMD3(Double(x), Double(y), 1)
        return SIMD2(p.x / p.z, p.y / p.z)
    }

    /// Richtet die Sterne `flt` auf `ref` aus. `initial` = Schätzung (z. B. die der Nachbaraufnahme).
    /// Grob: Verschiebung per Abstimmung aller Sternpaare in der Bildmitte. Fein: nächste Nachbarn mit
    /// schrumpfendem Suchradius über das ganze Bild, erst affin, dann Homographie.
    public static func align(ref: [Star], flt: [Star], size: (Int, Int),
                             initial: simd_float3x3 = matrix_identity_float3x3) throws -> Result {
        let long = Float(max(size.0, size.1))
        let unit = long / 4096
        guard ref.count >= 12, flt.count >= 12 else {
            throw LPError.message(tr("Zu wenige Sterne (\(ref.count)/\(flt.count)) zum Ausrichten"))
        }
        var H = toDouble(initial)
        let refAll = Array(ref.prefix(800)), fltAll = Array(flt.prefix(1200))

        // Gitter für schnelle Nachbarsuche
        let cell: Float = 24 * unit
        var grid: [SIMD2<Int>: [Int]] = [:]
        for (i, s) in fltAll.enumerated() { grid[SIMD2(Int(s.x / cell), Int(s.y / cell)), default: []].append(i) }
        func nearest(_ p: SIMD2<Double>, _ radius: Double) -> Int? {
            let cx = Int(p.x / Double(cell)), cy = Int(p.y / Double(cell))
            let reach = Int((radius / Double(cell)).rounded(.up))
            var best: Int?, bd = radius * radius
            for j in -reach...reach {
                for i in -reach...reach {
                    for k in grid[SIMD2(cx + i, cy + j)] ?? [] {
                        let dx = Double(fltAll[k].x) - p.x, dy = Double(fltAll[k].y) - p.y
                        let d = dx * dx + dy * dy
                        if d < bd { bd = d; best = k }
                    }
                }
            }
            return best
        }

        // 1. Grobe Verschiebung: Abstimmung in der Mitte des Sternfelds (dort wirkt die Drehung kaum).
        let cx = refAll.map(\.x).sorted()[refAll.count / 2], cy = refAll.map(\.y).sorted()[refAll.count / 2]
        let central = refAll.filter { hypot($0.x - cx, $0.y - cy) < 0.3 * long }.prefix(250)
        let maxShift = Double(0.08 * long), bin = Double(8 * unit)
        let nb = Int((2 * maxShift / bin).rounded(.up)) + 1
        var votes = [Int](repeating: 0, count: nb * nb)
        var sums = [SIMD2<Double>](repeating: .zero, count: nb * nb)
        let candidates = Array(fltAll.prefix(600))
        for r in central {
            let p = apply(H, r.x, r.y)
            for f in candidates {
                let d = SIMD2(Double(f.x) - p.x, Double(f.y) - p.y)
                guard abs(d.x) < maxShift, abs(d.y) < maxShift else { continue }
                let i = Int((d.x + maxShift) / bin), j = Int((d.y + maxShift) / bin)
                votes[j * nb + i] += 1
                sums[j * nb + i] += d
            }
        }
        var best = 0, bi = 0, bj = 0
        for j in 1..<(nb - 1) {
            for i in 1..<(nb - 1) {
                var s = 0
                for dj in -1...1 { for di in -1...1 { s += votes[(j + dj) * nb + i + di] } }
                if s > best { best = s; bi = i; bj = j }
            }
        }
        var shift = SIMD2<Double>.zero
        var cnt = 0
        for dj in -1...1 { for di in -1...1 { shift += sums[(bj + dj) * nb + bi + di]; cnt += votes[(bj + dj) * nb + bi + di] } }
        guard cnt >= 8 else { throw LPError.message(tr("Sterne: keine eindeutige Verschiebung gefunden")) }
        shift /= Double(cnt)
        H = simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(shift.x, shift.y, 1))) * H

        // 2. Verfeinern: Bereich wachsen lassen, Suchradius schrumpfen.
        let steps: [(region: Float, radius: Float, homography: Bool)] = [
            (0.3, 12, false), (0.5, 8, false), (0.8, 6, false), (2, 5, true), (2, 3, true), (2, 2, true), (2, 1.5, true),
        ]
        var last: [(SIMD2<Double>, SIMD2<Double>)] = []
        var rms: Float = 0
        for st in steps {
            var pairs: [(SIMD2<Double>, SIMD2<Double>)] = []
            var used = Set<Int>()
            for r in refAll where hypot(r.x - cx, r.y - cy) < st.region * long {
                let p = apply(H, r.x, r.y)
                guard let k = nearest(p, Double(st.radius * unit)), !used.contains(k) else { continue }
                used.insert(k)
                pairs.append((SIMD2(Double(r.x), Double(r.y)), SIMD2(Double(fltAll[k].x), Double(fltAll[k].y))))
            }
            guard pairs.count >= (st.homography ? 12 : 6) else { continue }
            // Zweimal: anpassen, Ausreißer (> 3 × Median-Fehler) verwerfen.
            for _ in 0..<2 {
                guard let fit = st.homography ? fitHomography(pairs) : fitAffine(pairs) else { break }
                H = fit
                let res = pairs.map { e -> Double in
                    let q = H * SIMD3(e.0.x, e.0.y, 1)
                    return simd_length(SIMD2(q.x / q.z, q.y / q.z) - e.1)
                }
                let med = res.sorted()[res.count / 2]
                let keep = pairs.indices.filter { res[$0] <= max(3 * med, 0.5 * Double(unit)) }
                if keep.count < pairs.count && keep.count >= 12 { pairs = keep.map { pairs[$0] } }
            }
            last = pairs
        }
        guard last.count >= 12 else { throw LPError.message(tr("Sterne: zu wenige Paare (\(last.count))")) }
        let res = last.map { e -> Double in
            let q = H * SIMD3(e.0.x, e.0.y, 1)
            return simd_length_squared(SIMD2(q.x / q.z, q.y / q.z) - e.1)
        }
        rms = Float((res.reduce(0, +) / Double(res.count)).squareRoot())
        return Result(matrix: toFloat(H), matches: last.count, rms: rms)
    }

    static func toDouble(_ m: simd_float3x3) -> simd_double3x3 {
        let c0: SIMD3<Double> = SIMD3(Double(m[0][0]), Double(m[0][1]), Double(m[0][2]))
        let c1: SIMD3<Double> = SIMD3(Double(m[1][0]), Double(m[1][1]), Double(m[1][2]))
        let c2: SIMD3<Double> = SIMD3(Double(m[2][0]), Double(m[2][1]), Double(m[2][2]))
        return simd_double3x3(columns: (c0, c1, c2))
    }

    static func toFloat(_ m: simd_double3x3) -> simd_float3x3 {
        let c0: SIMD3<Float> = SIMD3(Float(m[0][0]), Float(m[0][1]), Float(m[0][2]))
        let c1: SIMD3<Float> = SIMD3(Float(m[1][0]), Float(m[1][1]), Float(m[1][2]))
        let c2: SIMD3<Float> = SIMD3(Float(m[2][0]), Float(m[2][1]), Float(m[2][2]))
        return simd_float3x3(columns: (c0, c1, c2))
    }

    /// Normierung für die Ausgleichsrechnung: Schwerpunkt 0, mittlerer Abstand √2.
    static func normalizer(_ pts: [SIMD2<Double>]) -> simd_double3x3 {
        let c = pts.reduce(SIMD2<Double>.zero, +) / Double(pts.count)
        let d = pts.map { simd_length($0 - c) }.reduce(0, +) / Double(pts.count)
        let s = d > 0 ? 2.0.squareRoot() / d : 1
        return simd_double3x3(columns: (SIMD3(s, 0, 0), SIMD3(0, s, 0), SIMD3(-s * c.x, -s * c.y, 1)))
    }

    static func fitAffine(_ pairs: [(SIMD2<Double>, SIMD2<Double>)]) -> simd_double3x3? {
        fit(pairs, params: 6)
    }

    static func fitHomography(_ pairs: [(SIMD2<Double>, SIMD2<Double>)]) -> simd_double3x3? {
        fit(pairs, params: 8)
    }

    /// Kleinste Quadrate (h33 = 1) in normierten Koordinaten; 6 Parameter = affin.
    static func fit(_ pairs: [(SIMD2<Double>, SIMD2<Double>)], params n: Int) -> simd_double3x3? {
        let Ta = normalizer(pairs.map(\.0)), Tb = normalizer(pairs.map(\.1))
        var A = [Double](repeating: 0, count: n * n), b = [Double](repeating: 0, count: n)
        func add(_ row: [Double], _ rhs: Double) {
            for i in 0..<n {
                b[i] += row[i] * rhs
                for j in 0..<n { A[i * n + j] += row[i] * row[j] }
            }
        }
        for (p, q) in pairs {
            let a = Ta * SIMD3(p.x, p.y, 1), c = Tb * SIMD3(q.x, q.y, 1)
            let x = a.x, y = a.y, u = c.x, v = c.y
            if n == 8 {
                add([x, y, 1, 0, 0, 0, -x * u, -y * u], u)
                add([0, 0, 0, x, y, 1, -x * v, -y * v], v)
            } else {
                add([x, y, 1, 0, 0, 0], u)
                add([0, 0, 0, x, y, 1], v)
            }
        }
        guard let h = solve(A, b, n) else { return nil }
        let g = n == 8 ? (h[6], h[7]) : (0.0, 0.0)
        // Zeilen [h0 h1 h2; h3 h4 h5; h6 h7 1] → spaltenweise
        let Hn = simd_double3x3(columns: (SIMD3(h[0], h[3], g.0), SIMD3(h[1], h[4], g.1), SIMD3(h[2], h[5], 1)))
        let H = Tb.inverse * Hn * Ta
        return H * (1 / H[2][2])
    }

    /// Gauß-Elimination mit Spaltenpivot.
    static func solve(_ A0: [Double], _ b0: [Double], _ n: Int) -> [Double]? {
        var A = A0, b = b0
        for c in 0..<n {
            var p = c
            for r in (c + 1)..<n where abs(A[r * n + c]) > abs(A[p * n + c]) { p = r }
            guard abs(A[p * n + c]) > 1e-12 else { return nil }
            if p != c {
                for k in 0..<n { A.swapAt(c * n + k, p * n + k) }
                b.swapAt(c, p)
            }
            for r in (c + 1)..<n {
                let f = A[r * n + c] / A[c * n + c]
                guard f != 0 else { continue }
                for k in c..<n { A[r * n + k] -= f * A[c * n + k] }
                b[r] -= f * b[c]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in (r + 1)..<n { s -= A[r * n + k] * x[k] }
            x[r] = s / A[r * n + r]
        }
        return x
    }
}

/// Grobe Himmelsfläche aus der Sterndichte (Zellen à `cell` Pixel der Helligkeitsebene).
public struct StarSkyGrid: Sendable {
    public var gw: Int
    public var gh: Int
    public var cell: Int
    /// Horizont je Zellspalte in Pixeln der Helligkeitsebene (darüber Himmel).
    public var horizon: [Float]
    /// Wie klar sich Himmel (viele Sterne) und Boden (keine) unterscheiden: Dichte oben / Dichte unten.
    public var contrast: Float = 0
    /// Anteil der Spalten mit Boden im Bild.
    public var groundColumns: Float = 0

    /// Sicher Himmel (mindestens eine Zelle über dem Horizont) – dort sucht die Ausrichtung Sterne.
    public func isSureSky(_ x: Float, _ y: Float) -> Bool {
        let cx = min(max(Int(x) / cell, 0), gw - 1)
        var hz: Float = 0
        for i in max(0, cx - 1)...min(gw - 1, cx + 1) { hz = max(hz, horizon[i]) }
        return y < hz - Float(cell)
    }

    /// Horizont je Spalte als Wechselpunkt: oberhalb dicht mit Sternen, unterhalb (fast) keine. Lichter im Tal
    /// oder einzelne helle Stellen im Vordergrund verschieben ihn so kaum; danach über Nachbarspalten geglättet.
    public static func from(_ stars: [Star], width w: Int, height h: Int) -> StarSkyGrid {
        let cell = max(8, max(w, h) / 128)
        let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
        var c = [Float](repeating: 0, count: gw * gh)
        for s in stars { c[min(gh - 1, Int(s.y) / cell) * gw + min(gw - 1, Int(s.x) / cell)] += 1 }
        var sm = c
        for y in 0..<gh {
            for x in 0..<gw {
                var s: Float = 0, n: Float = 0
                for j in -1...1 { for i in -2...2 {
                    let xx = x + i, yy = y + j
                    guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
                    s += c[yy * gw + xx]; n += 1
                } }
                sm[y * gw + x] = s / n
            }
        }
        // Bezug: typische Dichte im oberen Viertel. Zum Horizont hin verschluckt der Dunst viele Sterne, der Boden
        // hat aber praktisch keine – schon ein Bruchteil der Bezugsdichte ist Himmel.
        let top = sm.prefix(max(1, gh / 4) * gw).filter { $0 > 0 }.sorted()
        let ref = top.isEmpty ? 1 : top[top.count * 3 / 4]
        let tau = max(0.08 * ref, 0.6)
        var hz = [Float](repeating: Float(h), count: gw)
        for x in 0..<gw {
            var acc: Float = 0, best: Float = 0, bestY = 0
            for y in 0..<gh {
                acc += min(sm[y * gw + x], 3 * tau) - tau
                if acc > best { best = acc; bestY = y + 1 }
            }
            hz[x] = Float(bestY * cell)
        }
        // Median über 11 Spalten gegen Ausreißer (Ortslichter unter dem Horizont zählen wie Sterne); Bäume und Kreuze
        // holt danach die Kante im Band zurück.
        let med = (0..<gw).map { x -> Float in
            let v = (max(0, x - 5)...min(gw - 1, x + 5)).map { hz[$0] }.sorted()
            return v[v.count / 2]
        }
        var above: Float = 0, na: Float = 0, below: Float = 0, nb: Float = 0, cols: Float = 0
        for x in 0..<gw {
            let hzc = Int(med[x]) / cell
            if hzc < gh - 1 { cols += 1 }
            for y in 0..<gh {
                if y < hzc - 1 { above += c[y * gw + x]; na += 1 } else if y > hzc + 1 { below += c[y * gw + x]; nb += 1 }
            }
        }
        var g = StarSkyGrid(gw: gw, gh: gh, cell: cell, horizon: med.map { min($0, Float(h)) })
        g.contrast = nb > 0 ? (above / max(na, 1)) / max(below / nb, 0.05) : 0
        g.groundColumns = cols / Float(gw)
        return g
    }

    /// Horizont an einer Stelle (Pixel der Helligkeitsebene), linear zwischen den Spaltenmitten.
    public func horizon(at x: Float) -> Float {
        let g = min(max(x / Float(cell) - 0.5, 0), Float(gw - 1))
        let i = Int(g), j = min(i + 1, gw - 1), t = g - Float(i)
        return horizon[i] * (1 - t) + horizon[j] * t
    }
}

extension MetalContext {
    /// Helligkeit (linear) einer Textur, lange Seite ≤ `maxSide`.
    public func lumaPlane(_ tex: MTLTexture, maxSide: Int = 4096) -> LumaPlane {
        let cb = queue.makeCommandBuffer()!
        let small = max(tex.width, tex.height) > maxSide ? downscale(tex, maxSide: maxSide, cb) : tex
        let l = makeTexture(small.width, small.height, .r32Float)
        dispatch(cb, "lumaOut", [small, l])
        let shared = makeTexture(small.width, small.height, .r32Float, storage: .shared)
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: l, to: shared)
        b.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        var v = [Float](repeating: 0, count: small.width * small.height)
        shared.getBytes(&v, bytesPerRow: small.width * 4, from: MTLRegionMake2D(0, 0, small.width, small.height), mipmapLevel: 0)
        return LumaPlane(w: small.width, h: small.height, v: v)
    }

    /// Himmelsmaske für Nachtaufnahmen (r16Float, weiß = Himmel, lange Seite ≤ 4096). Grob aus der Sterndichte,
    /// die Kante wie bei `skyMask` pixelgenau über die lokale Himmels- und Bodenfarbe.
    public func nightSkyMask(_ tex: MTLTexture) -> (mask: MTLTexture, grid: StarSkyGrid, luma: LumaPlane, stars: [Star]) {
        let lum = lumaPlane(tex)
        let stars = StarDetector.detect(lum, k: 5)
        let grid = StarSkyGrid.from(StarDetector.detect(lum, k: 5, isolated: true), width: lum.w, height: lum.h)
        let s = readSmall(tex, maxSide: 512)
        let w = s.w, h = s.h, n = w * h
        let rgb = s.data.map { c in SIMD3<Float>(pow(min(max(c.x, 0), 1), 1 / 2.2), pow(min(max(c.y, 0), 1), 1 / 2.2),
                                                  pow(min(max(c.z, 0), 1), 1 / 2.2)) }
        // Band um den Horizont: oben weit (Bäume, Gipfelkreuz ragen hinein), unten schmal. Im Band entscheidet jedes
        // Pixel, ob es der Himmelsfarbe direkt über dem Band oder der Bodenfarbe direkt darunter näher liegt.
        let k = Float(w) / Float(lum.w)
        let up = Int(0.10 * Float(h)), down = max(2, Int(0.015 * Float(h))), ref = max(3, Int(0.04 * Float(h)))
        // Über Lichtglocken (Orte am Horizont) gehen Sterne im hellen Hintergrund unter: Dort liegt der
        // Sternhorizont zu hoch. Von ihm aus nach unten gehen, solange es heller ist als die Mitte zwischen
        // Himmel (direkt darüber) und Boden (Median weit unterhalb, ganzes Bild).
        let L = rgb.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        let starHz = (0..<w).map { Int(grid.horizon(at: (Float($0) + 0.5) / k) * k) }
        var deep: [Float] = []
        for x in stride(from: 0, to: w, by: 2) {
            for y in stride(from: min(h, starHz[x] + Int(0.05 * Float(h))), to: h, by: 2) { deep.append(L[y * w + x]) }
        }
        deep.sort()
        let lg = deep.isEmpty ? 0 : deep[deep.count / 2]
        // Himmelshelligkeit je Spalte über einer breit geglätteten Linie (einzelne falsche Spalten stören nicht).
        let wide = max(3, w / 12)
        let hzWide = (0..<w).map { x -> Int in
            let v = (max(0, x - wide)...min(w - 1, x + wide)).map { starHz[$0] }.sorted()
            return v[v.count / 2]
        }
        var hzs = starHz
        for x in 0..<w {
            let yw = min(max(hzWide[x], 1), h - 1)
            let above = (max(0, yw - ref)..<yw).map { L[$0 * w + x] }
            let ls = above.isEmpty ? lg : above.reduce(0, +) / Float(above.count)
            // Grenze: Mitte zwischen Himmel und Boden; ist der Boden heller (angeleuchtet), zählt nur „deutlich dunkler
            // als der Himmel darüber“ – die ferne, unbeleuchtete Silhouette am Horizont.
            let t = ls > lg ? lg + 0.5 * (ls - lg) : 0.6 * ls
            func smooth(_ y: Int) -> Float {
                var s: Float = 0, c: Float = 0
                for i in max(0, x - 2)...min(w - 1, x + 2) { s += L[y * w + i]; c += 1 }
                return s / c
            }
            var y = min(max(starHz[x], 1), h - 1)
            if starHz[x] > hzWide[x] && smooth(y) <= t {
                // Dunkel wie Boden (Ortslichter haben die Sternlinie nach unten gezogen): hoch bis zum Himmel.
                let top = max(1, y - Int(0.35 * Float(h)))
                while y > top && smooth(y - 1) <= t { y -= 1 }
            } else {
                // Hell wie Himmel (Lichtglocke hat Sterne verschluckt): runter bis zur Silhouette.
                // Boden dunkler als Himmel: Der Abstieg endet sicher an der Silhouette. Angeleuchteter Boden: nur kurz.
                let limit = ls > lg ? h - 1 : min(h - 1, y + Int(0.12 * Float(h)))
                while y < limit && smooth(y) > t { y += 1 }
            }
            hzs[x] = y
        }
        let hzMed = (0..<w).map { x -> Int in
            let v = (max(0, x - 7)...min(w - 1, x + 7)).map { hzs[$0] }.sorted()
            return v[v.count / 2]
        }
        var f = [Float](repeating: 0, count: n)
        var skyCol = [SIMD3<Float>](repeating: .zero, count: w), gndCol = skyCol
        for x in 0..<w {
            let hz = hzMed[x]
            for y in 0..<h { f[y * w + x] = y < hz - up ? 1 : (y > hz + down ? 0 : 0.5) }
            func mean(_ r: Range<Int>) -> SIMD3<Float>? {
                let lo = max(0, r.lowerBound), hi = min(h, r.upperBound)
                guard lo < hi else { return nil }
                let rr = lo..<hi
                return rr.reduce(SIMD3<Float>.zero) { $0 + rgb[$1 * w + x] } / Float(rr.count)
            }
            skyCol[x] = mean((hz - up - ref)..<(hz - up)) ?? mean(0..<ref) ?? .zero
            gndCol[x] = mean((hz + down)..<(hz + down + ref)) ?? mean((h - ref)..<h) ?? .zero
        }
        // Farben über Nachbarspalten glätten und als Texturen (konstant je Spalte) ablegen.
        func columnTexture(_ col: [SIMD3<Float>]) -> MTLTexture {
            let r = max(2, w / 60)
            var data = [Float](repeating: 1, count: n * 4)
            for x in 0..<w {
                let lo = max(0, x - r), hi = min(w - 1, x + r)
                let c = (lo...hi).reduce(SIMD3<Float>.zero) { $0 + col[$1] } / Float(hi - lo + 1)
                for y in 0..<h { let i = (y * w + x) * 4; data[i] = c.x; data[i + 1] = c.y; data[i + 2] = c.z }
            }
            let t = makeTexture(w, h, .rgba32Float, storage: .shared)
            data.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 16) }
            return t
        }
        let low = makeTexture(w, h, .r32Float, storage: .shared)
        f.withUnsafeBytes { low.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
        let skyC = columnTexture(skyCol), gndC = columnTexture(gndCol)
        var cb = queue.makeCommandBuffer()!
        let guide = downscale(tex, maxSide: 4096, cb)
        cb.commit(); cb.waitUntilCompleted()
        let out = makeTexture(guide.width, guide.height, .r16Float)
        cb = queue.makeCommandBuffer()!
        dispatch(cb, "skyRefine", [guide, skyC, gndC, low, out]) { $0.set(Float(0.012), 0) }
        cb.commit(); cb.waitUntilCompleted()
        return (out, grid, lum, stars)
    }

    /// Verschiebung (normiert) von `base` nach `ref` aus den Horizontlinien zweier Himmelsmasken – unabhängig von
    /// Helligkeit und Farbe (Blaue Stunde gegen Nacht). nil, wenn die Linien nicht eindeutig passen.
    public func horizonShift(ref: MTLTexture, base: MTLTexture) -> (dx: Double, dy: Double)? {
        let a = readSmall(ref, maxSide: 4096), b = readSmall(base, maxSide: 4096)
        let W = min(a.w, b.w), H = min(a.h, b.h)
        func line(_ s: (w: Int, h: Int, data: [SIMD4<Float>])) -> [Double?] {
            (0..<W).map { x in
                let sx = min(s.w - 1, x * s.w / W)
                for y in 0..<s.h where s.data[y * s.w + sx].x < 0.5 {
                    return y == 0 || y == s.h - 1 ? nil : Double(y) * Double(H) / Double(s.h)
                }
                return nil
            }
        }
        let hr = line(a), hb = line(b)
        let reach = max(2, W * 4 / 100)
        var best: (cost: Double, dx: Int, dy: Double)?
        for dx in -reach...reach {
            var d: [Double] = []
            for x in 0..<W {
                let xr = x + dx
                guard xr >= 0, xr < W, let r = hr[xr], let q = hb[x] else { continue }
                d.append(r - q)
            }
            guard d.count >= W * 3 / 10 else { continue }
            d.sort()
            let dy = d[d.count / 2]
            let cost = d.map { abs($0 - dy) }.sorted()[d.count / 2]
            if best == nil || cost < best!.cost { best = (cost, dx, dy) }
        }
        if ProcessInfo.processInfo.environment["LP_DEBUG"] != nil {
            let fit = best.map { tr("dx \($0.dx) dy \($0.dy) Streuung \($0.cost)") } ?? "–"
            ErrorReporter.logger("NightSky").debug("Horizontabgleich: \(fit, privacy: .public) W \(W) H \(H) Spalten ref \(hr.compactMap { $0 }.count) basis \(hb.compactMap { $0 }.count)")
        }
        guard let b0 = best, b0.cost <= 2 * Double(max(W, H)) / 1024 else { return nil }
        return (Double(b0.dx) / Double(W), b0.dy / Double(H))
    }

    /// Maske umrechnen: `M` bildet normierte Zielkoordinaten auf normierte Koordinaten der Maske ab.
    public func warpedMask(_ m: MTLTexture, _ M: simd_float3x3) -> MTLTexture {
        let out = makeTexture(m.width, m.height, .r16Float)
        let px = simd_float3x3(diagonal: SIMD3(Float(m.width), Float(m.height), 1)) * M
            * simd_float3x3(diagonal: SIMD3(1 / Float(m.width), 1 / Float(m.height), 1))
        let cb = queue.makeCommandBuffer()!
        dispatch(cb, "warpHomography", [m, out]) { $0.set(px, 0) }
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    /// Nachtaufnahme mit Sternenhimmel? Dunkler Himmel oben und viele punktförmige Sterne.
    public func isNightSky(_ tex: MTLTexture) -> Bool {
        let lum = lumaPlane(tex, maxSide: 1024)
        let top = lum.v.prefix(lum.w * lum.h / 3).sorted()
        guard let med = top.isEmpty ? nil : top[top.count / 2], med < 0.08 else { return false }
        let stars = StarDetector.detect(lum, k: 6) { _, y in y < Float(lum.h) / 3 }
        return stars.count >= 150
    }

    /// Himmelsmaske für Tag und Nacht: Sternenhimmel über die Sterne, sonst über Helligkeit und Farbe.
    /// Taugt die Sterndichte nicht (wenige Sterne, verrauschter Fels, kein Boden erkannt), gilt die Tagesmaske.
    public func autoSkyMask(_ tex: MTLTexture) -> MTLTexture {
        if isNightSky(tex) {
            let n = nightSkyMask(tex)
            if n.grid.contrast >= 4 && n.grid.groundColumns >= 0.5 { return n.mask }
        }
        return skyMask(tex)
    }

    func gaussBlur(_ a: [Float], _ w: Int, _ h: Int, sigma: Float) -> [Float] {
        let r = Int((sigma * 2.5).rounded(.up))
        let k = (-r...r).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let ks = k.reduce(0, +)
        var tmp = a, out = a
        for y in 0..<h { for x in 0..<w {
            var s: Float = 0
            for d in -r...r { s += k[d + r] * a[y * w + min(max(x + d, 0), w - 1)] }
            tmp[y * w + x] = s / ks
        } }
        for y in 0..<h { for x in 0..<w {
            var s: Float = 0
            for d in -r...r { s += k[d + r] * tmp[min(max(y + d, 0), h - 1) * w + x] }
            out[y * w + x] = s / ks
        } }
        return out
    }
}

enum NightShaders {
    static let source = #"""

// ---------------------------------------------------------------- Milchstraße

// Alpha = Himmelsmaske (normiert abgetastet): Beim Himmelsstapel zählen nur Himmelspixel jeder Aufnahme.
kernel void alphaFromMask(texture2d<float, access::read_write> img  [[texture(0)]],
                          texture2d<float, access::sample>     mask [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= img.get_width() || gid.y >= img.get_height()) return;
    constexpr sampler lin(coord::normalized, filter::linear, address::clamp_to_edge);
    float2 uv = (float2(gid) + 0.5) / float2(img.get_width(), img.get_height());
    float4 c = img.read(gid);
    img.write(float4(c.rgb, clamp(mask.sample(lin, uv).r, 0.0, 1.0)), gid);
}

// Wie warpHomography, behält aber das Alpha der Quelle (Gewicht) statt 1.
kernel void warpHomographyAlpha(texture2d<float, access::sample> src [[texture(0)]],
                                texture2d<float, access::write>  dst [[texture(1)]],
                                constant float3x3 &M             [[buffer(0)]],
                                uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    float3 p = M * float3(float(gid.x) + 0.5, float(gid.y) + 0.5, 1.0);
    float2 q = p.xy / p.z;
    float w = src.get_width(), h = src.get_height();
    bool inside = q.x >= 2.0 && q.y >= 2.0 && q.x <= w - 2.0 && q.y <= h - 2.0;
    float4 c = src.sample(s, q);
    dst.write(float4(c.rgb, inside ? c.a : 0.0), gid);
}

// Mittelwert ohne Ausreißer (Satelliten, Flugzeuge, Meteore): je Pixel Median und Streuung (MAD) über die
// abgedeckten Aufnahmen, gemittelt werden nur Werte innerhalb von 2,5 σ (gewichtet mit Alpha).
kernel void stackClipped(texture2d_array<float, access::read> frames [[texture(0)]],
                         texture2d<float, access::write>      dst    [[texture(1)]],
                         constant int &n [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (outside(gid, dst)) return;
    float4 v[48];
    float l[48];
    int k = 0;
    for (int i = 0; i < n && i < 48; i++) {
        float4 c = frames.read(gid, uint(i));
        if (c.a < 0.02) continue;
        v[k] = c;
        l[k] = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
        k++;
    }
    if (k == 0) { dst.write(float4(0.0), gid); return; }
    if (k <= 2) {
        float4 s = 0.0;
        for (int i = 0; i < k; i++) s += float4(v[i].rgb * v[i].a, v[i].a);
        dst.write(float4(s.rgb / s.a, 1.0), gid);
        return;
    }
    float t[48];
    for (int i = 0; i < k; i++) {
        int j = i;
        while (j > 0 && t[j - 1] > l[i]) { t[j] = t[j - 1]; j--; }
        t[j] = l[i];
    }
    float med = (k & 1) != 0 ? t[k / 2] : 0.5 * (t[k / 2 - 1] + t[k / 2]);
    for (int i = 0; i < k; i++) {
        float d = abs(l[i] - med);
        int j = i;
        while (j > 0 && t[j - 1] > d) { t[j] = t[j - 1]; j--; }
        t[j] = d;
    }
    float mad = (k & 1) != 0 ? t[k / 2] : 0.5 * (t[k / 2 - 1] + t[k / 2]);
    float lim = max(2.5 * 1.4826 * mad, 0.002 + 0.02 * med);
    float4 s = 0.0;
    for (int i = 0; i < k; i++) {
        if (abs(l[i] - med) <= lim) s += float4(v[i].rgb * v[i].a, v[i].a);
    }
    if (s.a < 1e-4) {
        for (int i = 0; i < k; i++) s += float4(v[i].rgb * v[i].a, v[i].a);
    }
    dst.write(float4(s.rgb / s.a, 1.0), gid);
}
"""#
}

extension CompositeEngine {

    // MARK: Milchstraße

    /// Vordergrund unten (angeleuchtete Aufnahme oder ungerichteter Mittelwert), Himmel oben als Stapel, auf die
    /// Sterne ausgerichtet, mit Himmelsmaske aus der Sterndichte.
    func buildNight(_ project: Project, stars allStars: [Frame], progress: (String) -> Void) throws -> Project {
        var p = project
        let raw = p.develop.rawParams
        let t0 = Date()
        func develop(_ f: Frame) throws -> MTLTexture {
            let d = try image(for: f, raw)
            let cb = ctx.queue.makeCommandBuffer()!
            let t = developer.develop(d, p.develop, frame: f, cb)
            cb.commit(); cb.waitUntilCompleted()
            return t
        }
        // 0. Angeleuchteter Vordergrund? Unten viel heller als bei den anderen, der Himmel kaum.
        var starFrames = allStars
        if !p.frames.contains(where: { $0.role == .base }) && starFrames.count >= 3 {
            let parts = try starFrames.map { f -> (top: Float, bottom: Float) in
                let s = ctx.readSmall(try develop(f), maxSide: 256)
                func mean(_ rows: Range<Int>) -> Float {
                    var sum: Float = 0
                    for y in rows { for x in 0..<s.w { let c = s.data[y * s.w + x]; sum += 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z } }
                    return sum / Float(max(1, rows.count * s.w))
                }
                return (mean(0..<(s.h * 2 / 5)), mean((s.h * 4 / 5)..<s.h))
            }
            let medBottom = parts.map(\.bottom).sorted()[parts.count / 2], medTop = parts.map(\.top).sorted()[parts.count / 2]
            if let k = parts.indices.max(by: { parts[$0].bottom < parts[$1].bottom }),
               parts[k].bottom > 3 * max(medBottom, 1e-5), parts[k].top < 1.6 * max(medTop, 1e-5),
               let i = p.frames.firstIndex(where: { $0.id == starFrames[k].id }) {
                p.frames[i].role = .base
                progress(tr("Angeleuchteter Vordergrund erkannt: \(starFrames[k].info.fileName)"))
                starFrames.remove(at: k)
            }
        }
        guard starFrames.count >= 2 else { throw LPError.message(tr("Milchstraße: mindestens zwei Sternaufnahmen nötig")) }
        let ordered = starFrames.sorted { ($0.info.date ?? .distantPast, $0.info.fileName) < ($1.info.date ?? .distantPast, $1.info.fileName) }
        let r = ordered.count / 2
        let ref = ordered[r]
        // 1. Himmelsmaske und Sterne der Referenz (mittlere Aufnahme: kleinste Drehung zu allen anderen)
        let refTex = try develop(ref)
        let night = ctx.nightSkyMask(refTex)
        nightMasks[ref.id] = night.mask
        let refStars = night.stars.filter { night.grid.isSureSky($0.x, $0.y) }
        progress(tr("Himmel erkannt: \(refStars.count) Sterne in \(ref.info.fileName)"))

        // 2. Jede Aufnahme über die Sterne ausrichten, von der Referenz nach außen (Startwert = Nachbar).
        var norm: [UUID: simd_float3x3] = [ref.id: matrix_identity_float3x3]
        var failed = Set<UUID>()
        let size = (night.luma.w, night.luma.h)
        for side in [Array((r + 1)..<ordered.count), Array((0..<r).reversed())] {
            var guess = matrix_identity_float3x3
            for k in side {
                let f = ordered[k]
                let lum = ctx.lumaPlane(try develop(f))
                let st = StarDetector.detect(lum, k: 6) { night.grid.isSureSky($0, $1) }
                do {
                    let res = try StarAligner.align(ref: refStars, flt: st, size: size, initial: guess)
                    guess = res.matrix
                    norm[f.id] = Self.normalize(res.matrix, from: size, to: size)
                    progress(String(format: tr("Sterne ausgerichtet: %@ (%d Paare, Rest %.2f px)"), f.info.fileName, res.matches, res.rms))
                } catch {
                    failed.insert(f.id)
                    norm[f.id] = matrix_identity_float3x3
                    progress(tr("Sterne nicht ausgerichtet: \(f.info.fileName) – \(error) (bleibt abgewählt)"))
                }
            }
        }

        // 3. Ebenen: Vordergrund, darüber der Himmel
        let used = p.frames.filter { $0.role != .unused }
        let lit = used.filter { $0.role == .base }
        let groundStack = used.filter { $0.role == .stack }
        var ground: Layer
        if let b = lit.first {
            ground = Layer(frameID: b.id)
        } else {
            let members = groundStack.count >= 2 ? groundStack : ordered
            ground = Layer(frameID: members[0].id)
            ground.stack = LayerStack(members: members.map { StackMember(frameID: $0.id) })
        }
        // Vordergrund aus anderer Zeit (Blaue Stunde) oder mit anderer Belichtung: Himmelsmaske aus dieser Aufnahme
        // (dort ist der Himmel hell, die Kante sauber); ist das Stativ dazwischen verrutscht, Lage über den Horizont.
        var layerMask = night.mask
        let reliable = night.grid.contrast >= 4 && night.grid.groundColumns >= 0.5
        var toRef = matrix_identity_float3x3
        if let b = lit.first {
            let dt = b.info.date.flatMap { d in ref.info.date.map { abs(d.timeIntervalSince($0)) } }
            let dEV = abs((b.info.exposureValue ?? 0) - (ref.info.exposureValue ?? 0))
            if dt == nil || dt! > 120 || dEV > 1 {
                let bt = try develop(b)
                let bm = ctx.autoSkyMask(bt)
                // Blaue Stunde: deren eigene Maske (heller Himmel, saubere Kante). Nachts angeleuchtet: angestrahlte
                // Bäume sähen dort wie Himmel aus – dann die Maske der Sternaufnahme.
                let nightBase = ctx.isNightSky(bt)
                progress(tr("Vordergrund aus anderer Zeit: \(b.info.fileName)") + (nightBase ? tr(" (Nacht)") : tr(" (Dämmerung, eigene Himmelsmaske)")))
                // Lage Vordergrund → Sternaufnahme: Mit sicherem Horizont die Verschiebung der Horizontlinien (unabhängig
                // von Licht und Farbe, genau auf ≈ 1 px), sonst Vision.
                let shift = reliable ? ctx.horizonShift(ref: night.mask, base: bm) : nil
                var vision: simd_float3x3?
                if shift == nil { do {
                    let cb = ctx.queue.makeCommandBuffer()!
                    let sa = ctx.display8(ctx.downscale(bt, maxSide: StackPipeline.alignMaxSide, cb), cb)
                    let sb = ctx.display8(ctx.downscale(refTex, maxSide: StackPipeline.alignMaxSide, cb), cb)
                    cb.commit(); cb.waitUntilCompleted()
                    let a = ctx.cgImage(fromShared8: sa), c = ctx.cgImage(fromShared8: sb)
                    let v = try Aligner.visionWarp(reference: a, floating: c)
                    let px = Aligner.fullResMatrix(v, small: (a.width, a.height), full: (bt.width, bt.height))
                    vision = Self.normalize(px, from: (bt.width, bt.height), to: (refTex.width, refTex.height))
                } catch {
                    progress(tr("Vordergrund: Vision-Ausrichtung fehlgeschlagen"))
                } }
                if let sh = shift {
                    toRef = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(Float(sh.dx), Float(sh.dy), 1)))
                } else if let v = vision {
                    toRef = v
                }
                let c = toRef * SIMD3<Float>(0.5, 0.5, 1)
                progress(String(format: tr("Vordergrund ausgerichtet: Bildmitte %+.1f / %+.1f px"),
                                (Double(c.x / c.z) - 0.5) * Double(b.info.width), (Double(c.y / c.z) - 0.5) * Double(b.info.height)))
                // Masken: Himmelsebene in Vordergrund-Koordinaten, Gewichte des Stapels in Sternaufnahme-Koordinaten.
                layerMask = nightBase && reliable ? ctx.warpedMask(night.mask, toRef) : bm
                if !reliable { nightMasks[ref.id] = ctx.warpedMask(bm, toRef.inverse) }
            }
        }
        var sky = Layer(frameID: ref.id)
        var st = LayerStack(members: ([ref] + ordered.filter { $0.id != ref.id }).map { f in
            var m = StackMember(frameID: f.id)
            var tl = Layer(frameID: f.id)
            tl.homography = norm[f.id]! * toRef
            m.matrix = tl.matrix
            m.included = !failed.contains(f.id)
            return m
        })
        st.mode = st.includedCount >= 3 ? .clipped : .mean
        st.skyOnly = true
        sky.stack = st
        sky.hasMask = true
        if layerMask !== night.mask, let b = lit.first {
            // Andere Aufnahmezeit: Im weichen Maskenrand scheint sonst die dunkle Silhouette der Nachtaufnahme als
            // Saum durch (klassisch: Maske verkleinern). Nachjustierbar unter „Maske verfeinern“.
            var adj = MaskAdjust()
            adj.choke = (Double(max(b.info.width, b.info.height)) / 4000).rounded()
            sky.maskAdjust = adj
        }
        p.layers = [ground, sky]

        let baseFrame = p.frame(ground.frameID)!
        let bd = try image(for: baseFrame, raw)
        width = bd.width; height = bd.height
        fullBaseWidth = Double(bd.width) / Double(bd.scale)
        maskSize = (width, height)
        masks = [:]
        alignedCache = [:]
        for l in p.layers {
            progress(l.stack.map { tr("Stapel: \($0.includedCount) Aufnahmen (\($0.mode.title)) …") } ?? tr("Vordergrund: \(baseFrame.info.fileName)"))
            _ = try alignedTexture(l, p)
        }
        // Himmelsmaske der Himmelsebene (aus der Referenz bzw. dem Vordergrund aus anderer Zeit)
        let m = ctx.makeTexture(width, height, .r16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatch(cb, "fillOne", [m])
        ctx.dispatch(cb, "maskMultiply", [m, layerMask], grid: m)
        cb.commit(); cb.waitUntilCompleted()
        masks[sky.id] = m
        progress(String(format: tr("Milchstraße aufgebaut in %.1f s"), Date().timeIntervalSince(t0)))
        return p
    }

    /// Maske der Himmelsebene einer Milchstraße-Variante (für Himmel-Masken in „Licht & Farbe“), sonst nil.
    public func compositeSkyMask(_ p: Project) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        guard let l = p.layers.first(where: { $0.stack?.skyOnly == true }), l.visible else { return nil }
        return masks[l.id]
    }

    /// Himmelsmaske in Aufnahme-Koordinaten für einen Himmelsstapel (aus der Referenz, zwischengespeichert).
    func nightMask(_ ref: Frame, _ p: Project, decode: (Frame) throws -> DecodedImage) throws -> MTLTexture {
        if let m = nightMasks[ref.id] { return m }
        let d = try decode(ref)
        let cb = ctx.queue.makeCommandBuffer()!
        let t = developer.develop(d, p.develop, frame: ref, cb)
        cb.commit(); cb.waitUntilCompleted()
        let m = ctx.nightSkyMask(t).mask
        nightMasks[ref.id] = m
        return m
    }
}
