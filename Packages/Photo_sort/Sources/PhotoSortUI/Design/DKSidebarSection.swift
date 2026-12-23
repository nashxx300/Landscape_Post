import SwiftUI

/// Abschnitt der Seitenleiste: Kopf in Großbuchstaben, auf-/zuklappbar (`@AppStorage` `sidebar.<id>`),
/// „+“ erscheint nur bei Hover.
public struct DKSidebarSection<Content: View, Trailing: View>: View {
    private let title: String
    private let count: Int?
    private let add: (() -> Void)?
    @AppStorage private var expanded: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let content: Content
    private let trailing: Trailing

    /// `trailing`: eigene Knöpfe (z. B. „+“ und „−“) rechts im Kopf; erscheinen wie `add` nur bei Hover.
    public init(_ title: String, id: String, count: Int? = nil, expanded: Bool = true,
                add: (() -> Void)? = nil,
                @ViewBuilder trailing: () -> Trailing,
                @ViewBuilder content: () -> Content) {
        self.title = title; self.count = count; self.add = add
        _expanded = AppStorage(wrappedValue: expanded, "sidebar." + id)
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DK.Space.xs) {
                Button {
                    withAnimation(DK.Motion.fast(reduce: reduceMotion)) { expanded.toggle() }
                } label: {
                    HStack(spacing: DK.Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(DK.Font.micro.weight(.bold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .frame(width: DK.Size.chevron)
                            .foregroundStyle(DK.Text.tertiary)
                        DKSectionHeader(title, count: count)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(expanded ? "aufgeklappt" : "zugeklappt")
                Spacer(minLength: 0)
                trailing.opacity(hovering ? 1 : 0)
                if let add {
                    Button(action: add) { Image(systemName: "plus").font(DK.Font.micro.weight(.semibold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(DK.Text.secondary)
                        .opacity(hovering ? 1 : 0)
                        .help("Hinzufügen")
                        .accessibilityLabel("\(title): hinzufügen")
                }
            }
            .padding(.horizontal, DK.Space.s)
            .frame(minHeight: DK.Size.sidebarRow)
            if expanded {
                VStack(alignment: .leading, spacing: 0) { content }.transition(.opacity)
            }
        }
        .onHover { hovering = $0 }
    }
}

public extension DKSidebarSection where Trailing == EmptyView {
    init(_ title: String, id: String, count: Int? = nil, expanded: Bool = true,
         add: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, id: id, count: count, expanded: expanded, add: add,
                  trailing: { EmptyView() }, content: content)
    }
}

/// Kleiner Symbolknopf für die Köpfe der Seitenleiste („+“, „−“ …); immer mit Tooltip, gesperrt mit Grund.
public struct DKSidebarIconButton: View {
    private let symbol: String
    private let help: String
    private let disabledReason: String?
    private let tint: Color?
    private let action: () -> Void

    public init(_ symbol: String, help: String, disabledReason: String? = nil, tint: Color? = nil,
                action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.disabledReason = disabledReason; self.tint = tint; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DK.Font.micro.weight(.semibold))
                .frame(width: DK.Size.icon, height: DK.Size.icon)
                .help(disabledReason ?? help)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? DK.Text.secondary)
        .disabled(disabledReason != nil)
        .opacity(disabledReason == nil ? 1 : DK.Opacity.disabled)
        .accessibilityLabel(help)
    }
}

private struct DKSidebarSectionPreview: View {
    var body: some View {
        VStack(alignment: .leading) {
            DKSidebarSection("Sammlungen", id: "preview.sidebar.a", count: 3, add: {}) {
                Text("Zeile").font(DK.Font.body).padding(.horizontal, DK.Space.m)
            }
            DKSidebarSection("Zugeklappt", id: "preview.sidebar.b", expanded: false) { Text("verborgen") }
        }
        .frame(width: 240).padding(DK.Space.s).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKSidebarSectionPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKSidebarSectionPreview().preferredColorScheme(.light) }
