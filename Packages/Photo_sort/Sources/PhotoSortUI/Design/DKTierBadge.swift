import SwiftUI
import PhotoSortCore

/// Stufen-Marke: Farbe + Symbol (+ Kurzname/Titel), damit die Stufe nie nur über die Farbe erkennbar ist.
public struct DKTierBadge: View {
    public enum Style: Sendable { case symbol, symbolAndShort, full }

    public let tier: CurationTier
    public let style: Style

    public init(tier: CurationTier, style: Style = .symbolAndShort) {
        self.tier = tier
        self.style = style
    }

    public var body: some View {
        HStack(spacing: DK.Space.xs) {
            Image(systemName: DK.Tier.symbol(tier))
                .imageScale(.small)
            switch style {
            case .symbol: EmptyView()
            case .symbolAndShort: Text(DK.Tier.short(tier))
            case .full: Text(tier.title)
            }
        }
        .font(DK.Font.micro.weight(.semibold))
        .foregroundStyle(DK.Tier.color(tier))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tier.title)
    }
}

private struct DKTierBadgePreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.s) {
            ForEach(CurationTier.allCases, id: \.self) { t in
                HStack(spacing: DK.Space.l) {
                    DKTierBadge(tier: t, style: .symbol)
                    DKTierBadge(tier: t, style: .symbolAndShort)
                    DKTierBadge(tier: t, style: .full)
                }
            }
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKTierBadgePreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKTierBadgePreview().preferredColorScheme(.light) }
