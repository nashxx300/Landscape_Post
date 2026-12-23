import SwiftUI
import PhotoSortCore

// MARK: - Modell

/// Woher das Bild einer Zelle kommt.
public enum ThumbImageSource: @unchecked Sendable, Equatable {
    /// Noch kein Bild (Zustand „Lädt“ bzw. „Datei fehlt“ steuert `ThumbCellModel.load`).
    case none
    /// Fertig dekodiertes Bild (Vergleich per Identität).
    case image(CGImage)
    /// Datei, geladen über `ThumbnailCache`.
    case file(URL, pixels: Int)

    public static func == (a: Self, b: Self) -> Bool {
        switch (a, b) {
        case (.none, .none): true
        case let (.image(x), .image(y)): x === y
        case let (.file(u, p), .file(v, q)): u == v && p == q
        default: false
        }
    }
}

public enum ThumbLoadState: Sendable, Equatable { case loading, ready, missing }
public enum ThumbDensity: Sendable, Equatable, CaseIterable {
    case imageOnly, standard, detailed

    /// Reihenfolge der Taste J: Nur Bild → Standard → Ausführlich → Nur Bild.
    public var next: ThumbDensity {
        switch self {
        case .imageOnly: .standard
        case .standard: .detailed
        case .detailed: .imageOnly
        }
    }

    public var title: String {
        switch self {
        case .imageOnly: L("Nur Bild")
        case .standard: L("Standard")
        case .detailed: L("Ausführlich")
        }
    }
}

/// Statussymbole oben rechts.
public struct ThumbFlags: OptionSet, Sendable, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let inCollection = ThumbFlags(rawValue: 1)   // Lesezeichen
    public static let developed    = ThumbFlags(rawValue: 2)   // Zahnrad
    public static let imported     = ThumbFlags(rawValue: 4)   // Haken
}

/// Reines Wertmodell einer Rasterzelle – unabhängig vom BrowserModel.
public struct ThumbCellModel: Equatable, Sendable {
    public var id: String
    public var title: String
    public var image: ThumbImageSource = .none
    public var load: ThumbLoadState = .ready
    /// 0…5; −1 = abgelehnt.
    public var rating: Int = 0
    /// Deutscher Etikett-Name („Rot“ …) oder nil.
    public var label: String?
    public var tier: CurationTier?
    /// Quelle (z. B. „Handyfoto“), rechts neben der Stufe.
    public var source: String?
    public var flags: ThumbFlags = []
    /// Anzahl der Fotos in einem Motiv-Stapel (> 1 = Stapel).
    public var stackCount: Int = 1
    /// Tooltip des Stapel-Abzeichens; ohne Angabe der Text für ähnliche Fotos.
    public var stackHelp: String?
    /// Zeilen bei „Ausführlich“: Uhrzeit hinter dem Namen, darunter Belichtung.
    public var timeText: String?
    public var exifText: String?
    public var density: ThumbDensity = .standard

    public init(id: String, title: String, image: ThumbImageSource = .none, load: ThumbLoadState = .ready,
                rating: Int = 0, label: String? = nil, tier: CurationTier? = nil, source: String? = nil,
                flags: ThumbFlags = [], stackCount: Int = 1, timeText: String? = nil, exifText: String? = nil,
                density: ThumbDensity = .standard) {
        self.id = id; self.title = title; self.image = image; self.load = load; self.rating = rating
        self.label = label; self.tier = tier; self.source = source; self.flags = flags
        self.stackCount = stackCount; self.timeText = timeText; self.exifText = exifText; self.density = density
    }

    public var isRejected: Bool { rating < 0 }
}

/// Interaktionszustand (vom Raster geliefert, nicht Teil der Daten).
public struct ThumbCellState: OptionSet, Sendable, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let hovered    = ThumbCellState(rawValue: 1)
    public static let focused    = ThumbCellState(rawValue: 2)
    public static let selected   = ThumbCellState(rawValue: 4)
    public static let dropTarget = ThumbCellState(rawValue: 8)
    /// Info-Popover der Zelle ist offen (ⓘ bleibt sichtbar).
    public static let infoOpen   = ThumbCellState(rawValue: 16)
}

// MARK: - Zelle

public struct ThumbCell: View, Equatable {
    public let model: ThumbCellModel
    public let state: ThumbCellState
    /// Optional: macht das ⓘ beim Hover zum Knopf (sonst nur Symbol).
    public var onInfo: (() -> Void)?
    /// Optional: macht den Stapel-Zähler zum Knopf (Stapel auf-/zuklappen).
    public var onToggleStack: (() -> Void)?

    public init(model: ThumbCellModel, state: ThumbCellState = [],
                onInfo: (() -> Void)? = nil, onToggleStack: (() -> Void)? = nil) {
        self.model = model
        self.state = state
        self.onInfo = onInfo
        self.onToggleStack = onToggleStack
    }

    /// Erhöhter Kontrast: kräftigere Rahmen und Fokusring.
    @Environment(\.colorSchemeContrast) private var contrast

    public static func == (a: Self, b: Self) -> Bool { a.model == b.model && a.state == b.state }

    private var lineWidth: CGFloat { contrast == .increased ? 3 : 2 }

    /// Zellhöhe zur Breite (Bild 4:3, Innenabstand 8; „Ausführlich“ mit zwei Textzeilen).
    public static func height(forWidth w: CGFloat, density: ThumbDensity) -> CGFloat {
        let pad = density == .imageOnly ? 0 : DK.Space.s
        let img = (w - 2 * pad) * 3 / 4
        return img + 2 * pad + (density == .detailed ? 36 : 0)
    }

    private var isSel: Bool { state.contains(.selected) }
    private var isFocus: Bool { state.contains(.focused) }
    private var isHover: Bool { state.contains(.hovered) }
    private var isDrop: Bool { state.contains(.dropTarget) }
    private var pad: CGFloat { model.density == .imageOnly ? 0 : DK.Space.s }

    private var fill: Color {
        if isDrop { return DK.State.dropTarget }
        if isHover && !isSel { return DK.Surface.hover }
        return DK.Surface.raised
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: DK.Radius.control).fill(fill)
            if isSel { RoundedRectangle(cornerRadius: DK.Radius.control).fill(DK.State.selectedFill) }
            VStack(alignment: .leading, spacing: DK.Space.xs) {
                photoBox
                if model.density == .detailed { detailLines }
            }
            .padding(pad)
            DKLabelStripe(label: model.label)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: DK.Radius.control, bottomLeadingRadius: DK.Radius.control))
        }
        .overlay { frame }
        .contentShape(RoundedRectangle(cornerRadius: DK.Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isSel ? "ausgewählt" : "nicht ausgewählt")
        .accessibilityAddTraits(isSel ? [.isSelected, .isButton] : .isButton)
        .accessibilityActions {
            if let onInfo { Button("Bildinformationen") { onInfo() } }
            if let onToggleStack, model.stackCount > 1 {
                Button("Stapel auf- oder zuklappen") { onToggleStack() }
            }
        }
    }

    // Rahmen laut Matrix
    @ViewBuilder private var frame: some View {
        let r = DK.Radius.control
        if isDrop {
            RoundedRectangle(cornerRadius: r).strokeBorder(DK.State.accent, style: StrokeStyle(lineWidth: lineWidth, dash: [5, 3]))
        } else if isSel && isFocus {
            RoundedRectangle(cornerRadius: r).strokeBorder(DK.State.accent, lineWidth: lineWidth)
            RoundedRectangle(cornerRadius: r).strokeBorder(DK.Text.onPhoto, lineWidth: 1).padding(2)
        } else if isSel {
            RoundedRectangle(cornerRadius: r).strokeBorder(DK.State.accent, lineWidth: lineWidth)
        } else if isFocus {
            RoundedRectangle(cornerRadius: r).strokeBorder(DK.State.focusRing, lineWidth: lineWidth)
        }
    }

    // MARK: Bildbox
    private var photoBox: some View {
        Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay { imageContent }
            .clipShape(RoundedRectangle(cornerRadius: DK.Radius.thumb))
            .overlay { overlays }
    }

    @ViewBuilder private var imageContent: some View {
        switch model.load {
        case .missing:
            ZStack {
                DK.Surface.sunken
                VStack(spacing: DK.Space.xs) {
                    Image(systemName: "exclamationmark.triangle")
                    Text("Datei nicht gefunden").lineLimit(1)
                }
                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
        case .loading:
            ZStack {
                DK.Surface.sunken
                Text(model.title).font(DK.Font.micro).foregroundStyle(DK.Text.tertiary)
                    .lineLimit(1).padding(.horizontal, DK.Space.xs)
            }
        case .ready:
            Group {
                switch model.image {
                case .none: DK.Surface.sunken
                case .image(let cg): Image(decorative: cg, scale: 1).resizable().aspectRatio(contentMode: .fit)
                case let .file(url, px): ThumbnailImage(url: url, size: px)
                }
            }
            .opacity(model.isRejected ? DK.State.rejectedDim : 1)
        }
    }

    @ViewBuilder private var overlays: some View {
        if model.density != .imageOnly {
            ZStack {
                // Unten: Scrim + Sterne links, Stufe/Quelle rechts
                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .center, spacing: DK.Space.xs) {
                        if model.isRejected {
                            Image(systemName: "nosign").foregroundStyle(DK.Feedback.error)
                        } else if model.rating > 0 || isHover {
                            ratingStars
                        }
                        Spacer(minLength: 0)
                        if let tier = model.tier { DKTierBadge(tier: tier, style: .symbol) }
                        if let s = model.source { Text(s).lineLimit(1).foregroundStyle(DK.Text.onPhoto) }
                    }
                    .font(DK.Font.micro)
                    .padding(.horizontal, DK.Space.xs).padding(.vertical, 3)
                    .background(DK.State.scrim)
                }
                // Oben
                VStack {
                    HStack(alignment: .top) {
                        if model.stackCount > 1 { stackBadge }
                        Spacer(minLength: 0)
                        HStack(spacing: 2) {
                            if model.flags.contains(.inCollection) { statusIcon("bookmark.fill") }
                            if model.flags.contains(.developed) { statusIcon("gearshape.fill") }
                            if model.flags.contains(.imported) { statusIcon("checkmark.circle.fill") }
                        }
                    }
                    .padding(DK.Space.xs)
                    Spacer(minLength: 0)
                }
                if isHover || state.contains(.infoOpen) {
                    VStack {
                        infoGlyph
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder private var infoGlyph: some View {
        let glyph = Image(systemName: "info.circle").font(DK.Font.micro).foregroundStyle(DK.Text.onPhoto)
            .padding(3).background(DK.State.scrimStrong, in: .circle).padding(.top, DK.Space.xs)
        if let onInfo {
            Button(action: onInfo) { glyph }
                .buttonStyle(.plain)
                .help(Tip.Grid.info)
                .accessibilityLabel("Bildinformationen")
        } else {
            glyph
        }
    }

    @ViewBuilder private var stackBadge: some View {
        let badge = Label("\(model.stackCount)", systemImage: "square.on.square")
            .font(DK.Font.micro).foregroundStyle(DK.Text.onPhoto)
            .padding(.horizontal, DK.Space.xs).background(DK.State.scrimStrong, in: .capsule)
        if let onToggleStack {
            Button(action: onToggleStack) { badge }
                .buttonStyle(.plain)
                .help(model.stackHelp ?? L("Stapel mit \(model.stackCount - 1) weiteren ähnlichen Fotos auf- oder zuklappen"))
        } else {
            badge
        }
    }

    private func statusIcon(_ name: String) -> some View {
        Image(systemName: name).font(DK.Font.micro).foregroundStyle(DK.Text.onPhoto)
            .frame(width: 14, height: 14).shadow(color: DK.State.scrimStrong, radius: 1)
    }

    private var ratingStars: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: i < model.rating ? "star.fill" : "star")
                    .foregroundStyle(i < model.rating ? DK.Rating.star : DK.Rating.starEmpty)
            }
        }
        .imageScale(.small)
    }

    private var detailLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text([model.title, model.timeText].compactMap { $0 }.joined(separator: " · "))
                .font(DK.Font.micro).foregroundStyle(DK.Text.primary).lineLimit(1)
            Text(model.exifText ?? " ").font(DK.Font.micro).foregroundStyle(DK.Text.secondary).lineLimit(1)
        }
        .padding(.leading, DK.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessibilityText: String {
        var p = [model.title]
        if model.isRejected { p.append(L("abgelehnt")) }
        else if model.rating > 0 { p.append("\(model.rating) \(model.rating == 1 ? L("Stern") : L("Sterne"))") }
        if let l = model.label { p.append(L("Etikett \(Rating.title(ofLabel: l))")) }
        if let t = model.tier { p.append(t.title) }
        if let s = model.source { p.append(s) }
        if model.stackCount > 1 { p.append(L("Stapel mit \(model.stackCount) Fotos")) }
        if model.flags.contains(.inCollection) { p.append(L("in Sammlung")) }
        if model.flags.contains(.developed) { p.append(L("entwickelt")) }
        if model.flags.contains(.imported) { p.append(L("importiert")) }
        switch model.load {
        case .missing: p.append(L("Datei nicht gefunden"))
        case .loading: p.append(L("lädt"))
        case .ready: break
        }
        return p.joined(separator: ", ")
    }
}

// MARK: - Preview

private struct ThumbCellPreview: View {
    private func cg(_ hue: Double) -> CGImage? {
        let ns = NSImage(size: NSSize(width: 160, height: 120), flipped: false) { r in
            NSColor(hue: hue, saturation: 0.5, brightness: 0.7, alpha: 1).setFill(); r.fill(); return true
        }
        return ns.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    private func m(_ t: String, _ hue: Double, _ f: (inout ThumbCellModel) -> Void = { _ in }) -> ThumbCellModel {
        var x = ThumbCellModel(id: t, title: t, image: cg(hue).map { .image($0) } ?? .none, rating: 3)
        f(&x); return x
    }
    var body: some View {
        let items: [(ThumbCellModel, ThumbCellState)] = [
            (m("Normal", 0.1), []),
            (m("Hover", 0.2), .hovered),
            (m("Fokus", 0.3), .focused),
            (m("Ausgewählt", 0.4), .selected),
            (m("Auswahl+Fokus", 0.5), [.selected, .focused]),
            (m("Drop-Ziel", 0.6), .dropTarget),
            (m("Abgelehnt", 0.7) { $0.rating = -1 }, []),
            (m("Stufe+Etikett", 0.8) { $0.tier = .mustHave; $0.label = "Grün"; $0.source = "Handy"; $0.rating = 4 }, []),
            (m("Stapel", 0.9) { $0.stackCount = 7; $0.flags = [.inCollection, .developed, .imported] }, []),
            (m("Lädt", 0.1) { $0.load = .loading; $0.image = .none }, []),
            (m("Fehlt", 0.1) { $0.load = .missing; $0.image = .none }, []),
            (m("Ausführlich", 0.2) { $0.density = .detailed; $0.timeText = "14:03"; $0.exifText = "f/2,8 · 1/250 · ISO 100" }, []),
            (m("Nur Bild", 0.3) { $0.density = .imageOnly; $0.label = "Rot" }, .selected),
        ]
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(160), spacing: 16), count: 4), spacing: 16) {
            ForEach(items.indices, id: \.self) { i in
                ThumbCell(model: items[i].0, state: items[i].1)
                    .frame(width: 160, height: ThumbCell.height(forWidth: 160, density: items[i].0.density))
            }
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { ThumbCellPreview().preferredColorScheme(.dark) }
#Preview("Hell") { ThumbCellPreview().preferredColorScheme(.light) }
