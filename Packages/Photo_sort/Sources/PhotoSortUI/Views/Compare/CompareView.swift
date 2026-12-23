import AppKit
import PhotoSortCore
import SwiftUI

/// Vergleich 2-up (Taste C): links fixiertes Bild, rechts Kandidat, Filmstreifen unten, HUD schwebend.
/// Alle Daten kommen über Parameter. Die Tastatur (←/→, ⏎, ⌥⏎, Z, Sterne) bearbeitet ausschließlich der `KeyRouter`
/// der Wurzel-View; diese View hat keine eigenen Tastenbelegungen, die Knöpfe nennen das Kürzel nur im Tooltip.
public struct CompareView: View {
    public var pinned: CompareItem
    public var candidate: CompareItem
    @Binding public var activeSide: CompareSide
    public var zoom: CompareZoomState
    /// Alle Fotos für den Filmstreifen (leer = ohne Streifen).
    public var filmstrip: [CompareItem]
    public var showsFilmstrip: Bool
    /// ⌥⏎ nur im Fotobuch-Kontext anbieten.
    public var onSwapTiers: (() -> Void)?
    /// ⏎: Kandidat wird neues fixiertes Bild.
    public var onPromoteCandidate: () -> Void
    /// Bewertung (0…5, -1) für die Seite, die gerade aktiv ist.
    public var onRate: (CompareSide, Int) -> Void
    /// ←/→: nur der Kandidat blättert (`-1`/`+1`).
    public var onStep: (Int) -> Void
    /// Klick im Filmstreifen: Kandidat wählen.
    public var onSelectCandidate: (CompareItem.ID) -> Void
    /// Kürzel für die Tooltips der Knöpfe.
    public var shortcuts: ShortcutSettings

    public init(pinned: CompareItem, candidate: CompareItem, activeSide: Binding<CompareSide>,
                zoom: CompareZoomState, filmstrip: [CompareItem] = [], showsFilmstrip: Bool = true,
                onSwapTiers: (() -> Void)? = nil,
                onPromoteCandidate: @escaping () -> Void,
                onRate: @escaping (CompareSide, Int) -> Void,
                onStep: @escaping (Int) -> Void = { _ in },
                onSelectCandidate: @escaping (CompareItem.ID) -> Void = { _ in },
                shortcuts: ShortcutSettings = ShortcutSettings()) {
        self.pinned = pinned
        self.candidate = candidate
        self._activeSide = activeSide
        self.zoom = zoom
        self.filmstrip = filmstrip
        self.showsFilmstrip = showsFilmstrip
        self.onSwapTiers = onSwapTiers
        self.onPromoteCandidate = onPromoteCandidate
        self.onRate = onRate
        self.onStep = onStep
        self.onSelectCandidate = onSelectCandidate
        self.shortcuts = shortcuts
    }

    private var active: CompareItem { activeSide == .pinned ? pinned : candidate }
    private var stripVisible: Bool { showsFilmstrip && !filmstrip.isEmpty }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ComparePane(side: .pinned, item: pinned, isActive: activeSide == .pinned, zoom: zoom) { activeSide = .pinned }
                Rectangle().fill(DK.Line.strong).frame(width: 1)
                ComparePane(side: .candidate, item: candidate, isActive: activeSide == .candidate, zoom: zoom) { activeSide = .candidate }
            }
            if stripVisible {
                Filmstrip(items: filmstrip, focusedID: candidate.id, pinnedID: pinned.id, onSelect: onSelectCandidate)
            }
        }
        .background(DK.Surface.canvas)
        .compareHUD(bottomInset: (stripVisible ? Filmstrip.height : 0) + DK.Space.l) {
            @Bindable var z = zoom
            CompareHUD(stars: max(active.stars, 0), isFit: zoom.transform(for: activeSide).isFit, isLinked: $z.isLinked,
                       canStep: true, onStep: onStep, onRate: { onRate(activeSide, $0) },
                       onFit: { zoom.fit(side: activeSide) }, onHundred: { zoom.hundredPercent(side: activeSide) },
                       onPromote: onPromoteCandidate, onSwapTiers: onSwapTiers, shortcuts: shortcuts)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vergleich")
    }
}

/// Ein Vergleichsfeld: Feldkopf (28 pt) + zoom-/verschiebbares Bild.
struct ComparePane: View {
    let side: CompareSide
    let item: CompareItem
    let isActive: Bool
    let zoom: CompareZoomState
    let onActivate: () -> Void

    @State private var imageSize = CGSize(width: 3, height: 2)
    @State private var dragStart: CGSize?
    @State private var pinchStart: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let t = zoom.transform(for: side)
                let fitted = Self.fit(imageSize, in: geo.size)
                CompareItemImage(item: item, loadsFullResolution: true) { imageSize = $0 }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(t.scale)
                    .offset(t.offset)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { zoom.hovered(side, at: p) } else { zoom.hovered(side, at: nil) }
                    }
                    .gesture(drag(), including: .all)
                    .simultaneousGesture(pinch(in: geo.size))
                    .gesture(SpatialTapGesture(count: 2).onEnded { v in
                        onActivate()
                        zoom.toggleFitHundred(side: side, anchor: CGPoint(x: v.location.x / max(geo.size.width, 1),
                                                                          y: v.location.y / max(geo.size.height, 1)),
                                              decoupled: Self.optionDown)
                    })
                    .onTapGesture { onActivate() }
                    .onChange(of: GeometryKey(size: geo.size, image: imageSize), initial: true) {
                        let hundred = (imageSize.width / Self.backingScale) / max(fitted.width, 1)
                        zoom.report(side, view: geo.size, fitted: fitted, hundred: hundred)
                    }
            }
            .padding(DK.Space.l)
        }
        .overlay(alignment: .top) {
            // Akzent-Unterstrich unter dem Feldkopf
            Rectangle().fill(isActive ? DK.State.accent : .clear).frame(height: 2).offset(y: 28 - 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(side.spokenRole): \(item.accessibilityDescription)\(isActive ? L(", aktiv") : "")")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: DK.Space.m) {
            Text(side.role)
                .font(DK.Font.micro.weight(.semibold)).tracking(0.6)
                .foregroundStyle(side == .candidate ? DK.State.accent : DK.Text.secondary)
            Text(item.name).font(DK.Font.meta).foregroundStyle(DK.Text.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: DK.Space.s)
            StarsView(stars: item.stars).font(DK.Font.micro)
            if let tier = item.tier { DKTierBadge(tier: tier) }
        }
        .padding(.horizontal, DK.Space.m)
        .frame(height: 28)
        .background(DK.Surface.panel)
        .accessibilityElement(children: .combine)
    }

    private func drag() -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                onActivate()
                let start = dragStart ?? zoom.transform(for: side).offset
                dragStart = start
                zoom.setOffset(CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height),
                               side: side, decoupled: Self.optionDown)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func pinch(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let start = pinchStart ?? zoom.transform(for: side).scale
                pinchStart = start
                zoom.setScale(start * v.magnification, anchor: CGPoint(x: v.startAnchor.x, y: v.startAnchor.y),
                              side: side, decoupled: Self.optionDown)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private struct GeometryKey: Equatable { var size: CGSize; var image: CGSize }

    private static var optionDown: Bool { NSEvent.modifierFlags.contains(.option) }
    private static var backingScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    static func fit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let s = min(box.width / image.width, box.height / image.height)
        return CGSize(width: image.width * s, height: image.height * s)
    }
}

#if DEBUG
private struct ComparePreview: View {
    @State private var side: CompareSide = .candidate
    @State private var zoom = CompareZoomState()
    var body: some View {
        let items = CompareItem.samples(12)
        CompareView(pinned: items[0], candidate: items[1], activeSide: $side, zoom: zoom, filmstrip: items,
                    onSwapTiers: {}, onPromoteCandidate: {}, onRate: { _, _ in })
            .frame(width: 1100, height: 620)
    }
}
#Preview("Vergleich dunkel") { ComparePreview().preferredColorScheme(.dark) }
#endif
