import PhotoSortCore
import AppKit
import SwiftUI

/// Aufklapp-Pfeil am Zeilenanfang (Ordnerbäume, Projekt-Gruppen).
public enum DKSidebarChevron {
    /// Kein Pfeil, kein Platz.
    case none
    /// Kein Pfeil, aber der Platz bleibt frei (Blatt in einem Baum).
    case spacer
    case button(isExpanded: Bool, action: () -> Void)
}

/// Zustand des Inline-Umbenennens einer Zeile (Textfeld statt Titel).
/// ⏎ = `commit`, Esc = `cancel`, Fokusverlust = `focusLost` (wie im Finder: übernehmen, sofern gültig).
public struct DKSidebarRenaming {
    public var text: Binding<String>
    /// Hinweis zu einem ungültigen/doppelten Namen (rot, direkt unter der Zeile).
    public var issue: String?
    public var commit: () -> Void
    public var cancel: () -> Void
    public var focusLost: () -> Void

    public init(text: Binding<String>, issue: String? = nil,
                commit: @escaping () -> Void, cancel: @escaping () -> Void, focusLost: @escaping () -> Void) {
        self.text = text; self.issue = issue
        self.commit = commit; self.cancel = cancel; self.focusLost = focusLost
    }
}

/// Zeile der Seitenleiste (26 pt, Einzug 14 pt je Ebene).
/// Zustände: normal, Hover, ausgewählt, Drop-Ziel, Umbenennen (Inline-Textfeld, wenn `renaming` gesetzt ist).
/// `onOpenInNewTab` ist der Doppelklick auf die Zeile (ohne Pfeil) und eine VoiceOver-Aktion.
/// `onBeginRename` ist die VoiceOver-Aktion „Umbenennen“; nur ohne `onOpenInNewTab` auch der Doppelklick auf den Namen.
public struct DKSidebarRow<Accessory: View>: View {
    private let icon: String?
    private let title: String
    private let count: Int?
    private let level: Int
    private let isSelected: Bool
    private let isDropTarget: Bool
    private let renaming: DKSidebarRenaming?
    private let onBeginRename: (() -> Void)?
    private let onOpenInNewTab: (() -> Void)?
    private let action: (() -> Void)?
    private let accessory: Accessory
    private let chevron: DKSidebarChevron
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var renameFocus: Bool

    public init(icon: String? = nil, title: String, count: Int? = nil, level: Int = 0,
                isSelected: Bool = false, isDropTarget: Bool = false,
                renaming: DKSidebarRenaming? = nil, onBeginRename: (() -> Void)? = nil,
                onOpenInNewTab: (() -> Void)? = nil, chevron: DKSidebarChevron = .none,
                action: (() -> Void)? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.chevron = chevron
        self.icon = icon; self.title = title; self.count = count; self.level = level
        self.isSelected = isSelected; self.isDropTarget = isDropTarget
        self.renaming = renaming; self.onBeginRename = onBeginRename
        self.onOpenInNewTab = onOpenInNewTab
        self.action = action; self.accessory = accessory()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rowContent
            if let issue = renaming?.issue {
                Text(issue).font(DK.Font.micro).foregroundStyle(DK.Feedback.error)
                    .padding(.leading, DK.Space.s + CGFloat(level) * DK.Size.sidebarIndent + DK.Size.icon)
                    .padding(.bottom, DK.Space.xs)
                    .accessibilityLabel("Fehler: \(issue)")
            }
        }
    }

    @ViewBuilder
    private var titleView: some View {
        if let renaming {
            TextField("Name", text: renaming.text)
                .textFieldStyle(.plain).font(DK.Font.body)
                .focused($renameFocus)
                .onSubmit { renaming.commit() }
                .onExitCommand { renaming.cancel() }
                .onChange(of: renameFocus) { old, new in
                    if old && !new { renaming.focusLost() }
                }
                .onAppear {
                    renameFocus = true
                    // Namen vorauswählen, sobald das Feld den Fokus hat.
                    DispatchQueue.main.async { NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil) }
                }
                .accessibilityLabel("Neuer Name für \(title)")
                .help(renaming.issue ?? L("Return übernimmt, Esc bricht ab"))
        } else {
            let label = Text(title).font(DK.Font.body).foregroundStyle(DK.Text.primary).lineLimit(1)
            if onOpenInNewTab == nil {
                label.simultaneousGesture(TapGesture(count: 2).onEnded { onBeginRename?() })
            } else {
                label
            }
        }
    }

    private var renameBorder: Color { renaming?.issue == nil ? DK.State.accent : DK.Feedback.error }

    private var axLabel: String {
        if renaming != nil { return "" }
        return title + (count.map { L(", \($0) Fotos") } ?? "")
    }

    private var rowContent: some View {
        HStack(spacing: DK.Space.s) {
            switch chevron {
            case .none: EmptyView()
            case .spacer: Color.clear.frame(width: DK.Size.icon)
            case .button(let isExpanded, let toggle):
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(DK.Font.micro.weight(.bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: DK.Size.icon, height: DK.Size.sidebarRow)
                        .foregroundStyle(DK.Text.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Zuklappen" : "Aufklappen")
                .accessibilityLabel(isExpanded ? "Zuklappen" : "Aufklappen")
            }
            if let icon {
                Image(systemName: icon).font(DK.Font.body)
                    .frame(width: DK.Size.icon)
                    .foregroundStyle(isSelected ? DK.State.accent : DK.Text.secondary)
            }
            titleView
            Spacer(minLength: 0)
            accessory.font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            if let count {
                Text("\(count)").font(DK.Font.micro).foregroundStyle(DK.Text.tertiary)
            }
        }
        .padding(.leading, DK.Space.s + CGFloat(level) * DK.Size.sidebarIndent)
        .padding(.trailing, DK.Space.s)
        .frame(minHeight: DK.Size.sidebarRow)
        .background(fill, in: RoundedRectangle(cornerRadius: DK.Radius.control))
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: DK.Radius.control)
                    .strokeBorder(DK.State.accent, style: StrokeStyle(lineWidth: DK.Size.borderThick, dash: DK.Dash.drop))
            }
            if renaming != nil {
                RoundedRectangle(cornerRadius: DK.Radius.control)
                    .strokeBorder(renameBorder, lineWidth: DK.Size.borderThick)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(DK.Motion.fast(reduce: reduceMotion), value: hovering)
        .dkClick(action, double: onOpenInNewTab)
        .accessibilityElement(children: renaming == nil ? .ignore : .contain)
        .accessibilityLabel(axLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(isDropTarget ? "Ablageziel" : "")
        .accessibilityAction { action?() }
        .accessibilityActions {
            if case .button(let isExpanded, let toggle) = chevron {
                Button(isExpanded ? "Zuklappen" : "Aufklappen") { toggle() }
            }
            if let onOpenInNewTab, renaming == nil {
                Button("In neuem Tab öffnen") { onOpenInNewTab() }
            }
            if let onBeginRename, renaming == nil {
                Button("Umbenennen") { onBeginRename() }
            }
        }
    }

    private var fill: Color {
        if isDropTarget { return DK.State.dropTarget }
        if isSelected { return DK.State.selectedFill }
        return hovering ? DK.Surface.hover : .clear
    }
}

extension View {
    /// Klick und Doppelklick ohne Wartezeit: Der erste Klick wirkt sofort, der zweite löst `double` aus. (Mit
    /// `TapGesture(count: 2)` wartet SwiftUI bei jedem einfachen Klick erst das Doppelklick-Intervall ab.)
    func dkClick(_ single: (() -> Void)?, double: (() -> Void)?) -> some View {
        onTapGesture {
            let clicks = NSApp.currentEvent.flatMap { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0.clickCount : nil } ?? 1
            if let double, clicks > 1 {
                if clicks == 2 { double() }
            } else {
                single?()
            }
        }
    }
}

public extension DKSidebarRow where Accessory == EmptyView {
    init(icon: String? = nil, title: String, count: Int? = nil, level: Int = 0,
         isSelected: Bool = false, isDropTarget: Bool = false,
         renaming: DKSidebarRenaming? = nil, onBeginRename: (() -> Void)? = nil,
         onOpenInNewTab: (() -> Void)? = nil, chevron: DKSidebarChevron = .none, action: (() -> Void)? = nil) {
        self.init(icon: icon, title: title, count: count, level: level, isSelected: isSelected,
                  isDropTarget: isDropTarget, renaming: renaming, onBeginRename: onBeginRename,
                  onOpenInNewTab: onOpenInNewTab, chevron: chevron, action: action, accessory: { EmptyView() })
    }
}

private struct DKSidebarRowPreview: View {
    @State private var name = "Umbenennen"
    var body: some View {
        VStack(spacing: DK.Space.xs) {
            DKSidebarRow(icon: "folder", title: "Normal", count: 120)
            DKSidebarRow(icon: "folder", title: "Ausgewählt", count: 42, isSelected: true)
            DKSidebarRow(icon: "folder", title: "Drop-Ziel", count: 7, isDropTarget: true)
            DKSidebarRow(icon: "folder", title: "Unterordner", count: 3, level: 1)
            DKSidebarRow(icon: "star", title: "Mit Zubehör") { Image(systemName: "bookmark") }
            DKSidebarRow(icon: "folder", title: "Alt",
                         renaming: DKSidebarRenaming(text: $name, commit: {}, cancel: {}, focusLost: {}))
            DKSidebarRow(icon: "folder", title: "Alt",
                         renaming: DKSidebarRenaming(text: $name, issue: "Ein Eintrag mit diesem Namen existiert bereits.",
                                                     commit: {}, cancel: {}, focusLost: {}))
        }
        .padding(DK.Space.s).frame(width: 240).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKSidebarRowPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKSidebarRowPreview().preferredColorScheme(.light) }
