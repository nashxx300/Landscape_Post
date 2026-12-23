import PhotoSortCore
import SwiftUI

/// Übersicht (Taste N): 2–12 Fotos eingepasst in gleich großen Kacheln. Klick fokussiert, ⌫ entfernt nur aus der Übersicht.
/// Tasten (⌫, 0–5, ⏎, Esc) bearbeitet ausschließlich der `KeyRouter` der Wurzel-View.
public struct SurveyView: View {
    public var items: [CompareItem]
    @Binding public var focusedID: CompareItem.ID?
    /// Entfernt aus der Übersicht (nicht aus Datei oder Sammlung).
    public var onRemove: (CompareItem.ID) -> Void
    /// Bewertung (0…5, -1) für die fokussierte Kachel.
    public var onRate: (CompareItem.ID, Int) -> Void
    public var shortcuts: ShortcutSettings

    @State private var hovered: CompareItem.ID?

    public init(items: [CompareItem], focusedID: Binding<CompareItem.ID?>,
                onRemove: @escaping (CompareItem.ID) -> Void,
                onRate: @escaping (CompareItem.ID, Int) -> Void = { _, _ in },
                shortcuts: ShortcutSettings = ShortcutSettings()) {
        self.items = items
        self._focusedID = focusedID
        self.onRemove = onRemove
        self.onRate = onRate
        self.shortcuts = shortcuts
    }

    public var body: some View {
        GeometryReader { geo in
            let inner = CGSize(width: geo.size.width - 2 * DK.Space.m, height: geo.size.height - 2 * DK.Space.m)
            let cols = Self.columns(count: items.count, in: inner)
            let rows = max(1, (items.count + cols - 1) / cols)
            let tileW = max(0, (inner.width - Double(cols - 1) * DK.Space.s) / Double(cols))
            let tileH = max(0, (inner.height - Double(rows - 1) * DK.Space.s) / Double(rows))
            let grid = Array(repeating: GridItem(.fixed(tileW), spacing: DK.Space.s), count: cols)
            LazyVGrid(columns: grid, spacing: DK.Space.s) {
                ForEach(items) { item in
                    tile(item).frame(width: tileW, height: tileH)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(DK.Surface.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Übersicht, \(items.count) Fotos")
    }

    private func tile(_ item: CompareItem) -> some View {
        let isFocus = item.id == focusedID
        return ZStack {
            CompareItemImage(item: item, thumbnailPixels: items.count <= 4 ? 1400 : 800)
                .padding(DK.Space.xs)
                .opacity(item.stars < 0 ? DK.State.rejectedDim : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DK.Surface.sunken, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
        .overlay(alignment: .bottom) { caption(item) }
        .overlay(alignment: .topTrailing) {
            if hovered == item.id || isFocus {
                Button { onRemove(item.id) } label: {
                    Image(systemName: "xmark").font(DK.Font.micro.weight(.semibold))
                        .foregroundStyle(DK.Text.onPhoto)
                        .frame(width: 24, height: 24)
                        .background(DK.State.scrimStrong, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(DK.Space.xs)
                .help(Tip.Compare.removeFromSurvey, action: .removeFromSurvey, settings: shortcuts)
                .accessibilityLabel("\(item.name) aus der Übersicht entfernen")
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: DK.Radius.thumb)
                .strokeBorder(isFocus ? DK.State.accent : .clear, lineWidth: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { focusedID = item.id }
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .contextMenu { Button("Aus der Übersicht entfernen") { onRemove(item.id) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityDescription)
        .accessibilityAddTraits(isFocus ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { focusedID = item.id }
        .accessibilityAction(named: "Aus der Übersicht entfernen") { onRemove(item.id) }
    }

    private func caption(_ item: CompareItem) -> some View {
        HStack(spacing: DK.Space.s) {
            Text(item.name).font(DK.Font.micro).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            StarsView(stars: item.stars).font(DK.Font.micro)
            if let tier = item.tier { DKTierBadge(tier: tier, style: .symbol) }
        }
        .foregroundStyle(DK.Text.onPhoto)
        .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
        .background(DK.State.scrimSolid, in: UnevenRoundedRectangle(bottomLeadingRadius: DK.Radius.thumb,
                                                                  bottomTrailingRadius: DK.Radius.thumb))
    }

    /// Spaltenzahl, bei der die (3:2-)Kacheln die größte Bildfläche ergeben.
    static func columns(count: Int, in size: CGSize) -> Int {
        guard count > 1, size.width > 0, size.height > 0 else { return 1 }
        var best = 1, bestArea = -1.0
        for cols in 1...count {
            let rows = (count + cols - 1) / cols
            let w = size.width / Double(cols), h = size.height / Double(rows)
            let side = min(w, h * 1.5)
            if side > bestArea { bestArea = side; best = cols }
        }
        return best
    }
}

#if DEBUG
private struct SurveyPreview: View {
    let count: Int
    @State private var focus: CompareItem.ID? = "S1"
    @State private var items: [CompareItem] = []
    var body: some View {
        SurveyView(items: items.isEmpty ? CompareItem.samples(count) : items, focusedID: $focus,
                   onRemove: { id in items = (items.isEmpty ? CompareItem.samples(count) : items).filter { $0.id != id } })
            .frame(width: 1000, height: 620)
    }
}
#Preview("Übersicht 4 dunkel") { SurveyPreview(count: 4).preferredColorScheme(.dark) }
#Preview("Übersicht 12 dunkel") { SurveyPreview(count: 12).preferredColorScheme(.dark) }
#endif
