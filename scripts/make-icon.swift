// Zeichnet das App-Icon (1024 × 1024 PNG): Sonnenaufgang über gestaffelten Bergketten (die Ebenen der App),
// darunter ein See mit Spiegelung und Lichtbahn. Kräftige Farben in Display P3.
// Aufruf: swift scripts/make-icon.swift Ausgabe.png
import AppKit
import CoreGraphics

let size = 1024.0
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
                                         CGFloat(hex & 255) / 255, a])!
}

func gradient(_ stops: [(UInt32, CGFloat)], alpha: CGFloat = 1) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: stops.map { color($0.0, alpha) } as CFArray, locations: stops.map(\.1))!
}

/// Bergkette als Polygon von links nach rechts (y von unten), unten bis `base` geschlossen.
func ridge(_ pts: [(Double, Double)], base: Double) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: pts[0].0, y: base))
    for (x, y) in pts { p.addLine(to: CGPoint(x: x, y: y)) }
    p.addLine(to: CGPoint(x: pts.last!.0, y: base))
    p.closeSubpath()
    return p
}

/// Kette mit Verlauf von oben (hell, angestrahlt) nach unten (dunkel).
func fill(_ path: CGPath, top: UInt32, bottom: UInt32, from y0: Double, to y1: Double, alpha: CGFloat = 1) {
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(gradient([(bottom, 0), (top, 1)], alpha: alpha), start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

// Grundform wie die macOS-Icons: abgerundetes Quadrat.
let inset = 100.0
let rect = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let shape = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.4))
ctx.addPath(shape)
ctx.setFillColor(color(0x1A1446))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()

let horizon = 420.0
// Himmel: tiefes Blau oben über Violett und Magenta zu leuchtendem Orange und Gold am Horizont.
ctx.drawLinearGradient(gradient([(0xFFD36B, 0), (0xFF9A3D, 0.12), (0xFF5E62, 0.3), (0xD6359A, 0.5), (0x7B2FD0, 0.72),
                                 (0x2B2A9E, 1)]),
                       start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: rect.maxY), options: [.drawsAfterEndLocation])

// Sonne mit großem Schein
let sun = CGPoint(x: 600, y: horizon + 215)
let glow = CGGradient(colorsSpace: cs, colors: [color(0xFFF3C4, 0.95), color(0xFFB54D, 0.55), color(0xFF6A4D, 0)] as CFArray,
                      locations: [0, 0.3, 1])!
ctx.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: 380, options: [])
ctx.setFillColor(color(0xFFFBEA))
ctx.fillEllipse(in: CGRect(x: sun.x - 72, y: sun.y - 72, width: 144, height: 144))

// Ein paar Sterne im oberen Himmel
for (x, y, r) in [(250.0, 830.0, 5.0), (330, 880, 3.5), (720, 860, 4.5), (800, 790, 3), (610, 900, 3), (190, 760, 3)] {
    ctx.setFillColor(color(0xFFFFFF, 0.85))
    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

// Drei Bergketten wie Ebenen: hinten warm und dunstig, vorne tief und satt.
let far = ridge([(rect.minX, 580), (200, 620), (280, 690), (360, 640), (450, 700), (540, 630), (600, 605),
                 (680, 650), (770, 700), (850, 640), (rect.maxX, 660)], base: horizon - 2)
fill(far, top: 0xF0728C, bottom: 0xB34A8F, from: horizon, to: 690, alpha: 0.95)

let mid = ridge([(rect.minX, 510), (190, 570), (300, 770), (345, 730), (385, 752), (500, 590), (590, 530),
                 (700, 600), (790, 680), (870, 600), (rect.maxX, 560)], base: horizon - 2)
fill(mid, top: 0x8E3FC9, bottom: 0x4B238F, from: horizon, to: 760)

// Schnee mit Alpenglühen auf dem höchsten Gipfel
let snow = CGMutablePath()
snow.move(to: CGPoint(x: 300, y: 770))
snow.addLine(to: CGPoint(x: 330, y: 740))
snow.addLine(to: CGPoint(x: 318, y: 728))
snow.addLine(to: CGPoint(x: 302, y: 742))
snow.addLine(to: CGPoint(x: 284, y: 722))
snow.addLine(to: CGPoint(x: 262, y: 728))
snow.closeSubpath()
ctx.addPath(snow); ctx.setFillColor(color(0xFFE3EC, 0.95)); ctx.fillPath()

let near = ridge([(rect.minX, 470), (180, 500), (280, 468), (400, 540), (480, 500), (560, 470), (650, 452),
                  (760, 520), (840, 485), (rect.maxX, 505)], base: horizon - 2)
fill(near, top: 0x2E2A8C, bottom: 0x161452, from: horizon, to: 535)

// See: gespiegelter Himmel
ctx.drawLinearGradient(gradient([(0xFF7A59, 0), (0xC33A8E, 0.3), (0x4A2696, 0.7), (0x16144A, 1)]),
                       start: CGPoint(x: 0, y: horizon), end: CGPoint(x: 0, y: rect.minY), options: [])
// Spiegelung der Berge, leicht durchscheinend
ctx.saveGState()
// Gestaucht gespiegelt, damit unten Wasser bleibt.
ctx.translateBy(x: 0, y: horizon)
ctx.scaleBy(x: 1, y: -0.6)
ctx.translateBy(x: 0, y: -horizon)
fill(far, top: 0xE0708E, bottom: 0xA04890, from: horizon, to: 700, alpha: 0.45)
fill(mid, top: 0x7A3CC0, bottom: 0x4A2490, from: horizon, to: 770, alpha: 0.55)
fill(near, top: 0x26207A, bottom: 0x18144E, from: horizon, to: 540, alpha: 0.7)
ctx.restoreGState()

// Lichtbahn der Sonne auf dem Wasser
for (i, w) in [210.0, 170, 130, 96, 70, 48, 30].enumerated() {
    let y = horizon - 30 - Double(i) * 36
    let r = CGRect(x: sun.x - w / 2, y: y, width: w, height: 10)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
    ctx.setFillColor(color(0xFFE09A, 0.9 - Double(i) * 0.1))
    ctx.fillPath()
}
// Helle Uferlinie
ctx.setFillColor(color(0xFFB36B, 0.55))
ctx.fill(CGRect(x: rect.minX, y: horizon - 3, width: rect.width, height: 4))

// Glanz oben wie bei den Systemicons
let sheen = CGGradient(colorsSpace: cs, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.maxY - 300), options: [])

ctx.restoreGState()

// Feiner heller Rand
ctx.addPath(shape)
ctx.setStrokeColor(color(0xFFFFFF, 0.25))
ctx.setLineWidth(3)
ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Icon: \(out)")
