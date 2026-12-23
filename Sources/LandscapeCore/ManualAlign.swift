import Foundation
import simd

// Manuelle Ausrichtung (docs/Ausrichten.md): Handkorrektur auf die automatische Lage einer Ebene –
// verschieben, drehen, skalieren, Perspektive über die vier Ecken. Ist sie gesetzt, gilt die Ebene als „Manuell“
// und „Neu aufbauen“ lässt ihre Lage unverändert (solange die Basis dieselbe bleibt).

public struct ManualAlign: Codable, Equatable, Sendable {
    /// Verschiebung des Inhalts in Pixeln der vollen Auflösung der Basis.
    public var dx = 0.0, dy = 0.0
    /// Drehung um die Bildmitte in Grad (positiv = im Uhrzeigersinn).
    public var rotation = 0.0
    /// Maßstab (1 = unverändert), um die Bildmitte.
    public var scale = 1.0
    /// Versatz der vier Ecken (oben links, oben rechts, unten rechts, unten links; je x, y) in Pixeln der vollen
    /// Auflösung, nach Drehung und Maßstab: Perspektive.
    public var corners = [Double](repeating: 0, count: 8)
    /// Passpunkte: je [Basis x, y, Ebene x, y] in Pixeln der vollen Auflösung; der Ebenenpunkt in der Lage vor
    /// der Handkorrektur (automatische Lage), damit die Paare beim Neuberechnen gültig bleiben.
    public var points: [[Double]] = []

    public init() {}

    enum CodingKeys: String, CodingKey { case dx, dy, rotation, scale, corners, points }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dx = try c.decodeIfPresent(Double.self, forKey: .dx) ?? 0
        dy = try c.decodeIfPresent(Double.self, forKey: .dy) ?? 0
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        corners = try c.decodeIfPresent([Double].self, forKey: .corners) ?? [Double](repeating: 0, count: 8)
        points = try c.decodeIfPresent([[Double]].self, forKey: .points) ?? []
    }

    public var isIdentity: Bool { dx == 0 && dy == 0 && rotation == 0 && scale == 1 && corners.allSatisfy { $0 == 0 } }

    /// Handkorrektur, die genau die Abbildung `t` (Basis-Pixel, alter Ort → neuer Ort) darstellt: Ähnlichkeit aus
    /// der Mitte, Rest als Eckversatz (vier Punkte bestimmen eine Homographie eindeutig).
    public static func from(_ t: simd_double3x3, width w: Double, height h: Double, points: [[Double]] = []) -> ManualAlign {
        var m = ManualAlign()
        m.points = points
        let c = SIMD2(w / 2, h / 2)
        let tc = apply(t, c)
        m.dx = tc.x - c.x
        m.dy = tc.y - c.y
        let v = (apply(t, c + SIMD2(1, 0)) - apply(t, c - SIMD2(1, 0))) / 2
        m.rotation = atan2(v.y, v.x) * 180 / .pi
        m.scale = simd_length(v)
        let sim = ManualAlign(dx: m.dx, dy: m.dy, rotation: m.rotation, scale: m.scale).matrix(width: w, height: h)
        let cs = [SIMD2(0.0, 0.0), SIMD2(w, 0), SIMD2(w, h), SIMD2(0, h)]
        for (k, p) in cs.enumerated() {
            let d = apply(t, p) - apply(sim, p)
            m.corners[2 * k] = abs(d.x) < 1e-6 ? 0 : d.x
            m.corners[2 * k + 1] = abs(d.y) < 1e-6 ? 0 : d.y
        }
        return m
    }

    init(dx: Double, dy: Double, rotation: Double, scale: Double) {
        self.dx = dx; self.dy = dy; self.rotation = rotation; self.scale = scale
    }

    /// Lage aus Punktpaaren (Quelle → Ziel): 1 Paar verschieben, 2–3 Paare drehen + Maßstab (kleinste Quadrate),
    /// ab 4 Paaren Perspektive (bei mehr als 4 kleinste Quadrate). `weights` optional.
    public static func fit(from a: [SIMD2<Double>], to b: [SIMD2<Double>], weights: [Double]? = nil,
                           maxModel: Int = 3) -> simd_double3x3? {
        let n = min(a.count, b.count)
        guard n > 0 else { return nil }
        let w = weights ?? [Double](repeating: 1, count: n)
        let ws = w.prefix(n).reduce(0, +)
        guard ws > 0 else { return nil }
        let ca = zip(a, w).map { $0 * $1 }.reduce(SIMD2(0, 0), +) / ws
        let cb = zip(b, w).map { $0 * $1 }.reduce(SIMD2(0, 0), +) / ws
        func translation(_ d: SIMD2<Double>) -> simd_double3x3 {
            simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(d.x, d.y, 1)))
        }
        if n == 1 || maxModel == 1 { return translation(cb - ca) }
        if n < 4 || maxModel == 2 {
            // Ähnlichkeit (Umeyama 2D): b ≈ s·R·(a − ca) + cb.
            var sxx = 0.0, sxy = 0.0, va = 0.0
            for k in 0..<n {
                let p = a[k] - ca, q = b[k] - cb
                sxx += w[k] * (p.x * q.x + p.y * q.y)
                sxy += w[k] * (p.x * q.y - p.y * q.x)
                va += w[k] * simd_length_squared(p)
            }
            guard va > 1e-9 else { return translation(cb - ca) }
            let ang = atan2(sxy, sxx), s = (sxx * sxx + sxy * sxy).squareRoot() / va
            let rs = simd_double3x3(columns: (SIMD3(s * cos(ang), s * sin(ang), 0), SIMD3(-s * sin(ang), s * cos(ang), 0), SIMD3(0, 0, 1)))
            return translation(cb) * rs * translation(-ca)
        }
        // Perspektive: normierte DLT, kleinste Quadrate über die Normalgleichungen.
        let sc = max(1, (a + b).map { max(abs($0.x - ca.x), abs($0.y - ca.y)) }.max() ?? 1)
        let na = a.prefix(n).map { ($0 - ca) / sc }, nb = b.prefix(n).map { ($0 - cb) / sc }
        var ata = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for k in 0..<n {
            let (x, y, u, v) = (na[k].x, na[k].y, nb[k].x, nb[k].y)
            for row in [[x, y, 1, 0, 0, 0, -u * x, -u * y, u], [0, 0, 0, x, y, 1, -v * x, -v * y, v]] {
                for i in 0..<8 { for j in 0..<9 { ata[i][j] += w[k] * row[i] * row[j] } }
            }
        }
        for col in 0..<8 {
            guard let piv = (col..<8).max(by: { abs(ata[$0][col]) < abs(ata[$1][col]) }), abs(ata[piv][col]) > 1e-14 else { return nil }
            ata.swapAt(col, piv)
            for r in 0..<8 where r != col {
                let f = ata[r][col] / ata[col][col]
                if f != 0 { for c in col..<9 { ata[r][c] -= f * ata[col][c] } }
            }
        }
        let h = (0..<8).map { ata[$0][8] / ata[$0][$0] }
        let hn = simd_double3x3(rows: [SIMD3(h[0], h[1], h[2]), SIMD3(h[3], h[4], h[5]), SIMD3(h[6], h[7], 1)])
        let ta = simd_double3x3(rows: [SIMD3(1 / sc, 0, -ca.x / sc), SIMD3(0, 1 / sc, -ca.y / sc), SIMD3(0, 0, 1)])
        let tb = simd_double3x3(rows: [SIMD3(sc, 0, cb.x), SIMD3(0, sc, cb.y), SIMD3(0, 0, 1)])
        return tb * hn * ta
    }

    /// Handkorrektur neu aus den Passpunkten. nil ohne Punkte oder bei entarteter Lage.
    public func solvedFromPoints(width w: Double, height h: Double) -> ManualAlign? {
        let a = points.map { SIMD2($0[2], $0[3]) }, b = points.map { SIMD2($0[0], $0[1]) }
        guard let t = Self.fit(from: a, to: b) else { return nil }
        return Self.from(t, width: w, height: h, points: points)
    }

    /// Abbildung des Inhalts in Basis-Pixeln (volle Auflösung, Bildgröße w × h): alter Ort → neuer Ort.
    public func matrix(width w: Double, height h: Double) -> simd_double3x3 {
        let c = SIMD2(w / 2, h / 2)
        func t(_ v: SIMD2<Double>) -> simd_double3x3 { simd_double3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(v.x, v.y, 1))) }
        let a = rotation * .pi / 180
        let rs = simd_double3x3(columns: (SIMD3(scale * cos(a), scale * sin(a), 0), SIMD3(-scale * sin(a), scale * cos(a), 0), SIMD3(0, 0, 1)))
        let sim = t(c + SIMD2(dx, dy)) * rs * t(-c)
        guard corners.contains(where: { $0 != 0 }) else { return sim }
        // Perspektive: Ecken nach der Ähnlichkeit um ihren Versatz verschieben.
        let src = [SIMD2(0.0, 0.0), SIMD2(w, 0), SIMD2(w, h), SIMD2(0, h)].map { Self.apply(sim, $0) }
        let dst = src.enumerated().map { k, p in p + SIMD2(corners[2 * k], corners[2 * k + 1]) }
        guard let persp = Self.homography(from: src, to: dst) else { return sim }
        return persp * sim
    }

    /// Ecken des Bildes nach der Handkorrektur (für die Anfasser), Pixel der vollen Auflösung.
    public func outline(width w: Double, height h: Double) -> [SIMD2<Double>] {
        let m = matrix(width: w, height: h)
        return [SIMD2(0.0, 0.0), SIMD2(w, 0), SIMD2(w, h), SIMD2(0, h)].map { Self.apply(m, $0) }
    }

    public static func apply(_ m: simd_double3x3, _ p: SIMD2<Double>) -> SIMD2<Double> {
        let v = m * SIMD3(p.x, p.y, 1)
        return SIMD2(v.x / v.z, v.y / v.z)
    }

    /// Homographie aus vier Punktpaaren (direkte lineare Lösung, h33 = 1). nil bei entarteter Lage.
    public static func homography(from a: [SIMD2<Double>], to b: [SIMD2<Double>]) -> simd_double3x3? {
        guard a.count == 4, b.count == 4 else { return nil }
        var M = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for k in 0..<4 {
            let (x, y, u, v) = (a[k].x, a[k].y, b[k].x, b[k].y)
            M[2 * k] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
            M[2 * k + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
        }
        // Gauß mit Spaltenpivot.
        for col in 0..<8 {
            guard let piv = (col..<8).max(by: { abs(M[$0][col]) < abs(M[$1][col]) }), abs(M[piv][col]) > 1e-12 else { return nil }
            M.swapAt(col, piv)
            for r in 0..<8 where r != col {
                let f = M[r][col] / M[col][col]
                if f != 0 { for c in col..<9 { M[r][c] -= f * M[col][c] } }
            }
        }
        let h = (0..<8).map { M[$0][8] / M[$0][$0] }
        return simd_double3x3(rows: [SIMD3(h[0], h[1], h[2]), SIMD3(h[3], h[4], h[5]), SIMD3(h[6], h[7], 1)])
    }
}
