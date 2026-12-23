import SwiftUI
import PhotoSortCore

/// RGB-Histogramm (additiv überlagert) mit Luminanz-Kontur und Clipping-Dreiecken.
/// `data == nil` zeigt ein Lade-Skeleton (bei Reduce Motion statisch). Daten: `HistogramData.compute(from:)`.
public struct DKHistogram: View {
    private let data: HistogramData?
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(data: HistogramData?) { self.data = data }

    public var body: some View {
        ZStack(alignment: .top) {
            DK.Surface.sunken
            if let data {
                Canvas { ctx, size in
                    ctx.blendMode = .plusLighter
                    draw(data.red, DK.Histogram.red, ctx, size)
                    draw(data.green, DK.Histogram.green, ctx, size)
                    draw(data.blue, DK.Histogram.blue, ctx, size)
                    ctx.blendMode = .normal
                    var line = Path()
                    for (i, v) in data.luma.enumerated() {
                        let p = CGPoint(x: size.width * CGFloat(i) / 255, y: size.height * (1 - CGFloat(v)))
                        i == 0 ? line.move(to: p) : line.addLine(to: p)
                    }
                    ctx.stroke(line, with: .color(DK.Histogram.luma), lineWidth: DK.Size.border)
                }
                HStack {
                    clipMarker(data.hasShadowClipping, L("Tiefen beschnitten"))
                    Spacer()
                    clipMarker(data.hasHighlightClipping, L("Lichter beschnitten"))
                }
                .padding(DK.Space.xs)
            } else {
                Rectangle().fill(DK.Surface.hover)
                    .opacity(reduceMotion ? DK.Opacity.skeleton : (pulse ? DK.Opacity.skeleton : DK.Opacity.disabled))
                    .padding(DK.Space.s)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                    }
            }
        }
        .frame(height: DK.Size.histogram)
        .clipShape(RoundedRectangle(cornerRadius: DK.Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Histogramm")
        .accessibilityValue(valueText)
    }

    private var valueText: String {
        guard let data else { return L("wird berechnet") }
        var parts: [String] = []
        if data.hasHighlightClipping { parts.append(L("Lichter beschnitten")) }
        if data.hasShadowClipping { parts.append(L("Tiefen beschnitten")) }
        return parts.isEmpty ? L("Tonwertverteilung der Kanäle Rot, Grün, Blau und Helligkeit, kein Beschnitt")
                             : L("Tonwertverteilung der Kanäle Rot, Grün, Blau und Helligkeit, ") + parts.joined(separator: ", ")
    }

    private func draw(_ bins: [Float], _ color: Color, _ ctx: GraphicsContext, _ size: CGSize) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: size.height))
        for (i, v) in bins.enumerated() {
            p.addLine(to: CGPoint(x: size.width * CGFloat(i) / 255, y: size.height * (1 - CGFloat(v))))
        }
        p.addLine(to: CGPoint(x: size.width, y: size.height))
        p.closeSubpath()
        ctx.fill(p, with: .color(color))
    }

    @ViewBuilder private func clipMarker(_ on: Bool, _ help: String) -> some View {
        Image(systemName: "triangle.fill").font(DK.Font.micro)
            .foregroundStyle(on ? DK.Feedback.warning : DK.Text.tertiary)
            .opacity(on ? 1 : DK.Opacity.disabled)
            .help(help)
    }
}

private struct DKHistogramPreview: View {
    static func sample() -> HistogramData {
        func bell(_ c: Double, _ w: Double) -> [Float] { (0..<256).map { Float(exp(-pow((Double($0) - c) / w, 2))) } }
        return HistogramData(red: bell(150, 40), green: bell(110, 50), blue: bell(70, 35), luma: bell(110, 55),
                             clippedHighlights: 0.02, clippedShadows: 0)
    }
    var body: some View {
        VStack(spacing: DK.Space.m) {
            DKHistogram(data: nil)
            DKHistogram(data: Self.sample())
        }
        .padding(DK.Space.l).frame(width: 300).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKHistogramPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKHistogramPreview().preferredColorScheme(.light) }
