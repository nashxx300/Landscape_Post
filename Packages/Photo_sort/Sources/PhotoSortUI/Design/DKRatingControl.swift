import PhotoSortCore
import SwiftUI

/// Sterne-Steuerung. Wert: -1 = abgelehnt, 0 = ohne Sterne, 1…5 (übliche Konvention wie `Rating.stars`).
/// `isMixed` = Mehrfachauswahl mit verschiedenen Werten: Sterne halbtransparent, „–“ statt Wert.
/// Erneuter Klick auf den aktuellen Stern setzt auf 0 zurück.
public struct DKRatingControl: View {
    public enum Size: Sendable { case regular, compact }
    /// `onPhoto`: weiße Sterne (auf Fotos/Scrim); `onPanel`: folgen dem Modus (Inspektor, Listen).
    public enum Style: Sendable { case onPhoto, onPanel }

    @Binding private var stars: Int
    private let isMixed: Bool
    private let size: Size
    private let style: Style
    @State private var hoverStar: Int?

    public init(stars: Binding<Int>, isMixed: Bool = false, size: Size = .regular, style: Style = .onPhoto) {
        _stars = stars; self.isMixed = isMixed; self.size = size; self.style = style
    }

    private var font: Font { size == .regular ? DK.Font.body : DK.Font.micro }
    private var filled: Color { style == .onPhoto ? DK.Rating.star : DK.Rating.starOnPanel }
    private var empty: Color { style == .onPhoto ? DK.Rating.starEmpty : DK.Rating.starEmptyOnPanel }
    private var isRejected: Bool { !isMixed && stars < 0 }

    public var body: some View {
        HStack(spacing: DK.Space.xs) {
            Button { stars = stars < 0 ? 0 : -1 } label: {
                Image(systemName: "nosign").font(font)
                    .foregroundStyle(isRejected ? DK.Feedback.error : empty)
            }
            .buttonStyle(.plain)
            .help("Ablehnen")
            .accessibilityLabel("Ablehnen")
            .accessibilityAddTraits(isRejected ? .isSelected : [])

            ForEach(1...5, id: \.self) { n in
                Button { stars = (stars == n && !isMixed) ? 0 : n } label: {
                    Image(systemName: starFilled(n) ? "star.fill" : "star").font(font)
                        .foregroundStyle(starFilled(n) ? filled : empty)
                        .opacity(isMixed ? DK.Opacity.mixed : 1)
                }
                .buttonStyle(.plain)
                .onHover { hoverStar = $0 ? n : (hoverStar == n ? nil : hoverStar) }
                .help("\(n) \(n == 1 ? L("Stern") : L("Sterne"))")
                .accessibilityHidden(true)
            }
            if isMixed {
                Text("–").font(font).foregroundStyle(DK.Text.secondary)
                    .help("Gemischte Werte").accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bewertung")
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: stars = min(5, max(0, stars) + 1)
            case .decrement: stars = stars <= 0 ? -1 : stars - 1
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Ablehnen") { stars = -1 }
        .accessibilityAction(named: "Bewertung entfernen") { stars = 0 }
    }

    private func starFilled(_ n: Int) -> Bool {
        if isMixed { return false }
        return n <= (hoverStar ?? max(0, stars))
    }

    private var valueText: String {
        if isMixed { return L("gemischt") }
        if stars < 0 { return L("abgelehnt") }
        return stars == 0 ? L("ohne Sterne") : L("\(stars) von 5 Sternen")
    }
}

private struct DKRatingControlPreview: View {
    @State private var a = 0
    @State private var b = 3
    @State private var c = -1
    @State private var d = 2
    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.m) {
            DKRatingControl(stars: $a)
            DKRatingControl(stars: $b)
            DKRatingControl(stars: $c)
            DKRatingControl(stars: $d, isMixed: true)
            DKRatingControl(stars: $b, size: .compact, style: .onPanel)
            DKRatingControl(stars: $d, isMixed: true, size: .compact, style: .onPanel)
        }
        .padding(DK.Space.l).background(DK.Surface.canvas)
    }
}

#Preview("Dunkel") { DKRatingControlPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKRatingControlPreview().preferredColorScheme(.light) }
