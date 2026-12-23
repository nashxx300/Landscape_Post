import SwiftUI

/// Tastenkürzel als kleine Taste, z. B. „⌥1“.
public struct DKKeyCap: View {
    private let key: String

    public init(_ key: String) { self.key = key }

    public var body: some View {
        Text(key)
            .font(DK.Font.micro).foregroundStyle(DK.Text.primary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, DK.Space.xs)
            .background(DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
            .overlay { RoundedRectangle(cornerRadius: DK.Radius.thumb).strokeBorder(DK.Line.separator) }
            .accessibilityLabel("Kürzel \(key)")
    }
}

#Preview("Dunkel") { DKKeyCap("⌥1").padding().background(DK.Surface.panel).preferredColorScheme(.dark) }
#Preview("Hell") { DKKeyCap("⌥1").padding().background(DK.Surface.panel).preferredColorScheme(.light) }
