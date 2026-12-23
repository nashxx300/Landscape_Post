import SwiftUI
import PhotoSortCore

/// Stufen-Zeile mit Füllstand gegenüber dem Ziel. Unter Ziel: Balken in Stufenfarbe; auf Ziel: voll (Erfolg);
/// über Ziel: Warnfarbe. Ohne Ziel nur Anzahl.
public struct DKTierFillRow: View {
    public let tier: CurationTier
    public let count: Int
    public let target: Int?

    public init(tier: CurationTier, count: Int, target: Int? = nil) {
        self.tier = tier; self.count = count; self.target = target
    }

    private var state: TierFillState { TierFillState.state(count: count, target: target) }

    private var barColor: Color {
        switch state {
        case .under: DK.Tier.color(tier)
        case .met: DK.Feedback.success
        case .over: DK.Feedback.warning
        }
    }

    private var stateText: String {
        switch state {
        case .under: L("unter Ziel")
        case .met: L("Ziel erreicht")
        case .over: L("über Ziel")
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            HStack(spacing: DK.Space.s) {
                DKTierBadge(tier: tier, style: .full)
                Spacer(minLength: 0)
                Text(target.map { "\(count) / \($0)" } ?? "\(count)")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            if target != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DK.Surface.sunken)
                        Capsule().fill(barColor)
                            .frame(width: geo.size.width * TierFillState.fraction(count: count, target: target))
                    }
                }
                .frame(height: DK.Size.tierBar)
            }
        }
        .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
        .frame(minHeight: DK.Size.sidebarRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tier.title), \(count) Fotos")
        .accessibilityValue(target.map { "Ziel \($0), \(stateText)" } ?? "")
    }
}

private struct DKTierFillRowPreview: View {
    var body: some View {
        VStack(spacing: DK.Space.s) {
            DKTierFillRow(tier: .mustHave, count: 12, target: 30)
            DKTierFillRow(tier: .nice, count: 40, target: 40)
            DKTierFillRow(tier: .additional, count: 55, target: 40)
            DKTierFillRow(tier: .rest, count: 310)
        }
        .padding(DK.Space.s).frame(width: 240).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKTierFillRowPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKTierFillRowPreview().preferredColorScheme(.light) }
