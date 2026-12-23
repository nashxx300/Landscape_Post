import SwiftUI

/// Toasts unten mittig, angebunden an `ToastCenter`. Zeigt den jüngsten Toast, blendet ihn nach
/// `DKShell.toastDuration` aus; „Rückgängig“ erscheint, wenn die Aktion einen Handler mitbringt.
struct ToastOverlay: View {
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            if let toast = toasts.toasts.last {
                ToastView(toast: toast) { toasts.dismiss(toast.id) }
                    .id(toast.id)
                    .padding(.bottom, DK.Space.xl + DKShell.statusBarHeight)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast.id) {
                        guard !toast.isError else { return }
                        try? await Task.sleep(for: .seconds(DKShell.toastDuration))
                        if !Task.isCancelled { toasts.dismiss(toast.id) }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(DK.Motion.medium(reduce: reduceMotion), value: toasts.toasts.last?.id)
        // Nur der Toast selbst fängt Klicks ab, nicht die ganze Fläche.
        .allowsHitTesting(toasts.toasts.last != nil)
        // Vor dem ersten Erscheinen gesammelte Toasts nicht nachträglich zeigen.
        .onAppear { toasts.dismissAll() }
    }
}

private struct ToastView: View {
    let toast: Toast
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: DK.Space.m) {
            if toast.isError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DK.Feedback.error)
                    .accessibilityLabel("Fehler")
            }
            Text(toast.message)
                .font(DK.Font.body)
                .foregroundStyle(DK.Text.primary)
                .lineLimit(toast.isError ? 5 : 2)
            if toast.isError {
                Button("Schließen", action: onDismiss)
                    .buttonStyle(.link)
                    .font(DK.Font.body)
                    .help("Meldung schließen")
            }
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    action()
                    onDismiss()
                }
                .buttonStyle(.link)
                .font(DK.Font.body)
                .help(Tip.Browser.toastUndo)
            }
        }
        .padding(.horizontal, DK.Space.l)
        .padding(.vertical, DK.Space.s)
        .background(DK.Surface.raised, in: .rect(cornerRadius: DK.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: DK.Radius.card).strokeBorder(toast.isError ? DK.Feedback.error : DK.Line.strong))
        .frame(maxWidth: 640)
        .accessibilityElement(children: .combine)
        .onAppear {
            AccessibilityNotification.Announcement(toast.message).post()
        }
    }
}
