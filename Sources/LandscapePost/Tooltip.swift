import AppKit
import SwiftUI

// Tooltips über AppKit: SwiftUIs `.help` zeigt unter macOS 26 keinen Tooltip an (auch in einer leeren Test-App
// nicht), `NSView.toolTip` schon. Eine durchsichtige Ansicht darüber trägt den Text; Klicks gehen hindurch,
// und anders als bei `.help` erscheint der Tooltip auch auf gesperrten Knöpfen.

extension View {
    /// Tooltip beim Mouseover. Leerer Text = kein Tooltip.
    func tip(_ text: String) -> some View {
        // `.help` bleibt für Menüeinträge (dort wird daraus der Tooltip des NSMenuItem).
        help(text).overlay(TooltipView(text: text).allowsHitTesting(false))
    }
}

private struct TooltipView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> TipHost {
        let v = TipHost()
        v.toolTip = text.isEmpty ? nil : text
        return v
    }

    func updateNSView(_ v: TipHost, context: Context) {
        let t = text.isEmpty ? nil : text
        if v.toolTip != t { v.toolTip = t }
    }

    final class TipHost: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
