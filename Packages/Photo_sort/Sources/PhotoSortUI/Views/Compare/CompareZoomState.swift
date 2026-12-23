import CoreGraphics
import Observation

/// Gemeinsamer Zoom-/Pan-Zustand beider Vergleichsfelder. `scale == 1` heißt „eingepasst“.
/// Mit `decoupled` (⌥ gedrückt) wirkt eine Änderung nur auf die berührte Seite.
@Observable
@MainActor
public final class CompareZoomState {
    public struct Transform: Equatable, Sendable {
        public var scale: CGFloat = 1
        public var offset: CGSize = .zero
        public var isFit: Bool { scale <= 1.001 }
    }

    public private(set) var pinned = Transform()
    public private(set) var candidate = Transform()
    /// Synchronisation ein/aus (HUD „Sync“). ⌥ entkoppelt zusätzlich je Geste.
    public var isLinked = true

    public init() {}

    struct Geometry { var view: CGSize = .zero; var fitted: CGSize = .zero; var hundred: CGFloat = 1 }
    @ObservationIgnored private var geometry: [CompareSide: Geometry] = [:]
    @ObservationIgnored private var hover: [CompareSide: CGPoint] = [:]

    public func transform(for side: CompareSide) -> Transform { side == .pinned ? pinned : candidate }

    /// Von den Feldern gemeldet: Feldgröße, eingepasste Bildgröße, Skalierung für 100 %.
    func report(_ side: CompareSide, view: CGSize, fitted: CGSize, hundred: CGFloat) {
        geometry[side] = Geometry(view: view, fitted: fitted, hundred: max(hundred, 1))
        set(side, transform(for: side)) // Offset neu klemmen
    }

    func hovered(_ side: CompareSide, at point: CGPoint?) { hover[side] = point }

    private func set(_ side: CompareSide, _ t: Transform) {
        var t = t
        let g = geometry[side] ?? Geometry()
        t.scale = min(max(t.scale, 1), max(g.hundred * 4, 4))
        let maxX = max(0, (g.fitted.width * t.scale - g.view.width) / 2)
        let maxY = max(0, (g.fitted.height * t.scale - g.view.height) / 2)
        t.offset = CGSize(width: min(max(t.offset.width, -maxX), maxX), height: min(max(t.offset.height, -maxY), maxY))
        if t.isFit { t = Transform() }
        if side == .pinned { pinned = t } else { candidate = t }
    }

    private func sides(_ side: CompareSide, decoupled: Bool) -> [CompareSide] {
        isLinked && !decoupled ? [.pinned, .candidate] : [side]
    }

    /// Verschiebt das Bild auf `offset` (absolut: Ausgangslage + Geste).
    public func setOffset(_ offset: CGSize, side: CompareSide, decoupled: Bool) {
        for s in sides(side, decoupled: decoupled) {
            var t = transform(for: s); t.offset = offset; set(s, t)
        }
    }

    /// Setzt den Zoom so, dass der Punkt `anchor` (0…1 im Feld) unter dem Zeiger bleibt.
    public func setScale(_ scale: CGFloat, anchor: CGPoint, side: CompareSide, decoupled: Bool) {
        for s in sides(side, decoupled: decoupled) {
            let g = geometry[s] ?? Geometry()
            var t = transform(for: s)
            let old = t
            let target = min(max(scale, 1), max(g.hundred * 4, 4))
            let p = CGPoint(x: (anchor.x - 0.5) * g.view.width, y: (anchor.y - 0.5) * g.view.height)
            let q = CGPoint(x: (p.x - old.offset.width) / old.scale, y: (p.y - old.offset.height) / old.scale)
            t.scale = target
            t.offset = CGSize(width: p.x - q.x * target, height: p.y - q.y * target)
            set(s, t)
        }
    }

    /// Einpassen ↔ 100 % an der letzten Mausposition der Seite (Mitte, falls unbekannt).
    public func toggleFitHundred(side: CompareSide, anchor: CGPoint? = nil, decoupled: Bool = false) {
        let g = geometry[side] ?? Geometry()
        if transform(for: side).isFit {
            let a = anchor ?? hover[side].map {
                CGPoint(x: g.view.width > 0 ? $0.x / g.view.width : 0.5, y: g.view.height > 0 ? $0.y / g.view.height : 0.5)
            } ?? CGPoint(x: 0.5, y: 0.5)
            setScale(g.hundred, anchor: a, side: side, decoupled: decoupled)
        } else {
            fit(side: side, decoupled: decoupled)
        }
    }

    public func fit(side: CompareSide = .pinned, decoupled: Bool = false) {
        for s in sides(side, decoupled: decoupled) { set(s, Transform()) }
    }

    public func hundredPercent(side: CompareSide = .pinned, decoupled: Bool = false) {
        for s in sides(side, decoupled: decoupled) {
            setScale(geometry[s]?.hundred ?? 1, anchor: CGPoint(x: 0.5, y: 0.5), side: s, decoupled: true)
        }
    }
}
