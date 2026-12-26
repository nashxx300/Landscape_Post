import Foundation
import simd

// Panorama ausrichten. Vision richtet Nachbarbilder mit nur teilweiser Überlappung nicht
// zuverlässig aus, deshalb klassisch: Harris-Ecken mit Ausschnitt-Deskriptoren (wie MOPS, ohne Drehung – vom Stativ
// bleibt die Kamera aufrecht), Zuordnung mit Ratio-Test, reines Drehmodell per RANSAC (die Kamera dreht sich um den
// Nodalpunkt), Brennweite aus EXIF und per Suche verfeinert.

public struct GrayImage: Sendable {
    public let w: Int, h: Int
    public let v: [Float]
    public init(w: Int, h: Int, v: [Float]) { self.w = w; self.h = h; self.v = v }
}

public enum PanoramaAligner {
    struct Feature { var x: Float, y: Float, d: [Float] }

    /// Ergebnis: Drehung jeder Aufnahme (Kamera → Welt), Brennweite in Pixeln der Eingabebilder, Kennzahlen.
    public struct Result: Sendable {
        public var rotations: [simd_float3x3]
        public var focal: Float
        public var inliers: [Int]
        public var report: String
    }

    // MARK: Merkmale

    static func blur(_ img: GrayImage, sigma: Float) -> [Float] {
        let r = Int((sigma * 3).rounded(.up))
        let k = (-r...r).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let ks = k.reduce(0, +)
        var tmp = img.v, out = img.v
        for y in 0..<img.h {
            for x in 0..<img.w {
                var s: Float = 0
                for d in -r...r { s += k[d + r] * img.v[y * img.w + min(max(x + d, 0), img.w - 1)] }
                tmp[y * img.w + x] = s / ks
            }
        }
        for y in 0..<img.h {
            for x in 0..<img.w {
                var s: Float = 0
                for d in -r...r { s += k[d + r] * tmp[min(max(y + d, 0), img.h - 1) * img.w + x] }
                out[y * img.w + x] = s / ks
            }
        }
        return out
    }

    static func features(_ img: GrayImage, maxCount: Int = 1500) -> [Feature] {
        let w = img.w, h = img.h
        let g = blur(img, sigma: 1)
        var ixx = [Float](repeating: 0, count: w * h), iyy = ixx, ixy = ixx
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let gx = (g[i + 1] - g[i - 1]) * 0.5, gy = (g[i + w] - g[i - w]) * 0.5
                ixx[i] = gx * gx; iyy[i] = gy * gy; ixy[i] = gx * gy
            }
        }
        let sxx = blur(GrayImage(w: w, h: h, v: ixx), sigma: 1.5)
        let syy = blur(GrayImage(w: w, h: h, v: iyy), sigma: 1.5)
        let sxy = blur(GrayImage(w: w, h: h, v: ixy), sigma: 1.5)
        var resp = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let det = sxx[i] * syy[i] - sxy[i] * sxy[i], tr = sxx[i] + syy[i]
            resp[i] = det - 0.05 * tr * tr
        }
        // Rand frei lassen (Deskriptorfenster), lokale Maxima 7×7, gleichmäßig über das Bild verteilt (Raster 12×12).
        let margin = 22
        let cells = 12
        var perCell = [[(Float, Int)]](repeating: [], count: cells * cells)
        for y in margin..<(h - margin) {
            for x in margin..<(w - margin) {
                let i = y * w + x
                let r = resp[i]
                guard r > 1e-8 else { continue }
                var isMax = true
                outer: for dy in -3...3 {
                    for dx in -3...3 where dx != 0 || dy != 0 {
                        if resp[i + dy * w + dx] >= r { isMax = false; break outer }
                    }
                }
                if isMax { perCell[min(cells - 1, y * cells / h) * cells + min(cells - 1, x * cells / w)].append((r, i)) }
            }
        }
        let keep = max(4, maxCount / (cells * cells))
        let desc = blur(img, sigma: 2)
        var selected: [(Float, Int)] = []
        var overflow: [(Float, Int)] = []
        for c in perCell {
            let sorted = c.sorted(by: { $0.0 > $1.0 })
            selected.append(contentsOf: sorted.prefix(keep))
            if sorted.count > keep {
                overflow.append(contentsOf: sorted.dropFirst(keep).prefix(keep * 3))
            }
        }
        if selected.count < maxCount && !overflow.isEmpty {
            overflow.sort { $0.0 > $1.0 }
            selected.append(contentsOf: overflow.prefix(maxCount - selected.count))
        }
        var out: [Feature] = []
        for (_, i) in selected {
            let x = i % w, y = i / w
            var d = [Float](repeating: 0, count: 64)
            for j in 0..<8 { for k in 0..<8 { d[j * 8 + k] = desc[(y + (j - 4) * 5 + 2) * w + x + (k - 4) * 5 + 2] } }
            let m = d.reduce(0, +) / 64
            var sd: Float = 0
            for k in 0..<64 { d[k] -= m; sd += d[k] * d[k] }
            sd = sd.squareRoot()
            guard sd > 1e-4 else { continue }
            for k in 0..<64 { d[k] /= sd }
            out.append(Feature(x: Float(x), y: Float(y), d: d))
        }
        return out
    }

    /// Zuordnung mit Ratio-Test und gegenseitiger Prüfung.
    static func match(_ a: [Feature], _ b: [Feature]) -> [(Int, Int)] {
        func best(_ f: Feature, _ set: [Feature]) -> (Int, Float, Float) {
            var b1 = (-1, Float.infinity), b2 = Float.infinity
            for (j, g) in set.enumerated() {
                var s: Float = 0
                for k in 0..<64 { let d = f.d[k] - g.d[k]; s += d * d }
                if s < b1.1 { b2 = b1.1; b1 = (j, s) } else if s < b2 { b2 = s }
            }
            return (b1.0, b1.1, b2)
        }
        var ab = [(Int, Float, Float)](repeating: (-1, 0, 0), count: a.count)
        ab.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: a.count) { i in buf[i] = best(a[i], b) }
        }
        var out: [(Int, Int)] = []
        for (i, m) in ab.enumerated() where m.0 >= 0 && m.1 < 0.72 * m.2 {
            let back = best(b[m.0], a)
            if back.0 == i { out.append((i, m.0)) }
        }
        return out
    }

    // MARK: Drehung

    static func ray(_ x: Float, _ y: Float, _ w: Int, _ h: Int, _ f: Float) -> SIMD3<Float> {
        simd_normalize(SIMD3(x - Float(w) / 2, y - Float(h) / 2, f))
    }

    /// Drehung R mit a ≈ R·b aus zwei Strahlpaaren (orthonormale Basen).
    static func rotation2(_ a1: SIMD3<Float>, _ a2: SIMD3<Float>, _ b1: SIMD3<Float>, _ b2: SIMD3<Float>) -> simd_float3x3? {
        let ca = simd_cross(a1, a2), cb = simd_cross(b1, b2)
        guard simd_length(ca) > 1e-4, simd_length(cb) > 1e-4 else { return nil }
        let A = simd_float3x3(a1, simd_normalize(ca), simd_cross(a1, simd_normalize(ca)))
        let B = simd_float3x3(b1, simd_normalize(cb), simd_cross(b1, simd_normalize(cb)))
        return A * B.transpose
    }

    /// Beste Drehung nach kleinsten Quadraten (Horn, Quaternion über Jacobi-Eigenzerlegung).
    static func kabsch(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>]) -> simd_float3x3 {
        var S = simd_double3x3(0)
        for (u, v) in zip(a, b) {
            let ud = SIMD3<Double>(u), vd = SIMD3<Double>(v)
            S += simd_double3x3(columns: (ud * vd.x, ud * vd.y, ud * vd.z))   // Σ a·bᵀ
        }
        // S[i][j]: Spalte i, Zeile j → M_rc = Σ a_r b_c = S[c][r]
        func m(_ r: Int, _ c: Int) -> Double { S[c][r] }
        var N = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4)
        N[0][0] = m(0, 0) + m(1, 1) + m(2, 2)
        N[0][1] = m(2, 1) - m(1, 2); N[0][2] = m(0, 2) - m(2, 0); N[0][3] = m(1, 0) - m(0, 1)
        N[1][1] = m(0, 0) - m(1, 1) - m(2, 2); N[1][2] = m(0, 1) + m(1, 0); N[1][3] = m(0, 2) + m(2, 0)
        N[2][2] = -m(0, 0) + m(1, 1) - m(2, 2); N[2][3] = m(1, 2) + m(2, 1)
        N[3][3] = -m(0, 0) - m(1, 1) + m(2, 2)
        for i in 0..<4 { for j in 0..<i { N[i][j] = N[j][i] } }
        // Jacobi
        var V = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 4)
        for i in 0..<4 { V[i][i] = 1 }
        for _ in 0..<50 {
            var off = 0.0
            for p in 0..<4 { for q in (p + 1)..<4 { off += N[p][q] * N[p][q] } }
            if off < 1e-18 { break }
            for p in 0..<4 {
                for q in (p + 1)..<4 where abs(N[p][q]) > 1e-15 {
                    let th = (N[q][q] - N[p][p]) / (2 * N[p][q])
                    let t = (th >= 0 ? 1 : -1) / (abs(th) + (th * th + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot(), s = t * c
                    for k in 0..<4 {
                        let a = N[k][p], b = N[k][q]
                        N[k][p] = c * a - s * b; N[k][q] = s * a + c * b
                    }
                    for k in 0..<4 {
                        let a = N[p][k], b = N[q][k]
                        N[p][k] = c * a - s * b; N[q][k] = s * a + c * b
                    }
                    for k in 0..<4 {
                        let a = V[k][p], b = V[k][q]
                        V[k][p] = c * a - s * b; V[k][q] = s * a + c * b
                    }
                }
            }
        }
        var bi = 0
        for i in 1..<4 where N[i][i] > N[bi][bi] { bi = i }
        let q = simd_quatd(ix: V[1][bi], iy: V[2][bi], iz: V[3][bi], r: V[0][bi])
        return simd_float3x3(simd_quatf(ix: Float(q.imag.x), iy: Float(q.imag.y), iz: Float(q.imag.z), r: Float(q.real)).normalized)
    }

    /// Zufallszahlen, die sich wiederholen lassen (SplitMix64).
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// RANSAC: Drehung b → a. Liefert Drehung, Zahl der Treffer und mittleren Fehler (Pixel).
    static func ransacRotation(_ pa: [SIMD2<Float>], _ pb: [SIMD2<Float>], size: (Int, Int), f: Float,
                               tolPx: Float = 3.0) -> (simd_float3x3, Int, Float)? {
        guard pa.count >= 5 else { return nil }
        let ra = pa.map { ray($0.x, $0.y, size.0, size.1, f) }, rb = pb.map { ray($0.x, $0.y, size.0, size.1, f) }
        let tol = cos(tolPx / f)
        var best: (simd_float3x3, [Int])?
        // Fester Startwert: Dieselbe Reihe ergibt bei jedem Aufbau dasselbe Panorama.
        var rng = SeededGenerator(state: 1)
        for _ in 0..<400 {
            let i = Int.random(in: 0..<ra.count, using: &rng), j = Int.random(in: 0..<ra.count, using: &rng)
            guard i != j, let R = rotation2(ra[i], ra[j], rb[i], rb[j]) else { continue }
            let inl = (0..<ra.count).filter { simd_dot(R * rb[$0], ra[$0]) > tol }
            if inl.count > (best?.1.count ?? 0) { best = (R, inl) }
        }
        guard var (R, inl) = best, inl.count >= 5 else { return nil }
        for _ in 0..<2 {
            R = kabsch(inl.map { ra[$0] }, inl.map { rb[$0] })
            inl = (0..<ra.count).filter { simd_dot(R * rb[$0], ra[$0]) > tol }
        }
        let err = inl.map { acos(min(1, simd_dot(R * rb[$0], ra[$0]))) * f }.reduce(0, +) / Float(max(inl.count, 1))
        return (R, inl.count, err)
    }

    /// Ab so vielen passenden Punkten gilt die Drehung eines Paars als sicher.
    static let minSure = 10

    /// Winkel zwischen zwei Drehungen in Grad.
    static func angle(_ a: simd_float3x3, _ b: simd_float3x3) -> Float {
        let d = a * b.transpose
        return acos(min(1, max(-1, (d[0][0] + d[1][1] + d[2][2] - 1) / 2))) * 180 / .pi
    }

    /// Mittlere Drehung (Quaternionen gemittelt; die Drehungen liegen nah beieinander).
    static func meanRotation(_ rs: [simd_float3x3]) -> simd_float3x3 {
        let first = simd_quatf(rs[0])
        var sum = SIMD4<Float>()
        for r in rs {
            let q = simd_quatf(r)
            sum += simd_dot(q.vector, first.vector) < 0 ? -q.vector : q.vector
        }
        return simd_float3x3(simd_quatf(vector: simd_normalize(sum)))
    }

    /// Paar ohne brauchbare Punkte (Meer, Himmel): die angenommene Drehung `R` (b → a) so nachrücken, dass die
    /// Überlappung am besten übereinstimmt (Korrelation der Helligkeit, z. B. am Horizont). Ohne klare Struktur bleibt
    /// es bei `R`. Liefert auch die Verschiebung in Pixeln.
    static func nudge(_ a: GrayImage, _ b: GrayImage, _ R: simd_float3x3, f: Float) -> (simd_float3x3, Int, Int) {
        let w = a.w, h = a.h
        let ga = blur(a, sigma: 2), gb = blur(b, sigma: 2)
        var pts: [(x: Int, y: Int, v: Float)] = []
        for y in stride(from: 4, to: h - 4, by: 4) {
            for x in stride(from: 4, to: w - 4, by: 4) {
                let r = R * ray(Float(x), Float(y), w, h, f)
                guard r.z > 1e-3 else { continue }
                pts.append((Int((f * r.x / r.z + Float(w) / 2).rounded()), Int((f * r.y / r.z + Float(h) / 2).rounded()), gb[y * w + x]))
            }
        }
        // Bis etwa 2° daneben; etwas weitere Verschiebungen müssen deutlich besser passen (entlang des Horizonts
        // passt fast jede).
        let range = max(20, Int(f * 0.035))
        func score(_ dx: Int, _ dy: Int) -> Float {
            var n: Float = 0, sa: Float = 0, sb: Float = 0, saa: Float = 0, sbb: Float = 0, sab: Float = 0
            for p in pts {
                let x = p.x + dx, y = p.y + dy
                guard x >= 0, y >= 0, x < w, y < h else { continue }
                let va = ga[y * w + x]
                n += 1; sa += va; sb += p.v; saa += va * va; sbb += p.v * p.v; sab += va * p.v
            }
            guard n > 300 else { return -1 }
            let va = saa - sa * sa / n, vb = sbb - sb * sb / n
            guard va > 1e-6, vb > 1e-6 else { return -1 }
            return (sab - sa * sb / n) / (va * vb).squareRoot() - 0.05 * Float(dx * dx + dy * dy).squareRoot() / Float(range)
        }
        func best(_ xs: [Int], _ ys: [Int]) -> (Float, Int, Int) {
            var rows = [(Float, Int, Int)](repeating: (-1, 0, 0), count: ys.count)
            rows.withUnsafeMutableBufferPointer { buf in
                DispatchQueue.concurrentPerform(iterations: ys.count) { i in
                    for dx in xs { let s = score(dx, ys[i]); if s > buf[i].0 { buf[i] = (s, dx, ys[i]) } }
                }
            }
            return rows.max { $0.0 < $1.0 } ?? (-1, 0, 0)
        }
        let coarse = best(Array(stride(from: -range, through: range, by: 2)), Array(stride(from: -range, through: range, by: 2)))
        let fine = best(Array((coarse.1 - 2)...(coarse.1 + 2)), Array((coarse.2 - 2)...(coarse.2 + 2)))
        guard fine.0 > 0.3, fine.1 != 0 || fine.2 != 0 else { return (R, 0, 0) }
        // Verschiebung im Bild a ≈ kleine Drehung um die senkrechte (dx) und die waagrechte Achse (dy).
        let d = simd_normalize(SIMD3<Float>(Float(fine.1), Float(fine.2), f))
        let turn = simd_float3x3(simd_quatf(from: SIMD3<Float>(0, 0, 1), to: d))
        return (turn * R, fine.1, fine.2)
    }

    // MARK: Zwei Aufnahmen

    /// Homographie Pixel der Referenz → Pixel der zweiten Aufnahme (Ursprung oben links) aus Merkmalspunkten, für
    /// Aufnahmen desselben Motivs aus der Hand: Die Kamera hat sich fast nur gedreht. Anders als die Registrierung
    /// von Vision verträgt das großen Versatz und Belichtungsunterschiede (die Deskriptoren sind auf Mittelwert und
    /// Kontrast normiert) und sagt, wie sicher es ist: nil, wenn zu wenige Punkte zusammenpassen.
    public static func pairHomography(_ a: GrayImage, _ b: GrayImage, focalGuess: Float, minInliers: Int = 25) -> (simd_float3x3, Int)? {
        guard a.w == b.w, a.h == b.h, a.w > 64, a.h > 64 else { return nil }
        let fa = features(a), fb = features(b)
        let m = match(fa, fb)
        let pa = m.map { SIMD2(fa[$0.0].x, fa[$0.0].y) }, pb = m.map { SIMD2(fb[$0.1].x, fb[$0.1].y) }
        // Die Brennweite aus den EXIF-Daten zuerst; eine andere nur, wenn sie deutlich mehr Punkte erklärt.
        var best: (R: simd_float3x3, n: Int, f: Float)?
        for k in [Float(1), 0.8, 1.25] {
            let f = focalGuess * k
            guard let r = ransacRotation(pa, pb, size: (a.w, a.h), f: f) else { continue }
            if best == nil || Float(r.1) > Float(best!.n) * 1.1 { best = (r.0, r.1, f) }
        }
        guard let best, best.n >= minInliers else { return nil }
        let K = simd_float3x3(columns: (SIMD3(best.f, 0, 0), SIMD3(0, best.f, 0), SIMD3(Float(a.w) / 2, Float(a.h) / 2, 1)))
        return (K * best.R.transpose * K.inverse, best.n)   // Strahl_b = Rᵀ · Strahl_a
    }

    // MARK: Ganze Reihe

    /// Richtet eine Reihe nacheinander aufgenommener Bilder aus (Reihenfolge = Aufnahmefolge). `focalGuess` in
    /// Pixeln dieser Bilder. Die mittlere Aufnahme ist die Referenz; danach wird der Horizont waagrecht gestellt.
    public static func align(_ images: [GrayImage], focalGuess: Float) throws -> Result {
        guard images.count >= 2 else { throw LPError.message(tr("Panorama: mindestens zwei Aufnahmen")) }
        let size = (images[0].w, images[0].h)
        var feats = [[Feature]](repeating: [], count: images.count)
        feats.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: images.count) { buf[$0] = features(images[$0]) }
        }
        let pairs = (0..<(images.count - 1)).map { i -> ([SIMD2<Float>], [SIMD2<Float>]) in
            let m = match(feats[i], feats[i + 1])
            return (m.map { SIMD2(feats[i][$0.0].x, feats[i][$0.0].y) }, m.map { SIMD2(feats[i + 1][$0.1].x, feats[i + 1][$0.1].y) })
        }
        // Brennweite: in 4-%-Schritten suchen, beste Gesamtzahl der Treffer, dann fein.
        func score(_ f: Float) -> (Int, Float) {
            var n = 0, e: Float = 0
            for (a, b) in pairs { if let r = ransacRotation(a, b, size: size, f: f) { n += r.1; e += r.2 } }
            return (n, e)
        }
        var bestF = focalGuess, bestN = -1
        for k in stride(from: Float(0.7), through: 1.4, by: 0.04) {
            let f = focalGuess * k
            let (n, _) = score(f)
            if n > bestN { bestN = n; bestF = f }
        }
        for k in stride(from: Float(0.96), through: 1.04, by: 0.01) {
            let f = bestF * k
            let (n, _) = score(f)
            if n > bestN { bestN = n; bestF = f }
        }
        // Paarweise Drehungen verketten. Paare mit wenig Struktur (Wasser, Himmel) finden kaum Punkte, und die
        // wenigen liegen oft auf einer Linie (Horizont): Dort gilt der übliche Schwenk der sicheren Paare, außer
        // die eigene Schätzung liegt nah daran.
        let found = pairs.map { ransacRotation($0.0, $0.1, size: size, f: bestF) }
        let sure = found.compactMap { $0 }.filter { $0.1 >= minSure }
        guard !sure.isEmpty else {
            let k = found.firstIndex { $0 == nil } ?? 0
            throw LPError.message(tr("Panorama: Aufnahme \(k + 1) und \(k + 2) überlappen nicht genug (\(pairs[k].0.count) Zuordnungen)"))
        }
        let usual = meanRotation(sure.map(\.0))
        var rel: [simd_float3x3] = []
        var inliers: [Int] = []
        var report = String(format: tr("Brennweite %.0f px (EXIF %.0f px)"), bestF, focalGuess)
        for (k, r) in found.enumerated() {
            let n = pairs[k].0.count
            if let r, r.1 >= minSure || angle(r.0, usual) < 0.5 {
                rel.append(r.0); inliers.append(r.1)
                report += String(format: tr("\n  %d→%d: %d Zuordnungen, %d passend, Fehler %.2f px"), k + 1, k + 2, n, r.1, r.2)
            } else {
                let (R, dx, dy) = nudge(images[k], images[k + 1], usual, f: bestF)
                rel.append(R); inliers.append(0)
                report += String(format: tr("\n  %d→%d: %d Zuordnungen, zu wenig Struktur – Schwenk wie bei den Nachbarn, am Bild nachgerückt (%+d, %+d px)"),
                                 k + 1, k + 2, n, dx, dy)
            }
        }
        var R = [simd_float3x3](repeating: matrix_identity_float3x3, count: images.count)
        for k in 1..<images.count { R[k] = R[k - 1] * rel[k - 1] }   // Strahl_Welt = R_k · Strahl_k
        let mid = images.count / 2
        let toMid = R[mid].transpose
        R = R.map { toMid * $0 }
        // Horizont: mittlere „oben“-Richtung der Kameras (y zeigt nach unten) als Welt-y.
        var up = SIMD3<Float>()
        for r in R { up += r * SIMD3<Float>(0, -1, 0) }
        up = simd_normalize(up)
        let target = SIMD3<Float>(0, -1, 0)
        let axis = simd_cross(up, target)
        if simd_length(axis) > 1e-6 {
            let lvl = simd_float3x3(simd_quatf(angle: acos(min(1, simd_dot(up, target))), axis: simd_normalize(axis)))
            R = R.map { lvl * $0 }
        }
        return Result(rotations: R, focal: bestF, inliers: inliers, report: report)
    }
}
