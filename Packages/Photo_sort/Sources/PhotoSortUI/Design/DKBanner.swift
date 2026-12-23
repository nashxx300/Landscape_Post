import PhotoSortCore
import SwiftUI

/// Banner für Hinweise, Warnungen und Fehler, optional mit einer Aktion.
public struct DKBanner: View {
    public enum Kind: Sendable { case info, warning, error }

    private let kind: Kind
    private let message: String
    private let action: (title: String, run: () -> Void)?
    private let actionHelp: String?

    public init(_ kind: Kind, _ message: String, action: (title: String, run: () -> Void)? = nil, actionHelp: String? = nil) {
        self.kind = kind; self.message = message; self.action = action; self.actionHelp = actionHelp
    }

    private var tint: Color {
        switch kind { case .info: DK.Feedback.info; case .warning: DK.Feedback.warning; case .error: DK.Feedback.error }
    }
    private var fill: Color { DK.State.tintFill(tint) }
    private var symbol: String {
        switch kind {
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }
    private var kindName: String {
        switch kind { case .info: L("Hinweis"); case .warning: L("Warnung"); case .error: L("Fehler") }
    }

    public var body: some View {
        HStack(spacing: DK.Space.s) {
            Image(systemName: symbol).font(DK.Font.body).foregroundStyle(tint).accessibilityHidden(true)
            Text(message).font(DK.Font.body).foregroundStyle(DK.Text.primary)
            Spacer(minLength: DK.Space.s)
            if let action {
                Button(action.title, action: action.run).controlSize(.small).help(actionHelp ?? "")
            }
        }
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
        .background(fill, in: RoundedRectangle(cornerRadius: DK.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DK.Radius.control).strokeBorder(tint, lineWidth: DK.Size.border))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kindName): \(message)")
    }
}

private struct DKBannerPreview: View {
    var body: some View {
        VStack(spacing: DK.Space.s) {
            DKBanner(.info, "Analyse läuft im Hintergrund")
            DKBanner(.warning, "Laufwerk nicht verbunden", action: ("Erneut versuchen", {}))
            DKBanner(.error, "Import fehlgeschlagen", action: ("Details", {}))
        }
        .padding(DK.Space.l).frame(width: 420).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKBannerPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKBannerPreview().preferredColorScheme(.light) }
