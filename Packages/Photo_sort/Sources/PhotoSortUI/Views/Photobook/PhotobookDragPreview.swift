import SwiftUI
import PhotoSortCore

/// Drag-Vorschau der Stufen-Bänder: bei Mehrfachauswahl bis zu drei gestapelte Miniaturen mit Zähler,
/// sonst die einzelne Miniatur. Liest nur bereits geladene Bilder aus dem Cache (kein Dateizugriff).
struct PhotobookDragPreview: View {
    let urls: [URL]
    let count: Int
    var side: CGFloat = 96

    /// Die Fotos der Vorschau (zuoberst das gezogene) und die Gesamtzahl der gezogenen Fotos.
    /// Gehört das gezogene Foto nicht zur Auswahl, zieht nur dieses.
    static func stack(dragged: URL, selection: Set<URL>, order: [URL], limit: Int = 3) -> (urls: [URL], count: Int) {
        guard selection.count > 1, selection.contains(dragged) else { return ([dragged], 1) }
        let others = order.filter { selection.contains($0) && $0 != dragged }
        return (Array(([dragged] + others).prefix(limit)), selection.count)
    }

    private var offsetStep: CGFloat { DK.Space.xs }

    var body: some View {
        let shown = Array(urls.prefix(3))
        ZStack(alignment: .topTrailing) {
            ZStack {
                // Hinterste zuerst zeichnen; das gezogene Foto liegt oben.
                ForEach(Array(shown.enumerated().reversed()), id: \.offset) { index, url in
                    thumb(url)
                        .offset(x: CGFloat(index) * offsetStep, y: CGFloat(index) * offsetStep)
                }
            }
            .padding(.trailing, CGFloat(shown.count - 1) * offsetStep)
            .padding(.bottom, CGFloat(shown.count - 1) * offsetStep)
            if count > 1 {
                Text("\(count)")
                    .font(DK.Font.meta.weight(.semibold))
                    .foregroundStyle(DK.Text.onPhoto)
                    .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
                    .background(Capsule().fill(DK.State.accent))
                    .offset(x: DK.Space.s, y: -DK.Space.s)
            }
        }
        .padding(DK.Space.s)
        .accessibilityLabel("\(count) Fotos")
    }

    @ViewBuilder private func thumb(_ url: URL) -> some View {
        let image = [320, 400, 800].lazy.compactMap { ThumbnailCache.shared.cached(url, size: $0) }.first
        ZStack {
            RoundedRectangle(cornerRadius: DK.Radius.thumb).fill(DK.Surface.raised)
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: side, height: side * 3 / 4)
        .clipShape(RoundedRectangle(cornerRadius: DK.Radius.thumb))
        .overlay(RoundedRectangle(cornerRadius: DK.Radius.thumb).strokeBorder(DK.Line.separator, lineWidth: DK.Size.border))
    }
}
