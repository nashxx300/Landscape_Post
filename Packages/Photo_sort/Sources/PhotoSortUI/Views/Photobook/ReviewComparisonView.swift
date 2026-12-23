import PhotoSortCore
import SwiftUI

/// Ähnliche Fotos nebeneinander: anklicken, was ins Buch soll, dann „Weiter“.
/// Unter jedem Foto steht, was damit passiert.
struct ReviewComparisonView: View {
    let review: PhotobookReviewModel
    let comparison: ReviewComparison
    let upcoming: [URL]
    let remaining: Int

    var body: some View {
        VStack(spacing: 0) {
            Text("Diese Fotos sind ähnlich. Welche kommen \(review.wording.into)?")
                .font(DK.Font.title).lineLimit(1)
                .padding(.top, DK.Space.m)
            GeometryReader { geo in grid(in: geo.size) }
                .padding(DK.Space.m)
            footer
        }
        .overlay { if let url = review.enlarged { large(url) } }
    }

    // MARK: Fotos

    /// Spaltenzahl, bei der 3:2-Fotos am größten werden.
    static func columns(count: Int, in size: CGSize) -> Int {
        guard count > 1, size.width > 0, size.height > 0 else { return 1 }
        func width(_ c: Int) -> CGFloat {
            let rows = CGFloat((count + c - 1) / c)
            return min(size.width / CGFloat(c), size.height / rows * 1.5)
        }
        return (1...count).max { width($0) < width($1) } ?? 1
    }

    private func grid(in size: CGSize) -> some View {
        let tiles = comparison.tiles
        let cols = Self.columns(count: tiles.count, in: size)
        let rows = (tiles.count + cols - 1) / cols
        return VStack(spacing: DK.Space.m) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: DK.Space.m) {
                    ForEach(Array(tiles.enumerated()).filter { $0.offset / cols == r }, id: \.element.id) { i, tile in
                        ReviewTileView(tile: tile, number: i + 1, wording: review.wording, upcoming: i == tiles.count - 1 ? upcoming : [],
                                       onToggle: { review.togglePick(tile.url) }, onEnlarge: { review.enlarged = tile.url })
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: Fuß

    private var finishTitle: String {
        switch comparison.pickedCount {
        case 0: L("Keins davon \(review.wording.into)")
        case 1: L("Weiter mit 1 Foto \(review.wording.inside)")
        case let n: L("Weiter mit \(n) Fotos \(review.wording.inside)")
        }
    }

    private var footer: some View {
        HStack(spacing: DK.Space.m) {
            Button { review.back() } label: { Label("Zurück", systemImage: "arrow.uturn.backward") }
                .disabled(!review.canGoBack)
                .help("Letzte Entscheidung zurücknehmen (←)")
            Button("Einzeln ansehen") { review.viewSingly() }
                .help("Diese Fotos nacheinander vorlegen, auch mit „Unsicher“ bzw. „Bleibt hier“")
            if comparison.hiddenCount > 0, !review.showsAllSimilar {
                Button("\(comparison.hiddenCount) weitere ähnliche") { review.showAllSimilar() }
                    .help("Auch ähnliche Fotos aus den anderen Stufen zeigen (Taste V)")
            }
            Spacer(minLength: 0)
            Text(remaining == 1 ? "Letztes Foto" : "Noch \(remaining) Fotos").font(DK.Font.meta)
            Button(finishTitle) { review.finishComparison() }
                .buttonStyle(.borderedProminent)
                .help("Auswahl übernehmen (Eingabetaste)")
        }
        .controlSize(.large)
        .lineLimit(1)
        .padding(DK.Space.m)
        .background(DK.Surface.panel)
    }

    private func large(_ url: URL) -> some View {
        let picked = comparison.tiles.first { $0.url == url }?.picked ?? false
        return ReviewEnlargedView(review: review, url: url, inBook: picked) { review.togglePick(url) }
    }
}

private struct ReviewTileView: View {
    let tile: ReviewTile
    let number: Int
    let wording: ReviewWording
    let upcoming: [URL]
    let onToggle: () -> Void
    let onEnlarge: () -> Void
    @State private var hover = false

    private var outcomeText: String {
        switch tile.outcome {
        case .book: "✓ \(wording.intoTitle)"
        case .rest: L("Raus")
        case .stays(let t): L("Bleibt in \(t.title)")
        }
    }

    var body: some View {
        Button(action: onToggle) {
            VStack(spacing: DK.Space.xs) {
                ReviewPhoto(url: tile.url, upcoming: upcoming)
                HStack(spacing: DK.Space.s) {
                    if number <= 9 {
                        Text("\(number)")
                            .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                            .padding(.horizontal, DK.Space.s)
                            .background(DK.Surface.sunken, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                    }
                    Text(outcomeText).font(DK.Font.section)
                        .foregroundStyle(tile.picked ? DK.Tier.color(.mustHave) : DK.Text.secondary)
                }
                .lineLimit(1)
            }
            .padding(DK.Space.s)
            .background(hover ? DK.Surface.hover : DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DK.Radius.card)
                .strokeBorder(tile.picked ? DK.Tier.color(.mustHave) : .clear, lineWidth: 3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hover {
                Button(action: onEnlarge) {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(DK.Text.onPhoto)
                        .padding(DK.Space.s).background(DK.State.scrimStrong, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(DK.Space.m)
                .help("Groß ansehen")
            }
        }
        .onHover { hover = $0 }
        .accessibilityLabel("Foto \(number), \(tile.url.lastPathComponent), \(outcomeText)")
        .accessibilityAddTraits(tile.picked ? .isSelected : [])
        .accessibilityAction(named: "Groß ansehen", onEnlarge)
    }
}

/// Ein Foto groß über der Übersicht (Vergleich und Schritt „Rest“), mit Blättern.
struct ReviewEnlargedView: View {
    let review: PhotobookReviewModel
    let url: URL
    let inBook: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ReviewPhoto(url: url).padding(DK.Space.m)
            HStack(spacing: DK.Space.m) {
                Button { review.stepEnlarged(-1) } label: { Image(systemName: "chevron.left") }.help("Vorheriges Foto (←)")
                Button(inBook ? L("Doch nicht \(review.wording.into)") : review.wording.intoTitle, action: onToggle)
                    .buttonStyle(.borderedProminent).help("Taste 1")
                Button { review.stepEnlarged(1) } label: { Image(systemName: "chevron.right") }.help("Nächstes Foto (→)")
                Button("Schließen") { review.enlarged = nil }.help("Zurück zur Übersicht (Esc)")
            }
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(DK.Space.m)
            .background(DK.Surface.panel)
        }
        .background(DK.Surface.canvas)
    }
}
