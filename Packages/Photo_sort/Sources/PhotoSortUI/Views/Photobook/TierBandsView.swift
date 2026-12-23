import SwiftUI
import UniformTypeIdentifiers
import PhotoSortCore

/// Vier aufklappbare Stufen-Bänder mit Füllstand, Miniatur-Raster (über `cell`) und Drag & Drop zwischen den Bändern.
/// Fotos werden über ihre Datei-URL identifiziert (`PhotoID` = `URL`).
public struct TierBandsView<Cell: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public let photos: [CurationTier: [URL]]
    /// Zielgröße je Stufe; fehlt ein Eintrag (z. B. Rest), gibt es nur eine Anzahl.
    public let targets: [CurationTier: Int]
    @Binding public var expanded: Set<CurationTier>
    /// Aktuelle Auswahl: wird ein ausgewähltes Foto gezogen, zieht die ganze Auswahl mit.
    public let selection: Set<URL>
    public let cellSize: CGFloat
    /// Gesamtzahl je Stufe für den Bandkopf (z. B. wenn Tagesfilter oder Stapel weniger Zellen zeigen); sonst Zellenzahl.
    public let totals: [CurationTier: Int]?
    /// Analyse läuft: leere Bänder zeigen ein Lade-Skeleton.
    public let isLoading: Bool
    public let onMoveToTier: ([URL], CurationTier) -> Void
    private let cell: (URL) -> Cell

    @State private var dropTier: CurationTier?
    /// Nur für die Tastenkürzel; ohne Modell (Vorschau) gelten die Standardkürzel.
    @Environment(BrowserModel.self) private var browser: BrowserModel?
    private var shortcuts: ShortcutSettings { browser?.shortcutSettings ?? ShortcutSettings() }

    public init(photos: [CurationTier: [URL]],
                targets: [CurationTier: Int],
                expanded: Binding<Set<CurationTier>>,
                selection: Set<URL> = [],
                cellSize: CGFloat = 120,
                totals: [CurationTier: Int]? = nil,
                isLoading: Bool = false,
                onMoveToTier: @escaping ([URL], CurationTier) -> Void,
                @ViewBuilder cell: @escaping (URL) -> Cell) {
        self.photos = photos
        self.targets = targets
        self._expanded = expanded
        self.selection = selection
        self.cellSize = cellSize
        self.totals = totals
        self.isLoading = isLoading
        self.onMoveToTier = onMoveToTier
        self.cell = cell
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Fest über den Bändern: Beim Blättern sind deren Köpfe oft nicht im Bild.
            TierShortcutBar(shortcuts: shortcuts)
            Divider().overlay(DK.Line.separator)
            ScrollView {
                LazyVStack(spacing: DK.Space.s) {
                    ForEach(CurationTier.allCases, id: \.self) { tier in band(tier) }
                }
                .padding(DK.Space.m)
            }
        }
    }

    private func band(_ tier: CurationTier) -> some View {
        let items = photos[tier] ?? []
        let isOpen = expanded.contains(tier)
        let targeted = dropTier == tier
        return VStack(alignment: .leading, spacing: DK.Space.s) {
            TierBandHeader(tier: tier, count: totals?[tier] ?? items.count, target: targets[tier], isExpanded: isOpen,
                           shortcut: TierShortcutBar.key(for: tier, in: shortcuts)) {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                    if isOpen { expanded.remove(tier) } else { expanded.insert(tier) }
                }
            }
            if isOpen {
                if items.isEmpty && isLoading {
                    PhotobookSkeleton(cellSize: cellSize, count: 12)
                } else if items.isEmpty {
                    emptyState(tier)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: cellSize, maximum: cellSize), spacing: DK.Space.xs)],
                              alignment: .leading, spacing: DK.Space.xs) {
                        ForEach(items, id: \.self) { url in
                            cell(url)
                                .frame(width: cellSize, height: ThumbCell.height(forWidth: cellSize, density: .standard))
                                .onDrag({ NSItemProvider(object: url as NSURL) }, preview: { dragPreview(for: url) })
                        }
                    }
                }
            }
        }
        .padding(DK.Space.s)
        .background(targeted ? DK.State.dropTarget : DK.Surface.panel,
                    in: RoundedRectangle(cornerRadius: DK.Radius.card))
        .dropDestination(for: URL.self) { urls, _ in
            let moved = urls.contains(where: selection.contains) ? Array(selection) : urls
            let existing = Set(items)
            let others = moved.filter { !existing.contains($0) }
            guard !others.isEmpty else { return false }
            onMoveToTier(others, tier)
            return true
        } isTargeted: { over in
            if over { dropTier = tier } else if dropTier == tier { dropTier = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TierBandHeader.summary(tier: tier, count: totals?[tier] ?? items.count, target: targets[tier]))
        .help(Tip.Photobook.band)
    }

    /// Bei Mehrfachauswahl: gestapelte Miniaturen mit Zähler (zieht ein ausgewähltes Foto, ziehen alle mit).
    private func dragPreview(for url: URL) -> some View {
        let order = CurationTier.allCases.flatMap { photos[$0] ?? [] }
        let s = PhotobookDragPreview.stack(dragged: url, selection: selection, order: order)
        return PhotobookDragPreview(urls: s.urls, count: s.count)
    }

    private func emptyState(_ tier: CurationTier) -> some View {
        let key = TierShortcutBar.key(for: tier, in: shortcuts)
        return HStack(spacing: DK.Space.s) {
            Image(systemName: "tray").foregroundStyle(DK.Text.tertiary)
            Text("Diese Stufe ist leer – Fotos hierher ziehen\(key.map { L(" oder mit \($0) verschieben") } ?? "")")
                .font(DK.Font.body).foregroundStyle(DK.Text.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
    }
}

/// Kürzel zum Verschieben der ausgewählten Fotos zwischen den Stufen, wie in den Einstellungen belegt.
struct TierShortcutBar: View {
    let shortcuts: ShortcutSettings

    /// Taste, die in diese Stufe verschiebt; `nil`, wenn keine belegt ist.
    static func key(for tier: CurationTier, in s: ShortcutSettings) -> String? {
        ShortcutAction.tierActions.first { $0.tierValue == tier }.flatMap { key($0, in: s) }
    }

    static func key(_ action: ShortcutAction, in s: ShortcutSettings) -> String? {
        let k = s.shortcut(for: action)
        return k.isAssigned ? k.displayString : nil
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(.full, intro: L("Auswahl verschieben:"))
            row(.full, intro: nil)
            row(.symbol, intro: nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.s)
        .help(Tip.Photobook.tierShortcuts)
    }

    private func row(_ style: DKTierBadge.Style, intro: String?) -> some View {
        HStack(spacing: DK.Space.m) {
            if let intro { Text(intro) }
            ForEach(CurationTier.allCases, id: \.self) { tier in
                if let key = Self.key(for: tier, in: shortcuts) {
                    HStack(spacing: DK.Space.xs) {
                        DKKeyCap(key)
                        DKTierBadge(tier: tier, style: style)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(key): nach \(tier.title)")
                }
            }
            step(.tierPromote, L("höher"))
            step(.tierDemote, L("tiefer"))
        }
        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        .lineLimit(1).fixedSize()
    }

    @ViewBuilder private func step(_ action: ShortcutAction, _ text: String) -> some View {
        if let key = Self.key(action, in: shortcuts) {
            HStack(spacing: DK.Space.xs) {
                DKKeyCap(key)
                Text(text)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Kopf eines Bandes: Symbol, Name, `count/target` und dünner Füllstandsbalken.
struct TierBandHeader: View {
    let tier: CurationTier
    let count: Int
    let target: Int?
    let isExpanded: Bool
    /// Taste, die ausgewählte Fotos hierher verschiebt.
    var shortcut: String?
    let toggle: () -> Void

    private var isOver: Bool { target.map { count > $0 } ?? false }
    private var fraction: Double {
        guard let target, target > 0 else { return 0 }
        return min(Double(count) / Double(target), 1)
    }

    static func summary(tier: CurationTier, count: Int, target: Int?) -> String {
        guard let target else { return L("\(tier.title), \(count) Fotos") }
        let over = count > target ? L(", über Ziel") : ""
        return L("\(tier.title), \(count) von \(target) Fotos\(over)")
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: DK.Space.s) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .font(DK.Font.micro).foregroundStyle(DK.Text.tertiary).frame(width: 12)
                DKTierBadge(tier: tier, style: .symbol)
                Text(tier.title).font(DK.Font.section).textCase(.uppercase).tracking(0.5).lineLimit(1).fixedSize()
                    .foregroundStyle(DK.Tier.color(tier))
                Text(target.map { "\(count)/\($0)" } ?? "\(count)")
                    .font(DK.Font.meta)
                    .foregroundStyle(isOver ? DK.Feedback.warning : DK.Text.secondary)
                if isOver {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DK.Font.micro).foregroundStyle(DK.Feedback.warning)
                }
                if target != nil {
                    fillBar.frame(width: 110, height: 4)
                }
                Spacer(minLength: 0)
                if let shortcut { DKKeyCap(shortcut).help(Tip.Photobook.bandShortcut) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Tip.Photobook.bandToggle)
        .accessibilityLabel(Self.summary(tier: tier, count: count, target: target))
        .accessibilityHint(isExpanded ? "Zuklappen" : "Aufklappen")
    }

    private var fillBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(DK.Surface.sunken)
                Capsule().fill(isOver ? DK.Feedback.warning : DK.Tier.color(tier))
                    .frame(width: geo.size.width * fraction)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Füllstand")
        .accessibilityValue("\(Int((fraction * 100).rounded())) Prozent\(isOver ? L(", über Ziel") : "")")
    }
}

private struct TierBandsPreview: View {
    @State private var expanded: Set<CurationTier> = [.mustHave, .nice, .additional]
    @State private var photos: [CurationTier: [URL]] = {
        let u = PhotobookSampleData.urls
        return [.mustHave: Array(u[0..<97]), .nice: Array(u[97..<277]),
                .additional: [], .rest: Array(u[277..<400])]
    }()
    var body: some View {
        TierBandsView(photos: photos,
                      targets: [.mustHave: 100, .nice: 180, .additional: 300],
                      expanded: $expanded,
                      onMoveToTier: { urls, tier in
                          for t in CurationTier.allCases { photos[t]?.removeAll(where: urls.contains) }
                          photos[tier, default: []].append(contentsOf: urls)
                      }) { _ in
            RoundedRectangle(cornerRadius: DK.Radius.thumb).fill(DK.Surface.raised)
        }
        .frame(width: 560, height: 520).background(DK.Surface.canvas)
    }
}

#Preview("Dunkel") { TierBandsPreview().preferredColorScheme(.dark) }
