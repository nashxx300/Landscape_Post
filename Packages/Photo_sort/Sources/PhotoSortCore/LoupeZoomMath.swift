import CoreGraphics
import Foundation

/// Reine Rechenlogik für Zoom und Verschiebung der Lupe (Spez. 7.1), ohne UI – damit testbar.
public enum LoupeZoomMath {
    public static let minScale: CGFloat = 1.0
    public static let maxScale: CGFloat = 8.0
    /// Schrittfaktor für ⌘+ / ⌘− und die Zoom-Knöpfe.
    public static let stepFactor: CGFloat = 1.4

    public static func steppedScale(_ scale: CGFloat, zoomIn: Bool) -> CGFloat {
        let next = zoomIn ? scale * stepFactor : scale / stepFactor
        return min(max(next, minScale), maxScale)
    }

    /// Größe des eingepassten Bildes (Zoom 1) innerhalb der Bildfläche.
    public static func fittedSize(image: CGSize, viewport: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return .zero }
        let f = min(viewport.width / image.width, viewport.height / image.height)
        return CGSize(width: image.width * f, height: image.height * f)
    }

    /// Ankerpunkt für den Zoom relativ zur Mitte der Bildfläche: die Mausposition, wenn sie auf dem (gezoomten,
    /// verschobenen) Bild liegt – sonst die Mitte (`.zero`).
    public static func anchor(hover: CGPoint?, viewport: CGSize, image: CGSize,
                              scale: CGFloat, offset: CGSize) -> CGPoint {
        guard let hover, viewport.width > 0, viewport.height > 0 else { return .zero }
        let p = CGPoint(x: hover.x - viewport.width / 2, y: hover.y - viewport.height / 2)
        let fit = fittedSize(image: image, viewport: viewport)
        guard fit != .zero else { return .zero }
        let halfW = fit.width * scale / 2, halfH = fit.height * scale / 2
        let inside = abs(p.x - offset.width) <= halfW && abs(p.y - offset.height) <= halfH
        return inside ? p : .zero
    }

    /// Verschiebung, bei der der Bildpunkt unter `anchor` beim Wechsel von `old` auf `new` stehen bleibt.
    public static func anchoredOffset(_ offset: CGSize, from old: CGFloat, to new: CGFloat, anchor p: CGPoint) -> CGSize {
        guard old > 0 else { return offset }
        return CGSize(width: p.x - (p.x - offset.width) / old * new,
                      height: p.y - (p.y - offset.height) / old * new)
    }

    /// Begrenzt die Verschiebung so, dass das Bild die Fläche nicht verlässt.
    public static func clampedOffset(_ offset: CGSize, viewport: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, viewport.width * (scale - 1) / 2)
        let maxY = max(0, viewport.height * (scale - 1) / 2)
        return CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
    }

    /// Neuer Zoom samt Verschiebung (um den Ankerpunkt, begrenzt).
    public static func zoom(to newScale: CGFloat, from scale: CGFloat, offset: CGSize, anchor: CGPoint,
                            viewport: CGSize) -> (scale: CGFloat, offset: CGSize) {
        let s = min(max(newScale, minScale), maxScale)
        if s <= 1.01 { return (s, .zero) }
        let o = anchoredOffset(offset, from: scale, to: s, anchor: anchor)
        return (s, clampedOffset(o, viewport: viewport, scale: s))
    }
}

/// Leertaste in der Lupe: kurzes Antippen = „Lupe/Raster umschalten“, Halten und/oder Ziehen = Hand-Werkzeug.
/// Der `KeyRouter` bleibt unverändert (Leertaste → `toggleLoupe`); die Browser-View verschiebt die Ausführung dieser
/// einen Aktion bei Zoom > 1 auf das Loslassen und fragt hier, ob es ein Antippen war.
public struct SpaceHandTool: Equatable, Sendable {
    /// Länger gehaltene Leertaste gilt nicht mehr als Antippen.
    public static let tapThreshold: TimeInterval = 0.3

    public enum Outcome: Equatable, Sendable { case tap, hand }

    public private(set) var pressedAt: TimeInterval?
    public private(set) var didDrag = false

    public init() {}

    /// Leertaste ist gedrückt (Hand-Cursor aktiv).
    public var isHeld: Bool { pressedAt != nil }

    /// Tastendruck; Wiederholungen (Auto-Repeat) ändern nichts.
    public mutating func press(at time: TimeInterval) {
        guard pressedAt == nil else { return }
        pressedAt = time
        didDrag = false
    }

    /// Beim Halten wurde das Bild gezogen.
    public mutating func noteDrag() {
        guard isHeld else { return }
        didDrag = true
    }

    /// Loslassen; `nil`, wenn die Taste nicht (mehr) gedrückt war.
    public mutating func release(at time: TimeInterval) -> Outcome? {
        guard let start = pressedAt else { return nil }
        defer { pressedAt = nil; didDrag = false }
        return (!didDrag && time - start < Self.tapThreshold) ? .tap : .hand
    }

    public mutating func cancel() {
        pressedAt = nil
        didDrag = false
    }
}
