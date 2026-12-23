import SwiftUI

/// Darstellung einer kurzen Rückmeldung (nur die View; Anzeigedauer/Hover-Halten liegt beim `ToastCenter`).
/// Der Zustand „Hover“ wird über `onHoverChange` gemeldet, damit der Aufrufer den Timer anhalten kann.
public struct DKToastView: View {
    private let message: String
    private let undo: (() -> Void)?
    private let onHoverChange: ((Bool) -> Void)?

    public init(_ message: String, undo: (() -> Void)? = nil, onHoverChange: ((Bool) -> Void)? = nil) {
        self.message = message; self.undo = undo; self.onHoverChange = onHoverChange
    }

    public var body: some View {
        HStack(spacing: DK.Space.m) {
            Text(message).font(DK.Font.body).foregroundStyle(DK.Text.primary)
            if let undo {
                Button("Rückgängig", action: undo)
                    .buttonStyle(.plain).font(DK.Font.body.weight(.semibold)).foregroundStyle(DK.State.accent)
            }
        }
        .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.s)
        .background(DK.Surface.raised, in: Capsule())
        .overlay(Capsule().strokeBorder(DK.Line.strong, lineWidth: DK.Size.border))
        .onHover { onHoverChange?($0) }
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
        .accessibilityAction(named: "Rückgängig") { undo?() }
    }
}

private struct DKToastViewPreview: View {
    var body: some View {
        VStack(spacing: DK.Space.m) {
            DKToastView("3 Fotos nach „Nice“ verschoben", undo: {})
            DKToastView("Gespeichert")
        }
        .padding(DK.Space.xl).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKToastViewPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKToastViewPreview().preferredColorScheme(.light) }
