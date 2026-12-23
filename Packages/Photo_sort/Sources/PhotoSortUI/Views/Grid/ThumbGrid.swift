import SwiftUI
import AppKit

// MARK: - Schnittstelle (unabhängig von der Implementierung)

public typealias ThumbID = String

/// Modifikatoren beim Klick (für Auswahl: ⌘ = umschalten, ⇧ = Bereich).
public struct ThumbClickModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = ThumbClickModifiers(rawValue: 1)
    public static let shift   = ThumbClickModifiers(rawValue: 2)
    public static let option  = ThumbClickModifiers(rawValue: 4)

    public init(_ flags: NSEvent.ModifierFlags) {
        var m: ThumbClickModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.option) { m.insert(.option) }
        self = m
    }
}

/// Alles, was ein Raster zum Anzeigen braucht. Wertetyp; das Raster hält keinen eigenen Zustand der Daten.
public struct ThumbGridConfig {
    /// Reihenfolge der Zellen.
    public var ids: [ThumbID]
    /// Zellmodell zu einer ID (muss billig und threadsicher auf dem Main-Thread sein).
    /// Wird in der Zelle selbst aufgerufen (feingranulare Beobachtung: eine Änderung betrifft nur sichtbare Zellen).
    public var model: (ThumbID) -> ThumbCellModel
    /// Breite einer Zelle in Punkten; die Höhe ergibt sich aus `ThumbCell.height(forWidth:density:)`.
    public var cellWidth: CGFloat
    public var spacing: CGFloat = DK.Space.m
    public var selection: Set<ThumbID> = []
    public var focus: ThumbID?
    public var dropTarget: ThumbID?
    /// Einfachklick (mit Modifikatoren).
    public var onClick: (ThumbID, ThumbClickModifiers) -> Void = { _, _ in }
    /// Doppelklick / Return.
    public var onOpen: (ThumbID) -> Void = { _ in }
    /// Gummiband-Auswahl: die getroffenen Zellen in Anzeigereihenfolge und die Auswahl, zu der sie dazukommen
    /// (mit ⌘ der Stand vor dem Ziehen, sonst leer). Nur ohne Gruppen (`sections`) verfügbar.
    public var onRectSelect: ((_ hits: [ThumbID], _ base: Set<ThumbID>) -> Void)?
    /// Optional: Treiber zum programmatischen Scrollen (Messung, „Fokus sichtbar machen“).
    public var scroll: ThumbGridScrollDriver?
    /// Optional: Kontextmenü einer Zelle (wird erst beim Öffnen aufgebaut).
    public var contextMenu: ((ThumbID) -> AnyView)?
    /// Optional: Drag & Drop (liefert den Datenträger; Auswahl-Logik macht der Aufrufer).
    public var dragItem: ((ThumbID) -> NSItemProvider)?
    /// Optional: Inhalt des Info-Popovers (ⓘ erscheint nur, wenn gesetzt).
    public var infoContent: ((ThumbID) -> AnyView)?
    /// Klick auf das Stapel-Abzeichen einer Zelle (nur bei `stackCount > 1`).
    public var onToggleStack: ((ThumbID) -> Void)?
    /// Optional: Gruppen mit Kopfzeile (Sortierung „nach Ordner“). Leer = ein Raster über `ids`.
    public var sections: [ThumbGridSection] = []
    public var sectionHeader: ((ThumbGridSection) -> AnyView)?
    /// Scrollt bei Fokus-Änderung zur Zelle (Tastaturnavigation).
    public var scrollsToFocus = false
    /// Äußerer Abstand des Rasters.
    public var inset: CGFloat?

    public init(ids: [ThumbID], model: @escaping (ThumbID) -> ThumbCellModel, cellWidth: CGFloat) {
        self.ids = ids
        self.model = model
        self.cellWidth = cellWidth
    }

    /// Zellhöhe; Dichte wird vom ersten Modell abgeleitet (einheitlich im ganzen Raster).
    public var cellHeight: CGFloat {
        ThumbCell.height(forWidth: cellWidth, density: ids.first.map { model($0).density } ?? .standard)
    }
}

/// Eine Gruppe mit Kopfzeile.
public struct ThumbGridSection: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var ids: [ThumbID]
    public init(id: String, title: String, ids: [ThumbID]) { self.id = id; self.title = title; self.ids = ids }
}

/// Von der Implementierung befüllt: erlaubt Scrollen per Code und liefert Maße.
@MainActor
public final class ThumbGridScrollDriver {
    public var scrollTo: (CGFloat) -> Void = { _ in }
    /// Höhe des gesamten Inhalts und des sichtbaren Bereichs (aktuell).
    public var contentHeight: CGFloat = 0
    public var viewportHeight: CGFloat = 0
    public var maxOffset: CGFloat { max(0, contentHeight - viewportHeight) }
    public init() {}
}

public enum ThumbGridKind: String, CaseIterable, Sendable {
    case lazyVGrid
    case collectionView
}

/// Fabrik: wählt die Implementierung.
public struct ThumbGrid: View {
    public var config: ThumbGridConfig
    public var kind: ThumbGridKind

    public init(config: ThumbGridConfig, kind: ThumbGridKind = .lazyVGrid) {
        self.config = config
        self.kind = kind
    }

    public var body: some View {
        switch kind {
        case .lazyVGrid: ThumbGridLazy(config: config)
        case .collectionView: ThumbGridLazy(config: config)   // Variante B folgt nur, falls die Messung A durchfallen lässt
        }
    }
}

/// Lage der Zellen im `LazyVGrid`, berechnet statt gemessen (nicht sichtbare Zellen existieren nicht).
/// Das Raster zentriert seine Spalten; der Rest der Breite verteilt sich links und rechts.
struct ThumbGridLayout {
    var width: CGFloat
    var cell: CGSize
    var spacing: CGFloat
    var inset: CGFloat
    var count: Int

    var columns: Int { max(1, Int((width - 2 * inset + spacing) / (cell.width + spacing))) }

    private var left: CGFloat {
        let used = CGFloat(columns) * (cell.width + spacing) - spacing
        return (width - used) / 2
    }

    func frame(_ i: Int) -> CGRect {
        CGRect(x: left + CGFloat(i % columns) * (cell.width + spacing),
               y: inset + CGFloat(i / columns) * (cell.height + spacing),
               width: cell.width, height: cell.height)
    }

    func index(at p: CGPoint) -> Int? {
        indices(in: CGRect(origin: p, size: .zero).insetBy(dx: -0.01, dy: -0.01)).first
    }

    /// Getroffene Zellen in Anzeigereihenfolge; prüft nur die berührten Zeilen.
    func indices(in rect: CGRect) -> [Int] {
        let step = cell.height + spacing
        let first = max(0, Int((rect.minY - inset) / step))
        let last = Int((rect.maxY - inset) / step)
        guard count > 0, last >= first, first * columns < count else { return [] }
        return (first * columns ..< min(count, (last + 1) * columns)).filter { frame($0).intersects(rect) }
    }
}

// MARK: - Implementierung A: LazyVGrid

public struct ThumbGridLazy: View {
    public var config: ThumbGridConfig
    @State private var position = ScrollPosition()
    @State private var width: CGFloat = 800
    @State private var viewportHeight: CGFloat = 0
    /// Breite des Rasterinhalts (ohne Rollbalken); Grundlage der Gummiband-Geometrie.
    @State private var contentWidth: CGFloat = 800

    public init(config: ThumbGridConfig) { self.config = config }

    private var inset: CGFloat { config.inset ?? config.spacing }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: config.cellWidth, maximum: config.cellWidth), spacing: config.spacing)]
    }

    private var columnCount: Int {
        max(1, Int(((width - 2 * inset) + config.spacing) / (config.cellWidth + config.spacing)))
    }

    public var body: some View {
        let h = config.cellHeight
        ScrollViewReader { proxy in
            ScrollView {
                if config.sections.isEmpty {
                    cells(config.ids, height: h)
                        .padding(inset)
                        // Auch die Lücken und der Platz unter der letzten Zeile müssen Mausklicks annehmen.
                        .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
                        .overlay(alignment: .topLeading) { marqueeView }
                        .gesture(marqueeGesture(height: h), isEnabled: config.onRectSelect != nil)
                } else {
                    LazyVStack(alignment: .leading, spacing: DK.Space.l) {
                        ForEach(config.sections) { section in
                            VStack(alignment: .leading, spacing: DK.Space.s) {
                                config.sectionHeader?(section)
                                cells(section.ids, height: h)
                            }
                        }
                    }
                    .padding(inset)
                }
            }
            .scrollPosition($position)
            .onChange(of: config.focus) { _, f in
                // Während des Gummibands nicht scrollen, sonst läuft das Raster unter der Maus weg.
                if config.scrollsToFocus, marquee == nil, let f { proxy.scrollTo(f, anchor: .center) }
            }
            .onAppear {
                // Beim Zurückkehren aus der Lupe wird das Raster neu aufgebaut. Ohne diesen Aufruf
                // startet es oben, obwohl der Fokus unverändert ist.
                guard config.scrollsToFocus, let f = config.focus else { return }
                DispatchQueue.main.async { proxy.scrollTo(f, anchor: .center) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            width = size.width
            viewportHeight = size.height
            update(viewport: size.height)
        }
        .onAppear {
            config.scroll?.scrollTo = { y in position.scrollTo(y: y) }
            update(viewport: config.scroll?.viewportHeight ?? 0)
        }
        .onChange(of: config.ids.count) { update(viewport: config.scroll?.viewportHeight ?? 0) }
        .onChange(of: config.cellWidth) { update(viewport: config.scroll?.viewportHeight ?? 0) }
    }

    private func cells(_ ids: [ThumbID], height h: CGFloat) -> some View {
        LazyVGrid(columns: columns, spacing: config.spacing) {
            ForEach(ids, id: \.self) { id in
                ThumbGridLazyCell(
                    id: id, model: config.model,
                    selected: config.selection.contains(id),
                    focused: config.focus == id,
                    dropTarget: config.dropTarget == id,
                    width: config.cellWidth,
                    onClick: config.onClick, onOpen: config.onOpen,
                    contextMenu: config.contextMenu, dragItem: config.dragItem, infoContent: config.infoContent,
                    onToggleStack: config.onToggleStack)
                .equatable()
                .frame(width: config.cellWidth, height: h)
                .id(id)
            }
        }
    }

    // MARK: Gummiband

    /// Rahmen des Gummibands in den Koordinaten des Rasterinhalts (scrollt mit). Setzt sich auch bei Abbruch zurück.
    @GestureState private var marquee: CGRect?
    /// Auswahl vor dem Ziehen, mit dem Startpunkt als Kennung des Zugs.
    @State private var marqueeBase: (start: CGPoint, ids: Set<ThumbID>)?

    @ViewBuilder
    private var marqueeView: some View {
        if let m = marquee {
            Rectangle()
                .fill(DK.State.marqueeFill)
                .overlay(Rectangle().stroke(DK.State.accent, lineWidth: 1))
                .frame(width: m.width, height: m.height)
                .offset(x: m.minX, y: m.minY)
                .allowsHitTesting(false)
        }
    }

    /// Ziehen im leeren Raum zwischen den Zellen wählt alle getroffenen Fotos. Ein Zug, der auf einer Zelle beginnt,
    /// bleibt dem Ziehen der Datei (Drag & Drop) vorbehalten.
    private func marqueeGesture(height h: CGFloat) -> some Gesture {
        let layout = ThumbGridLayout(
            width: contentWidth, cell: CGSize(width: config.cellWidth, height: h),
            spacing: config.spacing, inset: inset, count: config.ids.count)
        return DragGesture(minimumDistance: 4, coordinateSpace: .local)
            .updating($marquee) { value, state, _ in
                guard layout.index(at: value.startLocation) == nil else { return }
                state = Self.rect(value)
            }
            .onChanged { value in
                guard layout.index(at: value.startLocation) == nil else { return }
                if marqueeBase?.start != value.startLocation {
                    let additive = NSEvent.modifierFlags.contains(.command)
                    marqueeBase = (value.startLocation, additive ? config.selection : [])
                }
                let hits = layout.indices(in: Self.rect(value)).map { config.ids[$0] }
                config.onRectSelect?(hits, marqueeBase?.ids ?? [])
            }
            .onEnded { _ in marqueeBase = nil }
    }

    private static func rect(_ v: DragGesture.Value) -> CGRect {
        CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
               width: abs(v.translation.width), height: abs(v.translation.height))
    }

    private func update(viewport: CGFloat) {
        guard let d = config.scroll else { return }
        let rows = (config.ids.count + columnCount - 1) / columnCount
        d.viewportHeight = viewport
        d.contentHeight = CGFloat(rows) * (config.cellHeight + config.spacing) + config.spacing
    }
}

/// Zelle im Raster. Besitzt Hover und Info-Popover und holt ihr Modell selbst: beobachtete Werte (Bewertung, Etikett …)
/// werden damit in der Zelle gelesen, ein Zugriff invalidiert nur die betroffenen sichtbaren Zellen. `==` vergleicht nur
/// die Eingaben des Rasters, damit ein neu aufgebautes Raster unveränderte Zellen nicht neu zeichnet.
struct ThumbGridLazyCell: View, Equatable {
    let id: ThumbID
    let model: (ThumbID) -> ThumbCellModel
    let selected: Bool
    let focused: Bool
    let dropTarget: Bool
    let width: CGFloat
    let onClick: (ThumbID, ThumbClickModifiers) -> Void
    let onOpen: (ThumbID) -> Void
    let contextMenu: ((ThumbID) -> AnyView)?
    let dragItem: ((ThumbID) -> NSItemProvider)?
    let infoContent: ((ThumbID) -> AnyView)?
    var onToggleStack: ((ThumbID) -> Void)?
    @State private var hover = false
    @State private var infoOpen = false

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.selected == b.selected && a.focused == b.focused && a.dropTarget == b.dropTarget
            && a.width == b.width
    }

    var body: some View {
        var s: ThumbCellState = []
        if hover { s.insert(.hovered) }
        if selected { s.insert(.selected) }
        if focused { s.insert(.focused) }
        if dropTarget { s.insert(.dropTarget) }
        if infoOpen { s.insert(.infoOpen) }
        let m = model(id)
        // Bei „Nur Bild“ gibt es kein ⓘ (keine Überlagerungen).
        let info: (() -> Void)? = infoContent == nil || m.density == .imageOnly ? nil : { infoOpen.toggle() }
        let stack: (() -> Void)? = m.stackCount > 1 ? onToggleStack.map { f in { f(id) } } : nil
        return ThumbCell(model: m, state: s, onInfo: info, onToggleStack: stack)
            .popover(isPresented: $infoOpen, arrowEdge: .trailing) { infoContent?(id) }
            .onHover { hover = $0 }
            .onTapGesture(count: 2) { onOpen(id) }
            .onTapGesture { onClick(id, ThumbClickModifiers(NSEvent.modifierFlags)) }
            .modifier(ThumbDragModifier(id: id, dragItem: dragItem))
            .contextMenu { contextMenu?(id) }
            .help(m.title)
    }
}

private struct ThumbDragModifier: ViewModifier {
    let id: ThumbID
    let dragItem: ((ThumbID) -> NSItemProvider)?
    func body(content: Content) -> some View {
        if let dragItem { content.onDrag { dragItem(id) } } else { content }
    }
}
