import CoreGraphics
import Foundation
import LandscapeCore

/// Anfasser einer Form: Mitte verschieben, Radius ändern, Radial drehen und Übergang (weiche Kante),
/// Verlauf Anfang/Ende/Linie.
public enum ShapeHandle: Equatable, Sendable { case center, radiusX, radiusY, rotate, feather, start, end, line }

/// Form der gewählten Ebene in Pixeln der Arbeitsfläche (Ursprung oben links). Die Bildansicht zeichnet
/// daraus Umriss und Anfasser in Bildschirmpunkten, also immer gleich groß, egal wie weit gezoomt ist.
public struct ShapeOverlay: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case radial, linear, glow }
    public var kind: Kind
    /// Radial/Glow: Mitte · Verlauf: Anfang.
    public var a: CGPoint
    /// Verlauf: Ende.
    public var b = CGPoint.zero
    /// Radial: Halbachsen, Glow: Radius (Pixel).
    public var rx = 0.0, ry = 0.0
    /// Drehung in Grad (Bild-y nach unten).
    public var angle = 0.0
    /// Innere Ellipse (weiche Kante), 0…1.
    public var inner = 0.0

    public init?(_ adj: Adjustment, width: Int, height: Int) {
        let W = Double(width), H = Double(height)
        let m = adj.mask
        if adj.kind == .glow {
            kind = .glow
            a = CGPoint(x: adj.glow.centerX * W, y: adj.glow.centerY * H)
            rx = adj.glow.size * W; ry = rx
        } else if m.shape == .radial {
            kind = .radial
            a = CGPoint(x: m.centerX * W, y: m.centerY * H)
            rx = m.radiusX * W; ry = m.radiusY * W
            angle = m.angle
            inner = 1 - min(max(m.feather / 100, 0), 1)
        } else if m.shape == .linear {
            kind = .linear
            a = CGPoint(x: m.startX * W, y: m.startY * H)
            b = CGPoint(x: m.endX * W, y: m.endY * H)
        } else {
            return nil
        }
    }

    /// Bildschirmpunkte je Bildpixel (für Abstände, die auf dem Schirm gleich bleiben sollen).
    private func pointsPerPixel(_ toView: (CGPoint) -> CGPoint) -> Double {
        let p = toView(a), q = toView(CGPoint(x: a.x + 1, y: a.y))
        return max(hypot(q.x - p.x, q.y - p.y), 1e-6)
    }

    /// Radial: Achsen der gedrehten Ellipse (Bild-y nach unten).
    private var axes: (CGPoint, CGPoint) {
        let t = angle * .pi / 180
        return (CGPoint(x: cos(t), y: sin(t)), CGPoint(x: -sin(t), y: cos(t)))
    }

    /// Radial: Punkt auf dem oberen Rand, an dem der Stiel zum Dreh-Anfasser beginnt.
    public var rotateBase: CGPoint {
        let (_, ay) = axes
        return CGPoint(x: a.x - ay.x * ry, y: a.y - ay.y * ry)
    }

    /// Anfasser mit Lage (Bildpixel) und Pfeilrichtungen (Bogenmaß, Bild-y nach unten).
    public func handles(_ toView: (CGPoint) -> CGPoint) -> [(ShapeHandle, CGPoint, [Double])] {
        let four = [0, Double.pi / 2, Double.pi, 3 * Double.pi / 2]
        switch kind {
        case .radial:
            let t = angle * .pi / 180
            let (ax, ay) = axes
            let ppp = pointsPerPixel(toView)
            func at(_ d: CGPoint, _ r: Double) -> CGPoint { CGPoint(x: a.x + d.x * r, y: a.y + d.y * r) }
            // Drehen: Knopf an einem Stiel 28 pt über dem oberen Rand.
            let rot = at(CGPoint(x: -ay.x, y: -ay.y), ry + 28 / ppp)
            // Übergang: auf der inneren Ellipse schräg rechts oben, mindestens 18 pt von der Mitte weg.
            let w = -Double.pi / 4
            var f = CGPoint(x: (ax.x * cos(w) * rx + ay.x * sin(w) * ry) * inner,
                            y: (ax.y * cos(w) * rx + ay.y * sin(w) * ry) * inner)
            let fl = hypot(f.x, f.y) * ppp
            if fl < 18 {
                let u = CGPoint(x: ax.x * cos(w) * rx + ay.x * sin(w) * ry, y: ax.y * cos(w) * rx + ay.y * sin(w) * ry)
                let ul = max(hypot(u.x, u.y), 1e-6)
                f = CGPoint(x: u.x / ul * 18 / ppp, y: u.y / ul * 18 / ppp)
            }
            let fd = atan2(f.y, f.x)
            return [(.center, a, four),
                    (.radiusX, at(ax, rx), [t, t + .pi]), (.radiusX, at(ax, -rx), [t, t + .pi]),
                    (.radiusY, at(ay, ry), [t + .pi / 2, t - .pi / 2]), (.radiusY, at(ay, -ry), [t + .pi / 2, t - .pi / 2]),
                    (.feather, CGPoint(x: a.x + f.x, y: a.y + f.y), [fd, fd + .pi]),
                    (.rotate, rot, [t, t + .pi])]
        case .glow:
            return [(.center, a, four), (.radiusX, CGPoint(x: a.x + rx, y: a.y), [0, .pi])]
        case .linear:
            let t = atan2(b.y - a.y, b.x - a.x)
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            return [(.line, mid, four), (.start, a, [t, t + .pi]), (.end, b, [t, t + .pi])]
        }
    }
}

/// Abschnitt eines Zugs mit Maus, Trackpad, Finger oder Stift.
public enum StrokePhase: Sendable { case began, moved, ended }

/// Klickpunkte (grün = dazu, rot = ausgeschlossen) und Rahmen von „Objekt auswählen“, in Pixeln der Arbeitsfläche.
public struct SelectionMarks: Equatable, Sendable {
    public var points: [(CGPoint, Bool)]
    public var box: CGRect?
    /// Umriss mit Eckanfassern (manuelles Ausrichten: Lage der Ebene nach der Handkorrektur).
    public var quad: [CGPoint]?
    /// Verformungsgitter („Verformen“): gebogene Linien, Knoten und der gewählte Knoten.
    public var mesh: MeshMarks?
    public init(points: [(CGPoint, Bool)], box: CGRect?, quad: [CGPoint]? = nil, mesh: MeshMarks? = nil) {
        self.points = points; self.box = box; self.quad = quad; self.mesh = mesh
    }
    public static func == (a: Self, b: Self) -> Bool {
        a.box == b.box && a.quad == b.quad && a.mesh == b.mesh && a.points.count == b.points.count
            && zip(a.points, b.points).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

/// Gitter über dem Bild, alles in Pixeln der Arbeitsfläche.
public struct MeshMarks: Equatable, Sendable {
    public var lines: [[CGPoint]]
    public var knots: [CGPoint]
    public var selected: Int?
    public init(lines: [[CGPoint]], knots: [CGPoint], selected: Int?) { self.lines = lines; self.knots = knots; self.selected = selected }
}

/// Zeigerereignis ohne AppKit/UIKit: Punkt in Pixeln der Arbeitsfläche, gedrückte Sondertasten, Druck (Stift).
public struct PointerEvent: Sendable {
    public var phase: StrokePhase
    public var point: CGPoint
    public var modifiers: KeyShortcut.Modifiers
    /// 0…1; Maus und Trackpad = 1.
    public var pressure: Double
    public init(_ phase: StrokePhase, _ point: CGPoint, modifiers: KeyShortcut.Modifiers = [], pressure: Double = 1) {
        self.phase = phase; self.point = point; self.modifiers = modifiers; self.pressure = pressure
    }
}
