import LandscapeCore
import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI
import UniformTypeIdentifiers

/// Die Arbeitsbereiche aller Fenster (Werkzeug-Anordnung je Station) aus `Workspace.json`. Jede Änderung wird
/// kurz danach gespeichert.
@MainActor @Observable
final class ToolLayout {
    static let shared = ToolLayout()
    private(set) var library = WorkspaceLibrary.load()
    var workspace: WorkspaceLayout { library.current }
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var widthTask: Task<Void, Never>?

    init() {
        migrateToolsRight()
        // Export-Rezepte fehlten in Arbeitsbereichen aus der Zeit vor den Rezepten; Looks sind neu.
        addOnce(.exportRecipes, in: [.export])
        addOnce(.looks, in: [.develop, .light])
        // Aufnahmedaten sind neu in Entwickeln: einmal an ihren Platz stellen. Danach gilt wieder: Wer ein
        // Werkzeug ausgeblendet hat, bekommt es nicht zurück.
        let added = "workspace.added.photoInfo"
        guard !UserDefaults.standard.bool(forKey: added) else { return }
        UserDefaults.standard.set(true, forKey: added)
        let pattern = library.named(workspace.name) ?? .standard
        update(.develop) { $0.show(.photoInfo, like: pattern[.develop]) }
    }

    /// Neues Werkzeug einmalig an seinen Platz stellen, im aktuellen und in den gesicherten Arbeitsbereichen. Danach
    /// gilt wieder: Wer es ausblendet, bekommt es nicht zurück.
    private func addOnce(_ t: ToolID, in stations: [StationID]) {
        let key = "workspace.added.\(t.rawValue)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        func add(_ w: inout WorkspaceLayout) {
            for s in stations { w.stations[s]?.show(t, like: WorkspaceLayout.standard[s]) }
        }
        change { lib in
            add(&lib.current)
            for i in lib.saved.indices { add(&lib.saved[i]) }
        }
    }

    /// Arbeitsbereich wechseln. Ungesicherte Änderungen am bisherigen gingen dabei verloren: vorher fragen.
    func choose(_ name: String) {
        guard name != library.current.name else { return }
        if library.isModified {
            let old = library.current.name
            let a = NSAlert()
            a.messageText = tr("Änderungen an „\(old)“ sichern?")
            a.informativeText = tr("Ohne Sichern geht deine Anordnung der Werkzeuge beim Wechsel zu „\(name)“ verloren.")
            a.addButton(withTitle: tr("Sichern …"))
            a.addButton(withTitle: tr("Abbrechen"))
            a.addButton(withTitle: tr("Nicht sichern")).hasDestructiveAction = true
            switch a.runModal() {
            case .alertFirstButtonReturn:
                guard let n = askName(tr("Arbeitsbereich sichern"), value: library.isBuiltIn(old) ? "" : old,
                                      info: tr("Ein eigener Arbeitsbereich gleichen Namens wird ersetzt.")) else { return }
                change { $0.save(as: n) }
            case .alertThirdButtonReturn: break
            default: return
            }
        }
        change { $0.choose(name) }
    }

    /// Einmalig: Kombinieren stand bis 0.6 links, alle anderen Werkzeuge rechts – jetzt einheitlich rechts. Export
    /// bekommt das Werkzeug „Bilder“ (Datei und Ausgabeschärfung stehen jetzt in den Rezepten).
    private func migrateToolsRight() {
        let key = "workspace.migrated.toolsRight"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        func fix(_ w: inout WorkspaceLayout) {
            var c = w[.combine]
            if c[.right] == nil, c[.left] != nil { c = c.mirrored() }
            w.stations[.combine] = c
            w.stations[.export]?.show(.exportImages, like: WorkspaceLayout.standard[.export])
        }
        change { lib in
            fix(&lib.current)
            for i in lib.saved.indices { fix(&lib.saved[i]) }
        }
    }

    /// Werkzeuge stehen links (gemessen an Entwickeln); Sichten legt danach Ordner und Inspektor.
    var toolsOnLeft: Bool { workspace[.develop].toolsOnLeft }

    /// Alle Stationen spiegeln: Werkzeuge links ↔ rechts.
    func mirrorAll() {
        change { $0.current = $0.current.mirrored() }
    }

    func station(_ s: Station) -> StationLayout { workspace[s.stationID] }

    /// Station, in der gerade ein Werkzeug gezogen wird; solange zeigen Seiten ohne Spalte eine Ablagefläche.
    private(set) var dragging: Station?

    /// Beginn des Ziehens. Das Ende meldet SwiftUI nicht (Abbruch, Ablage woanders): Es ist da, wenn die Maustaste
    /// losgelassen ist.
    func beginDrag(_ s: Station) {
        dragging = s
        Task { @MainActor [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(150)) } while NSEvent.pressedMouseButtons & 1 != 0
            try? await Task.sleep(for: .milliseconds(150))   // Ablage noch annehmen
            self?.dragging = nil
        }
    }

    /// Station, für die das Menü „Reiter und Werkzeuge einrichten“ verlangt; der Knopf der Leiste im vorderen Fenster
    /// öffnet es und nimmt die Anfrage zurück.
    var arrangeRequest: Station?

    func requestArrange(_ s: Station) {
        ViewElements.shared.toolbar = true   // dort hängt das Aufklappfenster
        arrangeRequest = s
    }

    /// Neuen Reiter mit Namen anlegen und gleich einrichten.
    func askForTab(_ s: Station, in d: DockID) {
        guard let n = askName(tr("Neuer Reiter"), info: tr("Werkzeuge wählst du im nächsten Schritt.")) else { return }
        update(s) { $0.addTab(n, in: d) }
        if DockVisibility.shared.isHidden(s, d) { DockVisibility.shared.toggle(s, d) }
        requestArrange(s)
    }

    /// Anordnung einer Station ändern.
    func update(_ s: Station, _ change: (inout StationLayout) -> Void) {
        var l = library.current[s.stationID]
        change(&l)
        guard l != library.current[s.stationID] else { return }
        library.current.stations[s.stationID] = l
        scheduleSave()
    }

    /// Arbeitsbereiche ändern (wählen, sichern, löschen …).
    func change(_ f: (inout WorkspaceLibrary) -> Void) {
        var lib = library
        f(&lib)
        guard lib != library else { return }
        library = lib
        scheduleSave()
    }

    /// Breite einer Spalte nach dem Ziehen am Teiler merken (erst wenn sie zur Ruhe kommt).
    func noteWidth(_ w: Double, station s: Station, dock d: DockID) {
        guard let dock = station(s)[d], abs(dock.width.ideal - w) >= 1 else { widthTask?.cancel(); return }
        widthTask?.cancel()
        widthTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.update(s) { $0.setWidth(w, of: d) }
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            do { try library.save() } catch { NSLog("Arbeitsbereich nicht gespeichert: \(error)") }
        }
    }
}

extension Station {
    var stationID: StationID {
        switch self {
        case .library: .library
        case .develop: .develop
        case .combine: .combine
        case .light: .light
        case .export: .export
        }
    }

    /// Baut ihre Spalten aus dem Arbeitsbereich (Sichten hat eigene: Ordner und Inspektor).
    var arrangesTools: Bool { self != .library }
}

extension DockID {
    var title: String { self == .left ? tr("Links") : tr("Rechts") }
}

/// Spalten neben dem Bild ein- und ausklappen (Menü View → Linke/Rechte Spalte, Knopf in der Werkzeugleiste), je
/// Station gemerkt. Eingeklappt wird das Bild größer; die Anordnung im Arbeitsbereich bleibt dabei unberührt.
@MainActor @Observable
final class DockVisibility {
    static let shared = DockVisibility()
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "docks.hidden") ?? []) {
        didSet { UserDefaults.standard.set(hidden.sorted(), forKey: "docks.hidden") }
    }

    private func key(_ s: Station, _ d: DockID) -> String { "\(s.stationID.rawValue).\(d.rawValue)" }
    func isHidden(_ s: Station, _ d: DockID) -> Bool { hidden.contains(key(s, d)) }
    func toggle(_ s: Station, _ d: DockID) {
        let k = key(s, d)
        if hidden.contains(k) { hidden.remove(k) } else { hidden.insert(k) }
    }

    /// Die Spalte, wenn sie eingeblendet ist und gerade etwas zeigt (beim Einzelbild fällt z. B. die Serie weg).
    func dock(_ d: DockID, of s: Station, context: ToolContext) -> Dock? {
        guard !isHidden(s, d), let dock = ToolLayout.shared.station(s)[d],
              // Ein leerer Reiter zeigt einen Hinweis; mit mehreren Reitern bleibt die Spalte zum Umschalten stehen.
              dock.tabs.contains(where: { tab in
                  tab.tools.isEmpty || tab.tools.contains { $0.definition.state(context) != .hidden }
              }) else { return nil }
        return dock
    }
}

// MARK: - Werkzeug an seinem Platz

/// Wo ein Werkzeug steht; die Spalte gibt es an seinen Inhalt weiter, damit der Panel-Kopf ihn verschieben,
/// ausblenden und ziehen kann.
struct DockSlot: Equatable {
    let station: Station
    let place: ToolPlace
    let tool: ToolID
    /// Die Lage erlaubt das Werkzeug nicht: Inhalt gesperrt, Kopf bleibt bedienbar.
    var locked = false

    /// Ziehdaten: „lp-tool|Station|Spalte|Reiter|Index|Werkzeug“.
    var payload: String {
        ["lp-tool", "\(station.rawValue)", place.dock.rawValue, "\(place.tab)", "\(place.index)", tool.rawValue]
            .joined(separator: "|")
    }

    init(station: Station, place: ToolPlace, tool: ToolID, locked: Bool = false) {
        self.station = station; self.place = place; self.tool = tool; self.locked = locked
    }

    init?(payload: String) {
        let p = payload.split(separator: "|").map(String.init)
        guard p.count == 6, p[0] == "lp-tool", let s = Int(p[1]).flatMap(Station.init(rawValue:)),
              let d = DockID(rawValue: p[2]), let k = Int(p[3]), let i = Int(p[4]), let t = ToolID(rawValue: p[5])
        else { return nil }
        self.init(station: s, place: ToolPlace(d, tab: k, index: i), tool: t)
    }
}

private struct DockSlotKey: EnvironmentKey {
    static let defaultValue: DockSlot? = nil
}

extension EnvironmentValues {
    var dockSlot: DockSlot? {
        get { self[DockSlotKey.self] }
        set { self[DockSlotKey.self] = newValue }
    }
}

extension View {
    /// Kopf eines Werkzeugs in einer Spalte: Kontextmenü (Ausblenden, Verschieben) und Ziehen.
    func toolHeader() -> some View { modifier(ToolHeader()) }
}

private struct ToolHeader: ViewModifier {
    @Environment(\.dockSlot) private var slot

    func body(content: Content) -> some View {
        if let slot {
            content
                .contextMenu { ToolHeaderMenu(slot: slot) }
                .onDrag {
                    ToolLayout.shared.beginDrag(slot.station)
                    return NSItemProvider(object: slot.payload as NSString)
                } preview: {
                    let d = slot.tool.definition
                    Label(d.title, systemImage: d.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                }
        } else {
            content
        }
    }
}

/// Kontextmenü am Kopf eines Werkzeugs.
private struct ToolHeaderMenu: View {
    let slot: DockSlot
    private var layout: ToolLayout { .shared }

    var body: some View {
        let l = layout.station(slot.station)
        let p = slot.place
        let count = l[p.dock]?.tabs[safe: p.tab]?.tools.count ?? 0
        Button("Ausblenden") { layout.update(slot.station) { $0.remove(at: p) } }
        Menu("Verschieben nach") {
            ForEach(DockID.allCases, id: \.self) { d in
                if let dock = l[d] {
                    Section(d.title) {
                        ForEach(Array(dock.tabs.enumerated()), id: \.offset) { k, tab in
                            Button(loc(tab.title)) { move(to: d, tab: k, at: tab.tools.count) }
                                .disabled(d == p.dock && k == p.tab)
                        }
                        Button("Neuer Reiter") { move(to: d, tab: dock.tabs.count, at: 0) }
                    }
                } else {
                    Button("\(d.title) (neue Spalte)") { move(to: d, tab: 0, at: 0) }
                }
            }
        }
        Button("Nach oben") { move(to: p.dock, tab: p.tab, at: p.index - 1) }
            .disabled(p.index == 0)
        Button("Nach unten") { move(to: p.dock, tab: p.tab, at: p.index + 2) }
            .disabled(p.index >= count - 1)
        Divider()
        ArrangementItems(station: slot.station)
    }

    private func move(to d: DockID, tab: Int, at i: Int) {
        layout.update(slot.station) { $0.move(from: slot.place, to: d, tab: tab, at: i) }
    }
}

/// „Auf alle Stationen übernehmen“ und „Zurücksetzen“ (Kontextmenü und Menü View → Werkzeuge).
struct ArrangementItems: View {
    let station: Station
    private var layout: ToolLayout { .shared }

    var body: some View {
        Button("Anordnung auf alle Stationen übernehmen") {
            layout.change { $0.current.applyToAllStations(from: station.stationID) }
        }
        .disabled(!WorkspaceLayout.canApplyToOthers(from: station.stationID))
        Button("Anordnung dieser Station zurücksetzen") {
            layout.change { lib in
                let saved = lib.named(lib.current.name) ?? .standard
                lib.current.stations[station.stationID] = saved[station.stationID]
            }
        }
    }
}

// MARK: - Spalte

/// Eine Spalte neben dem Bild: Reiter-Leiste (ab zwei Reitern) und die Werkzeuge des gezeigten Reiters von oben
/// nach unten. Panels teilen sich eine Rollfläche; Werkzeuge mit eigener Liste (Filmstreifen) stehen für sich. Was
/// die Lage nicht erlaubt, bleibt gesperrt stehen oder fehlt (Werkzeug-Katalog). Werkzeuge lassen sich am Kopf in
/// eine andere Stelle, einen Reiter oder die andere Spalte ziehen.
struct DockColumn<Content: View>: View {
    let station: Station
    let side: DockID
    let dock: Dock
    let context: ToolContext
    var filter: (ToolID) -> Bool = { _ in true }
    @ViewBuilder let content: (ToolID) -> Content

    /// Panels einer gemeinsamen Rollfläche bzw. ein Werkzeug mit eigener Liste.
    private struct Run: Identifiable {
        var tools: [(index: Int, tool: ToolID)]
        var scrolls: Bool
        var id: ToolID { tools[0].tool }
    }

    /// Nur was gerade zu sehen ist, sonst teilte ein verborgenes Werkzeug (Serie beim Einzelbild) die Spalte. Listen
    /// am Anfang stehen für sich; ab dem ersten Panel liegt alles in einer Rollfläche und schließt aneinander an.
    private var runs: [Run] {
        let shown = Array(dock.tools.enumerated()).map { (index: $0.offset, tool: $0.element) }
            .filter { filter($0.tool) && $0.tool.definition.state(context) != .hidden }
        guard shown.contains(where: { !$0.tool.definition.scrollsItself }) else {
            return shown.map { Run(tools: [$0], scrolls: true) }
        }
        let lists = shown.prefix { $0.tool.definition.scrollsItself && $0.tool != .photoInfo }
        return lists.map { Run(tools: [$0], scrolls: true) } + [Run(tools: Array(shown.dropFirst(lists.count)), scrolls: false)]
    }

    /// Werkzeug in der gemeinsamen Rollfläche. Die Serie rollt selbst und braucht dort eine feste Höhe; die
    /// Aufnahmedaten bringen ihren Rand mit.
    @ViewBuilder
    private func flowing(_ e: (index: Int, tool: ToolID)) -> some View {
        switch e.tool {
        case .filmstrip: cell(e).frame(height: 300).padding(.horizontal, -12)
        case .photoInfo: cell(e).padding(.horizontal, -12).padding(.vertical, -8)
        default: cell(e)
        }
    }

    var body: some View {
        let runs = runs
        VStack(spacing: 0) {
            if dock.tabs.count > 1 {
                DockTabBar(station: station, side: side, dock: dock)
                Divider()
            }
            if dock.tools.isEmpty {
                VStack(spacing: 10) {
                    Text("Noch keine Werkzeuge in „\(loc(dock.tabs[safe: dock.current]?.title ?? ""))“").foregroundStyle(.secondary)
                    ArrangeButton(station: station, side: side, title: tr("Werkzeuge hinzufügen …"))
                }
                .font(.callout)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
            } else if runs.count == 1, runs[0].scrolls {
                cell(runs[0].tools[0])
            } else {
                ForEach(runs) { run in
                    if run.scrolls {
                        cell(run.tools[0])
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(run.tools, id: \.tool) { flowing($0) }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                }
            }
        }
        // Abgelegt auf freier Fläche: ans Ende des gezeigten Reiters.
        .onDrop(of: [.utf8PlainText], delegate: ToolDrop(station: station, dock: side, tab: dock.current,
                                                         index: { _ in dock.tools.count }))
        .onGeometryChange(for: Double.self) { $0.size.width } action: {
            ToolLayout.shared.noteWidth($0, station: station, dock: side)
        }
    }

    @ViewBuilder
    private func cell(_ e: (index: Int, tool: ToolID)) -> some View {
        let state = e.tool.definition.state(context)
        if filter(e.tool), state != .hidden {
            DockCell(slot: DockSlot(station: station, place: ToolPlace(side, tab: dock.current, index: e.index),
                                    tool: e.tool, locked: state == .disabled)) {
                content(e.tool)
            }
        }
    }
}

/// Ein Werkzeug in der Spalte; darauf abgelegt kommt das gezogene davor bzw. (untere Hälfte) dahinter.
private struct DockCell<Content: View>: View {
    let slot: DockSlot
    @ViewBuilder let content: Content
    @State private var height = 0.0
    @State private var target: VerticalEdge?

    var body: some View {
        content
            .environment(\.dockSlot, slot)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: target == .bottom ? .bottom : .top) {
                if target != nil { Rectangle().fill(Color.accentColor).frame(height: 2) }
            }
            .onDrop(of: [.utf8PlainText], delegate: ToolDrop(
                station: slot.station, dock: slot.place.dock, tab: slot.place.tab,
                index: { y in y < height / 2 ? slot.place.index : slot.place.index + 1 },
                target: $target, height: height))
    }
}

/// Ablegen eines gezogenen Werkzeugs (aus dieser Station) an einer Stelle.
private struct ToolDrop: DropDelegate {
    let station: Station
    let dock: DockID
    let tab: Int
    /// Position im Reiter aus der Höhe des Zeigers.
    let index: (Double) -> Int
    var target: Binding<VerticalEdge?>?
    var height = 0.0

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.utf8PlainText]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        target?.wrappedValue = info.location.y < height / 2 ? .top : .bottom
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { target?.wrappedValue = nil }

    func performDrop(info: DropInfo) -> Bool {
        target?.wrappedValue = nil
        guard let item = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        let i = index(info.location.y)
        let (station, dock, tab) = (station, dock, tab)
        _ = item.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String else { return }
            Task { @MainActor in
                guard let src = DockSlot(payload: s), src.station == station,
                      ToolLayout.shared.station(station)[src.place.dock]?.tabs[safe: src.place.tab]?.tools[safe: src.place.index] == src.tool
                else { return }
                ToolLayout.shared.update(station) { $0.move(from: src.place, to: dock, tab: tab, at: i) }
                if DockVisibility.shared.isHidden(station, dock) { DockVisibility.shared.toggle(station, dock) }
            }
        }
        return true
    }
}

extension View {
    /// Beim Ziehen eines Werkzeugs an jeder Seite, an der gerade keine Spalte zu sehen ist (keine angelegt,
    /// eingeklappt oder nur mit verborgenen Werkzeugen), eine Ablagefläche zeigen.
    func dockDropZones(_ station: Station, context: ToolContext) -> some View {
        overlay {
            if ToolLayout.shared.dragging == station {
                HStack(spacing: 0) {
                    if DockVisibility.shared.dock(.left, of: station, context: context) == nil { EdgeDropZone(station: station, side: .left) }
                    Spacer(minLength: 0).allowsHitTesting(false)
                    if DockVisibility.shared.dock(.right, of: station, context: context) == nil { EdgeDropZone(station: station, side: .right) }
                }
            }
        }
    }
}

/// Ablagefläche am Rand: Das Werkzeug kommt in die Spalte dieser Seite; fehlt sie, entsteht sie.
private struct EdgeDropZone: View {
    let station: Station
    let side: DockID
    @State private var target: VerticalEdge?

    var body: some View {
        let dock = ToolLayout.shared.station(station)[side]
        let tab = dock?.current ?? 0
        VStack(spacing: 8) {
            Image(systemName: side == .left ? "sidebar.left" : "sidebar.right").font(.title2)
            Text(side == .left ? "In die linke Spalte" : "In die rechte Spalte").font(.callout).multilineTextAlignment(.center)
        }
        .foregroundStyle(target == nil ? Color.primary : Color.white)
        .padding(8)
        .frame(width: 130)
        .frame(maxHeight: .infinity)
        .background(target == nil ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.accentColor.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).padding(4))
        .contentShape(Rectangle())
        .onDrop(of: [.utf8PlainText], delegate: ToolDrop(station: station, dock: side, tab: tab,
                                                         index: { _ in dock?.tools.count ?? 0 }, target: $target))
    }
}

/// Reiter einer Spalte als Symbole; Rechtsklick zum Umbenennen, Verschieben, Schließen. Ein
/// Werkzeug auf einen Reiter gezogen kommt an dessen Ende.
private struct DockTabBar: View {
    let station: Station
    let side: DockID
    let dock: Dock
    private var layout: ToolLayout { .shared }

    var body: some View {
        HStack(spacing: 2) {
            Spacer(minLength: 0)
            ForEach(Array(dock.tabs.enumerated()), id: \.offset) { k, tab in
                let on = k == dock.current
                Button { layout.update(station) { $0.select(tab: k, in: side) } } label: {
                    Image(systemName: tab.icon)
                        .font(.system(size: 13))
                        .frame(width: 30, height: 22)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tip(loc(tab.title))
                .contextMenu { menu(k, tab) }
                .onDrop(of: [.utf8PlainText], delegate: ToolDrop(station: station, dock: side, tab: k,
                                                                 index: { _ in tab.tools.count }))
            }
            Spacer(minLength: 0)
            ArrangeButton(station: station, side: side)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func menu(_ k: Int, _ tab: ToolTab) -> some View {
        Button("Umbenennen …") {
            if let n = askName(tr("Reiter umbenennen"), value: tab.title) {
                layout.update(station) { $0.renameTab(k, in: side, to: n) }
            }
        }
        Menu("Symbol") {
            ForEach(TabIcon.allCases) { i in
                Button(i.title, systemImage: i.rawValue) { layout.update(station) { $0.setTabIcon(k, in: side, to: i.rawValue) } }
            }
        }
        Button("Nach links") { layout.update(station) { $0.moveTab(k, in: side, to: k - 1) } }
            .disabled(k == 0)
        Button("Nach rechts") { layout.update(station) { $0.moveTab(k, in: side, to: k + 1) } }
            .disabled(k == dock.tabs.count - 1)
        Divider()
        Button("Neuer Reiter …") { layout.askForTab(station, in: side) }
        Button("Reiter schließen", role: .destructive) { layout.update(station) { $0.removeTab(k, in: side) } }
    }
}

/// Fragt nach einem Namen (Reiter, Arbeitsbereich); nil bei Abbrechen oder leer.
@MainActor
func askName(_ title: String, value: String = "", info: String? = nil) -> String? {
    let a = NSAlert()
    a.messageText = title
    if let info { a.informativeText = info }
    a.addButton(withTitle: "OK")
    a.addButton(withTitle: tr("Abbrechen"))
    let f = NSTextField(string: value)
    f.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    a.accessoryView = f
    a.window.initialFirstResponder = f
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let n = f.stringValue.trimmingCharacters(in: .whitespaces)
    return n.isEmpty ? nil : n
}

extension View {
    /// Breite einer Spalte aus dem Layout.
    func dockWidth(_ d: Dock) -> some View {
        frame(minWidth: d.width.min, idealWidth: d.width.ideal, maxWidth: d.width.max)
    }
}

// MARK: - Menü View

/// Elemente rund um das Bild, die für alle Stationen gemeinsam ein- und ausgeschaltet werden.
@MainActor @Observable
final class ViewElements {
    static let shared = ViewElements()

    /// Wo die Werkzeugleiste am Bild steht; seitlich zeigt sie nur Symbole untereinander.
    enum BarEdge: String, CaseIterable, Identifiable {
        case top, left, right
        var id: String { rawValue }
        var title: String { switch self { case .top: tr("Oben"); case .left: tr("Links"); case .right: tr("Rechts") } }
        var isSide: Bool { self != .top }
    }
    var toolbarEdge = BarEdge(rawValue: UserDefaults.standard.string(forKey: "view.toolbarEdge") ?? "") ?? .top {
        didSet { UserDefaults.standard.set(toolbarEdge.rawValue, forKey: "view.toolbarEdge") }
    }
    var toolbar = UserDefaults.standard.object(forKey: "view.toolbar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(toolbar, forKey: "view.toolbar") }
    }
    var histogram = UserDefaults.standard.object(forKey: "view.histogram") as? Bool ?? true {
        didSet { UserDefaults.standard.set(histogram, forKey: "view.histogram") }
    }
}

/// Alles zur Ansicht: Elemente ein- und ausschalten, Werkzeuge und Reiter einrichten, Arbeitsbereich. Steht im Menü
/// View und (ohne Kürzel, die gehören der Menüleiste) im Knopf der Werkzeugleiste.
struct ViewMenuItems: View {
    let station: Station?
    var inMenuBar = true
    /// Öffnet „Reiter und Werkzeuge einrichten“.
    let arrange: () -> Void
    private var layout: ToolLayout { .shared }

    private func key(_ c: CommandID) -> KeyboardShortcut? {
        inMenuBar ? c.shortcuts.first { $0.modifiers.contains(.command) }?.swiftUI : nil
    }

    var body: some View {
        let arranges = station?.arrangesTools ?? false
        let photo = station.map { [.develop, .light].contains($0) } ?? false
        Section("Elemente") {
            Toggle("Werkzeugleiste", isOn: Binding { ViewElements.shared.toolbar } set: { ViewElements.shared.toolbar = $0 })
                .disabled(!arranges)
            ForEach(DockID.allCases, id: \.self) { d in
                let has = station.map { $0.arrangesTools && layout.station($0)[d] != nil } ?? false
                Toggle(d == .left ? "Linke Spalte" : "Rechte Spalte", isOn: Binding {
                    has && !(station.map { DockVisibility.shared.isHidden($0, d) } ?? true)
                } set: { _ in if let station { DockVisibility.shared.toggle(station, d) } })
                .keyboardShortcut(key(d == .left ? .toggleLeftDock : .toggleRightDock))
                .disabled(!has)
            }
            Toggle("Histogramm", isOn: Binding { ViewElements.shared.histogram } set: { ViewElements.shared.histogram = $0 })
                .disabled(!photo)
            Toggle("Filmstreifen (Session-Bilder)", isOn: Binding { SessionStripSettings.shared.visible }
                   set: { SessionStripSettings.shared.visible = $0 })
                .keyboardShortcut(key(.toggleFilmstrip))
            // Die Taste (G) wirkt im Bild; hier nur als Text, sonst fehlte das G beim Tippen.
            Toggle(CommandID.toggleGallery.tooltip, isOn: Binding { SessionStripSettings.shared.gallery }
                   set: { SessionStripSettings.shared.gallery = $0 })
                .disabled(!photo)
        }
        Section("Anordnung") {
            Picker("Position der Werkzeugleiste", selection: Binding { ViewElements.shared.toolbarEdge }
                   set: { ViewElements.shared.toolbarEdge = $0 }) {
                ForEach(ViewElements.BarEdge.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .disabled(!arranges)
            Picker("Position des Filmstreifens", selection: Binding { SessionStripSettings.shared.edge }
                   set: { SessionStripSettings.shared.edge = $0 }) {
                ForEach(SessionStripSettings.Edge.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            Button("Reiter und Werkzeuge einrichten …", action: arrange).disabled(!arranges)
            Menu("Reiter") { if let station, arranges { tabs(station) } }.disabled(!arranges)
            Menu("Werkzeuge") { if let station, arranges { tools(station) } }.disabled(!arranges)
            let hasToolbar = station.map { !ToolbarItemID.standard($0.stationID).isEmpty } ?? false
            Menu("Einträge der Werkzeugleiste") { if let station, hasToolbar { ToolbarMenu(station: station) } }
                .disabled(!hasToolbar)
            Toggle("Werkzeuge links", isOn: Binding { layout.toolsOnLeft } set: { _ in layout.mirrorAll() })
                .help("Spalten aller Stationen spiegeln: Werkzeuge links, Serie und Ordner rechts")
            Menu("Arbeitsbereich") { workspaces }
        }
    }

    /// Reiter beider Spalten zum Umschalten, „Neuer Reiter“.
    @ViewBuilder
    private func tabs(_ station: Station) -> some View {
        let l = layout.station(station)
        ForEach(DockID.allCases, id: \.self) { d in
            if let dock = l[d] {
                Section(d.title) {
                    ForEach(Array(dock.tabs.enumerated()), id: \.offset) { k, tab in
                        Toggle(isOn: Binding { k == dock.current } set: { _ in layout.update(station) { $0.select(tab: k, in: d) } }) {
                            Label(loc(tab.title), systemImage: tab.icon)
                        }
                    }
                }
            }
        }
        Divider()
        Button("Neuer Reiter …") { layout.askForTab(station, in: l.toolsOnLeft ? .left : .right) }
    }

    /// Häkchenliste der Werkzeuge der Station.
    @ViewBuilder
    private func tools(_ station: Station) -> some View {
        let l = layout.station(station)
        let pattern = layout.library.named(layout.workspace.name)?[station.stationID] ?? WorkspaceLayout.standard[station.stationID]
        ForEach(ToolID.allCases.filter { $0.definition.stations.contains(station.stationID) }, id: \.self) { t in
            Toggle(t.definition.title, isOn: Binding {
                l.contains(t)
            } set: { on in
                layout.update(station) { on ? $0.show(t, like: pattern) : $0.hide(t) }
            })
        }
        Divider()
        ArrangementItems(station: station)
    }

    @ViewBuilder
    private var workspaces: some View {
        let lib = layout.library
        Picker("Arbeitsbereich", selection: Binding { lib.current.name } set: { layout.choose($0) }) {
            ForEach(lib.all.map(\.name), id: \.self) { Text(loc($0)).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Button("Arbeitsbereich sichern …") {
            guard let n = askName(tr("Arbeitsbereich sichern"), value: lib.isBuiltIn(lib.current.name) ? "" : lib.current.name,
                                  info: tr("Ein eigener Arbeitsbereich gleichen Namens wird ersetzt.")) else { return }
            layout.change { $0.save(as: n) }
        }
        Button("„\(loc(lib.current.name))“ zurücksetzen") { layout.change { $0.revert() } }
            .disabled(!lib.isModified)
        Button("Umbenennen …") {
            let old = lib.current.name
            if let n = askName(tr("Arbeitsbereich umbenennen"), value: old) { layout.change { $0.rename(old, to: n) } }
        }
        .disabled(!lib.isSaved(lib.current.name))
        Menu("Löschen") {
            ForEach(lib.saved.map(\.name), id: \.self) { n in
                Button(n) { layout.change { $0.delete(n) } }
            }
        }
        .disabled(lib.saved.isEmpty)
    }
}
