import PhotoSortCore
import SwiftUI

/// 3-pt-Farbstreifen für das Etikett am linken Zellrand (ganze Höhe). Ohne Etikett: leer.
public struct DKLabelStripe: View {
    public let label: String?
    public let width: CGFloat

    public init(label: String?, width: CGFloat = 3) {
        self.label = label
        self.width = width
    }

    public var body: some View {
        if let color = DK.Label.color(named: label) {
            Rectangle()
                .fill(color)
                .frame(width: width)
                .accessibilityLabel("Etikett \(label.map(Rating.title(ofLabel:)) ?? "")")
        } else {
            Color.clear.frame(width: width).accessibilityHidden(true)
        }
    }
}

private struct DKLabelStripePreview: View {
    var body: some View {
        HStack(spacing: DK.Space.m) {
            ForEach(DK.Label.names + ["–"], id: \.self) { name in
                ZStack(alignment: .leading) {
                    DK.Surface.raised
                    DKLabelStripe(label: name)
                }
                .frame(width: 56, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: DK.Radius.control))
            }
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKLabelStripePreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKLabelStripePreview().preferredColorScheme(.light) }
