import SwiftUI

/// Leerzustand mit genau einer Aktion.
public struct DKEmptyState: View {
    private let symbol: String
    private let title: String
    private let message: String?
    private let action: (title: String, run: () -> Void)?
    private let secondAction: (title: String, run: () -> Void)?

    public init(symbol: String, title: String, message: String? = nil, action: (title: String, run: () -> Void)? = nil,
                secondAction: (title: String, run: () -> Void)? = nil) {
        self.secondAction = secondAction
        self.symbol = symbol; self.title = title; self.message = message; self.action = action
    }

    public var body: some View {
        VStack(spacing: DK.Space.m) {
            Image(systemName: symbol)
                .font(DK.Font.title.weight(.regular))
                .imageScale(.large)
                .foregroundStyle(DK.Text.tertiary)
                .accessibilityHidden(true)
            Text(title).font(DK.Font.title).foregroundStyle(DK.Text.primary)
            if let message {
                Text(message).font(DK.Font.body).foregroundStyle(DK.Text.secondary)
                    .multilineTextAlignment(.center)
            }
            if let action {
                HStack(spacing: DK.Space.s) {
                    Button(action.title, action: action.run).buttonStyle(.borderedProminent)
                    if let secondAction { Button(secondAction.title, action: secondAction.run) }
                }
            }
        }
        .padding(DK.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

private struct DKEmptyStatePreview: View {
    var body: some View {
        HStack(spacing: 0) {
            DKEmptyState(symbol: "photo.on.rectangle", title: "Keine Sitzung geöffnet",
                         message: "Öffne eine Sitzung, um Fotos zu sichten.", action: ("Sitzung öffnen", {}))
            DKEmptyState(symbol: "magnifyingglass", title: "Keine Treffer")
        }
        .frame(width: 560, height: 240).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKEmptyStatePreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKEmptyStatePreview().preferredColorScheme(.light) }
