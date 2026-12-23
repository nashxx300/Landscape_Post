import SwiftUI
import PhotoSortCore

/// Segmentierte Stufenwahl ◆ ● ▲ ○. `isMixed`: keine Stufe markiert, „gemischt“ angezeigt.
/// Erneuter Klick auf die gewählte Stufe hebt sie auf (`nil`).
public struct DKTierSegment: View {
    @Binding private var tier: CurationTier?
    private let isMixed: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    public init(tier: Binding<CurationTier?>, isMixed: Bool = false) {
        _tier = tier; self.isMixed = isMixed
    }

    public var body: some View {
        HStack(spacing: DK.Space.xs) {
            ForEach(CurationTier.allCases, id: \.self) { t in
                let selected = !isMixed && tier == t
                Button { tier = selected ? nil : t } label: {
                    Image(systemName: DK.Tier.symbol(t))
                        .font(DK.Font.body)
                        .foregroundStyle(DK.Tier.color(t))
                        .frame(maxWidth: .infinity, minHeight: DK.Size.tierSegment)
                        .background(selected ? DK.Surface.hover : DK.Surface.sunken,
                                    in: RoundedRectangle(cornerRadius: DK.Radius.control))
                        .overlay {
                            RoundedRectangle(cornerRadius: DK.Radius.control)
                                .strokeBorder(selected ? DK.Tier.color(t) : DK.Line.separator,
                                              lineWidth: DK.line(selected ? DK.Size.borderThick : DK.Size.border, contrast))
                        }
                        .opacity(isMixed ? DK.Opacity.mixed : 1)
                }
                .buttonStyle(.plain)
                .help("In Stufe „\(t.title)“ einordnen; erneuter Klick hebt die Stufe auf")
                .accessibilityLabel(t.title)
                .accessibilityHint("In diese Stufe einordnen")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stufe")
        .accessibilityValue(isMixed ? L("gemischt") : (tier?.title ?? L("keine")))
    }
}

private struct DKTierSegmentPreview: View {
    @State private var none: CurationTier?
    @State private var nice: CurationTier? = .nice
    var body: some View {
        VStack(spacing: DK.Space.m) {
            DKTierSegment(tier: $none)
            DKTierSegment(tier: $nice)
            DKTierSegment(tier: $nice, isMixed: true)
            Text("gemischt").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        }
        .padding(DK.Space.l).frame(width: 280).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKTierSegmentPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKTierSegmentPreview().preferredColorScheme(.light) }
