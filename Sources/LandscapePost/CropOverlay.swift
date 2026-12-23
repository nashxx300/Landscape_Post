import AppKit
import LandscapeCore
import LandscapeEditor

/// Zuschnitt in der Bildansicht: Ecken ziehen = Größe (bei freiem Verhältnis auch Kanten),
/// innen ziehen = verschieben, außerhalb ziehen oder ⌘ = drehen, ⇧ beim Klicken = neuer Zuschnitt,
/// ⇧ beim Ziehen = Verhältnis halten, ⌥ = um die Mitte. Während des Ziehens rechnet nichts das Bild neu.
struct CropEditor {
    var rect: CropRect?
    /// Festes Verhältnis Breite/Höhe in Pixeln; nil = frei.
    var ratio: Double?
    var isValid: (CropRect) -> Bool
    var fit: (CropRect) -> CropRect
    /// Am Ende des Ziehens.
    var onChange: (CropRect) -> Void
}

/// Rahmen in der gedrehten Anzeige (Pixel, y nach unten): dort steht er immer gerade, das Bild dreht sich darunter.
private struct Frame {
    var minX, minY, maxX, maxY: Double
    var width: Double { maxX - minX }
    var height: Double { maxY - minY }
    var mid: CGPoint { CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }
}

final class CropInteraction {
    enum Hit: Equatable {
        case corner(right: Bool, bottom: Bool)
        case edge(NSCursor.FrameResizePosition)
        case inside, outside, create
    }

    var editor: CropEditor? {
        didSet { if drag == nil { live = editor?.rect } }
    }
    /// Zuschnitt, wie er gerade angezeigt wird (während des Ziehens noch nicht im Projekt).
    private(set) var live: CropRect?
    var angle: Double { live?.rotation ?? 0 }
    var isDragging: Bool { drag != nil }

    /// Größe der Textur (Pixel).
    var size = CGSize(width: 1, height: 1)

    private struct Drag {
        var hit: Hit
        var start: CGPoint          // Anzeige-Pixel
        var startView: CGPoint
        var rect: CropRect
        var frame: Frame
        var ratio: Double?
        /// Drehpunkt in der Ansicht (Mitte des Rahmens, bleibt beim Drehen stehen).
        var pivot: CGPoint?
    }
    private var drag: Drag?

    let maskLayer = CAShapeLayer()
    let frameLayer = CAShapeLayer()
    let gridLayer = CAShapeLayer()
    let handleLayer = CAShapeLayer()

    init() {
        maskLayer.fillRule = .evenOdd
        maskLayer.fillColor = NSColor.black.withAlphaComponent(0.6).cgColor
        frameLayer.fillColor = nil
        frameLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        frameLayer.lineWidth = 1
        gridLayer.fillColor = nil
        gridLayer.strokeColor = NSColor.white.withAlphaComponent(0.6).cgColor
        gridLayer.lineWidth = 0.5
        gridLayer.lineDashPattern = [3, 3]
        handleLayer.fillColor = NSColor.white.cgColor
        handleLayer.strokeColor = NSColor.black.withAlphaComponent(0.5).cgColor
        handleLayer.lineWidth = 0.5
        for l in layers { l.actions = ["path": NSNull(), "hidden": NSNull()]; l.isHidden = true }
    }

    var layers: [CALayer] { [maskLayer, gridLayer, frameLayer, handleLayer] }

    // MARK: Geometrie

    private var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    private func rotate(_ p: CGPoint, _ deg: Double, around o: CGPoint) -> CGPoint {
        let t = deg * .pi / 180, dx = p.x - o.x, dy = p.y - o.y
        return CGPoint(x: o.x + cos(t) * dx - sin(t) * dy, y: o.y + sin(t) * dx + cos(t) * dy)
    }

    /// Rahmen eines Zuschnitts in der gedrehten Anzeige (Pixel, y nach unten) für ein Bild der Größe `size`.
    static func frameRect(_ c: CropRect, size: CGSize) -> CGRect {
        let f = frame(c, size: size)
        return CGRect(x: f.minX, y: f.minY, width: f.width, height: f.height)
    }

    private static func frame(_ c: CropRect, size: CGSize) -> Frame {
        let o = CGPoint(x: size.width / 2, y: size.height / 2)
        let t = c.rotation * .pi / 180, dx = c.centerX * size.width - o.x, dy = c.centerY * size.height - o.y
        let m = CGPoint(x: o.x + cos(t) * dx - sin(t) * dy, y: o.y + sin(t) * dx + cos(t) * dy)
        let w = c.width * size.width, h = c.height * size.height
        return Frame(minX: m.x - w / 2, minY: m.y - h / 2, maxX: m.x + w / 2, maxY: m.y + h / 2)
    }

    private func frame(_ c: CropRect) -> Frame { Self.frame(c, size: size) }

    private func rect(_ f: Frame, angle: Double?) -> CropRect {
        let m = rotate(f.mid, -(angle ?? 0), around: center)
        let w = f.width / size.width, h = f.height / size.height
        var c = CropRect(x: m.x / size.width - w / 2, y: m.y / size.height - h / 2, width: w, height: h)
        c.angle = angle
        return c
    }

    // MARK: Treffer und Cursor

    /// `tol`: Greifweite in Anzeige-Pixeln.
    func hit(_ p: CGPoint, tol: Double, flags: NSEvent.ModifierFlags) -> Hit {
        guard let c = live, editor != nil else { return .create }
        if flags.contains(.shift) { return .create }
        if flags.contains(.command) { return .outside }
        let f = frame(c)
        let nl = abs(p.x - f.minX) < tol, nr = abs(p.x - f.maxX) < tol
        let nt = abs(p.y - f.minY) < tol, nb = abs(p.y - f.maxY) < tol
        let inX = p.x > f.minX - tol && p.x < f.maxX + tol, inY = p.y > f.minY - tol && p.y < f.maxY + tol
        if (nl || nr) && (nt || nb) { return .corner(right: nr, bottom: nb) }
        if nl && inY { return .edge(.left) }
        if nr && inY { return .edge(.right) }
        if nt && inX { return .edge(.top) }
        if nb && inX { return .edge(.bottom) }
        if p.x > f.minX && p.x < f.maxX && p.y > f.minY && p.y < f.maxY { return .inside }
        return .outside
    }

    func cursor(_ h: Hit) -> NSCursor {
        switch h {
        case .corner(let r, let b):
            return .frameResize(position: b ? (r ? .bottomRight : .bottomLeft) : (r ? .topRight : .topLeft), directions: .all)
        case .edge(let pos): return .frameResize(position: pos, directions: .all)
        case .inside: return drag != nil ? .closedHand : .openHand
        case .outside: return Self.rotateCursor
        case .create: return .crosshair
        }
    }

    static let rotateCursor: NSCursor = {
        let side: CGFloat = 22
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
            func symbol(_ c: NSColor) -> NSImage? {
                NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg.applying(.init(paletteColors: [c])))
            }
            guard let black = symbol(.black), let white = symbol(.white) else { return false }
            let s = white.size
            let o = CGPoint(x: (r.width - s.width) / 2, y: (r.height - s.height) / 2)
            for dx in [-1.0, 0, 1] { for dy in [-1.0, 0, 1] where dx != 0 || dy != 0 {
                black.draw(in: CGRect(origin: CGPoint(x: o.x + dx, y: o.y + dy), size: s))
            } }
            white.draw(in: CGRect(origin: o, size: s))
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: side / 2, y: side / 2))
    }()

    // MARK: Ziehen

    func begin(_ p: CGPoint, view: CGPoint, tol: Double, flags: NSEvent.ModifierFlags) {
        guard let e = editor else { return }
        let h = hit(p, tol: tol, flags: flags)
        let c = live ?? CropRect(x: 0, y: 0, width: 1, height: 1)
        var ratio = e.ratio
        if ratio == nil, flags.contains(.shift), h != .create { ratio = c.width * size.width / (c.height * size.height) }
        drag = Drag(hit: h, start: p, startView: view, rect: c, frame: frame(c), ratio: ratio)
    }

    /// Liefert die Verschiebung der Ansicht (Punkte), damit der Rahmen beim Drehen stehen bleibt.
    func move(_ p: CGPoint, view: CGPoint, frameCenterInView: (CGPoint) -> CGPoint, flags: NSEvent.ModifierFlags) -> CGPoint {
        guard var d = drag, let e = editor else { return .zero }
        let dx = p.x - d.start.x, dy = p.y - d.start.y
        let f0 = d.frame
        let minSide = 0.03 * min(size.width, size.height)
        switch d.hit {
        case .inside:
            // Von der zuletzt gezeigten Lage aus zum Ziel – nie vom Start aus, sonst springt der Rahmen am Rand
            // zwischen zwei Lösungen hin und her.
            let cur = frame(live ?? d.rect)
            let ex = f0.minX + dx - cur.minX, ey = f0.minY + dy - cur.minY
            func at(_ tx: Double, _ ty: Double) -> CropRect {
                var f = cur
                f.minX += ex * tx; f.maxX += ex * tx; f.minY += ey * ty; f.maxY += ey * ty
                return rect(f, angle: d.rect.angle)
            }
            if e.isValid(at(1, 1)) || !e.isValid(at(0, 0)) { live = at(1, 1) }
            else {
                // Am Rand entlanggleiten: jede Richtung für sich so weit wie möglich.
                let tx = e.isValid(at(1, 0)) ? 1 : bisect { e.isValid(at($0, 0)) }
                let ty = e.isValid(at(tx, 1)) ? 1 : bisect { e.isValid(at(tx, $0)) }
                live = at(tx, ty)
            }
        case .corner, .edge:
            let (l, r, t, b): (Bool, Bool, Bool, Bool) = {
                switch d.hit {
                case .corner(let r, let b): return (!r, r, !b, b)
                case .edge(let pos): return (pos == .left, pos == .right, pos == .top, pos == .bottom)
                default: return (false, false, false, false)
                }
            }()
            let sym = flags.contains(.option)
            if e.ratio == nil, flags.contains(.shift), d.ratio == nil {
                d.ratio = f0.width / f0.height; drag = d
            }
            let ratio = d.hit == .inside ? nil : (e.ratio ?? (flags.contains(.shift) ? d.ratio : nil))
            if let r0 = ratio {
                // Festes Seitenverhältnis:
                // Zieht man Ecken oder Kanten über die Diagonale (Breite < Höhe bzw. Breite ≥ Höhe),
                // kippt der Rahmen nahtlos zwischen Querformat (max(r, 1/r)) und Hochformat (min(r, 1/r)).
                let rLand = max(r0, 1 / r0), rPort = min(r0, 1 / r0)
                let rawW: Double
                let rawH: Double
                switch d.hit {
                case .corner(let cr, let cb):
                    rawW = max(minSide, (cr ? (p.x - (sym ? f0.mid.x : f0.minX)) : ((sym ? f0.mid.x : f0.maxX) - p.x)) * (sym ? 2 : 1))
                    rawH = max(minSide, (cb ? (p.y - (sym ? f0.mid.y : f0.minY)) : ((sym ? f0.mid.y : f0.maxY) - p.y)) * (sym ? 2 : 1))
                case .edge(let pos):
                    if pos == .left || pos == .right {
                        let cr = (pos == .right)
                        rawW = max(minSide, (cr ? (p.x - (sym ? f0.mid.x : f0.minX)) : ((sym ? f0.mid.x : f0.maxX) - p.x)) * (sym ? 2 : 1))
                        rawH = f0.height
                    } else {
                        let cb = (pos == .bottom)
                        rawW = f0.width
                        rawH = max(minSide, (cb ? (p.y - (sym ? f0.mid.y : f0.minY)) : ((sym ? f0.mid.y : f0.maxY) - p.y)) * (sym ? 2 : 1))
                    }
                default:
                    rawW = f0.width; rawH = f0.height
                }
                let k = rawW >= rawH ? rLand : rPort
                let flipped = (rawW < rawH) != (f0.width < f0.height)
                var targetW: Double
                var targetH: Double
                switch d.hit {
                case .corner:
                    if flipped {
                        targetW = min(rawW, rawH * k)
                        targetH = targetW / k
                    } else if abs(dx) / max(f0.width, 1) >= abs(dy) / max(f0.height, 1) {
                        targetW = rawW
                        targetH = targetW / k
                    } else {
                        targetH = rawH
                        targetW = targetH * k
                    }
                case .edge(let pos):
                    if pos == .left || pos == .right {
                        targetW = (flipped && k < 1) ? min(rawW, rawH * k) : rawW
                        targetH = targetW / k
                    } else {
                        targetH = (flipped && k > 1) ? min(rawH, rawW / k) : rawH
                        targetW = targetH * k
                    }
                default:
                    targetW = f0.width; targetH = f0.height
                }
                if targetW < minSide { targetW = minSide; targetH = targetW / k }
                if targetH < minSide { targetH = minSide; targetW = targetH * k }
                let minW = max(minSide, minSide * k)
                func box(_ s: Double) -> CropRect {
                    let w = minW + (targetW - minW) * s
                    let h = w / k
                    var f = f0
                    if sym {
                        let c = f0.mid
                        f = Frame(minX: c.x - w / 2, minY: c.y - h / 2, maxX: c.x + w / 2, maxY: c.y + h / 2)
                    } else {
                        switch d.hit {
                        case .corner(let cr, let cb):
                            if cr { f.maxX = f0.minX + w } else { f.minX = f0.maxX - w }
                            if cb { f.maxY = f0.minY + h } else { f.minY = f0.maxY - h }
                        case .edge(let pos):
                            if pos == .right { f.maxX = f0.minX + w; f.minY = f0.mid.y - h / 2; f.maxY = f0.mid.y + h / 2 }
                            else if pos == .left { f.minX = f0.maxX - w; f.minY = f0.mid.y - h / 2; f.maxY = f0.mid.y + h / 2 }
                            else if pos == .bottom { f.maxY = f0.minY + h; f.minX = f0.mid.x - w / 2; f.maxX = f0.mid.x + w / 2 }
                            else if pos == .top { f.minY = f0.maxY - h; f.minX = f0.mid.x - w / 2; f.maxX = f0.mid.x + w / 2 }
                        default: break
                        }
                    }
                    // Wenn die Querachse über den Bildrand ragt, sanft in das Bild schieben.
                    if f.minX < 0 { f.maxX -= f.minX; f.minX = 0 }
                    if f.maxX > size.width { f.minX -= (f.maxX - size.width); f.maxX = size.width }
                    if f.minY < 0 { f.maxY -= f.minY; f.minY = 0 }
                    if f.maxY > size.height { f.minY -= (f.maxY - size.height); f.maxY = size.height }
                    return rect(f, angle: d.rect.angle)
                }
                live = e.isValid(box(1)) ? box(1) : box(bisect { e.isValid(box($0)) })
            } else {
                func at(_ s: Double) -> CropRect {
                    var f = f0
                    let ddx = dx * s, ddy = dy * s
                    if l { f.minX = min(f0.minX + ddx, f0.maxX - minSide); if sym { f.maxX = max(f0.maxX - ddx, f0.minX + minSide) } }
                    if r { f.maxX = max(f0.maxX + ddx, f0.minX + minSide); if sym { f.minX = min(f0.minX - ddx, f0.maxX - minSide) } }
                    if t { f.minY = min(f0.minY + ddy, f0.maxY - minSide); if sym { f.maxY = max(f0.maxY - ddy, f0.minY + minSide) } }
                    if b { f.maxY = max(f0.maxY + ddy, f0.minY + minSide); if sym { f.minY = min(f0.minY - ddy, f0.maxY - minSide) } }
                    return rect(f, angle: d.rect.angle)
                }
                live = e.isValid(at(1)) ? at(1) : at(bisect { e.isValid(at($0)) })
            }
        case .outside:
            let before = frameCenterInView(frame(live ?? d.rect).mid)
            if d.pivot == nil { d.pivot = frameCenterInView(f0.mid); drag = d }
            let m = d.pivot!
            // Ansicht: y nach oben, also ist im Uhrzeigersinn ein kleinerer Winkel.
            let a0 = atan2(d.startView.y - m.y, d.startView.x - m.x), a1 = atan2(view.y - m.y, view.x - m.x)
            var delta = (a0 - a1) * 180 / .pi
            if delta > 180 { delta -= 360 } else if delta < -180 { delta += 360 }
            if flags.contains(.shift) { delta = (delta * 10).rounded() / 10 }
            var c = d.rect
            let a = min(max(d.rect.rotation + delta, -45), 45)
            c.angle = abs(a) < 0.005 ? nil : a
            live = e.isValid(c) ? c : e.fit(c)
            let after = frameCenterInView(frame(live!).mid)
            return CGPoint(x: before.x - after.x, y: before.y - after.y)
        case .create:
            func at(_ s: Double) -> CropRect {
                var w = dx * s, h = dy * s
                if let r0 = d.ratio {
                    // Seitenverhältnis: Zugrichtung bestimmt Querformat (|dx| ≥ |dy|) oder Hochformat (|dx| < |dy|).
                    let k = abs(dx) >= abs(dy) ? max(r0, 1 / r0) : min(r0, 1 / r0)
                    if abs(w) / k > abs(h) { h = (h < 0 ? -1 : 1) * abs(w) / k } else { w = (w < 0 ? -1 : 1) * abs(h) * k }
                }
                let f = Frame(minX: min(d.start.x, d.start.x + w), minY: min(d.start.y, d.start.y + h),
                              maxX: max(d.start.x, d.start.x + w), maxY: max(d.start.y, d.start.y + h))
                return rect(f, angle: d.rect.angle)
            }
            guard abs(dx) > minSide / 4 || abs(dy) > minSide / 4 else { return .zero }
            let full = at(1)
            live = e.isValid(full) ? full : at(bisect { e.isValid(at($0)) })
        }
        return .zero
    }

    /// Ende des Ziehens: Ergebnis ins Projekt.
    func end() {
        guard let d = drag, let e = editor else { drag = nil; return }
        drag = nil
        guard var c = live else { return }
        if d.hit == .create {
            guard c.width * size.width > 8, c.height * size.height > 8 else { live = e.rect; return }
            if !e.isValid(c) { c = e.fit(c) }
        }
        live = c
        if c != e.rect { e.onChange(c) }
    }

    /// Größtes t in [0, 1], für das `ok` gilt (ok(0) wird angenommen).
    private func bisect(_ ok: (Double) -> Bool) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<14 { let m = (lo + hi) / 2; if ok(m) { lo = m } else { hi = m } }
        return lo
    }

    // MARK: Zeichnen

    /// `toView`: Anzeige-Pixel → Ansichtspunkt.
    func layout(bounds: CGRect, toView: (CGPoint) -> CGPoint) {
        guard editor != nil, let c = live else { layers.forEach { $0.isHidden = true }; return }
        let f = frame(c)
        let a = toView(CGPoint(x: f.minX, y: f.minY)), b = toView(CGPoint(x: f.maxX, y: f.maxY))
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let mask = CGMutablePath()
        mask.addRect(bounds.insetBy(dx: -2, dy: -2))
        mask.addRect(r)
        maskLayer.path = mask
        frameLayer.path = CGPath(rect: r, transform: nil)
        let grid = CGMutablePath()
        for k in 1...2 {
            let x = r.minX + r.width * Double(k) / 3, y = r.minY + r.height * Double(k) / 3
            grid.move(to: CGPoint(x: x, y: r.minY)); grid.addLine(to: CGPoint(x: x, y: r.maxY))
            grid.move(to: CGPoint(x: r.minX, y: y)); grid.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        gridLayer.path = grid
        let hs: CGFloat = 7
        let handles = CGMutablePath()
        let pts = [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
            CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY),
            CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)
        ]
        for p in pts { handles.addRect(CGRect(x: p.x - hs / 2, y: p.y - hs / 2, width: hs, height: hs)) }
        handleLayer.path = handles
        maskLayer.isHidden = false
        frameLayer.isHidden = false
        handleLayer.isHidden = drag?.hit == .outside
        // Drittel-Raster nur beim Ziehen.
        gridLayer.isHidden = drag == nil
    }
}
