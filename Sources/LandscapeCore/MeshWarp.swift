import Foundation

/// Dichte des Verformungsgitters: Knoten auf der kurzen Seite; die lange bekommt passend zum Seitenverhältnis mehr.
public enum MeshDensity: Int, CaseIterable, Identifiable, Sendable {
    case coarse = 4, medium = 6, fine = 9
    public var id: Int { rawValue }

    /// Spalten und Zeilen für ein Bild im Seitenverhältnis Breite/Höhe `aspect` (etwa quadratische Felder).
    public func grid(aspect: Double) -> (cols: Int, rows: Int) {
        let a = aspect.isFinite && aspect > 0 ? min(max(aspect, 0.2), 5) : 1.5
        let long = Int((Double(rawValue - 1) * max(a, 1 / a)).rounded()) + 1
        return a >= 1 ? (long, rawValue) : (rawValue, long)
    }

    /// Stufe, die einem vorhandenen Gitter am nächsten kommt.
    public static func nearest(_ w: MeshWarp) -> MeshDensity {
        let n = min(w.cols, w.rows)
        return allCases.min { abs($0.rawValue - n) < abs($1.rawValue - n) }!
    }
}

/// Verformung von Hand („Verformen“): Gitter aus `cols` × `rows` Knoten, die äußeren liegen auf dem Bildrand.
/// Je Knoten der Versatz in Anteilen der Breite/Höhe. Bedeutung: Der Bildinhalt am Knoten wandert um (dx, dy),
/// also dorthin, wohin die Maus zieht. Zwischen den Knoten weich (Catmull-Rom), am Rand linear fortgesetzt.
public struct MeshWarp: Codable, Equatable, Sendable {
    public var cols: Int, rows: Int
    public var dx: [Float], dy: [Float]

    public static let maxNodes = 64
    /// Größter Versatz eines Knotens (Anteil der Breite/Höhe).
    public static let maxOffset: Float = 0.25
    /// Stützstellen je Seite des dichten Felds, das der Shader abtastet.
    static let fieldSide = 128

    public init(cols: Int, rows: Int) {
        self.cols = min(max(cols, 2), Self.maxNodes); self.rows = min(max(rows, 2), Self.maxNodes)
        dx = [Float](repeating: 0, count: self.cols * self.rows); dy = dx
    }

    public var isValid: Bool {
        (2...Self.maxNodes).contains(cols) && (2...Self.maxNodes).contains(rows)
            && dx.count == cols * rows && dy.count == dx.count
            && dx.allSatisfy { abs($0) <= 1 } && dy.allSatisfy { abs($0) <= 1 }
    }
    public var isIdentity: Bool { dx.allSatisfy { $0 == 0 } && dy.allSatisfy { $0 == 0 } }

    /// Größte Verschiebung eines Knotens in Pixeln eines Bildes der Größe w×h.
    public func maxShift(width w: Double, height h: Double) -> Double {
        zip(dx, dy).map { hypot(Double($0) * w, Double($1) * h) }.max() ?? 0
    }

    // MARK: Auswerten

    /// Ruhelage eines Knotens (Anteile).
    public func rest(node k: Int) -> SIMD2<Double> {
        SIMD2(Double(k % cols) / Double(cols - 1), Double(k / cols) / Double(rows - 1))
    }

    /// Lage eines Knotens nach dem Verformen (Anteile).
    public func position(node k: Int) -> SIMD2<Double> { rest(node: k) + SIMD2(Double(dx[k]), Double(dy[k])) }

    /// Catmull-Rom in einer Richtung: bis zu vier Knoten mit Gewichten. Jenseits des Rands liegt ein gedachter
    /// Knoten in gerader Verlängerung (P₋₁ = 2·P₀ − P₁).
    private static func weights(_ u: Double, _ n: Int) -> (first: Int, w: SIMD4<Double>) {
        let t = min(max(u, 0), 1) * Double(n - 1)
        let i = min(Int(t), n - 2)
        let f = t - Double(i), f2 = f * f, f3 = f2 * f
        var w = SIMD4((-f3 + 2 * f2 - f) / 2, (3 * f3 - 5 * f2 + 2) / 2, (-3 * f3 + 4 * f2 + f) / 2, (f3 - f2) / 2)
        if i == 0 { w[1] += 2 * w[0]; w[2] -= w[0]; w[0] = 0 }
        if i == n - 2 { w[2] += 2 * w[3]; w[1] -= w[3]; w[3] = 0 }
        return (i - 1, w)
    }

    /// Versatz an der Stelle p (Ruhelage, Anteile).
    public func offset(at p: SIMD2<Double>) -> SIMD2<Double> {
        let a = Self.weights(p.x, cols), b = Self.weights(p.y, rows)
        var o = SIMD2<Double>(0, 0)
        for j in 0..<4 where b.w[j] != 0 {
            for i in 0..<4 where a.w[i] != 0 {
                let k = (b.first + j) * cols + a.first + i
                o += b.w[j] * a.w[i] * SIMD2(Double(dx[k]), Double(dy[k]))
            }
        }
        return o
    }

    /// Umkehrung: die Stelle p in Ruhelage, deren Inhalt nach dem Verformen bei q liegt (q = p + Versatz(p)).
    public func source(of q: SIMD2<Double>) -> SIMD2<Double> {
        var p = q
        for _ in 0..<24 {
            let step = (q - offset(at: p) - p) * 0.85
            p += step
            if abs(step.x) < 1e-6 && abs(step.y) < 1e-6 { break }
        }
        return p
    }

    // MARK: Ziehen

    /// Verschiebt einen Knoten um d (Anteile).
    public mutating func move(node k: Int, by d: SIMD2<Double>) {
        guard dx.indices.contains(k) else { return }
        let m = Self.maxOffset
        dx[k] = min(max(dx[k] + Float(d.x), -m), m)
        dy[k] = min(max(dy[k] + Float(d.y), -m), m)
    }

    /// Zieht zwischen den Knoten: Die vier umliegenden bewegen sich nach Nähe gewichtet, und zwar so weit, dass
    /// der Inhalt an der Stelle p (Ruhelage) genau um d wandert.
    public mutating func drag(at p: SIMD2<Double>, by d: SIMD2<Double>) {
        let q = SIMD2(min(max(p.x, 0), 1), min(max(p.y, 0), 1))
        let tx = q.x * Double(cols - 1), ty = q.y * Double(rows - 1)
        let i = min(Int(tx), cols - 2), j = min(Int(ty), rows - 2)
        let fx = tx - Double(i), fy = ty - Double(j)
        let near = [(i, j, (1 - fx) * (1 - fy)), (i + 1, j, fx * (1 - fy)), (i, j + 1, (1 - fx) * fy), (i + 1, j + 1, fx * fy)]
        // Wirkung dieser Gewichtung an p selbst – darauf normiert, folgt der Inhalt der Maus.
        var probe = MeshWarp(cols: cols, rows: rows)
        for (x, y, w) in near { probe.dx[y * cols + x] = Float(w) }
        let s = probe.offset(at: q).x
        guard s > 0.05 else { return }
        for (x, y, w) in near { move(node: y * cols + x, by: d * (w / s)) }
    }

    // MARK: Dichte wechseln

    /// Dasselbe Gitter mit anderer Knotenzahl: kleinste Quadrate über dicht abgetastete Werte, damit die Form so
    /// gut wie möglich erhalten bleibt.
    public func resampled(cols nc: Int, rows nr: Int) -> MeshWarp {
        var out = MeshWarp(cols: nc, rows: nr)
        guard isValid, out.cols != cols || out.rows != rows else { return isValid ? self : out }
        let sx = 4 * max(cols, out.cols), sy = 4 * max(rows, out.rows)
        let ax = Self.fitMatrix(nodes: out.cols, samples: sx), ay = Self.fitMatrix(nodes: out.rows, samples: sy)
        let values = (0..<(sx * sy)).map { k in
            offset(at: SIMD2(Double(k % sx) / Double(sx - 1), Double(k / sx) / Double(sy - 1)))
        }
        // Trennbar: erst je Abtastzeile in x anpassen, dann je Knotenspalte in y.
        var mid = [SIMD2<Double>](repeating: .zero, count: out.cols * sy)
        for y in 0..<sy { for i in 0..<out.cols { for x in 0..<sx { mid[y * out.cols + i] += ax[i][x] * values[y * sx + x] } } }
        for j in 0..<out.rows {
            for i in 0..<out.cols {
                var v = SIMD2<Double>.zero
                for y in 0..<sy { v += ay[j][y] * mid[y * out.cols + i] }
                out.dx[j * out.cols + i] = min(max(Float(v.x), -Self.maxOffset), Self.maxOffset)
                out.dy[j * out.cols + i] = min(max(Float(v.y), -Self.maxOffset), Self.maxOffset)
            }
        }
        return out
    }

    /// (BᵀB)⁻¹Bᵀ für die Basisfunktionen `n` Knoten an `samples` gleichmäßigen Stellen (Gauß-Jordan).
    private static func fitMatrix(nodes n: Int, samples m: Int) -> [[Double]] {
        var B = [[Double]](repeating: [Double](repeating: 0, count: n), count: m)
        for s in 0..<m {
            let a = weights(Double(s) / Double(m - 1), n)
            for i in 0..<4 where a.w[i] != 0 { B[s][a.first + i] += a.w[i] }
        }
        var A = (0..<n).map { i in (0..<n).map { j in (0..<m).reduce(0) { $0 + B[$1][i] * B[$1][j] } } }
        var R = (0..<n).map { i in (0..<m).map { B[$0][i] } }
        for c in 0..<n {
            let p = A[c][c]
            for k in 0..<n { A[c][k] /= p }
            for k in 0..<m { R[c][k] /= p }
            for r in 0..<n where r != c {
                let f = A[r][c]
                if f == 0 { continue }
                for k in 0..<n { A[r][k] -= f * A[c][k] }
                for k in 0..<m { R[r][k] -= f * R[c][k] }
            }
        }
        return R
    }

    // MARK: Dichtes Feld für den Shader

    /// Abtastverschiebung für den Shader: an der Ausgabestelle q wird bei q + d gelesen. Zuerst das Gitter
    /// (q → Stelle, deren Inhalt nach q gezogen wurde), darunter das Feld der Automatik.
    public func field(over auto: LocalWarp?) -> LocalWarp {
        let n = Self.fieldSide
        var x = [Float](repeating: 0, count: n * n), y = x
        x.withUnsafeMutableBufferPointer { xp in
            y.withUnsafeMutableBufferPointer { yp in
                nonisolated(unsafe) let xp = xp, yp = yp
                DispatchQueue.concurrentPerform(iterations: n) { j in
                    for i in 0..<n {
                        let q = SIMD2((Double(i) + 0.5) / Double(n), (Double(j) + 0.5) / Double(n))
                        let p = source(of: q)
                        var d = p - q
                        if let auto { d += auto.sample(p) }
                        xp[j * n + i] = Float(d.x); yp[j * n + i] = Float(d.y)
                    }
                }
            }
        }
        return LocalWarp(cols: n, rows: n, dx: x, dy: y)
    }

    /// Feld der Automatik, das zusammen mit diesem Gitter die gemessene Verschiebung `total` (im Ausgabebild)
    /// ergibt: An der Stelle p vor dem Verformen gilt, was bei ihrem neuen Ort gemessen wurde.
    public func sourceField(_ total: LocalWarp) -> LocalWarp {
        var out = total
        for g in 0..<(total.cols * total.rows) {
            let p = SIMD2((Double(g % total.cols) + 0.5) / Double(total.cols), (Double(g / total.cols) + 0.5) / Double(total.rows))
            let d = total.sample(p + offset(at: p))
            out.dx[g] = Float(d.x); out.dy[g] = Float(d.y)
        }
        return out
    }
}

extension LocalWarp {
    var isValid: Bool { cols > 0 && rows > 0 && dx.count == cols * rows && dy.count == dx.count }

    /// Wert an der Stelle p (Anteile), wie ihn der Shader abtastet: bilinear zwischen den Feldmitten, Rand fortgesetzt.
    func sample(_ p: SIMD2<Double>) -> SIMD2<Double> {
        guard isValid else { return .zero }
        let x = min(max(p.x * Double(cols) - 0.5, 0), Double(cols - 1))
        let y = min(max(p.y * Double(rows) - 0.5, 0), Double(rows - 1))
        let i = Int(x), j = Int(y), k = min(i + 1, cols - 1), l = min(j + 1, rows - 1)
        let fx = x - Double(i), fy = y - Double(j)
        func v(_ a: Int, _ b: Int) -> SIMD2<Double> { SIMD2(Double(dx[b * cols + a]), Double(dy[b * cols + a])) }
        let top = v(i, j) * (1 - fx) + v(k, j) * fx, bottom = v(i, l) * (1 - fx) + v(k, l) * fx
        return top * (1 - fy) + bottom * fy
    }
}

extension Layer {
    /// Von Hand verformt (Gitter mit Wirkung).
    public var hasMesh: Bool { meshWarp.map { $0.isValid && !$0.isIdentity } ?? false }

    /// Das Verschiebungsfeld, mit dem die Ebene abgetastet wird: Automatik und Gitter zusammen. Ohne Gitter
    /// genau `localWarp` (bestehende Varianten bleiben bitgleich).
    public var effectiveWarp: LocalWarp? {
        guard hasMesh, let m = meshWarp else { return localWarp }
        return m.field(over: localWarp)
    }
}
