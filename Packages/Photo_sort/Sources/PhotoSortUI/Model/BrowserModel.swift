import AppKit
import Foundation
import Observation
import PhotoSortCore
import SwiftUI
import UniformTypeIdentifiers

/// Fachzustand eines Fensters: Tabs, aktive Quelle, geladene Fotos, Sitzung, Sammlungen.
/// Je Fenster eine Instanz (die Wurzel-View erzeugt sie als `@State`).
///
/// ## Rückgängig (UndoManager des Fensters) – Bestandsliste der Undo-Fälle
/// Vorher (eigener `undoStack: [BrowserUndoEntry]`, nur ⌘Z, kein Redo):
/// 1. `.movedPhotos([old: new])` – Fotos verschieben (Kontextmenü „Verschieben nach …“, ⌘J, Drag & Drop auf Ordner,
///    Sitzungs-Papierkorb ⌘⌫). Nachher: `FileActionService.registerMoveUndo` – „n Fotos verschieben“ /
///    „n Fotos in den Sitzungs-Papierkorb legen“.
/// 2. `.renamedPhoto(old:new:)` – Foto umbenennen. Nachher: „Foto umbenennen“.
/// 3. `.renamedOrMovedFolder(old:new:)` – Ordner umbenennen/verschieben (Seitenleiste, Drag & Drop).
///    Nachher: „Ordner umbenennen“ / „Ordner verschieben“.
/// 4. `.collections(previous:description:)` – Sammlungs-Stand: Foto(s) aus Sammlung entfernen,
///    Stufe verschieben (Tasten, Kontextmenü, ⌥↑/⌥↓), Projekt aktualisieren (Assistent im Bearbeiten-Modus).
///    Nachher: `registerCollectionsUndo` mit denselben Beschreibungen als Aktionsnamen.
/// Nicht undo-fähig waren und sind (bewusst unverändert): Bewertungen (Sterne/Etikett), Hinzufügen zu Sammlungen,
/// Kopieren, macOS-Papierkorb, Wiederherstellen aus dem Sitzungs-Papierkorb, Sammlungs-/Album-Verwaltung der Seitenleiste.
@Observable @MainActor
public final class BrowserModel {
    // MARK: Teilmodelle

    public let selection: SelectionModel
    public let filter: FilterState
    public let activity: ActivityCenter
    public let toasts: ToastCenter
    public private(set) var ratings: RatingService!
    public private(set) var files: FileActionService!
    public private(set) var curation: CurationModel!
    public private(set) var photobook: PhotobookModel!
    public private(set) var offline: OfflineService!

    // MARK: Fenster-Zustand (von Menübefehlen gesetzt)

    public var showSidebar = true
    public var sidebarWasVisibleBeforeLoupe = true
    /// Aktiver Arbeitsbereich („Import“ bleibt kein Dauerzustand, siehe `switchWorkspace`).
    public var workspace: Workspace = .library {
        // Auch beim erneuten Wählen desselben Bereichs (z. B. „Assistent“ aus dem Durchgang heraus).
        didSet {
            endReview()
            if workspace == .library, activeCollectionStale, let src = activeSource { loadSource(src) }
        }
    }
    /// Die in „Sichten“ geöffnete Sammlung wurde aus einem anderen Arbeitsbereich geändert; beim Zurückkehren neu laden.
    @ObservationIgnored private var activeCollectionStale = false
    /// Geführter Durchgang „Fotobuch durchsehen“; `nil` = nicht aktiv.
    public internal(set) var review: PhotobookReviewModel?
    @ObservationIgnored var panelsBeforeReview = (sidebar: true, inspector: true)
    /// Import-Modell des Arbeitsbereichs Import; lebt mit dem Fenster und läuft beim Wechsel des Arbeitsbereichs weiter.
    @ObservationIgnored public lazy var importer: ImportModel = makeImporter()
    /// Inspektor rechts.
    public var showInspector = true
    /// Zeitleiste unter der Filterleiste. Zuklappen hebt den gewählten Zeitraum auf, sonst filterte etwas Unsichtbares.
    public var showTimeline = UserDefaults.standard.bool(forKey: "PhotoSort.showTimeline") {
        didSet {
            guard showTimeline != oldValue else { return }
            UserDefaults.standard.set(showTimeline, forKey: "PhotoSort.showTimeline")
            if !showTimeline, filter.period != nil { filter.period = nil } else { recomputeVisible() }
        }
    }
    /// Felder der Zeitleiste; `nil`, solange sie zugeklappt ist.
    private(set) var timeline: PhotoTimeline?
    /// Knöpfe und Menüs für Landscape Post erscheinen nur, wenn es installiert ist.
    public internal(set) var hasLandscapePost = LandscapePostLauncher.locateApp() != nil
    /// Zähler: Änderung = „Raster soll den Tastaturfokus bekommen“ (die Wurzel-View besitzt den `@FocusState`).
    public var gridFocusToken = 0

    // MARK: Sitzung & Sammlungen

    public var session: Session?
    public var recentSessions: [URL] = []
    public var collectionStore: VirtualCollectionStore
    /// Dateipfad → Sammlungsnamen; vorab berechnet, damit Rasterkacheln nicht alle Sammlungen linear durchsuchen.
    public private(set) var collectionMembership: [String: [String]]

    // MARK: Tabs

    public var tabs: [BrowserTab]
    public var activeTabID: UUID
    public var activeSource: LibrarySource?
    /// Verlauf der geöffneten Quellen je Tab für Zurück/Vor. Nur Nutzeraktionen (`selectSource`) füllen ihn.
    struct SourceHistory { var back: [LibrarySource] = []; var forward: [LibrarySource] = [] }
    private var sourceHistory: [UUID: SourceHistory] = [:]
    /// Stand vor dem letzten Einfachklick in der Seitenleiste (für den Doppelklick, siehe `openInNewTabFromSidebar`).
    private struct SidebarClick {
        var clicked: LibrarySource
        var tabID: UUID
        var previous: LibrarySource?
        var history: SourceHistory?
        var time: Date
    }
    @ObservationIgnored private var lastSidebarClick: SidebarClick?
    /// Aktive Ansicht in „Sichten“ (Raster, Lupe, Vergleich, Übersicht).
    public var viewMode: BrowserViewMode = .grid {
        didSet {
            guard viewMode != oldValue else { return }
            if oldValue == .compare { selection.pinned = nil; compareCandidate = nil }
            if oldValue == .survey { surveyURLs = []; surveyFocus = nil }
            syncActiveTabState()
        }
    }
    /// `true` = Lupe. Setzen von `false` führt immer zurück ins Raster.
    public var loupe: Bool {
        get { viewMode == .loupe }
        set { viewMode = newValue ? .loupe : .grid }
    }

    // MARK: Geladene Aufnahmen des aktiven Tabs

    public var folder: URL?
    public var photos: [PhotoInfo] = [] { didSet { visibleInputsChanged() } }
    public var ratingsByURL: [URL: Rating] = [:] { didSet { visibleInputsChanged() } }
    public var cardRatings: CardRatings? { didSet { visibleInputsChanged() } }
    public private(set) var visiblePhotos: [PhotoInfo] = []
    /// Raster-IDs (Dateipfade) und Nachschlagetabelle der sichtbaren Fotos; mit `visiblePhotos` zwischengespeichert.
    public private(set) var visibleIDs: [String] = []
    @ObservationIgnored public private(set) var visibleByPath: [String: PhotoInfo] = [:]
    public var scanning = false
    public var importedURLs: Set<URL> = []
    public var activeTotalBytes: Int64?
    public var status = L("Sitzung, Karte oder Ordner zum Sichten öffnen")

    // MARK: Einstellungen & Entwicklung

    /// Zellbreite des Rasters in Punkten (Regler der Statusleiste).
    public var thumbSize: Double = 160
    /// Info-Dichte der Rasterzellen (Taste J).
    public var thumbDensity: ThumbDensity = .standard
    public var autoAdvance = ShortcutSettings.load().autoAdvance
    public var shortcutSettings: ShortcutSettings = ShortcutSettings.load()
    public var developStore: QuickDevelopStore = QuickDevelopStore.load()
    public var developClipboard: QuickDevelopSettings?
    /// „Bearbeiten mit“: Varianten und offene Übergaben an andere Bildprogramme.
    public var editVariants: EditVariantStore = EditVariantStore.load() { didSet { visibleInputsChanged() } }
    /// Aufgeklappte Stapel (Original mit seinen Varianten).
    public var expandedVariantStacks: Set<URL> = [] { didSet { visibleInputsChanged() } }
    /// Fotos je sichtbarem Stapel (mit Original), nur für Originale mit sichtbaren Varianten.
    public internal(set) var variantStackCounts: [URL: Int] = [:]
    @ObservationIgnored var editWatchTimer: Timer?
    @ObservationIgnored var editWatchScanning = false
    @ObservationIgnored var editActivationObserver: NSObjectProtocol?

    // MARK: Lupe

    public var loupeZoom: CGFloat = 1.0
    public var showLoupeFilmstrip = true
    /// Vorher/Nachher: die Lupe zeigt das Original ohne Schnell-Entwicklung.
    public var loupeShowOriginal = false
    public var loupeZoomToggleToken = 0
    /// ⌘+ / ⌘− / Zurücksetzen: die Lupe wertet den Befehl aus und zoomt um die Mausposition.
    public var loupeZoomCommand = LoupeZoomCommand()
    /// Leertaste in der Lupe (Antippen = umschalten, Halten/Ziehen = Hand-Werkzeug).
    public var spaceHand = SpaceHandTool()
    /// Temporäre Bildfolge der Lupe (Fotobuch-Projekt); `nil` = Lupe zeigt `visiblePhotos`.
    public var projectLoupe: ProjectLoupeSequence?
    /// Im Hintergrund gelesene Aufnahmedaten der Projekt-Lupe.
    public var projectLoupeInfos: [URL: PhotoInfo] = [:]
    /// Info-Einblendung der Lupe: 0 aus · 1 Name + Bewertung · 2 volle Belichtungsdaten (Taste I).
    public var loupeInfoLevel = 0

    // MARK: Vergleich & Übersicht

    /// Kandidat (rechts) im Vergleich; das fixierte Bild liegt in `selection.pinned`.
    public var compareCandidate: URL?
    /// Aktive Seite im Vergleich (empfängt Bewertungstasten).
    public var compareActiveSide: CompareSide = .candidate
    public let compareZoom = CompareZoomState()
    /// Fotos der Übersicht (2–12) und die fokussierte Kachel.
    public var surveyURLs: [URL] = []
    public var surveyFocus: URL?

    // MARK: Dialoge (Auslöser aus Kontextmenü/Tasten; Texteingaben bleiben in den Views)

    public var showRenamePhotoAlert = false
    public var renamePhotoTarget: URL?
    public var renamePhotoInput = ""
    public var showNewCollectionFromSelectionAlert = false
    public var newCollectionFromSelectionName = ""
    public var photoExportPayload: PhotoExportPayload?

    public struct PhotoExportPayload: Identifiable {
        public let id = UUID()
        public let urls: [URL]
    }

    public func requestExport(urls: [URL]? = nil) {
        let targets: [URL]
        if let urls, !urls.isEmpty {
            targets = urls
        } else if !selection.targets.isEmpty {
            targets = selection.targets
        } else if let focus = selection.focus {
            targets = [focus]
        } else {
            return
        }
        photoExportPayload = PhotoExportPayload(urls: targets)
    }
    public var newCollectionFromSelectionTargets: [URL] = []

    // MARK: Undo (siehe BrowserModel+Undo.swift)

    @ObservationIgnored public var undoManager: UndoManager = UndoManager() {
        didSet { observeUndoManager() }
    }
    public internal(set) var canUndo = false
    public internal(set) var canRedo = false
    public internal(set) var undoMenuTitle = L("Rückgängig")
    public internal(set) var redoMenuTitle = L("Wiederholen")
    @ObservationIgnored var undoObservers: [NSObjectProtocol] = []

    // MARK: Interna

    @ObservationIgnored var loadTask: Task<Void, Never>?
    @ObservationIgnored var sizeTask: Task<Void, Never>?
    @ObservationIgnored var loadActivityID: UUID?
    @ObservationIgnored var sizeActivityID: UUID?
    @ObservationIgnored private var recomputeDepth = 0
    @ObservationIgnored private var recomputePending = false
    /// Speichert Sammlungen (Tests ersetzen dies, damit keine echten Daten überschrieben werden).
    @ObservationIgnored public var persistCollections: (VirtualCollectionStore) -> Void = { store in
        BrowserModel.persistQueue.async { StoreFile.saveReporting(L("Sammlungen")) { try store.save() } }
    }
    @ObservationIgnored public var persistDevelop: (QuickDevelopStore) -> Void = { store in
        BrowserModel.persistQueue.async { StoreFile.saveReporting(L("Schnell-Entwicklung")) { try store.save() } }
    }
    @ObservationIgnored public var persistEditVariants: (EditVariantStore) -> Void = { store in
        BrowserModel.persistQueue.async { StoreFile.saveReporting(L("Bearbeitete Fassungen")) { try store.save() } }
    }
    /// Serielle Warteschlange für Schreibzugriffe (Reihenfolge bleibt erhalten, Main-Thread bleibt frei).
    nonisolated static let persistQueue = DispatchQueue(label: "photosort.persist", qos: .utility)

    public init(initialFolder: URL? = nil) {
        let firstTab = BrowserTab(source: initialFolder.map { .folder($0.standardizedFileURL) })
        self.tabs = [firstTab]
        self.activeTabID = firstTab.id
        self.folder = initialFolder
        let store = VirtualCollectionStore.load()
        self.collectionStore = store
        self.collectionMembership = store.membershipIndex
        self.selection = SelectionModel()
        self.filter = FilterState()
        self.activity = ActivityCenter()
        self.toasts = ToastCenter()
        self.ratings = RatingService(browser: self)
        self.files = FileActionService(browser: self)
        self.curation = CurationModel(browser: self)
        self.photobook = PhotobookModel(browser: self)
        self.offline = OfflineService(browser: self)
        filter.onFilterChanged = { [weak self] in self?.filterChanged() }
        filter.onSubfoldersChanged = { [weak self] in
            guard let self, let src = self.activeSource else { return }
            self.loadSource(src)
        }
        observeUndoManager()
        // Metadaten-Cache vorab im Hintergrund laden (idempotent).
        Task.detached(priority: .utility) { PhotoMetadataCache.shared.preload() }
    }

    // MARK: - Abgeleitete Werte

    public var activeSourceTitle: String? {
        let peers = tabs.compactMap { $0.source?.folderURL }
        switch activeSource {
        case .folder(let u): return FolderDisplayNames.label(for: u, peers: peers)
        case .folders(let list):
            let names = list.prefix(3).map { FolderDisplayNames.label(for: $0, peers: list) }.joined(separator: ", ")
            return list.count > 3 ? L("\(list.count) Ordner (\(names) …)") : L("\(list.count) Ordner (\(names))")
        case .allSessionImages: return session.map { L("Alle Bilder (\($0.name))") } ?? L("Alle Bilder")
        case .album(let id): return session?.manifest.albums.first { $0.id == id }?.name ?? L("Album")
        case .smartAlbum(let id): return session?.manifest.smartAlbums.first { $0.id == id }?.name ?? L("Intelligentes Album")
        case .collection(let id): return collectionStore.collection(id: id)?.name ?? L("Sammlung")
        case nil: return folder.map { FolderDisplayNames.label(for: $0) }
        }
    }

    public var isViewingSessionTrash: Bool {
        guard let s = session, let f = activeSource?.folderURL else { return false }
        return f.standardizedFileURL == s.url(.trash).standardizedFileURL
    }

    public var starCounts: [Int: Int] {
        var counts: [Int: Int] = [:]
        for p in photos {
            counts[rating(for: p).stars, default: 0] += 1
        }
        return counts
    }

    public func rating(for p: PhotoInfo) -> Rating {
        if let cr = cardRatings {
            return Rating(stars: cr.stars(p) ?? p.embeddedRating ?? 0)
        }
        return ratingsByURL[p.url] ?? Rating(stars: p.embeddedRating ?? 0)
    }

    // MARK: - Sichtbare Fotos (zwischengespeichert)

    private func visibleInputsChanged() {
        if recomputeDepth > 0 { recomputePending = true } else { recomputeVisible() }
    }

    private func recomputeVisible() {
        var shown = filter.visiblePhotos(from: photos, rating: { rating(for: $0) })
        if showTimeline || filter.period != nil {
            let calendar = calendarDates
            let date: (PhotoInfo) -> Date? = { calendar[$0.url.path] ?? $0.date }
            timeline = showTimeline ? .make(all: photos, shown: shown, date: date, stars: { rating(for: $0).stars }) : nil
            if let period = filter.period { shown = shown.filter { PhotoTimeline.contains(period, date($0)) } }
        } else if timeline != nil {
            timeline = nil
        }
        visiblePhotos = arrangeVariantStacks(shown)
        // Projekt-Lupe: Pfeiltasten blättern in deren Fotos; die Rasterfolge gilt erst wieder nach dem Schließen.
        if projectLoupe != nil {
            projectLoupe?.savedOrder = visiblePhotos.map(\.url)
        } else {
            selection.order = visiblePhotos.map(\.url)
        }
        visibleByPath = Dictionary(visiblePhotos.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        visibleIDs = visiblePhotos.map { $0.url.path }
        reconcileViewMode()
    }

    /// Aufnahmezeiten eines Jahreskalenders: Fertige Dateien tragen sie nicht immer selbst.
    private var calendarDates: [String: Date] {
        guard case .collection(let id) = activeSource, let group = collectionStore.collection(id: id)?.groupName else { return [:] }
        return collectionStore.settings(forGroup: group)?.calendar?.photos.compactMapValues(\.date) ?? [:]
    }

    /// Fasst mehrere Änderungen zusammen, damit die sichtbare Liste nur einmal neu berechnet wird.
    func batch(_ body: () -> Void) {
        recomputeDepth += 1
        body()
        recomputeDepth -= 1
        if recomputeDepth == 0, recomputePending {
            recomputePending = false
            recomputeVisible()
        }
    }

    private func filterChanged() {
        let previous = selection.order
        syncActiveTabState()
        recomputeVisible()
        selection.reconcile(previousOrder: previous)
    }

    public func requestGridFocus() { gridFocusToken += 1 }

    /// `J`: Nur Bild → Standard → Ausführlich → Nur Bild.
    public func cycleDensity() {
        thumbDensity = thumbDensity.next
        status = L("Raster-Dichte: \(thumbDensity.title)")
    }

    // MARK: - Tab-Verwaltung

    public func syncActiveTabState() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        tabs[idx].source = activeSource
        tabs[idx].starsFilter = filter.starsFilter
        tabs[idx].fileTypes = filter.fileTypes
        tabs[idx].labelFilter = filter.labelFilter
        tabs[idx].searchText = filter.searchText
        tabs[idx].sortOrder = filter.sortOrder
        tabs[idx].loupe = loupe
    }

    /// Übernimmt Filter, Sortierung und Lupe eines Tabs.
    private func applyTabState(_ tab: BrowserTab, loupe newLoupe: Bool? = nil) {
        filter.apply(tab: tab)
        let previous = selection.order
        recomputeVisible()
        selection.reconcile(previousOrder: previous)
        loupe = newLoupe ?? tab.loupe
    }

    public func switchToTab(_ id: UUID) {
        guard id != activeTabID, let tab = tabs.first(where: { $0.id == id }) else { return }
        syncActiveTabState()
        activeTabID = id
        applyTabState(tab)
        if let src = tab.source {
            loadSource(src)
        } else {
            activeSource = nil
            folder = nil
            photos = []
            selection.reset()
        }
    }

    public func openInNewTab(_ source: LibrarySource) {
        if let existing = tabs.first(where: { $0.source == source }) {
            switchToTab(existing.id)
            return
        }
        syncActiveTabState()
        let newTab = BrowserTab(source: source)
        tabs.append(newTab)
        activeTabID = newTab.id
        applyTabState(newTab, loupe: false)
        loadSource(source)
    }

    /// Einfachklick in der Seitenleiste: Quelle sofort im aktuellen Tab öffnen. Der Stand davor wird gemerkt, damit ein
    /// Doppelklick ihn wiederherstellen kann; der zweite Klick eines Doppelklicks lädt nicht noch einmal.
    func selectSourceFromSidebar(_ source: LibrarySource, now: Date = Date()) {
        showLibrary()
        if let last = lastSidebarClick, last.clicked == source, activeSource == source,
           now.timeIntervalSince(last.time) <= NSEvent.doubleClickInterval { return }
        lastSidebarClick = SidebarClick(clicked: source, tabID: activeTabID, previous: activeSource,
                                        history: sourceHistory[activeTabID], time: now)
        selectSource(source)
    }

    /// Doppelklick in der Seitenleiste: Der bisherige Tab bekommt seine Quelle samt Verlauf zurück, die angeklickte
    /// öffnet sich in einem zusätzlichen Tab (oder in dem, der sie schon zeigt). Ein leerer Tab wird weiterverwendet.
    func openInNewTabFromSidebar(_ source: LibrarySource) {
        showLibrary()
        if let last = lastSidebarClick, last.clicked == source, last.tabID == activeTabID, activeSource == source,
           let previous = last.previous, previous != source {
            sourceHistory[activeTabID] = last.history
            activeSource = previous
            syncActiveTabState()
            // Der zweite Einfachklick kann erst nach dem Doppelklick eintreffen und soll dann nichts mehr laden.
            lastSidebarClick?.previous = nil
        }
        openInNewTab(source)
    }

    public func openFoldersAsTabs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        syncActiveTabState()
        var lastID = activeTabID
        for u in urls {
            let src = LibrarySource.folder(u.standardizedFileURL)
            if let existing = tabs.first(where: { $0.source == src }) {
                lastID = existing.id
            } else {
                let t = BrowserTab(source: src)
                tabs.append(t)
                lastID = t.id
            }
        }
        switchToTab(lastID)
        status = L("\(urls.count) Ordner als Tabs geöffnet")
    }

    public func addEmptyTab() {
        syncActiveTabState()
        let defaultSource: LibrarySource? = session.map { .folder($0.url(.capture).standardizedFileURL) } ?? activeSource
        let newTab = BrowserTab(source: defaultSource)
        tabs.append(newTab)
        activeTabID = newTab.id
        applyTabState(newTab, loupe: false)
        if let src = defaultSource {
            loadSource(src)
        }
    }

    public func closeActiveTab() { closeTab(activeTabID) }

    public func closeTab(_ id: UUID) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: idx)
        if activeTabID == id {
            let nextIdx = min(idx, tabs.count - 1)
            let next = tabs[nextIdx]
            activeTabID = next.id
            applyTabState(next)
            if let src = next.source {
                loadSource(src)
            } else {
                activeSource = nil
                photos = []
            }
        }
    }

    public func mergeTabs(sourceID: UUID, targetID: UUID) {
        guard sourceID != targetID else { return }
        syncActiveTabState()
        guard let srcTab = tabs.first(where: { $0.id == sourceID }),
              let dstIdx = tabs.firstIndex(where: { $0.id == targetID }) else { return }
        let srcFolders = srcTab.source?.folderURLs ?? []
        let dstFolders = tabs[dstIdx].source?.folderURLs ?? []
        guard !srcFolders.isEmpty, !dstFolders.isEmpty,
              let merged = LibrarySource.fromFolders(dstFolders + srcFolders) else {
            status = L("Nur Ordner-Tabs lassen sich zusammenführen")
            return
        }
        tabs[dstIdx].source = merged
        tabs.removeAll { $0.id == sourceID }
        activeTabID = targetID
        if let t = tabs.first(where: { $0.id == targetID }) {
            applyTabState(t, loupe: false)
        }
        loadSource(merged)
        status = L("Tabs zusammengeführt (\(merged.folderURLs.count) Ordner)")
    }

    public func splitTab(_ tabID: UUID) {
        syncActiveTabState()
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = tabs[idx]
        let folders: [URL]
        switch tab.source {
        case .folders(let list) where list.count > 1:
            folders = list
        case .collection(let colID):
            folders = collectionStore.collection(id: colID)?.sourceFolders.filter {
                FileManager.default.fileExists(atPath: $0.path)
            } ?? []
        default:
            return
        }
        guard folders.count > 1 else { return }

        let expanded = folders.map { BrowserTab(source: .folder($0.standardizedFileURL)) }
        if case .folders = tab.source {
            // Multi-Ordner-Tab direkt an gleicher Stelle in einzelne Tabs expandieren
            tabs.replaceSubrange(idx...idx, with: expanded)
        } else {
            // Sammlung behalten, Quellordner als neue Tabs dahinter öffnen
            tabs.insert(contentsOf: expanded, at: idx + 1)
        }
        if let first = expanded.first {
            switchToTab(first.id)
        }
        status = L("In \(expanded.count) einzelne Ordner-Tabs aufgeteilt")
    }

    public func mergeAllFolderTabs() {
        syncActiveTabState()
        let folderTabs = tabs.filter { !($0.source?.folderURLs.isEmpty ?? true) }
        guard folderTabs.count >= 2 else { return }
        let allFolders = folderTabs.flatMap { $0.source?.folderURLs ?? [] }
        guard let merged = LibrarySource.fromFolders(allFolders) else { return }
        let keepID = folderTabs[0].id
        let removeIDs = Set(folderTabs.dropFirst().map(\.id))
        if let idx = tabs.firstIndex(where: { $0.id == keepID }) {
            tabs[idx].source = merged
        }
        tabs.removeAll { removeIDs.contains($0.id) }
        activeTabID = keepID
        loupe = false
        loadSource(merged)
        status = L("\(folderTabs.count) Ordner-Tabs zusammengeführt (\(merged.folderURLs.count) Ordner)")
    }

    public func closeOtherTabs(keeping keepID: UUID) {
        syncActiveTabState()
        guard let keep = tabs.first(where: { $0.id == keepID }) else { return }
        tabs = [keep]
        if activeTabID != keepID {
            switchToTab(keepID)
        }
    }

    // MARK: - Sitzungen & Quellen

    /// Erststart: Sitzung/Ordner/Karte öffnen. Dateizugriffe laufen im Hintergrund.
    public func start() {
        startEditWatch()
        Task {
            let recents = await Task.detached(priority: .userInitiated) { RecentSessionsStore.load() }.value
            recentSessions = recents
            if let f = folder {
                if let s = await Self.openSessionOffMain(f) {
                    activateSession(s)
                } else {
                    selectSource(.folder(f.standardizedFileURL))
                }
            } else if let last = recents.first, let s = await Self.openSessionOffMain(last) {
                activateSession(s)
            } else if let cand = await ImportModel.detectCardsAsync().first {
                selectSource(.folder(cand.standardizedFileURL))
            }
        }
    }

    nonisolated static func openSessionOffMain(_ url: URL) async -> Session? {
        await Task.detached(priority: .userInitiated) { try? Session.open(url) }.value
    }

    public func chooseSession() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowedContentTypes = [
            UTType(filenameExtension: Session.fileExtension) ?? .data,
            UTType(filenameExtension: ForeignSession.databaseExtension) ?? .data,
            .folder,
        ]
        p.message = L("Sitzung (.lpsession, .cosessiondb oder Sitzungsordner) wählen")
        if let root = session?.root { p.directoryURL = root.deletingLastPathComponent() }
        if p.runModal() == .OK, let u = p.url {
            openSession(at: u)
        }
    }

    public func openSession(at url: URL) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try Session.open(url) } }.value
            switch result {
            case .success(let s): activateSession(s)
            case .failure(let error): fail(error.localizedDescription)
            }
        }
    }

    public func createSession(name: String, in parent: URL) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try Session.create(name: name, in: parent) } }.value
            switch result {
            case .success(let s): activateSession(s)
            case .failure(let error): fail(error.localizedDescription)
            }
        }
    }

    public func activateSession(_ s: Session) {
        session = s
        let root = s.root
        BrowserModel.persistQueue.async { RecentSessionsStore.record(root) }
        BrowserModel.persistQueue.async {
            let r = RecentSessionsStore.load()
            Task { @MainActor in self.recentSessions = r }
        }
        let target = LibrarySource.folder(s.url(.capture).standardizedFileURL)
        if activeSource != nil {
            openInNewTab(target)
        } else {
            selectSource(target)
        }
    }

    public func syncForeignAlbums() {
        guard var s = session else { return }
        do {
            let res = try s.mergeForeignAlbums()
            session = s
            status = L("Fremde Session: \(res.albums) Alben, \(res.smart) intelligente Alben übernommen")
        } catch {
            fail(error.localizedDescription)
        }
    }

    public func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = L("Speicherkarte (DCIM) oder Ordner zum Sichten wählen")
        if let f = folder { p.directoryURL = f }
        if p.runModal() == .OK, let u = p.url {
            let target = LibrarySource.folder(u.standardizedFileURL)
            if activeSource != nil {
                openInNewTab(target)
            } else {
                selectSource(target)
            }
        }
    }

    public func selectSource(_ source: LibrarySource) {
        if let current = activeSource, current != source {
            var h = sourceHistory[activeTabID] ?? SourceHistory()
            h.back.append(current)
            if h.back.count > 50 { h.back.removeFirst() }
            h.forward = []
            sourceHistory[activeTabID] = h
        }
        loadSource(source)
        syncActiveTabState()
    }

    /// Quellen-Verlauf des Tabs: zurück zur vorher geöffneten Quelle.
    public func goBackSource() { stepSourceHistory(from: \.back, to: \.forward) }

    /// Quellen-Verlauf des Tabs: wieder vor, nach einem Zurück.
    public func goForwardSource() { stepSourceHistory(from: \.forward, to: \.back) }

    private func stepSourceHistory(from: WritableKeyPath<SourceHistory, [LibrarySource]>,
                                   to: WritableKeyPath<SourceHistory, [LibrarySource]>) {
        guard var h = sourceHistory[activeTabID] else { return }
        var target: LibrarySource?
        while target == nil, let candidate = h[keyPath: from].popLast() {
            if isKnown(candidate), candidate != activeSource { target = candidate }
        }
        if target != nil, let current = activeSource { h[keyPath: to].append(current) }
        sourceHistory[activeTabID] = h
        guard let target else { return }
        loadSource(target)
        syncActiveTabState()
    }

    /// Inzwischen gelöschte Sammlungen und Alben überspringen (ohne Dateizugriff).
    private func isKnown(_ source: LibrarySource) -> Bool {
        switch source {
        case .collection(let id): collectionStore.collection(id: id) != nil
        case .album(let id): session?.manifest.albums.contains { $0.id == id } ?? false
        case .smartAlbum(let id): session?.manifest.smartAlbums.contains { $0.id == id } ?? false
        case .allSessionImages: session != nil
        case .folder, .folders: true
        }
    }

    func remapSourceHistory(from oldURL: URL, to newURL: URL) {
        sourceHistory = sourceHistory.mapValues { h in
            SourceHistory(back: h.back.map { $0.remappingFolder(from: oldURL, to: newURL) },
                          forward: h.forward.map { $0.remappingFolder(from: oldURL, to: newURL) })
        }
    }

    func removeFromSourceHistory(folder: URL) {
        let prefix = folder.path + "/"
        func gone(_ s: LibrarySource) -> Bool { s.folderURLs.contains { $0 == folder || $0.path.hasPrefix(prefix) } }
        sourceHistory = sourceHistory.mapValues { h in
            SourceHistory(back: h.back.filter { !gone($0) }, forward: h.forward.filter { !gone($0) })
        }
    }

    /// Nur in „Sichten“: In den anderen Arbeitsbereichen wäre der Wechsel unsichtbar.
    public var canGoBackSource: Bool { workspace == .library && sourceHistory[activeTabID]?.back.isEmpty == false }
    public var canGoForwardSource: Bool { workspace == .library && sourceHistory[activeTabID]?.forward.isEmpty == false }

    public func toggleSidebar() {
        withAnimation(DK.Motion.fast(reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { showSidebar.toggle() }
    }

    // MARK: - Laden

    public func loadSource(_ source: LibrarySource) {
        loadTask?.cancel()
        activity.finish(loadActivityID)
        loadActivityID = nil
        if source != activeSource { filter.clearPeriodSilently() }
        activeSource = source
        activeCollectionStale = false
        scanning = true
        batch {
            photos = []
            ratingsByURL = [:]
            importedURLs = []
        }
        selection.reset()

        let recurse = filter.includeSubfolders
        let activeSess = session
        let variants = variantSnapshot()
        let title = L("Lade Aufnahmen")
        let activityID = activity.begin(title: title, cancel: { [weak self] in self?.loadTask?.cancel() })
        loadActivityID = activityID

        switch source {
        case .folder(let url):
            folder = url
            status = L("Öffne \(url.lastPathComponent) …")
            loadTask = Task.detached(priority: .userInitiated) {
                // Karten-Bewertungen & Listing laufen im Hintergrund (NAS/SMB-tauglich).
                let onCard = CardRatings.forCard(containing: url)
                // Phase 1: Sofortiges Listing ohne Dateien zu öffnen (nur dieser Ordner;
                // rekursiv nur wenn Option aktiv oder Speicherkarte mit DCIM).
                var stubs = Library.fastStubs(in: url, recursive: recurse)
                if !recurse && stubs.isEmpty {
                    let hasDCIM = FileManager.default.fileExists(atPath: url.appendingPathComponent("DCIM").path)
                    if hasDCIM || url.lastPathComponent.uppercased() == "DCIM" {
                        stubs = Library.fastStubs(in: url, recursive: true)
                    }
                }
                guard !Task.isCancelled else { return }
                let initialStubs = Self.addingVariants(stubs, variants)
                // Auf Karten gelten eigene Bewertungen; Kameras vergeben Dateinamen dort immer wieder neu.
                let known = onCard == nil ? Self.fillingFromCache(initialStubs) : (photos: initialStubs, ratings: [:])
                await MainActor.run {
                    guard self.activeSource == source else { return }
                    self.cardRatings = onCard
                    self.applyLoaded(scanned: known.photos, ratings: known.ratings, imported: [])
                }
                await self.enrichInBackground(stubs: known.photos, source: source, onCard: onCard != nil, activityID: activityID)
            }

        case .folders(let urls):
            folder = urls.first
            cardRatings = nil
            status = L("Öffne \(urls.count) Ordner …")
            loadTask = Task.detached(priority: .userInitiated) {
                var seen = Set<String>()
                var all: [PhotoInfo] = []
                for u in urls {
                    guard !Task.isCancelled else { return }
                    for p in Library.fastStubs(in: u, recursive: recurse)
                    where seen.insert(p.url.standardizedFileURL.path).inserted {
                        all.append(p)
                    }
                }
                guard !Task.isCancelled else { return }
                let known = Self.fillingFromCache(Self.addingVariants(all, variants))
                await MainActor.run {
                    guard self.activeSource == source else { return }
                    self.applyLoaded(scanned: known.photos, ratings: known.ratings, imported: [])
                }
                await self.enrichInBackground(stubs: known.photos, source: source, onCard: false, activityID: activityID)
            }

        case .allSessionImages:
            guard let s = activeSess else { scanning = false; finishLoadActivity(activityID); return }
            folder = s.url(.capture)
            cardRatings = nil
            status = L("Lade alle Bilder der Sitzung …")
            loadTask = Task.detached(priority: .userInitiated) {
                let known = Self.fillingFromCache(Self.addingVariants(Library.fastStubs(for: s.allImages()), variants))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeSource == source else { return }
                    self.applyLoaded(scanned: known.photos, ratings: known.ratings, imported: [])
                }
                await self.enrichInBackground(stubs: known.photos, source: source, onCard: false, activityID: activityID)
            }

        case .album(let id):
            guard let s = activeSess else { scanning = false; finishLoadActivity(activityID); return }
            folder = s.url(.capture)
            cardRatings = nil
            status = L("Lade Album …")
            loadTask = Task.detached(priority: .userInitiated) {
                let known = Self.fillingFromCache(Self.addingVariants(Library.fastStubs(for: s.albumFiles(id)), variants))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeSource == source else { return }
                    self.applyLoaded(scanned: known.photos, ratings: known.ratings, imported: [])
                }
                await self.enrichInBackground(stubs: known.photos, source: source, onCard: false, activityID: activityID)
            }

        case .smartAlbum(let id):
            guard let s = activeSess else { scanning = false; finishLoadActivity(activityID); return }
            folder = s.url(.capture)
            cardRatings = nil
            status = L("Lade intelligentes Album …")
            loadTask = Task.detached(priority: .userInitiated) {
                let known = Self.fillingFromCache(Self.addingVariants(Library.fastStubs(for: s.smartAlbumFiles(id)), variants))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeSource == source else { return }
                    self.applyLoaded(scanned: known.photos, ratings: known.ratings, imported: [])
                }
                await self.enrichInBackground(stubs: known.photos, source: source, onCard: false, activityID: activityID)
            }

        case .collection(let id):
            guard let col = collectionStore.collection(id: id) else { scanning = false; finishLoadActivity(activityID); return }
            folder = col.sourceFolders.first
            cardRatings = nil
            // Sofort anzeigen – ohne einen einzigen Dateizugriff: bekannte Fotos kommen mit Datum & Sternen
            // aus dem Metadaten-Cache, unbekannte als Platzhalter. Alles Weitere läuft im Hintergrund.
            let cache = PhotoMetadataCache.shared
            var cachedRatings: [URL: Rating] = [:]
            var seen = Set<String>()
            let stubs: [PhotoInfo] = col.items.compactMap { (path: String) -> PhotoInfo? in
                guard seen.insert(path).inserted else { return nil }
                if let hit = cache.lookup(path: path) {
                    if let r = hit.rating { cachedRatings[hit.info.url] = r }
                    return hit.info
                }
                return Library.placeholder(for: URL(filePath: path, directoryHint: .notDirectory))
            }
            applyLoaded(scanned: stubs, ratings: cachedRatings, imported: [])
            status = L("\(stubs.count) Aufnahmen · Metadaten werden aktualisiert …")
            loadTask = Task.detached(priority: .userInitiated) {
                await self.enrichInBackground(stubs: stubs, source: source, onCard: false, pruneMissing: true, activityID: activityID)
            }
        }
    }

    /// Ergänzt Platzhalter um Datum, Aufnahmedaten und Sterne vom letzten Öffnen, damit Sortierung und Filter sofort
    /// stimmen. `enrichInBackground` liest danach alles frisch.
    nonisolated static func fillingFromCache(
        _ stubs: [PhotoInfo], cache: PhotoMetadataCache = .shared
    ) -> (photos: [PhotoInfo], ratings: [URL: Rating]) {
        var ratings: [URL: Rating] = [:]
        let photos = stubs.map { stub -> PhotoInfo in
            guard let hit = cache.lookup(path: stub.url.standardizedFileURL.path) else { return stub }
            var info = hit.info
            info.url = stub.url
            if let r = hit.rating { ratings[stub.url] = r }
            return info
        }
        return (photos, ratings)
    }

    private func finishLoadActivity(_ id: UUID) {
        activity.finish(id)
        if loadActivityID == id { loadActivityID = nil }
    }

    /// Phase 2: Liest EXIF-Daten, Bewertungen und Import-Status in Batches im Hintergrund nach,
    /// während das Raster bereits vollständig bedienbar ist.
    /// - `pruneMissing`: Fotos, die nicht (mehr) existieren, aus der Ansicht entfernen (für Sammlungen).
    func enrichInBackground(
        stubs: [PhotoInfo],
        source: LibrarySource,
        onCard: Bool,
        pruneMissing: Bool = false,
        activityID: UUID? = nil
    ) async {
        guard !stubs.isEmpty else {
            await MainActor.run { if let activityID { self.finishLoadActivity(activityID) } }
            return
        }
        let log = ImportLog()
        let cache = PhotoMetadataCache.shared
        let batchSize = 64
        let total = stubs.count
        var processed = 0
        var failed: [URL] = []
        // URL → Index in `photos` (die Stubs werden 1:1 als `photos` übernommen).
        var photoIndex: [URL: Int] = [:]
        photoIndex.reserveCapacity(total)
        for (i, p) in stubs.enumerated() { photoIndex[p.url.standardizedFileURL] = i }
        let indexMap = photoIndex

        // Noch nicht gecachte Fotos zuerst, damit Datum & Sortierung schnell vollständig sind.
        let work: [PhotoInfo] = onCard ? stubs : {
            var fresh: [PhotoInfo] = []
            var known: [PhotoInfo] = []
            for p in stubs {
                if cache.contains(path: p.url.standardizedFileURL.path) { known.append(p) } else { fresh.append(p) }
            }
            return fresh + known
        }()

        for start in stride(from: 0, to: total, by: batchSize) {
            if Task.isCancelled { return }
            let end = min(start + batchSize, total)
            let slice = Array(work[start..<end])
            let urls = slice.map(\.url)

            let scanned = Library.scan(urls, workers: 8)
            if Task.isCancelled { return }
            if scanned.count < urls.count {
                let ok = Set(scanned.map { $0.url.standardizedFileURL })
                failed.append(contentsOf: urls.filter { !ok.contains($0.standardizedFileURL) })
            }

            let infoMap = Dictionary(scanned.map { ($0.url.standardizedFileURL, $0) }, uniquingKeysWith: { a, _ in a })
            let batchRatings: [URL: Rating] = onCard
                ? [:]
                : Dictionary(
                    zip(scanned.map { $0.url.standardizedFileURL }, Library.ratings(for: scanned, workers: 8)),
                    uniquingKeysWith: { a, _ in a }
                )
            let batchImported = Set(scanned.filter { log.target($0) != nil }.map(\.url))
            if !onCard {
                cache.store(scanned, ratings: batchRatings)
            }

            processed = end
            let doneCount = processed

            await MainActor.run {
                guard self.activeSource == source else { return }
                self.batch {
                    if !infoMap.isEmpty {
                        // Nur die Einträge dieses Batches ersetzen (statt jedes Mal alle Fotos zu durchlaufen).
                        var photos = self.photos
                        var changed = false
                        for (key, full) in infoMap {
                            if let i = indexMap[key] ?? photos.firstIndex(where: { $0.url.standardizedFileURL == key }) {
                                if i < photos.count, photos[i].url.standardizedFileURL == key {
                                    photos[i] = full
                                    changed = true
                                }
                            }
                        }
                        if changed { self.photos = photos }
                    }
                    if !batchRatings.isEmpty {
                        self.ratingsByURL.merge(batchRatings) { _, new in new }
                    }
                    if !batchImported.isEmpty {
                        self.importedURLs.formUnion(batchImported)
                    }
                }
                if let activityID {
                    self.activity.update(activityID, title: L("Metadaten \(doneCount)/\(total)"), progress: Double(doneCount) / Double(total))
                }
                if doneCount < total {
                    self.status = L("\(total) Aufnahmen · Metadaten \(doneCount)/\(total) …")
                } else {
                    self.status = L("\(total) Aufnahmen geladen")
                }
            }
        }

        await MainActor.run { if let activityID, self.activeSource == source { self.finishLoadActivity(activityID) } }

        // Nicht lesbare Dateien: nur die wirklich fehlenden (offline/gelöscht) aus der Ansicht nehmen.
        guard pruneMissing, !failed.isEmpty, !Task.isCancelled else { return }
        let fm = FileManager.default
        let gone = failed.filter { !fm.fileExists(atPath: $0.path) }
        let previews = await MainActor.run { self.offline.previews }
        // Mit Offline-Vorschau bleiben sie sichtbar und lassen sich weiter sortieren.
        let missing = Set(gone.filter { !previews.has($0) }.map(\.standardizedFileURL))
        let offlineCount = gone.count - missing.count
        guard !gone.isEmpty else { return }
        await MainActor.run {
            guard self.activeSource == source else { return }
            if !missing.isEmpty { self.removePhotosFromCurrentView(missing) }
            let notes = [offlineCount > 0 ? L("\(offlineCount) als Offline-Vorschau") : nil,
                         missing.isEmpty ? nil : L("\(missing.count) offline/nicht gefunden")].compactMap { $0 }
            self.status = L("\(self.photos.count) Aufnahmen geladen (\(notes.joined(separator: ", ")))")
        }
    }

    func applyLoaded(scanned: [PhotoInfo], ratings: [URL: Rating], imported: Set<URL>) {
        batch {
            self.photos = scanned
            self.ratingsByURL = ratings
            self.importedURLs = imported
        }
        self.scanning = false
        if let first = self.visiblePhotos.first {
            selection.select(only: first.url)
        }
        self.status = L("\(scanned.count) Aufnahmen geladen")
        requestGridFocus()
        recalculateTotalSize(for: scanned)
    }

    public func recalculateTotalSize(for items: [PhotoInfo]) {
        sizeTask?.cancel()
        activity.finish(sizeActivityID)
        sizeActivityID = nil
        activeTotalBytes = nil
        let urls = items.map(\.url)
        guard !urls.isEmpty else {
            activeTotalBytes = 0
            return
        }
        let id = activity.begin(title: L("Größe berechnen"), cancel: { [weak self] in self?.sizeTask?.cancel() })
        sizeActivityID = id
        sizeTask = Task.detached(priority: .utility) {
            var total: Int64 = 0
            for u in urls {
                if Task.isCancelled { return }
                if let vals = try? u.resourceValues(forKeys: [.fileSizeKey]),
                   let sz = vals.fileSize {
                    total += Int64(sz)
                }
            }
            let result = total
            await MainActor.run {
                if !Task.isCancelled {
                    self.activeTotalBytes = result
                }
                self.activity.finish(id)
                if self.sizeActivityID == id { self.sizeActivityID = nil }
            }
        }
    }

    public func refreshImported() {
        let current = photos
        Task {
            let imported = await Task.detached(priority: .userInitiated) {
                let log = ImportLog()
                return Set(current.filter { log.target($0) != nil }.map(\.url))
            }.value
            importedURLs = imported
        }
    }

    /// Entfernt Fotos aus der aktuellen Ansicht; der Fokus rückt auf das nächste verbleibende Foto.
    public func removePhotosFromCurrentView(_ removed: Set<URL>) {
        let stdRemoved = Set(removed.map(\.standardizedFileURL))
        let before = selection.order
        photos.removeAll { stdRemoved.contains($0.url.standardizedFileURL) }
        selection.remove(removed, before: before, after: selection.order)
    }

    // MARK: - Virtuelle Sammlungen

    /// Nach dem Verschieben zwischen Stufen: Fotos, die nicht mehr zur geöffneten Sammlung gehören, aus der Ansicht nehmen.
    /// Außerhalb von „Sichten“ nur vormerken, sonst ändert sich dort Auswahl und Reihenfolge.
    func syncActiveCollection() {
        guard case .collection(let id) = activeSource, let col = collectionStore.collection(id: id) else { return }
        guard workspace == .library else { activeCollectionStale = true; return }
        let items = Set(col.items)
        let gone = Set(photos.map(\.url).filter { !items.contains($0.standardizedFileURL.path) })
        guard !gone.isEmpty else { return }
        removePhotosFromCurrentView(gone)
        recalculateTotalSize(for: photos)
    }

    /// Wie `syncActiveCollection`, wenn in das Projekt auch Fotos dazugekommen sein können: lädt die geöffnete Stufe neu.
    func reloadActiveCollection(inGroup group: String, previous: VirtualCollectionStore) {
        guard case .collection(let id) = activeSource, let col = collectionStore.collection(id: id), col.groupName == group,
              previous.collection(id: id)?.items != col.items else { return }
        if review != nil { return }   // `endReview` lädt die Sammlung neu
        if workspace == .library { loadSource(.collection(id)) } else { activeCollectionStale = true }
    }

    /// Setzt den Sammlungsstand und speichert ihn (im Hintergrund).
    public func saveCollections(_ store: VirtualCollectionStore) {
        collectionStore = store
        collectionMembership = store.membershipIndex
        persistCollections(store)
        if let r = review, !store.groupNames.contains(r.group) { endReview() }
        pruneDeletedCollectionSources()
        photobook.collectionsDidChange()
        offline.collectionsDidChange()
    }

    /// Schließt bzw. leert Tabs, deren Sammlung gelöscht wurde (z. B. nach „Projekt-Gruppe löschen“).
    private func pruneDeletedCollectionSources() {
        let isDeleted: (LibrarySource?) -> Bool = { src in
            if case .collection(let id) = src { return self.collectionStore.collection(id: id) == nil }
            return false
        }
        let staleTabIDs = tabs.filter { $0.id != activeTabID && isDeleted($0.source) }.map(\.id)
        if !staleTabIDs.isEmpty {
            tabs.removeAll { staleTabIDs.contains($0.id) }
        }
        if isDeleted(activeSource) {
            loadTask?.cancel()
            if let s = session {
                loadSource(.folder(s.url(.capture).standardizedFileURL))
            } else {
                activeSource = nil
                photos = []
                selection.reset()
                if let idx = tabs.firstIndex(where: { $0.id == activeTabID }) {
                    tabs[idx].source = nil
                }
            }
        }
    }

    public func addPhotos(_ urls: [URL], toCollection id: UUID) {
        var resolved = urls.map(\.standardizedFileURL)
        // Wenn ein Foto aus der Mehrfachauswahl gezogen wurde, alle markierten mitnehmen
        if resolved.count == 1, selection.selection.count > 1,
           selection.selection.contains(where: { $0.standardizedFileURL == resolved[0] }) {
            resolved = selection.targets
        }
        let previous = collectionStore
        var store = collectionStore
        guard let target = store.collection(id: id) else { return }
        // Stufen eines Projekts schließen einander aus: Ablegen auf einer Stufe verschiebt aus den anderen.
        var leftTiers: Set<UUID> = []
        var removed = 0
        if let group = target.groupName, target.tier != nil {
            for other in store.collections(inGroup: group) where other.tier != nil && other.id != id {
                let n = store.remove(resolved, from: other.id)
                if n > 0 { leftTiers.insert(other.id); removed += n }
            }
        }
        let added = store.add(resolved, to: id)
        guard added > 0 || removed > 0 else {
            status = L("Foto(s) bereits in Sammlung „\(target.name)“ enthalten")
            return
        }
        let count = Self.fotos(max(added, removed))
        registerCollectionsUndo(previous: previous, name: removed > 0
            ? L("\(count) nach „\(target.name)“ verschieben") : L("\(count) zu „\(target.name)“ hinzufügen"))
        saveCollections(store)
        if case .collection(let active) = activeSource {
            if active == id {
                loadSource(.collection(id))
            } else if leftTiers.contains(active) {
                removePhotosFromCurrentView(Set(resolved))
                recalculateTotalSize(for: photos)
            }
        }
        announce(removed > 0 ? L("\(count) nach „\(target.name)“ verschoben") : L("\(count) zu „\(target.name)“ hinzugefügt"), undoable: true)
    }

    public func removePhotos(_ urls: [URL], fromCollection id: UUID) {
        let previous = collectionStore
        var store = collectionStore
        let removed = store.remove(urls, from: id)
        let name = store.collection(id: id)?.name ?? L("Sammlung")
        saveCollections(store)
        if removed > 0 {
            registerCollectionsUndo(previous: previous, name: L("\(Self.fotos(removed)) aus „\(name)“ entfernen"))
            announce(L("\(removed) Foto(s) aus Sammlung „\(name)“ entfernt (Originale unverändert, ⌘Z rückgängig)"), undoable: true)
            if activeSource == .collection(id) {
                removePhotosFromCurrentView(Set(urls))
                recalculateTotalSize(for: photos)
            }
        }
    }

    /// Taste B: Auswahl zur Zielsammlung hinzufügen / entfernen.
    public func toggleTargetCollection() {
        let targets = selection.targets
        guard !targets.isEmpty else { return }
        guard let targetID = collectionStore.targetCollectionID,
              let col = collectionStore.collection(id: targetID) else {
            requestNewCollection(for: targets)
            return
        }
        if targets.count == 1, col.contains(targets[0]) {
            removePhotos(targets, fromCollection: targetID)
        } else {
            addPhotos(targets, toCollection: targetID)
        }
    }

    public func requestNewCollection(for targets: [URL]) {
        newCollectionFromSelectionTargets = targets
        newCollectionFromSelectionName = ""
        showNewCollectionFromSelectionAlert = true
    }

    /// „Anlegen & hinzufügen“ im Alert.
    public func createCollectionFromSelection() {
        let name = newCollectionFromSelectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var store = collectionStore
        let created = store.create(name: name, initialFiles: newCollectionFromSelectionTargets)
        saveCollections(store)
        status = L("\(newCollectionFromSelectionTargets.count) Foto(s) in neue Sammlung „\(created.name)“ gelegt")
    }

    // MARK: - Hilfen

    nonisolated static func fotos(_ n: Int) -> String { n == 1 ? L("1 Foto") : L("\(n) Fotos") }

    public func colorEmoji(for label: String?) -> String {
        switch label {
        case "Rot": "🔴 "
        case "Gelb": "🟡 "
        case "Grün": "🟢 "
        case "Blau": "🔵 "
        case "Lila": "🟣 "
        default: ""
        }
    }

    public func colorForLabel(_ label: String?) -> Color? {
        switch label {
        case "Rot": .red
        case "Gelb": .yellow
        case "Grün": .green
        case "Blau": .blue
        case "Lila": .purple
        default: nil
        }
    }

    /// Entwicklungseinstellungen eines Fotos ändern und speichern.
    public func setDevelop(_ settings: QuickDevelopSettings, for urls: [URL]) {
        var store = developStore
        for u in urls { store.set(settings, for: u) }
        developStore = store
        persistDevelop(store)
    }

    /// Einstellungen aus der Konfiguration neu lesen (nach Änderungen in den Einstellungen).
    public func reloadShortcutSettings() {
        let loaded = ShortcutSettings.load()
        shortcutSettings = loaded
        autoAdvance = loaded.autoAdvance
    }
}
