import AppKit
import LandscapeCore
import LandscapeEditor

/// Zeichnet die Form und ihre Anfasser als Layer über der Metal-Ansicht.
final class ShapeOverlayLayers {
    let outline = CAShapeLayer()
    let soft = CAShapeLayer()
    let knobs = CAShapeLayer()
    let hot = CAShapeLayer()
    var layers: [CALayer] { [outline, soft, knobs, hot] }

    var shape: ShapeOverlay?
    var hovered: ShapeHandle?
    var active: ShapeHandle?

    init() {
        for l in [outline, soft] {
            l.fillColor = nil
            l.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
            l.lineWidth = 1.5
        }
        soft.lineDashPattern = [5, 4]
        soft.lineWidth = 1
        soft.strokeColor = NSColor.white.withAlphaComponent(0.7).cgColor
        for l in [knobs, hot] {
            l.fillColor = NSColor.white.cgColor
            l.strokeColor = NSColor.black.withAlphaComponent(0.6).cgColor
            l.lineWidth = 1
        }
        hot.fillColor = NSColor.controlAccentColor.cgColor
        hot.strokeColor = NSColor.white.cgColor
        for l in layers {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.7
            l.shadowRadius = 1.5
            l.shadowOffset = .zero
        }
    }

    /// Anfasser unter dem Punkt (Ansichtspunkte), Greifweite 12 pt.
    func hit(_ p: CGPoint, toView: (CGPoint) -> CGPoint) -> ShapeHandle? {
        guard let s = shape else { return nil }
        let hits = s.handles(toView).map { ($0.0, hypot(toView($0.1).x - p.x, toView($0.1).y - p.y)) }.filter { $0.1 < 12 }
        return hits.min { $0.1 < $1.1 }?.0
    }

    /// Zeiger: Hand an der Mitte, Doppelpfeil an den Rändern.
    func cursor(for h: ShapeHandle?, toView: (CGPoint) -> CGPoint, dragging: Bool) -> NSCursor {
        guard let h, let s = shape, let entry = s.handles(toView).first(where: { $0.0 == h }) else { return .crosshair }
        switch h {
        case .center, .line, .rotate: return dragging ? .closedHand : .openHand
        default:
            let p = toView(entry.1), q = toView(CGPoint(x: entry.1.x + cos(entry.2[0]), y: entry.1.y + sin(entry.2[0])))
            return abs(q.x - p.x) >= abs(q.y - p.y) ? .resizeLeftRight : .resizeUpDown
        }
    }

    func layout(bounds: CGRect, toView: (CGPoint) -> CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let s = shape else { layers.forEach { $0.isHidden = true }; return }
        layers.forEach { $0.isHidden = false }
        let line = CGMutablePath(), dashed = CGMutablePath()
        switch s.kind {
        case .radial, .glow:
            // Ellipse in Bildkoordinaten, dann in die Ansicht (y kippt).
            func ellipse(_ k: Double, into path: CGMutablePath) {
                let t = s.angle * .pi / 180
                for i in 0...96 {
                    let w = Double(i) / 96 * 2 * .pi
                    let x = cos(w) * s.rx * k, y = sin(w) * s.ry * k
                    let p = toView(CGPoint(x: s.a.x + cos(t) * x - sin(t) * y, y: s.a.y + sin(t) * x + cos(t) * y))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            ellipse(1, into: line)
            if s.kind == .radial {
                // Innere Ellipse: ab hier beginnt der Übergang nach außen.
                if s.inner > 0.02 { ellipse(s.inner, into: dashed) }
                // Stiel zum Dreh-Anfasser.
                if let rot = s.handles(toView).first(where: { $0.0 == .rotate }) {
                    line.move(to: toView(s.rotateBase)); line.addLine(to: toView(rot.1))
                }
            }
        case .linear:
            // Volle Wirkung am Anfang (durchgezogen), keine am Ende (gestrichelt), beide quer zur Richtung.
            let pa = toView(s.a), pb = toView(s.b)
            var d = CGPoint(x: pb.x - pa.x, y: pb.y - pa.y)
            let len = max(hypot(d.x, d.y), 1e-3)
            d = CGPoint(x: d.x / len, y: d.y / len)
            let n = CGPoint(x: -d.y, y: d.x), L = hypot(bounds.width, bounds.height) * 2
            for (p, path) in [(pa, line), (pb, dashed)] {
                path.move(to: CGPoint(x: p.x - n.x * L, y: p.y - n.y * L))
                path.addLine(to: CGPoint(x: p.x + n.x * L, y: p.y + n.y * L))
            }
            dashed.move(to: pa); dashed.addLine(to: pb)
        }
        outline.path = line
        soft.path = dashed
        let k = CGMutablePath(), hk = CGMutablePath()
        for (h, p, dirs) in s.handles(toView) {
            let v = toView(p)
            let big = h == active || h == hovered
            if h == .rotate { rotateKnob(v, big: big, into: big ? hk : k) }
            else { knob(v, dirs, big: big, into: big ? hk : k, toView: toView, at: p) }
        }
        knobs.path = k
        hot.path = hk
    }

    /// Dreh-Knopf: Punkt in einem Kreispfeil mit Spitzen an beiden Enden.
    private func rotateKnob(_ v: CGPoint, big: Bool, into path: CGMutablePath) {
        let r: CGFloat = big ? 4 : 3
        path.addEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
        let R: CGFloat = big ? 10 : 8.5, w: CGFloat = big ? 1.4 : 1.1
        let len: CGFloat = big ? 5 : 4, half: CGFloat = big ? 3.8 : 3.2
        let a0 = CGFloat.pi * 0.3, a1 = CGFloat.pi * 1.7   // Lücke rechts für die Spitzen
        // Ring als geschlossene Fläche, damit er wie die übrigen Knöpfe gefüllt und umrandet wird.
        path.addArc(center: v, radius: R + w, startAngle: a0, endAngle: a1, clockwise: false)
        path.addArc(center: v, radius: R - w, startAngle: a1, endAngle: a0, clockwise: true)
        path.closeSubpath()
        for (t, sign) in [(a1, CGFloat(1)), (a0, CGFloat(-1))] {
            let base = CGPoint(x: v.x + cos(t) * R, y: v.y + sin(t) * R)
            let tan = CGPoint(x: -sin(t) * sign, y: cos(t) * sign), rad = CGPoint(x: cos(t), y: sin(t))
            path.move(to: CGPoint(x: base.x + tan.x * len, y: base.y + tan.y * len))
            path.addLine(to: CGPoint(x: base.x + rad.x * half, y: base.y + rad.y * half))
            path.addLine(to: CGPoint(x: base.x - rad.x * half, y: base.y - rad.y * half))
            path.closeSubpath()
        }
    }

    /// Runder Knopf mit kleinen Pfeilspitzen in die Zugrichtungen.
    private func knob(_ v: CGPoint, _ dirs: [Double], big: Bool, into path: CGMutablePath,
                      toView: (CGPoint) -> CGPoint, at p: CGPoint) {
        let r: CGFloat = big ? 5.5 : 4
        path.addEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
        let gap: CGFloat = big ? 9 : 7.5, len: CGFloat = big ? 6 : 5, half: CGFloat = big ? 4.5 : 3.5
        for t in dirs {
            // Richtung im Bild → Richtung in der Ansicht.
            let q = toView(CGPoint(x: p.x + cos(t) * 10, y: p.y + sin(t) * 10))
            var d = CGPoint(x: q.x - v.x, y: q.y - v.y)
            let l = max(hypot(d.x, d.y), 1e-6)
            d = CGPoint(x: d.x / l, y: d.y / l)
            let n = CGPoint(x: -d.y, y: d.x)
            let base = CGPoint(x: v.x + d.x * gap, y: v.y + d.y * gap)
            path.move(to: CGPoint(x: base.x + d.x * len, y: base.y + d.y * len))
            path.addLine(to: CGPoint(x: base.x + n.x * half, y: base.y + n.y * half))
            path.addLine(to: CGPoint(x: base.x - n.x * half, y: base.y - n.y * half))
            path.closeSubpath()
        }
    }
}

/// Klickpunkte (grün mit Plus = dazu, rot mit Minus = ausgeschlossen) und Rahmen von „Objekt auswählen“.
final class SelectionMarkLayers {
    let box = CAShapeLayer()
    let plus = CAShapeLayer()
    let minus = CAShapeLayer()
    let quad = CAShapeLayer(), quadHandles = CAShapeLayer()
    let meshLines = CAShapeLayer(), meshKnots = CAShapeLayer(), meshHot = CAShapeLayer()
    var layers: [CALayer] { [box, minus, plus, quad, quadHandles, meshLines, meshKnots, meshHot] }
    var marks: SelectionMarks?
    /// Gitterknoten unter der Maus.
    var hoveredKnot: Int?

    /// Gitterknoten unter dem Punkt (Ansichtspunkte), Greifweite 12 pt wie bei den übrigen Anfassern.
    func hitKnot(_ p: CGPoint, toView: (CGPoint) -> CGPoint) -> Int? {
        guard let knots = marks?.mesh?.knots else { return nil }
        let hits = knots.indices.map { k -> (Int, CGFloat) in
            let v = toView(knots[k])
            return (k, hypot(v.x - p.x, v.y - p.y))
        }.filter { $0.1 < 12 }
        return hits.min { $0.1 < $1.1 }?.0
    }

    init() {
        box.fillColor = nil
        box.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        box.lineWidth = 1.5
        box.lineDashPattern = [6, 4]
        quad.fillColor = nil
        quad.strokeColor = NSColor.systemYellow.cgColor
        quad.lineWidth = 1.5
        quadHandles.fillColor = NSColor.white.cgColor
        quadHandles.strokeColor = NSColor.systemYellow.cgColor
        quadHandles.lineWidth = 1.5
        meshLines.fillColor = nil
        meshLines.strokeColor = NSColor.systemYellow.cgColor
        meshLines.lineWidth = 1
        meshKnots.fillColor = NSColor.white.cgColor
        meshKnots.strokeColor = NSColor.systemYellow.cgColor
        meshKnots.lineWidth = 1.5
        meshHot.fillColor = NSColor.controlAccentColor.cgColor
        meshHot.strokeColor = NSColor.white.cgColor
        meshHot.lineWidth = 1.5
        plus.fillColor = NSColor.systemGreen.cgColor
        minus.fillColor = NSColor.systemRed.cgColor
        for l in [plus, minus] {
            l.strokeColor = NSColor.white.cgColor
            l.lineWidth = 1.5
        }
        for l in layers {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.7
            l.shadowRadius = 1.5
            l.shadowOffset = .zero
        }
    }

    func layout(toView: (CGPoint) -> CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let m = marks else { layers.forEach { $0.isHidden = true }; return }
        layers.forEach { $0.isHidden = false }
        let b = CGMutablePath()
        if let r = m.box {
            let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                     CGPoint(x: r.minX, y: r.maxY)].map(toView)
            b.addLines(between: c + [c[0]])
        }
        box.path = b
        let q = CGMutablePath(), qh = CGMutablePath()
        if let c = m.quad?.map(toView), c.count == 4 {
            q.addLines(between: c + [c[0]])
            for v in c { qh.addRect(CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)) }
        }
        quad.path = q
        quadHandles.path = qh
        let ml = CGMutablePath(), mk = CGMutablePath(), mh = CGMutablePath()
        if let mesh = m.mesh {
            for line in mesh.lines { ml.addLines(between: line.map(toView)) }
            for (k, knot) in mesh.knots.enumerated() {
                let v = toView(knot), hot = k == mesh.selected || k == hoveredKnot
                let r: CGFloat = hot ? 5.5 : 4
                (hot ? mh : mk).addEllipse(in: CGRect(x: v.x - r, y: v.y - r, width: 2 * r, height: 2 * r))
            }
        }
        meshLines.path = ml
        meshKnots.path = mk
        meshHot.path = mh
        let p = CGMutablePath(), n = CGMutablePath()
        let r: CGFloat = 6, s: CGFloat = 3
        for (pt, positive) in m.points {
            let v = toView(pt)
            let path = positive ? p : n
            // Rote Punkte etwas größer: liegt ein grüner genau darauf (Passpunkt nach dem Rechnen), bleibt ein Ring sichtbar.
            let rr = positive ? r : r + 3
            path.addEllipse(in: CGRect(x: v.x - rr, y: v.y - rr, width: 2 * rr, height: 2 * rr))
            // Zeichen als Strich (Plus bzw. Minus) über dem Punkt.
            path.move(to: CGPoint(x: v.x - s, y: v.y)); path.addLine(to: CGPoint(x: v.x + s, y: v.y))
            if positive { path.move(to: CGPoint(x: v.x, y: v.y - s)); path.addLine(to: CGPoint(x: v.x, y: v.y + s)) }
        }
        plus.path = p
        minus.path = n
    }
}
