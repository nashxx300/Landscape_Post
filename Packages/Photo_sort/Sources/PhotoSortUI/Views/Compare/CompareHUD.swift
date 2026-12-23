import PhotoSortCore
import SwiftUI

/// Schwebende Glass-Kapsel: ‹ › · Sterne · Einpassen / 100 % · Sync. Bei „Transparenz reduzieren“ opake Fläche.
public struct CompareHUD: View {
    public var stars: Int
    public var isFit: Bool
    @Binding public var isLinked: Bool
    public var canStep: Bool
    public var onStep: (Int) -> Void
    public var onRate: (Int) -> Void
    public var onFit: () -> Void
    public var onHundred: () -> Void
    /// ⏎: Kandidat fixieren (nur Vergleich).
    public var onPromote: (() -> Void)?
    /// ⌥⏎: Stufen tauschen (nur in einer Fotobuch-Sammlung, sonst `nil`).
    public var onSwapTiers: (() -> Void)?
    /// Für die Kürzel in den Tooltips; die Tasten selbst bearbeitet ausschließlich der KeyRouter.
    public var shortcuts: ShortcutSettings

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(stars: Int, isFit: Bool, isLinked: Binding<Bool>, canStep: Bool = true,
                onStep: @escaping (Int) -> Void, onRate: @escaping (Int) -> Void,
                onFit: @escaping () -> Void, onHundred: @escaping () -> Void,
                onPromote: (() -> Void)? = nil, onSwapTiers: (() -> Void)? = nil,
                shortcuts: ShortcutSettings = ShortcutSettings()) {
        self.stars = stars
        self.isFit = isFit
        self._isLinked = isLinked
        self.canStep = canStep
        self.onStep = onStep
        self.onRate = onRate
        self.onFit = onFit
        self.onHundred = onHundred
        self.onPromote = onPromote
        self.onSwapTiers = onSwapTiers
        self.shortcuts = shortcuts
    }

    public var body: some View {
        // Texte nie abschneiden („Fixie…“): Reicht die Breite nicht, bleiben nur die Symbole.
        ViewThatFits(in: .horizontal) {
            bar.labelStyle(.titleAndIcon).fixedSize()
            bar.labelStyle(.iconOnly).fixedSize()
        }
    }

    private var bar: some View {
        HStack(spacing: DK.Space.xs) {
            button("chevron.left", L("Voriger Kandidat")) { onStep(-1) }.disabled(!canStep)
                .help(Tip.Compare.previous, action: .previousPhoto, settings: shortcuts)
            button("chevron.right", L("Nächster Kandidat")) { onStep(1) }.disabled(!canStep)
                .help(Tip.Compare.next, action: .nextPhoto, settings: shortcuts)
            divider
            ForEach(1...5, id: \.self) { n in
                Button { onRate(stars == n ? 0 : n) } label: {
                    Image(systemName: n <= stars ? "star.fill" : "star")
                        .foregroundStyle(n <= stars ? DK.Rating.star : DK.Rating.starEmpty)
                        .frame(width: 20, height: 28)
                }
                .buttonStyle(.plain)
                .help(Tip.Compare.stars(n), action: Self.starAction(n), settings: shortcuts)
                .accessibilityLabel("\(n) \(n == 1 ? L("Stern") : L("Sterne")) vergeben")
                .accessibilityAddTraits(n == stars ? .isSelected : [])
            }
            divider
            toggle(L("Einpassen"), isOn: isFit, action: onFit)
                .help(Tip.Compare.fit, action: .toggleZoom, settings: shortcuts)
            toggle("100 %", isOn: !isFit, action: onHundred)
                .help(Tip.Compare.hundred, action: .toggleZoom, settings: shortcuts)
            divider
            Button { isLinked.toggle() } label: {
                Label("Sync", systemImage: "arrow.left.arrow.right")
                    .font(DK.Font.meta)
                    .padding(.horizontal, DK.Space.s).frame(height: 28)
                    .background(isLinked ? DK.State.tintFill(DK.State.accent) : .clear, in: Capsule())
                    .foregroundStyle(isLinked ? DK.State.accent : DK.Text.primary)
            }
            .buttonStyle(.plain)
            .help(Tip.Compare.sync)
            .accessibilityLabel("Zoom synchronisieren")
            .accessibilityValue(isLinked ? "ein" : "aus")
            .accessibilityAddTraits(.isToggle)
            if onPromote != nil || onSwapTiers != nil { divider }
            if let onPromote {
                textButton(L("Fixieren"), symbol: "pin", action: onPromote)
                    .help(Tip.Compare.promote, action: .promoteCandidate, settings: shortcuts)
            }
            if let onSwapTiers {
                textButton(L("Stufen tauschen"), symbol: "arrow.left.arrow.right.square", action: onSwapTiers)
                    .help(Tip.Compare.swapTiers, action: .swapCompareTiers, settings: shortcuts)
            }
        }
        .foregroundStyle(DK.Text.primary)
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.xs)
        .background { if reduceTransparency { Capsule().fill(DK.Surface.raised) } }
        .modifier(GlassCapsule(opaque: reduceTransparency))
        .overlay(Capsule().strokeBorder(DK.Line.strong, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vergleichssteuerung")
    }

    private var divider: some View {
        Rectangle().fill(DK.Line.strong).frame(width: 1, height: 16).padding(.horizontal, DK.Space.xs)
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func textButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(DK.Font.meta)
                .padding(.horizontal, DK.Space.s).frame(height: 28)
        }
        .buttonStyle(.plain)
    }

    private static func starAction(_ n: Int) -> ShortcutAction {
        [.stars1, .stars2, .stars3, .stars4, .stars5][min(max(n, 1), 5) - 1]
    }

    private func toggle(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(DK.Font.meta)
                .padding(.horizontal, DK.Space.s).frame(height: 28)
                .background(isOn ? DK.State.selectedFill : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "100 %" ? "Zoom 100 Prozent" : "Einpassen")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct GlassCapsule: ViewModifier {
    let opaque: Bool
    func body(content: Content) -> some View {
        if opaque { content } else { content.glassEffect(.regular, in: Capsule()) }
    }
}

/// Blendet das HUD nach 2 s Mausruhe aus. Tastatureingaben blenden es nicht ein.
private struct CompareHUDAutoHide<HUD: View>: ViewModifier {
    let bottomInset: Double
    let idle: Duration
    @ViewBuilder let hud: () -> HUD

    @State private var visible = true
    @State private var tick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                hud()
                    .padding(.bottom, bottomInset)
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible)
                    .animation(DK.Motion.fast(reduce: reduceMotion), value: visible)
            }
            .onContinuousHover { phase in
                if case .active = phase { visible = true; tick += 1 }
            }
            .task(id: tick) {
                try? await Task.sleep(for: idle)
                if !Task.isCancelled { visible = false }
            }
    }
}

public extension View {
    /// Legt das HUD unten mittig über die View und blendet es nach `idle` (2 s) Mausruhe aus.
    func compareHUD<HUD: View>(bottomInset: Double = DK.Space.l, idle: Duration = .seconds(2),
                               @ViewBuilder _ hud: @escaping () -> HUD) -> some View {
        modifier(CompareHUDAutoHide(bottomInset: bottomInset, idle: idle, hud: hud))
    }
}

#if DEBUG
private struct CompareHUDPreview: View {
    @State private var linked = true
    var body: some View {
        DK.Surface.canvas.frame(width: 720, height: 160)
            .compareHUD {
                CompareHUD(stars: 3, isFit: true, isLinked: $linked,
                           onStep: { _ in }, onRate: { _ in }, onFit: {}, onHundred: {})
            }
    }
}
#Preview("HUD dunkel") { CompareHUDPreview().preferredColorScheme(.dark) }
#endif
