import PhotoSortCore
import SwiftUI

/// Zusammenklappbarer Inspektor-Abschnitt. Der Zustand wird je `id` in `@AppStorage` (`panel.<id>`) gemerkt.
/// „Geändert“-Punkt neben dem Titel; bei Hover (und `modified`) erscheint der Zurücksetzen-Knopf.
public struct DKPanel<Accessory: View, Content: View>: View {
    private let title: String
    private let icon: String
    private let modified: Bool
    private let onReset: (() -> Void)?
    @AppStorage private var expanded: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let accessory: Accessory
    private let content: Content

    public init(_ title: String, icon: String, id: String, expanded: Bool = true,
                modified: Bool = false, reset: (() -> Void)? = nil,
                @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.modified = modified; self.onReset = reset
        _expanded = AppStorage(wrappedValue: expanded, "panel." + id)
        self.accessory = accessory(); self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                VStack(alignment: .leading, spacing: DK.Space.s) { content }
                    .padding(.horizontal, DK.Space.m)
                    .padding(.bottom, DK.Space.m)
                    .transition(.opacity)
            }
            Divider().overlay(DK.Line.separator)
        }
        .onHover { hovering = $0 }
    }

    private var header: some View {
        HStack(spacing: DK.Space.s) {
            Button {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) { expanded.toggle() }
            } label: {
                HStack(spacing: DK.Space.s) {
                    Image(systemName: "chevron.right")
                        .font(DK.Font.micro.weight(.bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: DK.Size.chevron)
                        .foregroundStyle(DK.Text.tertiary)
                    Image(systemName: icon)
                        .font(DK.Font.micro)
                        .frame(width: DK.Size.icon)
                        .foregroundStyle(DK.Text.secondary)
                    Text(title)
                        .font(DK.Font.section)
                        .foregroundStyle(DK.Text.primary)
                        .lineLimit(1)
                    if modified {
                        Circle().fill(DK.State.accent)
                            .frame(width: DK.Size.dot, height: DK.Size.dot)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title + (modified ? L(", geändert") : ""))
            .accessibilityValue(expanded ? "aufgeklappt" : "zugeklappt")
            .accessibilityHint("Zum Auf- oder Zuklappen aktivieren")

            accessory.font(DK.Font.micro).controlSize(.small)

            if let onReset, modified {
                Button(action: onReset) { Image(systemName: "arrow.counterclockwise").font(DK.Font.micro) }
                    .buttonStyle(.plain)
                    .foregroundStyle(DK.Text.secondary)
                    .opacity(hovering ? 1 : 0)
                    .help("Zurücksetzen")
                    .accessibilityLabel("\(title) zurücksetzen")
            }
        }
        .padding(.horizontal, DK.Space.m)
        .frame(minHeight: DK.Size.panelHeader)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Zurücksetzen") { if modified { onReset?() } }
    }
}

public extension DKPanel where Accessory == EmptyView {
    init(_ title: String, icon: String, id: String, expanded: Bool = true,
         modified: Bool = false, reset: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, icon: icon, id: id, expanded: expanded, modified: modified, reset: reset,
                  accessory: { EmptyView() }, content: content)
    }
}

private struct DKPanelPreview: View {
    var body: some View {
        VStack(spacing: 0) {
            DKPanel("Histogramm", icon: "chart.bar", id: "preview.a") { Text("Inhalt").font(DK.Font.body) }
            DKPanel("Entwicklung", icon: "slider.horizontal.3", id: "preview.b", modified: true, reset: {}) {
                Text("Geändert, Zurücksetzen bei Hover").font(DK.Font.body)
            }
            DKPanel("Zugeklappt", icon: "info.circle", id: "preview.c", expanded: false) { Text("verborgen") }
        }
        .frame(width: 300).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKPanelPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKPanelPreview().preferredColorScheme(.light) }
