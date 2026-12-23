import Foundation
import Observation

/// Auswahlmodell laut UI-Spezifikation Kap. 2.3: `selection` (markiert), `focus` (Tastatur-Cursor),
/// `anchor` (Startpunkt für ⇧-Bereich), `pinned` (fixiertes Bild im Vergleich).
/// Die sichtbare Reihenfolge (`order`) setzt das `BrowserModel` bei jeder Änderung der sichtbaren Fotos.
@Observable @MainActor
public final class SelectionModel {
    public typealias PhotoID = URL

    public var selection: Set<PhotoID> = []
    public var focus: PhotoID?
    public var anchor: PhotoID?
    public var pinned: PhotoID?

    /// Sichtbare Reihenfolge (nach Filter & Sortierung). Nicht beobachtet: Zellen hängen nicht daran.
    @ObservationIgnored public var order: [PhotoID] = []

    public init() {}

    /// Ziele einer Aktion: Auswahl in sichtbarer Reihenfolge (nicht sichtbare Markierte hinten angehängt),
    /// sonst der Fokus.
    public var targets: [PhotoID] {
        if selection.isEmpty { return focus.map { [$0] } ?? [] }
        let visible = order.filter { selection.contains($0) }
        if visible.count == selection.count { return visible }
        let shown = Set(visible)
        let hidden = selection.subtracting(shown).sorted { $0.path < $1.path }
        return visible + hidden
    }

    // MARK: Klick & Navigation

    public struct ClickModifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = ClickModifiers(rawValue: 1)
        public static let shift = ClickModifiers(rawValue: 2)
    }

    /// Klick: einzeln · ⌘ umschalten · ⇧ Bereich `anchor…p` in sichtbarer Reihenfolge.
    public func click(_ p: PhotoID, modifiers: ClickModifiers = []) {
        if modifiers.contains(.command) {
            if selection.contains(p) { selection.remove(p) } else { selection.insert(p) }
            focus = p
            anchor = p
        } else if modifiers.contains(.shift),
                  let start = anchor ?? focus,
                  let a = order.firstIndex(of: start), let b = order.firstIndex(of: p) {
            selection = Set(order[min(a, b)...max(a, b)])
            focus = p
            if anchor == nil { anchor = start }
        } else {
            select(only: p)
        }
    }

    /// Einzelnes Foto wählen (Doppelklick, Lupen-Filmstreifen, Laden).
    public func select(only p: PhotoID) {
        selection = [p]
        focus = p
        anchor = p
    }

    /// Pfeiltasten: Fokus bewegen, `selection = [focus]`. Ohne Fokus: Start vor dem ersten Element.
    public func move(_ step: Int) {
        guard !order.isEmpty else { return }
        let cur = focus.flatMap { order.firstIndex(of: $0) } ?? -step
        let next = order[min(max(cur + step, 0), order.count - 1)]
        select(only: next)
    }

    /// ⇧-Pfeil: Bereich vom Anker zum bewegten Fokus.
    public func extend(_ step: Int) {
        guard !order.isEmpty else { return }
        let cur = focus.flatMap { order.firstIndex(of: $0) } ?? -step
        let next = order[min(max(cur + step, 0), order.count - 1)]
        click(next, modifiers: .shift)
    }

    public func selectAll() {
        selection = Set(order)
    }

    public func clear() {
        selection = []
    }

    public func reset() {
        selection = []
        focus = nil
        anchor = nil
    }

    // MARK: Anpassung an geänderte Sichtbarkeit

    /// Blendet ein Filter den Fokus aus, springt der Fokus zum nächsten sichtbaren Nachbarn
    /// (zuerst danach, sonst davor – nicht an den Anfang). Nicht mehr sichtbare Markierungen bleiben erhalten.
    /// - Parameter previousOrder: sichtbare Reihenfolge vor der Änderung.
    public func reconcile(previousOrder previous: [PhotoID]) {
        guard let f = focus, !order.contains(f) else { return }
        let visible = Set(order)
        var next: PhotoID?
        if let idx = previous.firstIndex(of: f) {
            next = previous[(idx + 1)...].first(where: { visible.contains($0) })
                ?? previous[..<idx].last(where: { visible.contains($0) })
        }
        next = next ?? order.first
        if let next {
            select(only: next)
        } else {
            focus = nil
            anchor = nil
        }
    }

    /// Entfernt Fotos (verschoben, gelöscht …) aus der Auswahl. Ging der Fokus verloren, wird das nächste
    /// verbleibende Foto (zuerst danach, sonst davor) fokussiert und markiert.
    /// - Parameters:
    ///   - removed: entfernte URLs (beliebig standardisiert)
    ///   - before: sichtbare Reihenfolge vor dem Entfernen
    ///   - after: sichtbare Reihenfolge nach dem Entfernen
    public func remove(_ removed: Set<PhotoID>, before: [PhotoID], after: [PhotoID]) {
        let std = Set(removed.map(\.standardizedFileURL))
        let focusLost = focus.map { std.contains($0.standardizedFileURL) } ?? false
        var nextFocus: PhotoID?
        if focusLost, let f = focus, let idx = before.firstIndex(of: f) {
            nextFocus = before[idx...].first(where: { !std.contains($0.standardizedFileURL) })
                ?? before[..<idx].last(where: { !std.contains($0.standardizedFileURL) })
        }
        selection.subtract(removed)
        if let a = anchor, std.contains(a.standardizedFileURL) { anchor = nil }
        if focusLost {
            let next = nextFocus ?? after.first
            focus = next
            if let next { selection = [next]; anchor = next } else { anchor = nil }
        }
    }
}
