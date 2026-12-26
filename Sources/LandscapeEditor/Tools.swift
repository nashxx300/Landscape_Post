import LandscapeCore
import Foundation

/// Stationen ohne Bezug zur Oberfläche (die App hat ihr eigenes `Station`, gleiche Namen).
public enum StationID: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case library, develop, combine, light, export
}

/// Alle Werkzeuge (Panels) der Bearbeitung. Wo eines steht, legt das `WorkspaceLayout` fest; was es zeigt, die
/// Oberfläche. Der Rohwert steht in der Layout-Datei – nicht umbenennen.
public enum ToolID: String, CaseIterable, Codable, Sendable {
    // Entwickeln
    case filmstrip
    // Entwickeln und Licht & Farbe
    case layers, specialLayer
    // Ablegbare Bearbeitungen (`Look`)
    case looks
    case whiteBalance, exposure, presence, colorMixer, colorBalance, curve, levels, sharpen, optics
    case frameAdjust
    // Aufnahmedaten (EXIF) der gezeigten Aufnahme
    case photoInfo
    // Kombinieren
    case combineMethod, combineOverview, combineLayers, combineLayer
    // Zuschnitt (bis 0.5 im Export, jetzt beim Bearbeiten; meist in der Werkzeugleiste)
    case crop
    // Export (bis 0.6 auch „exportFile“ und „outputSharpen“: stehen jetzt in den Rezepten; beim Laden fallen sie weg)
    case exportImages, exportRecipes, sessionOutput
}

/// Wann ein Werkzeug etwas tun kann. Was es nicht kann, bleibt gesperrt an seinem Platz,
/// damit die Werkzeuge nicht springen; was nur in einer Lage Sinn hat, erscheint erst dann.
public enum ToolAvailability: Sendable {
    case always
    /// Gesperrt auf Spezialebenen (Dodge & Burn, Glow, …): die wirken nicht über die normalen Regler.
    case notOnSpecialLayer
    /// Gesperrt auf jeder Ebene: wirkt nur auf die Entwicklung (Hintergrund).
    case backgroundOnly
    /// Nur auf dem Hintergrund zu sehen.
    case backgroundOnlyHidden
    /// Nur bei gewählter Spezialebene zu sehen (ihre eigenen Einstellungen).
    case specialLayerOnly
    /// Nur bei mehreren Aufnahmen zu sehen (beim Einzelbild steht das Bild schon im Session-Streifen).
    case seriesOnly

    /// Warum das Werkzeug gerade gesperrt ist (Tooltip über dem gesperrten Inhalt).
    public var lockedHint: String {
        switch self {
        case .notOnSpecialLayer: tr("Nicht auf Spezialebenen – eine Anpassungsebene oder den Hintergrund wählen.")
        default: tr("Wirkt nur auf den Hintergrund – in Ebenen & Masken den Hintergrund wählen.")
        }
    }
}

/// Lage, von der abhängt, ob ein Werkzeug etwas tun kann.
public struct ToolContext: Equatable, Sendable {
    /// Eine Ebene ist gewählt (nicht der Hintergrund).
    public var onLayer: Bool
    /// Die gewählte Ebene ist eine Spezialebene.
    public var specialLayer: Bool
    /// Die Variante hat mehr als eine Aufnahme.
    public var series: Bool
    public init(onLayer: Bool, specialLayer: Bool, series: Bool = true) {
        self.onLayer = onLayer; self.specialLayer = specialLayer && onLayer; self.series = series
    }
}

public enum ToolState: Sendable { case enabled, disabled, hidden }

/// Beschreibung eines Werkzeugs für Menüs, Reiter und das Layout.
public struct ToolDefinition: Sendable {
    public let id: ToolID
    public let title: String
    /// SF Symbol.
    public let icon: String
    /// Stationen, in die das Werkzeug passt.
    public let stations: Set<StationID>
    public let availability: ToolAvailability
    /// Bringt eine eigene Liste mit (Filmstreifen, Ebenenliste) und liegt deshalb nicht in der gemeinsamen
    /// Rollfläche der Spalte.
    public let scrollsItself: Bool

    public func state(_ c: ToolContext) -> ToolState {
        switch availability {
        case .always: .enabled
        case .notOnSpecialLayer: c.specialLayer ? .disabled : .enabled
        case .backgroundOnly: c.onLayer ? .disabled : .enabled
        case .backgroundOnlyHidden: c.onLayer ? .hidden : .enabled
        case .specialLayerOnly: c.specialLayer ? .enabled : .hidden
        case .seriesOnly: c.series ? .enabled : .hidden
        }
    }
}

extension ToolID {
    public var definition: ToolDefinition {
        let edit: Set<StationID> = [.develop, .light]
        func d(_ title: String, _ icon: String, _ st: Set<StationID>, _ a: ToolAvailability = .always,
               scrolls: Bool = false) -> ToolDefinition {
            ToolDefinition(id: self, title: title, icon: icon, stations: st, availability: a, scrollsItself: scrolls)
        }
        return switch self {
        // Entfallen: Die Serie steht als Leiste über dem Bild. Der Fall bleibt nur, um alte Anordnungen aufzuräumen.
        case .filmstrip: d(tr("Serie"), "film", [], .seriesOnly, scrolls: true)
        // Steht für sich (nimmt nur ihre Höhe).
        case .photoInfo: d(tr("Aufnahmedaten"), "info.circle", [.develop], scrolls: true)
        case .layers: d(tr("Ebenen & Masken"), "square.3.layers.3d", edit)
        case .specialLayer: d(tr("Spezialebene"), "wand.and.stars", edit, .specialLayerOnly)
        case .looks: d(tr("Looks"), "camera.filters", edit)
        case .whiteBalance: d(tr("Weißabgleich"), "thermometer.medium", edit, .notOnSpecialLayer)
        case .exposure: d(tr("Belichtung"), "sun.max", edit, .notOnSpecialLayer)
        case .presence: d(tr("Präsenz"), "sparkles", edit, .notOnSpecialLayer)
        case .colorMixer: d(tr("Farbmischer"), "paintpalette", edit, .notOnSpecialLayer)
        case .colorBalance: d(tr("Farbbalance"), "circle.lefthalf.filled", edit, .notOnSpecialLayer)
        case .curve: d(tr("Kurve"), "point.topleft.down.to.point.bottomright.curvepath", edit, .notOnSpecialLayer)
        case .levels: d(tr("Tonwerte"), "chart.bar", edit, .notOnSpecialLayer)
        case .sharpen: d(tr("Schärfen"), "scope", edit, .notOnSpecialLayer)
        case .optics: d(tr("Optik und Rauschen"), "camera.aperture", edit, .notOnSpecialLayer)
        case .frameAdjust: d(tr("Nur diese Aufnahme"), "photo", [.develop], .backgroundOnlyHidden)
        // Nimmt nur seine Höhe (wie die Aufnahmedaten), die Ebenenliste darunter den Rest.
        case .combineMethod: d(tr("Verrechnung"), "square.stack.3d.down.right", [.combine], scrolls: true)
        case .combineOverview: d(tr("Überblick"), "checklist", [.combine], scrolls: true)
        case .combineLayers: d(tr("Ebenen"), "square.3.layers.3d", [.combine], scrolls: true)
        case .combineLayer: d(tr("Gewählte Ebene"), "slider.horizontal.3", [.combine], scrolls: true)
        case .crop: d(tr("Zuschnitt"), "crop", edit)
        case .exportImages: d(tr("Bilder"), "photo.on.rectangle", [.export])
        case .exportRecipes: d(tr("Rezepte"), "list.bullet.rectangle", [.export])
        case .sessionOutput: d(tr("Ort & Name"), "folder", [.export])
        }
    }
}

// MARK: - Werkzeugleiste

/// Einträge der Werkzeugleiste über dem Bild: Werkzeuge im Bild, Zuschnitt,
/// Ansicht und Verlauf. Welche in welcher Reihenfolge, steht im `StationLayout`. Der Rohwert steht in der
/// Layout-Datei – nicht umbenennen.
public enum ToolbarItemID: String, CaseIterable, Codable, Sendable {
    case hand, brush, erase, linear, radial, pipette, whiteBalancePipette, select, repair
    // Nur Kombinieren
    case moveLayer, maskColor, momentBrush
    case brushSettings
    case crop, straighten
    case align
    case maskView, clipping, before, split
    case maskOverlay, difference, source
    case fullResolution
    case undo, redo
    case copyAdjustments, applyAdjustments
    case status
    case build

    public var title: String {
        switch self {
        case .hand: tr("Hand")
        case .brush: tr("Maske malen")
        case .erase: tr("Maske radieren")
        case .linear: tr("Verlauf")
        case .radial: tr("Radial")
        case .pipette: tr("Farbbereich")
        case .whiteBalancePipette: tr("Weißabgleich-Pipette")
        case .select: tr("Objekt auswählen")
        case .repair: tr("Reparieren")
        case .moveLayer: tr("Ebene verschieben")
        case .maskColor: "Einblenden/Ausblenden"
        case .momentBrush: tr("Momentpinsel")
        case .brushSettings: tr("Pinsel")
        case .crop: tr("Zuschnitt")
        case .straighten: tr("Gerade ausrichten")
        case .align: tr("Ausrichten prüfen")
        case .maskView: tr("Maskenansicht")
        case .clipping: tr("Clipping anzeigen")
        case .before: "Vorher/Nachher"
        case .split: tr("Vorher/Nachher mit Schieber")
        case .maskOverlay: tr("Maske als Overlay")
        case .difference: tr("Differenz zur Ebene darunter")
        case .source: tr("Aufnahme allein")
        case .fullResolution: tr("Volle Auflösung")
        case .undo: tr("Rückgängig")
        case .redo: tr("Wiederholen")
        case .copyAdjustments: tr("Anpassungen kopieren")
        case .applyAdjustments: tr("Anpassungen anwenden")
        case .status: tr("Status")
        case .build: tr("Aufbauen")
        }
    }

    /// Befehl dahinter (Symbol, Tooltip mit Kürzel), sofern es einen gibt.
    public var command: CommandID? {
        switch self {
        case .hand: .toolHand
        case .brush: .toolBrush
        case .erase: .toolErase
        case .linear: .toolLinear
        case .radial: .toolRadial
        case .pipette: .toolPipette
        case .whiteBalancePipette: .toolWhiteBalancePipette
        case .select: .toolSelect
        case .repair: .toolRepair
        case .crop: .toolCrop
        case .straighten: .toolStraighten
        case .maskView: .toggleMask
        case .clipping: .toggleClipping
        case .before: .toggleBefore
        case .split: .toggleSplit
        case .undo: .undo
        case .redo: .redo
        case .copyAdjustments: .copyAdjustments
        case .applyAdjustments: .applyAdjustments
        case .maskColor: .swapColor
        case .align: .toggleAlign
        case .maskOverlay: .toggleMaskOverlay
        case .difference: .toggleDifference
        case .source: .toggleSource
        case .moveLayer, .momentBrush, .build: nil
        case .brushSettings, .fullResolution, .status: nil
        }
    }

    public var icon: String {
        switch self {
        case .brushSettings: "slider.horizontal.3"
        case .fullResolution: "plus.magnifyingglass"
        case .status: "circle.lefthalf.filled"
        case .moveLayer: "arrow.up.and.down.and.arrow.left.and.right"
        case .momentBrush: "water.waves"
        case .build: "square.3.layers.3d.down.right"
        default: command?.symbol ?? "questionmark"
        }
    }

    /// Gruppe; zwischen Gruppen steht in der Leiste ein Abstand.
    public var group: Int {
        switch self {
        case .hand, .brush, .erase, .linear, .radial, .pipette, .whiteBalancePipette, .select, .repair, .brushSettings,
             .moveLayer, .maskColor, .momentBrush: 0
        case .crop, .straighten, .align: 1
        case .maskView, .clipping, .before, .split, .fullResolution, .maskOverlay, .difference, .source: 2
        case .undo, .redo: 3
        case .copyAdjustments, .applyAdjustments: 4
        case .status: 5
        case .build: 6
        }
    }

    /// Stationen, in denen der Eintrag wählbar ist.
    public var stations: Set<StationID> {
        switch self {
        case .fullResolution: [.develop]
        case .status: [.develop, .combine, .light, .export]
        case .moveLayer, .maskColor, .momentBrush, .align, .maskOverlay, .difference, .source, .build: [.combine]
        case .hand, .brush, .brushSettings, .before: [.develop, .combine, .light]
        case .crop, .clipping: [.develop, .light, .export]
        case .undo, .redo: [.develop, .combine, .light, .export]
        default: [.develop, .light]
        }
    }

    /// Wählbar, aber anfangs nicht in der Leiste.
    private func isExtra(_ s: StationID) -> Bool {
        switch s {
        case .combine: [.before, .maskOverlay, .difference, .source].contains(self)
        case .export: [.undo, .redo].contains(self)
        // Die Weißabgleich-Pipette steht im Werkzeug „Weißabgleich“.
        case .develop, .light: self == .whiteBalancePipette
        default: false
        }
    }

    /// Reihenfolge, in der Einträge bei Platzmangel ins Überlaufmenü wandern (selten Gebrauchtes zuerst). Was hier
    /// fehlt (Hand, Pinsel, Vorher/Nachher, Rückgängig, Status, Aufbauen), bleibt immer in der Leiste.
    public static let overflowOrder: [ToolbarItemID] = [
        .whiteBalancePipette, .fullResolution, .copyAdjustments, .applyAdjustments, .maskOverlay, .difference, .source,
        .clipping, .split, .straighten, .radial, .linear, .select, .repair, .maskView, .pipette, .maskColor, .erase,
        .align, .brushSettings, .moveLayer, .momentBrush, .crop,
    ]

    /// Stand des Katalogs, mit dem eine eigene Leiste gespeichert wird.
    public static let catalogRevision = 1

    /// Einträge, die in `s` erst nach dem Stand `revision` wählbar wurden: Eigene Leisten von davor bekommen sie
    /// einmal dazu (wer sie danach ausblendet, behält das).
    static func added(after revision: Int, _ s: StationID) -> [ToolbarItemID] {
        revision < 1 && (s == .combine || s == .export) ? [.status] : []
    }

    /// Alles, was in die Station passt, in Katalog-Reihenfolge.
    public static func available(_ s: StationID) -> [ToolbarItemID] { allCases.filter { $0.stations.contains(s) } }
    public static func standard(_ s: StationID) -> [ToolbarItemID] { available(s).filter { !$0.isExtra(s) } }
}

// MARK: - Arbeitsbereich

/// Spalten neben dem Bild (später auch unten).
public enum DockID: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case left, right
}

/// Breite einer Spalte in Punkten.
public struct DockWidth: Codable, Equatable, Sendable {
    public var min: Double, ideal: Double, max: Double
    public init(_ min: Double, _ ideal: Double, _ max: Double) { self.min = min; self.ideal = ideal; self.max = max }
}

/// Werkzeuge hinter einem Reiter einer Spalte, von oben nach unten. Auf- und zugeklappt bleibt am Panel selbst
/// gemerkt (`panel.<id>` in den Einstellungen). Dasselbe Werkzeug darf in mehreren Reitern stehen (z. B. Ebenen
/// in jedem), in einem Reiter nur einmal.
public struct ToolTab: Codable, Equatable, Sendable {
    public var title: String
    public var icon: String
    public var tools: [ToolID]
    /// Selbst angelegt: bleibt auch ohne Werkzeuge stehen, bis man ihn schließt.
    public var custom = false
    public init(_ title: String, icon: String, _ tools: [ToolID], custom: Bool = false) {
        self.title = title; self.icon = icon; self.tools = tools; self.custom = custom
    }
    /// Darf beim Aufräumen wegfallen.
    var isDisposable: Bool { tools.isEmpty && !custom }
}

public struct Dock: Codable, Equatable, Sendable {
    public var tabs: [ToolTab]
    public var width: DockWidth
    /// Gezeigter Reiter.
    public var selected: Int
    public init(_ tabs: [ToolTab], width: DockWidth, selected: Int = 0) {
        self.tabs = tabs; self.width = width; self.selected = selected
    }
    /// Index des gezeigten Reiters (gültig, solange es Reiter gibt).
    public var current: Int { min(max(selected, 0), max(tabs.count - 1, 0)) }
    /// Werkzeuge des gezeigten Reiters.
    public var tools: [ToolID] { tabs.isEmpty ? [] : tabs[current].tools }

    private enum CodingKeys: String, CodingKey { case tabs, width, selected }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try c.decode([ToolTab].self, forKey: .tabs)
        width = try c.decode(DockWidth.self, forKey: .width)
        selected = try c.decodeIfPresent(Int.self, forKey: .selected) ?? 0
    }
}

/// Stelle eines Werkzeugs: Spalte, Reiter, Position im Reiter.
public struct ToolPlace: Equatable, Hashable, Sendable {
    public var dock: DockID, tab: Int, index: Int
    public init(_ dock: DockID, tab: Int, index: Int) { self.dock = dock; self.tab = tab; self.index = index }
}

public struct StationLayout: Codable, Equatable, Sendable {
    public var docks: [DockID: Dock]
    /// Werkzeugleiste über dem Bild, von links nach rechts; nil = Standard der Station.
    public var toolbar: [ToolbarItemID]?
    /// Stand des Katalogs (`ToolbarItemID.catalogRevision`), mit dem die eigene Leiste entstand; nil = davor.
    public var toolbarRevision: Int?
    public init(_ docks: [DockID: Dock], toolbar: [ToolbarItemID]? = nil) { self.docks = docks; self.toolbar = toolbar }
    public subscript(_ d: DockID) -> Dock? { docks[d] }

    private enum CodingKeys: String, CodingKey { case docks, toolbar, toolbarRevision }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        docks = try c.decode([DockID: Dock].self, forKey: .docks)
        // Unbekannte Einträge (neuere Version) überspringen.
        toolbar = try c.decodeIfPresent([String].self, forKey: .toolbar)?.compactMap(ToolbarItemID.init(rawValue:))
        toolbarRevision = try c.decodeIfPresent(Int.self, forKey: .toolbarRevision)
    }

    /// Einträge der Werkzeugleiste in `s`.
    public func toolbarItems(_ s: StationID) -> [ToolbarItemID] { toolbar ?? ToolbarItemID.standard(s) }

    // MARK: Werkzeugleiste

    public mutating func setToolbar(_ items: [ToolbarItemID], station s: StationID) {
        var seen = Set<ToolbarItemID>()
        let list = items.filter { $0.stations.contains(s) && seen.insert($0).inserted }
        toolbar = list == ToolbarItemID.standard(s) ? nil : list
        toolbarRevision = toolbar == nil ? nil : ToolbarItemID.catalogRevision
    }

    /// Eintrag ein- oder ausblenden; eingeblendet steht er neben seinen Nachbarn aus dem Standard.
    public mutating func toggleToolbarItem(_ t: ToolbarItemID, station s: StationID) {
        var list = toolbarItems(s)
        if let i = list.firstIndex(of: t) { list.remove(at: i) } else {
            let order = ToolbarItemID.allCases
            let k = order.firstIndex(of: t)!
            let at = list.firstIndex { order.firstIndex(of: $0)! > k } ?? list.count
            list.insert(t, at: at)
        }
        setToolbar(list, station: s)
    }

    /// Eintrag um `by` Stellen verschieben.
    public mutating func moveToolbarItem(_ t: ToolbarItemID, by d: Int, station s: StationID) {
        var list = toolbarItems(s)
        guard let i = list.firstIndex(of: t) else { return }
        let j = min(max(i + d, 0), list.count - 1)
        guard i != j else { return }
        list.insert(list.remove(at: i), at: j)
        setToolbar(list, station: s)
    }

    /// Breite einer neu angelegten Spalte.
    public static let newDockWidth = DockWidth(260, 300, 420)

    /// Alle Stellen eines Werkzeugs (Spalten links vor rechts, Reiter, Position).
    public func places(of t: ToolID) -> [ToolPlace] {
        DockID.allCases.flatMap { d in
            (docks[d]?.tabs ?? []).enumerated().compactMap { k, tab in
                tab.tools.firstIndex(of: t).map { ToolPlace(d, tab: k, index: $0) }
            }
        }
    }

    /// Steht irgendwo (in irgendeinem Reiter).
    public func contains(_ t: ToolID) -> Bool { !places(of: t).isEmpty }

    /// Werkzeug an einer Stelle entfernen; leere Reiter und Spalten verschwinden.
    public mutating func remove(at p: ToolPlace) {
        guard var dock = docks[p.dock], dock.tabs.indices.contains(p.tab),
              dock.tabs[p.tab].tools.indices.contains(p.index) else { return }
        dock.tabs[p.tab].tools.remove(at: p.index)
        if dock.tabs[p.tab].isDisposable {
            dock.tabs.remove(at: p.tab)
            if dock.selected > p.tab || dock.selected >= dock.tabs.count { dock.selected = max(dock.selected - 1, 0) }
        }
        docks[p.dock] = dock.tabs.isEmpty ? nil : dock
    }

    /// Werkzeug überall ausblenden.
    public mutating func hide(_ t: ToolID) {
        while let p = places(of: t).last { remove(at: p) }
    }

    /// Werkzeug einfügen. `tab` = Anzahl der Reiter legt einen neuen Reiter an (Titel und Symbol des Werkzeugs),
    /// eine fehlende Spalte wird angelegt. Steht es im Reiter schon, wird es dorthin verschoben.
    public mutating func insert(_ t: ToolID, dock d: DockID, tab: Int, at index: Int) {
        var dock = docks[d] ?? Dock([], width: Self.newDockWidth)
        let k = min(max(tab, 0), dock.tabs.count)
        if k == dock.tabs.count {
            let def = t.definition
            dock.tabs.append(ToolTab(def.title, icon: def.icon, []))
        }
        var i = min(max(index, 0), dock.tabs[k].tools.count)
        if let old = dock.tabs[k].tools.firstIndex(of: t) {
            dock.tabs[k].tools.remove(at: old)
            if old < i { i -= 1 }
        }
        dock.tabs[k].tools.insert(t, at: i)
        docks[d] = dock
    }

    /// Werkzeug von einer Stelle an eine andere ziehen. `tab` und `index` zählen wie vor dem Herausnehmen;
    /// `tab` = Anzahl der Reiter legt einen neuen an. Der Zielreiter wird gezeigt.
    public mutating func move(from p: ToolPlace, to d: DockID, tab: Int, at index: Int) {
        guard let t = docks[p.dock]?.tabs[safe: p.tab]?.tools[safe: p.index] else { return }
        if p.dock == d, p.tab == tab {
            insert(t, dock: d, tab: tab, at: index)   // innerhalb des Reiters (rechnet das Herausnehmen ein)
            return
        }
        let width = docks[d]?.width
        var k = tab
        let before = docks[p.dock]?.tabs.count ?? 0
        remove(at: p)
        // Fiel der Quellreiter weg und lag vor dem Ziel, rückt das Ziel nach.
        if p.dock == d, p.tab < tab, (docks[d]?.tabs.count ?? 0) < before { k -= 1 }
        insert(t, dock: d, tab: k, at: index)
        if let width { docks[d]?.width = width }
        if let n = docks[d]?.tabs.count { docks[d]?.selected = min(max(k, 0), n - 1) }
    }

    /// Werkzeug wieder einblenden: in die Spalte, in der es im Muster steht (sonst rechts), in den gezeigten
    /// Reiter, neben seine Nachbarn aus dem Muster.
    public mutating func show(_ t: ToolID, like pattern: StationLayout) {
        guard !contains(t) else { return }
        let home = pattern.places(of: t).first
        let d = home.map(\.dock) ?? (docks[.right] != nil || docks[.left] == nil ? .right : .left)
        guard let dock = docks[d] else { insert(t, dock: d, tab: 0, at: 0); return }
        let k = dock.current
        let tools = dock.tabs[k].tools
        var at = tools.count
        if let home, let around = pattern[home.dock]?.tabs[safe: home.tab]?.tools {
            if let i = around[..<home.index].reversed().lazy.compactMap({ tools.firstIndex(of: $0) }).first { at = i + 1 }
            else if let i = around[(home.index + 1)...].lazy.compactMap({ tools.firstIndex(of: $0) }).first { at = i }
        }
        insert(t, dock: d, tab: k, at: at)
    }

    // MARK: Reiter

    /// Neuen, noch leeren Reiter hinten anlegen und zeigen; eine fehlende Spalte wird angelegt.
    public mutating func addTab(_ title: String, icon: String = "star", in d: DockID) {
        let t = title.trimmingCharacters(in: .whitespaces)
        var dock = docks[d] ?? Dock([], width: Self.newDockWidth)
        dock.tabs.append(ToolTab(t.isEmpty ? tr("Neuer Reiter") : t, icon: icon, [], custom: true))
        dock.selected = dock.tabs.count - 1
        docks[d] = dock
    }

    /// Werkzeug in genau einem Reiter ein- (hinten) oder ausschalten. Der Reiter bleibt dabei stehen, auch wenn er
    /// leer wird; andere Reiter bleiben, wie sie sind.
    public mutating func setTool(_ t: ToolID, on: Bool, tab k: Int, in d: DockID) {
        guard var tab = docks[d]?.tabs[safe: k], tab.tools.contains(t) != on else { return }
        if on { tab.tools.append(t) } else {
            tab.tools.removeAll { $0 == t }
            if tab.tools.isEmpty { tab.custom = true }
        }
        docks[d]?.tabs[k] = tab
    }

    public mutating func select(tab k: Int, in d: DockID) {
        guard let n = docks[d]?.tabs.count, (0..<n).contains(k) else { return }
        docks[d]?.selected = k
    }

    public mutating func renameTab(_ k: Int, in d: DockID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, docks[d]?.tabs.indices.contains(k) == true else { return }
        docks[d]?.tabs[k].title = t
    }

    public mutating func setTabIcon(_ k: Int, in d: DockID, to icon: String) {
        guard docks[d]?.tabs.indices.contains(k) == true else { return }
        docks[d]?.tabs[k].icon = icon
    }

    /// Reiter verschieben (`to` = neue Position).
    public mutating func moveTab(_ k: Int, in d: DockID, to j: Int) {
        guard var dock = docks[d], dock.tabs.indices.contains(k), dock.tabs.indices.contains(j), k != j else { return }
        let sel = dock.tabs[dock.current]
        dock.tabs.insert(dock.tabs.remove(at: k), at: j)
        dock.selected = dock.tabs.firstIndex(of: sel) ?? 0
        docks[d] = dock
    }

    /// Reiter schließen; seine Werkzeuge sind danach ausgeblendet, sofern sie nicht noch woanders stehen.
    public mutating func removeTab(_ k: Int, in d: DockID) {
        guard var dock = docks[d], dock.tabs.indices.contains(k) else { return }
        dock.tabs.remove(at: k)
        if dock.selected > k || dock.selected >= dock.tabs.count { dock.selected = max(dock.selected - 1, 0) }
        docks[d] = dock.tabs.isEmpty ? nil : dock
    }

    public mutating func setWidth(_ w: Double, of d: DockID) {
        guard let dock = docks[d] else { return }
        docks[d]?.width.ideal = min(max(w, dock.width.min), dock.width.max)
    }

    /// Spalten getauscht: was links stand, steht rechts und umgekehrt.
    public func mirrored() -> StationLayout {
        var l = self
        l.docks = Dictionary(uniqueKeysWithValues: docks.map { ($0.key == .left ? .right : .left, $0.value) })
        return l
    }

    /// Aus der Zeit, als die Serie ein Werkzeug war: Ein Reiter, der nur Serie und Aufnahmedaten enthielt (früher die
    /// linke Spalte), fällt weg, die Aufnahmedaten wandern zu den übrigen Werkzeugen. Sonst bliebe für sie eine ganze
    /// Spalte stehen. Alles andere bleibt, die Serie selbst fällt beim Aufräumen weg.
    func withoutSeriesTab() -> StationLayout {
        func isSeries(_ t: ToolTab) -> Bool {
            !t.custom && t.tools.contains(.filmstrip) && t.tools.allSatisfy { $0 == .filmstrip || $0 == .photoInfo }
        }
        var l = self
        for d in DockID.allCases {
            guard let dock = l.docks[d], let k = dock.tabs.firstIndex(where: isSeries) else { continue }
            let hadInfo = dock.tabs[k].tools.contains(.photoInfo)
            var rest = dock
            rest.tabs.remove(at: k)
            if rest.selected > k || rest.selected >= rest.tabs.count { rest.selected = max(rest.selected - 1, 0) }
            // Ziel: die andere Spalte, sonst ein anderer Reiter derselben. Gibt es keines, bleibt alles stehen.
            let other: DockID = d == .left ? .right : .left
            let target = l.docks[other]?.tabs.isEmpty == false ? other : d
            guard target == other || !rest.tabs.isEmpty else { continue }
            l.docks[d] = rest.tabs.isEmpty ? nil : rest
            if hadInfo, !l.contains(.photoInfo), let n = l.docks[target]?.tabs.count {
                l.docks[target]?.tabs[n - 1].tools.append(.photoInfo)
            }
        }
        return l
    }

    /// Die Werkzeuge der Station stehen links (die breiteste Spalte bzw. die einzige liegt links).
    public var toolsOnLeft: Bool {
        guard let l = docks[.left] else { return false }
        guard let r = docks[.right] else { return true }
        return l.tabs.flatMap(\.tools).count > r.tabs.flatMap(\.tools).count
    }

    /// Diese Anordnung für eine andere Station: Werkzeuge, die dort nicht passen, fallen weg; Werkzeuge nur dieser
    /// Station, die dort standen (`old`), bleiben in ihrer Spalte.
    public func adapted(from s: StationID, to target: StationID, keeping old: StationLayout) -> StationLayout {
        var l = StationLayout(docks.mapValues { dock in
            var d = dock
            d.tabs = dock.tabs.map { var t = $0; t.tools = $0.tools.filter { $0.definition.stations.contains(target) }; return t }
            d.tabs.removeAll(where: \.isDisposable)
            d.selected = min(d.selected, max(d.tabs.count - 1, 0))
            return d
        }.filter { !$0.value.tabs.isEmpty })
        for p in DockID.allCases.flatMap({ d in (old[d]?.tabs ?? []).enumerated().flatMap { k, tab in
            tab.tools.enumerated().map { (ToolPlace(d, tab: k, index: $0.offset), $0.element) } } })
        where !p.1.definition.stations.contains(s) && !l.contains(p.1) {
            let tab = min(p.0.tab, max((l[p.0.dock]?.tabs.count ?? 1) - 1, 0))
            l.insert(p.1, dock: p.0.dock, tab: tab, at: p.0.index)
        }
        l.toolbar = old.toolbar   // die Werkzeugleiste gehört der Station
        l.toolbarRevision = old.toolbarRevision
        return l
    }
}

extension Array {
    public subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Welches Werkzeug wo steht – je Station; als JSON gespeichert.
public struct WorkspaceLayout: Codable, Equatable, Sendable {
    public var name: String
    public var stations: [StationID: StationLayout]

    public init(name: String, stations: [StationID: StationLayout]) { self.name = name; self.stations = stations }

    public subscript(_ s: StationID) -> StationLayout { stations[s] ?? StationLayout([:]) }

    /// Alle Stationen gespiegelt (Werkzeuge links ↔ rechts).
    public func mirrored() -> WorkspaceLayout {
        WorkspaceLayout(name: name, stations: stations.mapValues { $0.mirrored() })
    }

    /// Werkzeuge rechts in allen Stationen.
    public static let standard: WorkspaceLayout = {
        let edit: [ToolID] = [.layers, .specialLayer, .looks, .whiteBalance, .exposure, .presence, .colorMixer,
                              .colorBalance, .curve, .levels, .sharpen, .optics]
        let inspector = DockWidth(300, 330, 420)
        return WorkspaceLayout(name: "Standard", stations: [
            .develop: StationLayout([
                .right: Dock([ToolTab("Bearbeiten", icon: "slider.horizontal.3", edit + [.frameAdjust, .photoInfo])],
                             width: inspector),
            ]),
            .light: StationLayout([
                .right: Dock([ToolTab("Bearbeiten", icon: "slider.horizontal.3", edit)], width: inspector),
            ]),
            .combine: StationLayout([
                .right: Dock([ToolTab("Kombinieren", icon: "square.stack.3d.up",
                                      [.combineMethod, .combineOverview, .combineLayers, .combineLayer])],
                             width: inspector),
            ]),
            .export: StationLayout([
                .right: Dock([ToolTab("Export", icon: "square.and.arrow.up",
                                      [.exportImages, .exportRecipes, .sessionOutput])],
                             width: inspector),
            ]),
        ])
    }()

    /// Eine Spalte rechts mit Reitern, für kleine Bildschirme. Ebenen stehen in jedem Reiter.
    public static let laptop: WorkspaceLayout = {
        func tabs(_ develop: Bool) -> [ToolTab] {
            var t = [
                ToolTab("Belichtung", icon: "sun.max", [.layers, .specialLayer, .looks, .whiteBalance, .exposure, .presence]
                        + (develop ? [.frameAdjust] : [])),
                ToolTab("Farbe", icon: "paintpalette", [.layers, .colorBalance, .colorMixer, .curve, .levels]),
                ToolTab("Details", icon: "scope", [.layers, .sharpen, .optics] + (develop ? [.photoInfo] : [])),
            ]
            return t
        }
        let w = DockWidth(280, 310, 400)
        var l = standard
        l.name = "Laptop"
        l.stations[.develop] = StationLayout([.right: Dock(tabs(true), width: w)])
        l.stations[.light] = StationLayout([.right: Dock(tabs(false), width: w)])
        return l
    }()

    /// Zwei Spalten: links Ebenen und Grundeinstellungen, rechts Farbe und Details.
    public static let largeScreen: WorkspaceLayout = {
        let w = DockWidth(300, 330, 420)
        let left: [ToolID] = [.layers, .specialLayer, .looks, .whiteBalance, .exposure, .presence]
        let right: [ToolID] = [.colorBalance, .colorMixer, .curve, .levels, .sharpen, .optics]
        var l = standard
        l.name = "Großer Bildschirm"
        l.stations[.develop] = StationLayout([
            .left: Dock([ToolTab("Bearbeiten", icon: "slider.horizontal.3", [.photoInfo] + left)], width: w),
            .right: Dock([ToolTab("Farbe und Details", icon: "paintpalette", right + [.frameAdjust])], width: w),
        ])
        l.stations[.light] = StationLayout([
            .left: Dock([ToolTab("Bearbeiten", icon: "slider.horizontal.3", left)], width: w),
            .right: Dock([ToolTab("Farbe und Details", icon: "paintpalette", right)], width: w),
        ])
        return l
    }()

    /// Mitgelieferte Arbeitsbereiche.
    public static let builtIn: [WorkspaceLayout] = [standard, laptop, largeScreen]

    /// Gibt es andere Stationen mit denselben Werkzeugen? (Kombinieren und Export haben nur eigene.)
    public static func canApplyToOthers(from s: StationID) -> Bool {
        StationID.allCases.contains { t in t != s && ToolID.allCases.contains { $0.definition.stations.isSuperset(of: [s, t]) } }
    }

    /// Anordnung einer Station auf alle anderen übertragen, in die ihre Werkzeuge passen.
    public mutating func applyToAllStations(from s: StationID) {
        let source = self[s]
        for target in StationID.allCases where target != s {
            guard ToolID.allCases.contains(where: { $0.definition.stations.isSuperset(of: [s, target]) }) else { continue }
            stations[target] = source.adapted(from: s, to: target, keeping: self[target])
        }
    }

    /// Räumt eine geladene Datei auf: Werkzeuge, die nicht in die Station passen oder doppelt in einem Reiter
    /// stehen, fallen weg; leere Reiter auch. Unbekannte Werkzeuge (neuere Version) verwirft schon das Laden.
    public func validated() -> WorkspaceLayout {
        var w = self
        for (s, stored) in stations {
            let layout = s == .develop ? stored.withoutSeriesTab() : stored
            var l = layout
            for (d, dock) in layout.docks {
                var tabs = dock.tabs.map { tab in
                    var seen = Set<ToolID>()
                    var t = tab
                    t.tools = tab.tools.filter { $0.definition.stations.contains(s) && seen.insert($0).inserted }
                    return t
                }
                tabs.removeAll(where: \.isDisposable)
                l.docks[d] = tabs.isEmpty ? nil : Dock(tabs, width: dock.width, selected: min(max(dock.selected, 0), max(tabs.count - 1, 0)))
            }
            if let t = layout.toolbar {
                l.setToolbar(t, station: s)
                let added = ToolbarItemID.added(after: layout.toolbarRevision ?? 0, s)
                for new in added where !l.toolbarItems(s).contains(new) {
                    l.toggleToolbarItem(new, station: s)
                }
            }
            w.stations[s] = l
        }
        return w
    }

    // MARK: Datei

    public static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("Landscape Post/Workspace.json")
    }

    /// Gespeicherter Arbeitsbereich, sonst der Standard. Werkzeuge, die die Datei nicht kennt, kommen von selbst
    /// nicht dazu – wer eines ausgeblendet hat, soll es nicht wiederbekommen.
    public static func load(from url: URL = fileURL) -> WorkspaceLayout {
        guard let data = try? Data(contentsOf: url) else { return .standard }
        do { return try decode(data) } catch {
            NSLog("Arbeitsbereich \(url.path) unlesbar, nehme Standard: \(error)")
            return .standard
        }
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    /// Unbekannte Werkzeuge (aus einer neueren Version) werden übersprungen statt die ganze Datei zu verwerfen.
    public static func decode(_ data: Data) throws -> WorkspaceLayout {
        try JSONDecoder().decode(WorkspaceLayout.self, from: data).validated()
    }
}

extension ToolTab {
    private enum CodingKeys: String, CodingKey { case title, icon, tools, custom }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        icon = try c.decode(String.self, forKey: .icon)
        tools = try c.decode([String].self, forKey: .tools).compactMap(ToolID.init(rawValue:))
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(title, forKey: .title)
        try c.encode(icon, forKey: .icon)
        try c.encode(tools, forKey: .tools)
        if custom { try c.encode(true, forKey: .custom) }
    }
}

/// Arbeitsbereiche auf der Platte: der aktuelle (mit allen Änderungen) und die selbst gesicherten. Änderungen
/// am aktuellen ändern einen gesicherten erst beim erneuten Sichern.
public struct WorkspaceLibrary: Codable, Equatable, Sendable {
    public var current: WorkspaceLayout
    public var saved: [WorkspaceLayout]

    public init(current: WorkspaceLayout = .standard, saved: [WorkspaceLayout] = []) {
        self.current = current; self.saved = saved
    }

    /// Mitgelieferte und eigene, ein eigener verdeckt einen mitgelieferten gleichen Namens.
    public var all: [WorkspaceLayout] {
        WorkspaceLayout.builtIn.filter { b in !saved.contains { $0.name == b.name } } + saved
    }

    public func named(_ n: String) -> WorkspaceLayout? { all.first { $0.name == n } }
    public func isBuiltIn(_ n: String) -> Bool { WorkspaceLayout.builtIn.contains { $0.name == n } }
    public func isSaved(_ n: String) -> Bool { saved.contains { $0.name == n } }

    /// Arbeitsbereich wählen.
    public mutating func choose(_ n: String) {
        if let w = named(n) { current = w }
    }

    /// Hat der aktuelle Änderungen gegenüber seinem gesicherten bzw. mitgelieferten Stand? (Gezeigter Reiter und
    /// Breiten zählen nicht.)
    public var isModified: Bool {
        guard let w = named(current.name) else { return true }
        return w.arrangement != current.arrangement
    }

    /// Aktuellen unter einem Namen sichern (ersetzt einen eigenen gleichen Namens).
    public mutating func save(as name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        current.name = n
        if let i = saved.firstIndex(where: { $0.name == n }) { saved[i] = current } else { saved.append(current) }
    }

    /// Zurück auf den gesicherten bzw. mitgelieferten Stand.
    public mutating func revert() {
        current = named(current.name) ?? .standard
    }

    public mutating func delete(_ n: String) {
        saved.removeAll { $0.name == n }
        if current.name == n, named(n) == nil { current.name = WorkspaceLayout.standard.name }
    }

    public mutating func rename(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != old, let i = saved.firstIndex(where: { $0.name == old }), !saved.contains(where: { $0.name == n })
        else { return }
        saved[i].name = n
        if current.name == old { current.name = n }
    }

    // MARK: Datei

    public static var fileURL: URL { WorkspaceLayout.fileURL }

    /// Datei lesen. Versteht auch die ältere Form (nur ein Arbeitsbereich); ohne oder mit kaputter Datei Standard.
    public static func load(from url: URL = fileURL) -> WorkspaceLibrary {
        guard let data = try? Data(contentsOf: url) else { return WorkspaceLibrary() }
        do { return try decode(data) } catch {
            NSLog("Arbeitsbereiche \(url.path) unlesbar, nehme Standard: \(error)")
            return WorkspaceLibrary()
        }
    }

    public static func decode(_ data: Data) throws -> WorkspaceLibrary {
        if let lib = try? JSONDecoder().decode(WorkspaceLibrary.self, from: data) {
            return WorkspaceLibrary(current: lib.current.validated(), saved: lib.saved.map { $0.validated() })
        }
        return WorkspaceLibrary(current: try WorkspaceLayout.decode(data))
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}

extension WorkspaceLayout {
    struct Arrangement: Equatable {
        var tabs: [DockID: [ToolTab]]
        var toolbar: [ToolbarItemID]?
    }
    /// Nur, welches Werkzeug wo steht, und die Werkzeugleiste (ohne gezeigten Reiter und Breiten).
    var arrangement: [StationID: Arrangement] {
        stations.mapValues { Arrangement(tabs: $0.docks.mapValues(\.tabs), toolbar: $0.toolbar) }
    }
}

extension WorkspaceLibrary {
    /// Station des aktuellen Arbeitsbereichs.
    public subscript(_ s: StationID) -> StationLayout { current[s] }
}
