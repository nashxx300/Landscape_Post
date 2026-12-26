import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Einträge der Werkzeugleiste in Entwickeln und Licht & Farbe: Werkzeuge im
/// Bild, Zuschnitt, Ansicht, Verlauf. Welche Einträge in welcher Reihenfolge stehen, gehört zum Arbeitsbereich
/// (Rechtsklick auf die Leiste oder View → Einträge der Werkzeugleiste). Bei aktivem Zuschnitt zeigt sie seine Einstellungen.
struct EditToolbar: View {
    @Bindable var app: AppModel
    let station: Station
    /// Volle Auflösung (nur Entwickeln).
    var fullResolution: Binding<Bool>?
    private var model: LightModel { app.lightUI }
    private var crop: CropModel { app.cropUI }

    var body: some View {
        ItemBar(station: station, hidden: fullResolution == nil ? [.fullResolution] : [], view: view)
    }

    @ViewBuilder
    private func view(_ item: ToolbarItemID) -> some View {
        switch item {
        case .hand, .brush, .erase, .linear, .radial, .pipette, .whiteBalancePipette, .select, .repair:
            let tool = LightTool(item)
            IconToggle(item.icon, item.command?.tooltip ?? item.title, isOn: Binding {
                guard model.tool == tool && !crop.active else { return false }
                if item == .whiteBalancePipette { return model.pipetteMode == .whiteBalance }
                if item == .pipette { return model.pipetteMode == .hue }
                return true
            } set: { _ in
                crop.finish()
                if let c = item.command { _ = model.perform(c, app) }
            })
        case .brushSettings:
            BrushButton(model: model)
        case .crop:
            IconToggle(item.icon, crop.applies(app) ? CommandID.toolCrop.tooltip : CropModel.elsewhere,
                       isOn: Binding { crop.active && !crop.straighten } set: { _ in _ = crop.perform(.toolCrop, app) })
                .disabled(!crop.applies(app))
        case .straighten:
            IconToggle(item.icon, crop.applies(app) ? CommandID.toolStraighten.tooltip : CropModel.elsewhere,
                       isOn: Binding { crop.active && crop.straighten } set: { _ in _ = crop.perform(.toolStraighten, app) })
                .disabled(!crop.applies(app))
        case .maskView where ViewElements.shared.toolbarEdge.isSide:
            Menu {
                Picker(item.title, selection: Binding { model.display } set: { model.display = $0 }) {
                    ForEach(MaskDisplay.allCases) { Text(loc($0.rawValue)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: model.display == .image ? "theatermasks" : "theatermasks.fill").font(.system(size: 12))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .tip(CommandID.toggleMask.tooltip + tr(" · schwarz-weiß\(CommandID.toggleMaskBlackWhite.hint)"))
            .accessibilityLabel(item.title)
        case .maskView:
            Picker(item.title, selection: Binding { model.display } set: { model.display = $0 }) {
                ForEach(MaskDisplay.allCases) { Text(loc($0.rawValue)).tag($0) }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .tip(CommandID.toggleMask.tooltip + tr(" · schwarz-weiß\(CommandID.toggleMaskBlackWhite.hint)"))
        case .clipping:
            IconToggle(item.icon, CommandID.toggleClipping.tooltip, isOn: Binding { model.clipping } set: { model.clipping = $0 })
        case .before:
            IconToggle(item.icon, CommandID.toggleBefore.tooltip, isOn: Binding { model.before } set: { model.before = $0 })
        case .split:
            IconToggle(item.icon, CommandID.toggleSplit.tooltip, isOn: Binding { model.split } set: { model.split = $0 })
        case .fullResolution:
            if let fullResolution {
                IconToggle(item.icon, item.title, isOn: fullResolution)
            }
        case .undo:
            IconButton(item.icon, CommandID.undo.tooltip) { app.undo() }.disabled(!app.canUndo)
        case .redo:
            IconButton(item.icon, CommandID.redo.tooltip) { app.redo() }.disabled(!app.canRedo)
        case .copyAdjustments:
            IconButton(item.icon, CommandID.copyAdjustments.tooltip) { app.copyAdjustments() }.disabled(!app.canCopyAdjustments)
        case .applyAdjustments:
            ApplyAdjustmentsButton(app: app)
        case .status:
            StatusButtons(app: app)
        case .moveLayer, .maskColor, .momentBrush, .align, .maskOverlay, .difference, .source, .build:
            EmptyView()   // nur Kombinieren
        }
    }
}

/// Leiste aus den Einträgen des Arbeitsbereichs, gleich in allen Stationen über dem Bild; `view` zeichnet einen Eintrag.
/// Rechtsklick auf die Leiste oder einen Eintrag passt sie an. `hidden` = Einträge, die gerade nichts bewirken könnten.
struct ItemBar<Item: View>: View {
    let station: Station
    var hidden: Set<ToolbarItemID> = []
    @ViewBuilder let view: (ToolbarItemID) -> Item
    private var vertical: Bool { ViewElements.shared.toolbarEdge.isSide }

    var body: some View {
        let items = ToolLayout.shared.station(station).toolbarItems(station.stationID).filter { !hidden.contains($0) }
        let removable = ToolbarItemID.overflowOrder.filter(items.contains)
        StationBar(station: station) {
            // Zu schmal für alle Einträge: die selten gebrauchten nach und nach ins Überlaufmenü (››). Reicht auch
            // das nicht, rollt der Rest, mit ‹‹ ›› an den Rändern, damit sichtbar ist, dass dort noch etwas liegt.
            ViewThatFits(in: vertical ? .vertical : .horizontal) {
                ForEach(0...removable.count, id: \.self) { n in
                    bar(items, moved: Set(removable.prefix(n)), spacers: true)
                }
                OverflowScroller(axis: vertical ? .vertical : .horizontal) {
                    bar(items, moved: Set(removable), spacers: false)
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu { ToolbarMenu(station: station) }
    }

    /// Die Einträge in einer Zeile ohne die ins Überlaufmenü verschobenen (`moved`); `spacers` schiebt Ansicht und
    /// Verlauf nach rechts (nur wenn alles passt).
    private func bar(_ items: [ToolbarItemID], moved: Set<ToolbarItemID>, spacers: Bool) -> some View {
        let shown = items.filter { !moved.contains($0) }
        // Hier beginnt der rechte Teil; steht so ein Eintrag schon ganz links, bleibt alles linksbündig.
        let split = shown.firstIndex { $0.group >= 2 } ?? 0
        return StationBar<EmptyView>.stack {
            ForEach(Array(shown.enumerated()), id: \.element) { k, item in
                if k > 0, shown[k - 1].group != item.group {
                    // Ansicht und Verlauf rechts.
                    if spacers, k == split { Spacer(minLength: 12) }
                    else { StationBar<EmptyView>.separator }
                }
                entry(item, items)
            }
            if !moved.isEmpty {
                OverflowMenu(vertical: vertical) {
                    ForEach(items.filter { moved.contains($0) }, id: \.self) { item in
                        HStack(spacing: 8) {
                            entry(item, items)
                            Text(item.title).font(.callout)
                        }
                    }
                }
            }
            if spacers, split == 0 { Spacer(minLength: 0) }
        }
    }

    private func entry(_ item: ToolbarItemID, _ items: [ToolbarItemID]) -> some View {
        view(item)
            .modifier(IconsOnly(active: vertical))
            .contextMenu { ItemMenu(station: station, item: item, items: items) }
    }
}

/// Knopf ›› mit den Einträgen, für die in der Leiste kein Platz ist.
private struct OverflowMenu<Content: View>: View {
    let vertical: Bool
    @ViewBuilder var content: Content
    @State private var show = false

    var body: some View {
        IconButton(vertical ? "chevron.down.2" : "chevron.right.2", tr("Weitere Werkzeuge")) { show.toggle() }
            .popover(isPresented: $show, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) { content }
                    .padding(10)
                    .labelStyle(.automatic)
            }
    }
}

/// Leiste über dem Bild, gleich in Entwickeln, Kombinieren, Licht & Farbe und Export: außen die Schalter für die
/// linke und rechte Spalte, dazwischen die Einträge der Station (Werkzeuge links, Ansicht und Aktionen rechts).
struct StationBar<Content: View>: View {
    let station: Station
    @ViewBuilder var content: Content
    private var vertical: Bool { ViewElements.shared.toolbarEdge.isSide }

    var body: some View {
        if ViewElements.shared.toolbar {
            Self.stack {
                ColumnToggle(station: station, side: .left)
                content
                StationBar<EmptyView>.separator
                ViewMenuButton(station: station)
                ColumnToggle(station: station, side: .right)
            }
            .padding(vertical ? .vertical : .horizontal, 8)
            .frame(width: vertical ? 44 : nil, height: vertical ? nil : 32)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? .infinity : nil)
            .background(.bar)
        }
    }

    /// Einträge neben- bzw. bei seitlicher Leiste untereinander.
    static func stack<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        let side = ViewElements.shared.toolbarEdge.isSide
        let layout = side ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout(content)
    }

    /// Trennstrich zwischen Gruppen.
    static var separator: some View {
        let side = ViewElements.shared.toolbarEdge.isSide
        return Rectangle().fill(Color(nsColor: .separatorColor))
            .frame(width: side ? 18 : 1, height: side ? 1 : 16)
            .padding(side ? .vertical : .horizontal, 4)
    }
}

/// Beschriftete Knöpfe zeigen in der seitlichen Leiste nur ihr Symbol.
private struct IconsOnly: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.labelStyle(.iconOnly) } else { content }
    }
}

/// Werkzeugleiste am gewählten Rand, daneben bzw. darunter der Inhalt. Der Inhalt behält beim Wechsel seinen Zustand.
struct WithToolbar<Bar: View, Content: View>: View {
    @ViewBuilder var bar: Bar
    @ViewBuilder var content: Content

    var body: some View {
        let e = ViewElements.shared
        let layout = e.toolbarEdge.isSide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            if e.toolbarEdge != .right {
                bar
                if e.toolbar || e.toolbarEdge == .top { line }
            }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if e.toolbarEdge == .right {
                if e.toolbar { line }
                bar
            }
        }
    }

    private var line: some View {
        let side = ViewElements.shared.toolbarEdge.isSide
        return Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: side ? 1 : nil, height: side ? nil : 1)
    }
}

/// Rollbare Leiste (waagrecht oder senkrecht) für zu kleine Fenster: Wo am Anfang oder Ende Einträge verdeckt sind, blendet der Rand
/// weich aus und ein ‹‹- bzw. ››-Knopf erscheint; ein Klick rollt um gut eine Leistenbreite weiter. Trackpad und
/// Mausrad rollen wie gewohnt.
struct OverflowScroller<Content: View>: View {
    var axis: Axis = .horizontal
    @ViewBuilder var content: Content
    @State private var position = ScrollPosition()
    @State private var geo = Geo()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Geo: Equatable {
        var offset: CGFloat = 0, content: CGFloat = 0, visible: CGFloat = 0
        var canBack: Bool { offset > 1 }
        var canForward: Bool { offset + visible < content - 1 }
    }

    private var horizontal: Bool { axis == .horizontal }

    var body: some View {
        ScrollView(horizontal ? .horizontal : .vertical, showsIndicators: false) {
            content.padding(horizontal ? .horizontal : .vertical, 2)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Geo.self) { g in
            horizontal ? Geo(offset: g.contentOffset.x, content: g.contentSize.width, visible: g.containerSize.width)
                : Geo(offset: g.contentOffset.y, content: g.contentSize.height, visible: g.containerSize.height)
        } action: { _, new in geo = new }
        .mask {
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                fade([.clear, .black], geo.canBack)
                Rectangle()
                fade([.black, .clear], geo.canForward)
            }
        }
        .overlay(alignment: horizontal ? .leading : .top) {
            if geo.canBack { pageButton(-1) }
        }
        .overlay(alignment: horizontal ? .trailing : .bottom) {
            if geo.canForward { pageButton(1) }
        }
    }

    private func fade(_ colors: [Color], _ on: Bool) -> some View {
        LinearGradient(colors: colors, startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom)
            .frame(width: horizontal ? (on ? 28 : 0) : nil, height: horizontal ? nil : (on ? 28 : 0))
    }

    private func pageButton(_ direction: CGFloat) -> some View {
        IconButton(horizontal ? (direction < 0 ? "chevron.left.2" : "chevron.right.2") : (direction < 0 ? "chevron.up.2" : "chevron.down.2"),
                   tr("Weitere Werkzeuge ") + (horizontal ? (direction < 0 ? tr("links") : tr("rechts")) : (direction < 0 ? tr("oben") : tr("unten")))) {
            let step = max(geo.visible * 0.8, 60)
            let target = min(max(geo.offset + direction * step, 0), max(geo.content - geo.visible, 0))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                if horizontal { position.scrollTo(x: target) } else { position.scrollTo(y: target) }
            }
        }
        .background(.bar, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Spalte ein- und ausklappen (⌥⌘L / ⌥⌘R); nur, wenn die Station dort eine hat.
private struct ColumnToggle: View {
    let station: Station
    let side: DockID

    var body: some View {
        if ToolLayout.shared.station(station)[side] != nil {
            let toggle = IconToggle(side == .left ? "sidebar.left" : "sidebar.right",
                                    side == .left ? tr("Linke Spalte\(CommandID.toggleLeftDock.hint)") : tr("Rechte Spalte\(CommandID.toggleRightDock.hint)"), isOn: Binding {
                !DockVisibility.shared.isHidden(station, side)
            } set: { _ in DockVisibility.shared.toggle(station, side) })
            if side == .left { toggle; StationBar<EmptyView>.separator } else { StationBar<EmptyView>.separator; toggle }
        }
    }
}

private extension LightTool {
    init(_ item: ToolbarItemID) {
        switch item {
        case .brush: self = .brush
        case .erase: self = .erase
        case .linear: self = .linear
        case .radial: self = .radial
        case .pipette, .whiteBalancePipette: self = .pipette
        case .select: self = .select
        case .repair: self = .repair
        default: self = .hand
        }
    }
}

/// Rechtsklick auf einen Eintrag: ausblenden, verschieben, und alles zur Leiste.
private struct ItemMenu: View {
    let station: Station
    let item: ToolbarItemID
    let items: [ToolbarItemID]
    private var layout: ToolLayout { .shared }

    var body: some View {
        Button("„\(item.title)“ ausblenden") { layout.update(station) { $0.toggleToolbarItem(item, station: station.stationID) } }
        Button("Nach links") { move(-1) }.disabled(items.first == item)
        Button("Nach rechts") { move(1) }.disabled(items.last == item)
        Divider()
        ToolbarMenu(station: station)
    }

    /// Über den nächsten sichtbaren Eintrag hinweg; dazwischen kann ein gerade verborgener stehen.
    private func move(_ d: Int) {
        layout.update(station) { l in
            let all = l.toolbarItems(station.stationID)
            guard let k = items.firstIndex(of: item), let next = items[safe: k + d],
                  let from = all.firstIndex(of: item), let to = all.firstIndex(of: next) else { return }
            l.moveToolbarItem(item, by: to - from, station: station.stationID)
        }
    }
}

/// Häkchenliste aller Einträge der Station und „Standard“ (Rechtsklick auf die Leiste, View → Einträge der Werkzeugleiste).
struct ToolbarMenu: View {
    let station: Station
    private var layout: ToolLayout { .shared }

    var body: some View {
        let s = station.stationID
        let shown = layout.station(station).toolbarItems(s)
        ForEach(ToolbarItemID.available(s), id: \.self) { t in
            Toggle(t.title, isOn: Binding { shown.contains(t) } set: { _ in
                layout.update(station) { $0.toggleToolbarItem(t, station: s) }
            })
        }
        Divider()
        Button("Werkzeugleiste zurücksetzen") { layout.update(station) { $0.toolbar = nil } }
            .disabled(layout.station(station).toolbar == nil)
    }
}

/// Pinselgröße, Härte und Deckkraft im Aufklappfenster.
private struct BrushButton: View {
    @Bindable var model: LightModel
    @State private var show = false

    var body: some View {
        Button { show.toggle() } label: { BrushButtonLabel(brush: model.brush) }
        .controlSize(.small)
        .tip(BrushButtonLabel.tooltip(model.brush))
        .accessibilityLabel(BrushButtonLabel.tooltip(model.brush))
        .popover(isPresented: $show) {
            BrushSettings(brush: $model.brush, presets: model.brushPresets, hint: model.brushHint).labelStyle(.automatic)
        }
    }
}
