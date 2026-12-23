import SwiftUI

/// Filter-Chip (22 pt) mit Menü. Zustände: inaktiv, aktiv (Akzent-Rand), Hover, Menü offen (vom System).
/// Generisch gehalten: Titel, Aktiv-Zustand, Menüinhalt per `@ViewBuilder`, optional „Zurücksetzen“ (✕ bei aktivem Chip).
public struct FilterChip<MenuContent: View>: View {
    private let title: String
    private let isActive: Bool
    private let reset: (() -> Void)?
    private let menu: MenuContent
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ title: String, isActive: Bool = false, reset: (() -> Void)? = nil,
                @ViewBuilder menu: () -> MenuContent) {
        self.title = title; self.isActive = isActive; self.reset = reset; self.menu = menu()
    }

    public var body: some View {
        HStack(spacing: DK.Space.xs) {
            Menu {
                menu
            } label: {
                HStack(spacing: DK.Space.xs) {
                    Text(title).font(DK.Font.micro).lineLimit(1)
                    Image(systemName: "chevron.down").font(DK.Font.micro.weight(.semibold))
                }
                .foregroundStyle(isActive ? DK.Text.primary : DK.Text.secondary)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel(title)
            .accessibilityValue(isActive ? "aktiv" : "inaktiv")

            if isActive, let reset {
                Button(action: reset) { Image(systemName: "xmark").font(DK.Font.micro.weight(.semibold)) }
                    .buttonStyle(.plain).foregroundStyle(DK.Text.secondary)
                    .help("Filter zurücksetzen")
                    .accessibilityLabel("\(title) zurücksetzen")
            }
        }
        .padding(.horizontal, DK.Space.s)
        .frame(height: DK.Size.chip)
        .background(isActive ? DK.State.selectedFill : (hovering ? DK.Surface.hover : .clear), in: Capsule())
        .overlay(Capsule().strokeBorder(isActive ? DK.State.accent : DK.Line.strong, lineWidth: DK.line(DK.Size.border, contrast)))
        .onHover { hovering = $0 }
        .animation(DK.Motion.fast(reduce: reduceMotion), value: hovering)
        .accessibilityElement(children: .contain)
    }
}

private struct FilterChipPreview: View {
    var body: some View {
        HStack(spacing: DK.Space.s) {
            FilterChip("Etikett") { Button("Rot") {}; Button("Grün") {} }
            FilterChip("★ ≥ 3", isActive: true, reset: {}) { Button("★ ≥ 1") {}; Button("★ ≥ 3") {} }
            FilterChip("RAW", isActive: true) { Button("RAW") {} }
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { FilterChipPreview().preferredColorScheme(.dark) }
#Preview("Hell") { FilterChipPreview().preferredColorScheme(.light) }
