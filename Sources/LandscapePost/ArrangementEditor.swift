import LandscapeCore
import LandscapeEditor
import LandscapeCore
import SwiftUI

/// Knopf, der „Reiter und Werkzeuge einrichten“ aufklappt (Reiterleiste, leerer Reiter).
struct ArrangeButton: View {
    let station: Station
    let side: DockID
    var title: String?
    @State private var show = false

    var body: some View {
        Group {
            if let title { Button(title) { show = true } }
            else { IconButton("ellipsis", tr("Reiter und Werkzeuge einrichten")) { show = true } }
        }
        .popover(isPresented: $show, arrowEdge: side == .right ? .leading : .trailing) {
            ArrangementEditor(station: station, side: side)
        }
    }
}

/// Kleines Menü in der Werkzeugleiste: Elemente ein- und ausschalten, Reiter, Werkzeuge und Leiste einrichten.
struct ViewMenuButton: View {
    let station: Station
    @State private var show = false
    @Environment(\.controlActiveState) private var active
    private var layout: ToolLayout { .shared }

    var body: some View {
        Menu {
            ViewMenuItems(station: station, inMenuBar: false) { show = true }
        } label: {
            Image(systemName: "rectangle.3.group").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(ViewElements.shared.toolbarEdge.isSide ? .hidden : .automatic)
        .fixedSize()
        .tip(tr("Ansicht anpassen: Elemente, Reiter und Werkzeuge"))
        .popover(isPresented: $show, arrowEdge: .bottom) {
            ArrangementEditor(station: station, side: layout.station(station).toolsOnLeft ? .left : .right)
        }
        .onChange(of: layout.arrangeRequest, initial: true) { _, s in
            guard s == station, active != .inactive || Workspace.shared.models.count == 1 else { return }
            layout.arrangeRequest = nil
            show = true
        }
    }
}

/// Reiter einer Spalte anlegen, benennen, ordnen und mit Werkzeugen füllen. Alles wirkt sofort in der Spalte; der
/// bearbeitete Reiter ist immer der gezeigte.
struct ArrangementEditor: View {
    let station: Station
    @State var side: DockID
    @State private var name = ""
    @FocusState private var naming: Bool
    private var layout: ToolLayout { .shared }

    private var dock: Dock? { layout.station(station)[side] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Reiter und Werkzeuge").font(.headline)
                Spacer()
                Picker("Spalte", selection: $side) {
                    ForEach(DockID.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            tabRow
            if let dock, let tab = dock.tabs[safe: dock.current] {
                Divider()
                settings(dock, tab)
                toolList(dock.current, tab)
            } else {
                Text("In dieser Spalte steht noch nichts. Mit + einen Reiter anlegen.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onAppear(perform: syncName)
        .onChange(of: side) { syncName() }
        .onChange(of: dock?.current) { syncName() }
    }

    private func syncName() { name = dock.flatMap { $0.tabs[safe: $0.current]?.title } ?? "" }

    private func change(_ f: (inout StationLayout) -> Void) { layout.update(station, f) }

    private var tabRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array((dock?.tabs ?? []).enumerated()), id: \.offset) { k, tab in
                    IconToggle(tab.icon, loc(tab.title), isOn: Binding { k == dock?.current } set: { _ in
                        change { $0.select(tab: k, in: side) }
                    })
                }
                IconButton("plus", tr("Neuer Reiter")) {
                    change { $0.addTab(tr("Neuer Reiter"), in: side) }
                    if DockVisibility.shared.isHidden(station, side) { DockVisibility.shared.toggle(station, side) }
                    syncName()
                    naming = true
                }
            }
        }
    }

    private func settings(_ dock: Dock, _ tab: ToolTab) -> some View {
        let k = dock.current
        return HStack(spacing: 4) {
            Menu {
                ForEach(TabIcon.allCases) { i in
                    Button(i.title, systemImage: i.rawValue) { change { $0.setTabIcon(k, in: side, to: i.rawValue) } }
                }
            } label: { Image(systemName: tab.icon) }
                .menuStyle(.borderlessButton).fixedSize().tip(tr("Symbol wählen"))
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($naming)
                .onChange(of: name) { change { $0.renameTab(k, in: side, to: name) } }
            IconButton("chevron.left", tr("Reiter nach links")) { change { $0.moveTab(k, in: side, to: k - 1) } }
                .disabled(k == 0)
            IconButton("chevron.right", tr("Reiter nach rechts")) { change { $0.moveTab(k, in: side, to: k + 1) } }
                .disabled(k == dock.tabs.count - 1)
            IconButton("trash", tr("Reiter schließen"), role: .destructive) {
                change { $0.removeTab(k, in: side) }
                syncName()
            }
        }
    }

    private func toolList(_ k: Int, _ tab: ToolTab) -> some View {
        let rest = ToolID.allCases.filter { $0.definition.stations.contains(station.stationID) && !tab.tools.contains($0) }
        return List {
            Section("In diesem Reiter – zum Ordnen ziehen") {
                ForEach(tab.tools, id: \.self) { row($0, on: true, k) }
                    .onMove { from, to in
                        guard let i = from.first, let t = tab.tools[safe: i] else { return }
                        change { $0.insert(t, dock: side, tab: k, at: to) }
                    }
                if tab.tools.isEmpty { Text("Noch leer").foregroundStyle(.secondary) }
            }
            if !rest.isEmpty {
                Section("Weitere Werkzeuge") {
                    ForEach(rest, id: \.self) { row($0, on: false, k) }
                }
            }
        }
        .listStyle(.inset)
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    /// Werkzeuge, die nicht immer zu sehen sind.
    private static func note(_ t: ToolID) -> String? {
        switch t.definition.availability {
        case .seriesOnly: tr("nur bei Serien")
        case .specialLayerOnly: tr("bei Bedarf")
        case .backgroundOnlyHidden: tr("nur auf Hintergrund")
        default: nil
        }
    }

    private func row(_ t: ToolID, on: Bool, _ k: Int) -> some View {
        HStack {
            Toggle(isOn: Binding { on } set: { new in change { $0.setTool(t, on: new, tab: k, in: side) } }) {
                Label(t.definition.title, systemImage: t.definition.icon)
            }
            Spacer()
            if let note = Self.note(t) { Text(note).font(.caption).foregroundStyle(.secondary) }
            if on { Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary) }
        }
    }
}

/// Symbole für Reiter.
enum TabIcon: String, CaseIterable, Identifiable {
    case sliders = "slider.horizontal.3", sun = "sun.max", palette = "paintpalette", scope, layers = "square.3.layers.3d"
    case curve = "point.topleft.down.to.point.bottomright.curvepath", film, aperture = "camera.aperture"
    case contrast = "circle.lefthalf.filled", wand = "wand.and.stars", looks = "camera.filters", star, heart, photo
    case bird, mountain = "mountain.2"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .sliders: tr("Regler")
        case .sun: tr("Sonne")
        case .palette: tr("Palette")
        case .scope: tr("Zielkreuz")
        case .layers: tr("Ebenen")
        case .curve: tr("Kurve")
        case .film: tr("Film")
        case .aperture: tr("Blende")
        case .contrast: tr("Kontrast")
        case .wand: tr("Zauberstab")
        case .looks: tr("Filter")
        case .star: tr("Stern")
        case .heart: tr("Herz")
        case .photo: tr("Foto")
        case .bird: tr("Vogel")
        case .mountain: tr("Berge")
        }
    }
}
