import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

// Tastenbelegung als schwebendes Fenster (Menü Hilfe, ⌘/): liegt über dem Arbeitsfenster, nimmt ihm aber nicht den Fokus –
// man kann nachsehen und gleichzeitig weiterarbeiten. „Anpassen“ legt eigene Tasten fest (`ShortcutStore`).

@MainActor @Observable
final class ShortcutPanel: NSObject, NSWindowDelegate {
    static let shared = ShortcutPanel()

    private(set) var isVisible = false
    var editing = false { didSet { if !editing { cancelRecording() } } }
    /// Befehl, der gerade auf eine Taste wartet.
    private(set) var recording: CommandID?
    /// Gedrückte Taste, die schon ein anderer Befehl hat: wartet auf „Übernehmen“.
    private(set) var pending: Pending?
    /// Warum die letzte Taste nicht ging.
    private(set) var problem: ShortcutProblem?

    struct Pending { var key: KeyShortcut; var pressed: [KeyShortcut]; var owners: [CommandID] }

    var isRecording: Bool { recording != nil }

    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resign: NSObjectProtocol?

    func toggle() { if isVisible { panel?.close() } else { show() } }

    func show(editing e: Bool = false) {
        let p = panel ?? make()
        panel = p
        editing = e
        isVisible = true
        p.orderFront(nil)
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.title = tr("Tastenbelegung")
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true     // nur beim Suchen; sonst behält das Bild die Tasten
        p.hidesOnDeactivate = true          // nicht über anderen Programmen schweben
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.minSize = NSSize(width: 340, height: 320)
        p.delegate = self
        let host = NSHostingView(rootView: ShortcutsView())
        host.sizingOptions = []
        p.contentView = host
        // Erstes Mal: rechts oben neben der Bildmitte, danach dort, wo es zuletzt lag.
        if !p.setFrameUsingName("Tastenbelegung") {
            let screen = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            p.setFrameOrigin(NSPoint(x: screen.maxX - 400 - 40, y: screen.maxY - 600 - 60))
        }
        p.setFrameAutosaveName("Tastenbelegung")
        return p
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated { isVisible = false; editing = false }
    }

    // MARK: Taste festlegen

    func record(_ c: CommandID) {
        cancelRecording()
        guard !c.isFixed else { return }
        recording = c
        // Das Suchfeld gibt den Fokus ab; klickt man wieder hinein, endet die Aufnahme (`ShortcutsView`).
        panel?.makeFirstResponder(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
            let isKey = e.type == .keyDown
            MainActor.assumeIsolated {
                let me = ShortcutPanel.shared
                // Alle Tasten gehören jetzt der Aufnahme, auch ⌘-Kürzel der Menüleiste.
                if isKey {
                    me.pressed(e)
                } else if e.window !== me.panel {
                    // Klick ins Bild oder in ein anderes Fenster: Man arbeitet weiter, die nächste Taste gilt wieder dort.
                    me.cancelRecording()
                }
            }
            return isKey ? nil : e
        }
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ShortcutPanel.shared.cancelRecording() }
        }
    }

    func cancelRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        recording = nil
        pending = nil
        problem = nil
    }

    private func pressed(_ e: NSEvent) {
        guard let c = recording, !e.isARepeat else { return }
        let plain = e.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        if e.keyCode == 53, plain { cancelRecording(); return }                     // Esc
        if pending != nil, plain, e.keyCode == 36 || e.keyCode == 76 { confirm(); return }   // ↩ = Übernehmen
        if e.keyCode == 51, plain { change { $0.clear(c) }; return }   // ⌫ = ohne Taste
        pending = nil
        guard let s = KeyShortcut.recorded(e) else { problem = .reserved; return }
        problem = ShortcutStore.problem(s, for: c)
        guard problem == nil else { return }
        let all = KeyShortcut.candidates(e), owners = ShortcutStore.shared.conflicts(s, pressed: all, for: c)
        pending = Pending(key: s, pressed: all, owners: owners)
        if owners.isEmpty { confirm() }
    }

    /// Ändert die Belegung und zieht die Menüleiste nach: SwiftUI frischt sie sonst erst auf, wenn man sie öffnet,
    /// und bis dahin löste noch die alte Taste aus.
    func change(_ edit: (ShortcutStore) -> Void) {
        edit(.shared)
        cancelRecording()
        func refresh(_ m: NSMenu) {
            m.delegate?.menuNeedsUpdate?(m)
            m.items.compactMap(\.submenu).forEach(refresh)
        }
        // Erst nachdem SwiftUI die Befehle neu berechnet hat.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if let m = NSApp.mainMenu { refresh(m) } }
    }

    func confirm() {
        guard let c = recording, let p = pending else { return }
        change { $0.assign(p.key, pressed: p.pressed, to: c) }
    }
}

// MARK: - Inhalt

struct ShortcutsView: View {
    private var panel: ShortcutPanel { .shared }
    private var store: ShortcutStore { .shared }
    @State private var search = ""
    @AppStorage("shortcuts.all") private var showAll = false
    @State private var confirmReset = false
    @FocusState private var searching: Bool
    /// Vorderstes Arbeitsfenster; bleibt es, folgt die Liste dem Wechsel der Station.
    @State private var model: AppModel?

    private var station: Station { model?.station ?? .library }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
            Divider()
            footer
        }
        .background(.regularMaterial)
        .onAppear(perform: follow)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { _ in follow() }
        .onChange(of: Workspace.shared.models.count) { follow() }
        // Die wartende Zeile könnte aus der Liste verschwinden, und Tippen gehört wieder der Suche.
        .onChange(of: searching) { _, on in if on { panel.cancelRecording() } }
        .onChange(of: search) { panel.cancelRecording() }
        .onChange(of: showAll) { panel.cancelRecording() }
        .onChange(of: station) { panel.cancelRecording() }
    }

    private func follow() {
        let models = Workspace.shared.models
        // Ein geschlossenes Fenster nicht festhalten.
        let old = model.flatMap { m in models.first { $0 === m } }
        model = models.first { $0.window != nil && $0.window === NSApp.mainWindow } ?? old ?? models.first
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Befehl oder Taste suchen", text: $search).textFieldStyle(.plain).focused($searching)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(tr("Suche löschen"))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            Picker("Umfang", selection: $showAll) {
                Text(station.name).tag(false)
                Text("Alle Stationen").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 10)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                let groups = shown
                ForEach(groups, id: \.title) { g in
                    section(g.title) { ForEach(g.commands, id: \.self) { ShortcutRow(command: $0, station: station) } }
                }
                let fixed = fixedKeys
                if !fixed.isEmpty {
                    section(tr("Maus und feste Tasten")) {
                        ForEach(fixed, id: \.0) { key, text in
                            HStack(spacing: 8) {
                                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Text(key).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 3)
                        }
                    }
                }
                if groups.isEmpty, fixed.isEmpty {
                    Text("Nichts gefunden").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.vertical, 12)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if panel.editing {
                Text("Auf eine Taste klicken und die neue drücken. ⌫ entfernt sie, Esc bricht ab.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if panel.editing {
                    Button("Alle zurücksetzen …") { confirmReset = true }.disabled(store.custom.isEmpty)
                        .confirmationDialog("Alle Tasten auf die Vorgabe zurücksetzen?", isPresented: $confirmReset) {
                            Button("Zurücksetzen", role: .destructive) { panel.change { $0.resetAll() } }
                        } message: {
                            Text("Deine eigene Tastenbelegung geht dabei verloren.")
                        }
                }
                Spacer()
                Button(panel.editing ? "Fertig" : "Anpassen …") { panel.editing.toggle() }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    // MARK: Auswahl der Zeilen

    private var shown: [(title: String, commands: [CommandID])] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return CommandID.groups.compactMap { g in
            let list = g.commands.filter { c in
                guard showAll || c.stations.contains(station.stationID) else { return false }
                // Zum Nachsehen nur, was eine Taste hat; beim Anpassen alles.
                guard panel.editing || !store.shortcuts(c).isEmpty else { return false }
                return q.isEmpty || c.title.localizedStandardContains(q)
                    || store.shortcuts(c).contains { $0.display.caseInsensitiveCompare(q) == .orderedSame || $0.key == q.lowercased() }
            }
            return list.isEmpty ? nil : (g.title, list)
        }
    }

    private var fixedKeys: [(String, String)] {
        var out: [(String, String)] = []
        if showAll || station == .library {
            out += [(tr("Leertaste, ↩"), tr("Zwischen Raster und Einzelbild wechseln")),
                    ("E · C · N", tr("Einzelbild, Vergleich, Übersicht")),
                    ("F · J · S", tr("Filmstreifen, Raster-Dichte, Stapel")),
                    ("⇥", tr("Seitenleiste und Inspektor")),
                    ("B · L", tr("Zielsammlung, Farbetikett Lila")),
                    ("⌫", tr("In Papierkorb legen bzw. von Karte löschen"))]
        }
        if showAll || [.develop, .light].contains(station) {
            out += [(tr("⌥ + Regler ziehen"), tr("Feinjustierung · Doppelklick = Zurücksetzen")),
                    (tr("⌥-Klick"), tr("Quelle für die Reparatur setzen")),
                    (tr("↩ oder Esc"), tr("Zuschnitt beenden"))]
        }
        if showAll || station == .combine {
            out += [(tr("Pfeiltasten"), tr("Mit Verschieben-Werkzeug oder beim Ausrichten: Ebene verschieben (⇧ 10 px, ⌥ ¼ px), sonst blättern"))]
        }
        if showAll || [.develop, .combine, .light].contains(station) {
            out += [(tr("Rechtsklick + Zug"), tr("↔ Pinselgröße · ↕ Härte direkt im Bild")),
                    (tr("Leertaste (halten)"), tr("Bild verschieben")),
                    (tr("Doppelklick im Bild"), tr("Zwischen Einpassen und 100 % wechseln"))]
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? out : out.filter { $0.0.localizedStandardContains(q) || $0.1.localizedStandardContains(q) }
    }
}

/// Eine Zeile: Befehl und seine Tasten; beim Anpassen anklickbar.
private struct ShortcutRow: View {
    let command: CommandID
    let station: Station
    private var panel: ShortcutPanel { .shared }
    private var store: ShortcutStore { .shared }
    @State private var hover = false

    var body: some View {
        let recording = panel.recording == command
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: command.symbol).font(.system(size: 11)).frame(width: 16).foregroundStyle(labelColor ?? .secondary)
                Text(name).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if panel.editing, store.isCustom(command), !recording {
                    Button { panel.change { $0.reset(command) } } label: { Image(systemName: "arrow.counterclockwise").font(.system(size: 10)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help(tr("Vorgabe: \(standard)")).accessibilityLabel(tr("„\(name)“ zurücksetzen"))
                }
                if panel.editing, !command.isFixed {
                    Button { recording ? panel.cancelRecording() : panel.record(command) } label: { keys(recording) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr("Taste für „\(name)“ ändern"))
                } else {
                    keys(false).opacity(panel.editing ? 0.5 : 1)
                }
            }
            if recording { message }
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
        .background(recording ? Color.accentColor.opacity(0.12) : hover && panel.editing ? Color.primary.opacity(0.05) : .clear)
        .onHover { hover = $0 }
        .accessibilityElement(children: panel.editing ? .contain : .combine)
    }

    /// Stationen mit ihrem Namen, sonst der Name des Befehls.
    private var name: String {
        guard let n = command.stationNumber else { return command.title }
        return Station.allCases.count >= n ? tr("Station „\(Station.allCases[n - 1].name)“") : command.title
    }

    private var standard: String {
        command.defaultShortcuts.isEmpty ? tr("keine Taste") : command.defaultShortcuts.map(\.display).joined(separator: ", ")
    }

    private var labelColor: Color? {
        switch command.photoLabel ?? command.statusLabel {
        case "Rot": .red
        case "Gelb": .yellow
        case "Grün": .green
        case "Blau": .blue
        default: nil
        }
    }

    @ViewBuilder private func keys(_ recording: Bool) -> some View {
        let list = store.shortcuts(command)
        if recording {
            Text(panel.pending?.key.display ?? tr("Taste drücken …"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 8).frame(minHeight: 19)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 5))
        } else if list.isEmpty {
            Text("Taste festlegen").font(.system(size: 11)).foregroundStyle(.tertiary)
                .padding(.horizontal, 7).frame(minHeight: 19)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(dash: [3, 2])))
                .contentShape(Rectangle())
        } else {
            HStack(spacing: 7) {
                ForEach(list, id: \.self) { s in
                    HStack(spacing: 2) { ForEach(Array(s.caps.enumerated()), id: \.offset) { KeyCap(text: $1, changed: store.isCustom(command)) } }
                }
            }
            .contentShape(Rectangle())
        }
    }

    /// Rückmeldung unter der Zeile: Taste vergeben oder nicht möglich.
    @ViewBuilder private var message: some View {
        if let p = panel.pending, !p.owners.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(p.key.display) gehört schon zu \(p.owners.map { "„\($0.title)“" }.joined(separator: ", ")). Beim Übernehmen fällt sie dort weg.")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Übernehmen") { panel.confirm() }.buttonStyle(.borderedProminent)
                    Button("Abbrechen") { panel.cancelRecording() }
                }
                .controlSize(.small)
            }
            .padding(.leading, 24).padding(.bottom, 4)
        } else if let t = panel.problem?.text {
            Label(t, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 24).padding(.bottom, 2)
        }
    }
}

/// Eine Tastenkappe.
private struct KeyCap: View {
    let text: String
    var changed = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(changed ? Color.accentColor : Color.primary)
            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 19)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(changed ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.14)))
    }
}
