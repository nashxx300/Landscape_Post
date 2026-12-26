import LandscapeCore
import SwiftUI

// Kompakte Bedienelemente für die Inspektoren:
// zusammenklappbare Sektionen, Icon-Knöpfe, Icon-Schalter und Icon-Auswahl. Erklärungen stehen im Tooltip.

/// Zusammenklappbare Sektion. Der Zustand wird pro `id` gemerkt (auch über Neustarts). In einer Spalte
/// (`DockColumn`) lässt sich das Werkzeug am Kopf verschieben und ausblenden; gesperrt ist dann nur der Inhalt.
struct Panel<Content: View, Accessory: View>: View {
    let title: String
    let icon: String
    var help: String?
    var modified: Bool = false
    var onReset: (() -> Void)?
    /// Steht im Kopf, solange zugeklappt ist (z. B. der aktive Look).
    var summary: String?
    @AppStorage private var expanded: Bool
    @Environment(\.dockSlot) private var slot
    private let accessory: Accessory
    private let content: Content

    init(_ title: String, icon: String, id: String, help: String? = nil, expanded: Bool = true,
         modified: Bool = false, reset: (() -> Void)? = nil, summary: String? = nil,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.help = help
        self.modified = modified; self.onReset = reset; self.summary = summary
        _expanded = AppStorage(wrappedValue: expanded, "panel." + id)
        self.accessory = accessory(); self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 10)
                    .foregroundStyle(.tertiary)
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if modified {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                        .tip(tr("Angepasst"))
                }
                if !expanded, let summary {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                accessory
                    .font(.system(size: 11))
                    .controlSize(.small)
                    .disabled(locked)
                if let onReset {
                    IconButton("arrow.counterclockwise", tr("Zurücksetzen"), action: onReset)
                        .font(.system(size: 11))
                        .controlSize(.small)
                        .disabled(locked || !modified)
                        .opacity(modified ? 1 : 0.25)
                }
                if let help {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .tip(help)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }
            .toolHeader()
            .opacity(locked ? 0.4 : 1)
            if expanded {
                VStack(alignment: .leading, spacing: 4) { content }
                    .padding(.bottom, 8)
                    .transition(.opacity)
                    .locked(locked)
                    // Gesperrte Knöpfe zeigen unter macOS keinen Tooltip: darüber steht, warum gesperrt ist.
                    .overlay {
                        if locked, let slot {
                            Color.clear.contentShape(Rectangle())
                                .tip(tr("\(title) gesperrt\n\(slot.tool.definition.availability.lockedHint)"))
                        }
                    }
                    .environment(\.dockSlot, nil)
            }
            Divider().opacity(locked ? 0.4 : 1)
        }
    }

    private var locked: Bool { slot?.locked ?? false }
}

extension Panel where Accessory == EmptyView {
    init(_ title: String, icon: String, id: String, help: String? = nil, expanded: Bool = true,
         modified: Bool = false, reset: (() -> Void)? = nil, summary: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title, icon: icon, id: id, help: help, expanded: expanded, modified: modified, reset: reset, summary: summary, accessory: { EmptyView() }, content: content)
    }
}

/// Name eines Symbolknopfs für VoiceOver aus seinem Tooltip: die erste Zeile ohne Zusätze („ · …“) und Tastenkürzel.
func accessibilityName(_ help: String) -> String {
    var s = help.split(separator: "\n").first.map(String.init) ?? help
    if let r = s.range(of: " · ") { s = String(s[..<r.lowerBound]) }
    if s.hasSuffix(")"), let open = s.range(of: " (", options: .backwards) {
        let inner = s[open.upperBound...].dropLast()
        // Nur Kürzel entfernen, keine Erklärungen in Klammern.
        if inner.count <= 3 || inner.contains(where: { "⌘⌥⇧⌃".contains($0) }) { s = String(s[..<open.lowerBound]) }
    }
    return s
}

/// Knopf nur mit Symbol; der Text steht im Tooltip.
struct IconButton: View {
    let symbol: String
    let help: String
    var role: ButtonRole?
    let action: () -> Void

    init(_ symbol: String, _ help: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.role = role; self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 24, height: 20)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tip(help)
        .accessibilityLabel(accessibilityName(help))
    }
}

/// Ein-/Aus-Schalter als Symbol; eingeschaltet in der Akzentfarbe.
struct IconToggle: View {
    let symbol: String
    let help: String
    @Binding var isOn: Bool
    var onChange: (() -> Void)?

    init(_ symbol: String, _ help: String, isOn: Binding<Bool>, onChange: (() -> Void)? = nil) {
        self.symbol = symbol; self.help = help; self._isOn = isOn; self.onChange = onChange
    }

    var body: some View {
        Button {
            onChange?()
            isOn.toggle()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 24, height: 20)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(RoundedRectangle(cornerRadius: 4).fill(isOn ? Color.accentColor : Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tip(help)
        .accessibilityLabel(accessibilityName(help))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Auswahl als Reihe von Symbolen (statt eines Segment-Pickers mit Text).
struct IconPicker<T: Hashable>: View {
    @Binding var selection: T
    let items: [(value: T, symbol: String, help: String)]
    var onChange: (() -> Void)?

    var body: some View {
        HStack(spacing: 1) {
            ForEach(items.indices, id: \.self) { k in
                let it = items[k]
                let on = it.value == selection
                Button {
                    guard !on else { return }
                    onChange?()
                    selection = it.value
                } label: {
                    Image(systemName: it.symbol)
                        .font(.system(size: 12))
                        .frame(width: 28, height: 20)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 4).fill(on ? Color.accentColor : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tip(it.help)
                .accessibilityLabel(accessibilityName(it.help))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(1)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
    }
}

/// Zeile mit Symbol statt Beschriftung, z. B. Füllmethode oder Format; die Beschriftung steht im Tooltip.
struct IconRow<Content: View>: View {
    let symbol: String
    let help: String
    let content: Content

    init(_ symbol: String, _ help: String, @ViewBuilder content: () -> Content) {
        self.symbol = symbol; self.help = help; self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            content
            Spacer(minLength: 0)
        }
        .tip(SettingHelp.tooltip(help))
        .font(.system(size: 11.5))
        .controlSize(.small)
        .frame(minHeight: 22)
    }
}

/// Kompaktes Auswahlmenü ohne Beschriftung.
struct CompactMenu<T: Hashable, Label: View>: View {
    @Binding var selection: T
    let values: [T]
    let label: (T) -> Label

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(values, id: \.self) { label($0).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .fixedSize()
    }
}

/// Hinweistext, sparsam: klein und gedämpft.
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
