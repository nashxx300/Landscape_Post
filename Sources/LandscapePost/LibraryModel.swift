import AppKit
import LandscapeCore
import LandscapeEditor
import PhotoSortUI
import SwiftUI

/// Zustand der Station 1: eine Hülle um das `BrowserModel` der eingebetteten Sichten-Ansicht aus Photo_sort.
/// Aufnahmen, Bewertungen, Auswahl, Quelle, Session und Status liegen nur dort; hier steht, was es nur in
/// Landscape Post gibt (Varianten, Import von der Karte, Sichten eines Ordners).
@MainActor @Observable
final class LibraryModel {
    let browser: BrowserModel
    /// Verbindung zum Fenster für die Anschlüsse der Ansicht (siehe `LibraryEmbedding`).
    @ObservationIgnored let host: LibraryHost

    init() {
        let host = LibraryHost()
        self.host = host
        browser = BrowserModel(initialFolder: nil, embedding: LibraryEmbedding.make(host))
        browser.autoAdvance = UserDefaults.standard.object(forKey: "autoAdvance") as? Bool ?? true
        browser.thumbSize = UserDefaults.standard.object(forKey: "gallery.thumbSize") as? Double ?? 170
        browser.status = ""
        host.library = self
    }

    // MARK: Quelle

    /// Die Übersicht der Varianten steht an Stelle des Rasters.
    var showsProjects = false
    /// Titel, den der Aufrufer von `load` vorgegeben hat.
    private var titleOverride: (PhotoSortUI.LibrarySource, String)?
    /// Ordner, die samt Unterordnern gezeigt werden.
    @ObservationIgnored var recursiveFolders: Set<URL> = []

    var source: LibrarySource? {
        if showsProjects { return .projects }
        switch browser.activeSource {
        case nil: return nil
        case .folder(let u): return .folder(u, recursive: browser.filter.includeSubfolders || isRecursive(u))
        case .album(let id): return .album(id)
        case .smartAlbum(let id): return .smartAlbum(id)
        case let other?: return .other(other)
        }
    }

    /// Titel der Ansicht (Ordner- oder Albumname).
    var title: String {
        guard let source else { return "" }
        if let t = titleOverride, t.0 == browser.activeSource, !showsProjects { return t.1 }
        if case .other = source { return browser.activeSourceTitle ?? "" }
        return host.app?.title(of: source) ?? browser.activeSourceTitle ?? ""
    }

    /// Gezeigter Ordner; nil bei Alben, Sammlungen und der Variantenübersicht.
    var folder: URL? {
        guard !showsProjects, case .folder = browser.activeSource else { return nil }
        return browser.folder
    }

    func isRecursive(_ u: URL) -> Bool {
        let u = u.standardizedFileURL
        if recursiveFolders.contains(u) { return true }
        return host.app?.session.map { $0.baseURL(.capture).standardizedFileURL == u } ?? false
    }

    var photos: [PhotoInfo] { showsProjects ? [] : browser.photos }
    var isScanning: Bool { browser.scanning }
    var status: String {
        get { browser.status }
        set { browser.status = newValue }
    }

    /// Ordner, der wie eine Karte gesichtet wird (nil = nur Karten).
    var cullFolder: URL?

    /// Gezeigter Ordner liegt auf einer Speicherkarte oder wird wie eine gesichtet: Sterne kommen in die App,
    /// die Quelle bleibt unverändert.
    var card: CardRatings? {
        get { showsProjects ? nil : browser.cardRatings }
        set { browser.cardRatings = newValue }
    }

    /// Bewertungen der Karte bzw. des gesichteten Ordners für diese Quelle.
    func cardRatings(for folder: URL) -> CardRatings? {
        if let c = CardRatings.forCard(containing: folder) { return c }
        // Beide Seiten gleich schreiben (z. B. /private/tmp und /tmp), sonst landeten Sterne neben den Dateien.
        guard let cull = cullFolder else { return nil }
        let root = cull.standardizedFileURL.path, path = folder.standardizedFileURL.path
        guard path == root || path.hasPrefix(root + "/") else { return nil }
        return CardRatings.forFolder(cull)
    }

    /// Wurzelordner der aktuellen Karten- oder Sichtsitzung (z. B. DCIM oder gewählter Quellordner).
    var cardOrCullRoot: URL? {
        if let cf = cullFolder { return cf }
        if let f = folder {
            if let card = CardRatings.cardRoot(of: f) {
                let dcim = card.appendingPathComponent("DCIM")
                return FileManager.default.fileExists(atPath: dcim.path) ? dcim : card
            }
            return f
        }
        return nil
    }

    // MARK: Varianten

    /// Zwischengespeicherter Stand der Varianten für die Oberfläche (`refreshPhotoVariants`), zuletzt geänderte zuerst:
    /// alle, je standardisierter Foto-URL, je genauer Menge von Aufnahmen und die nicht lesbaren Pakete.
    var variantEntries: [VariantEntry] = []
    var photoVariants: [URL: [VariantEntry]] = [:]
    var variantSets: [Set<URL>: [VariantEntry]] = [:]
    var unreadableVariants: [URL] = []
    var variantsLoaded = false
    @ObservationIgnored private var variantGeneration = 0
    /// Überblick über die Varianten der Session (Zwischenspeicher, gemeinsam mit `AppModel`).
    @ObservationIgnored var variantIndex = VariantIndex()

    /// Liest die Varianten im Hintergrund neu; ein älterer, noch laufender Durchgang verfällt.
    func refreshPhotoVariants(session: Session?) {
        variantGeneration += 1
        let generation = variantGeneration
        guard let session else {
            variantEntries = []; photoVariants = [:]; variantSets = [:]; unreadableVariants = []; variantsLoaded = false
            return
        }
        let cached = variantIndex
        Task.detached(priority: .userInitiated) {
            let files = session.projectFiles()
            var index = cached
            index.update(files) { _ = session.relink(&$0) }
            var map: [URL: [VariantEntry]] = [:]
            var sets: [Set<URL>: [VariantEntry]] = [:]
            for e in index.entries {
                let photos = Set(e.photos.map(\.standardizedFileURL))
                sets[photos, default: []].append(e)
                for u in photos { map[u, default: []].append(e) }
            }
            let readable = Set(index.entries.map(\.url))
            let unreadable = files.filter { !readable.contains($0) }
            let byPhoto = map, bySet = sets, updated = index
            await MainActor.run {
                guard self.variantGeneration == generation else { return }
                self.variantIndex = updated
                self.variantEntries = updated.entries
                self.photoVariants = byPhoto
                self.variantSets = bySet
                self.unreadableVariants = unreadable
                self.variantsLoaded = true
            }
        }
    }

    // MARK: Auswahl

    /// Von selbst gewählte Aufnahme (erstes Bild beim Anzeigen), keine bewusste Wahl.
    @ObservationIgnored var autoFocused: URL?

    var selection: Set<URL> {
        get { browser.selection.selection }
        set { browser.selection.selection = newValue }
    }
    var focused: URL? {
        get { showsProjects ? nil : browser.selection.focus }
        set {
            browser.selection.focus = newValue
            browser.selection.anchor = newValue
        }
    }

    /// Ausgewählte Aufnahmen, sonst die fokussierte.
    var targets: [URL] {
        let t = selection.isEmpty ? Set([focused].compactMap { $0 }) : selection
        return photos.map(\.url).filter { t.contains($0) }
    }

    /// Gezeigte Aufnahmen in der Reihenfolge des Rasters.
    var visibleURLs: [URL] { showsProjects ? [] : browser.visiblePhotos.map(\.url) }

    /// Die gefilterten Aufnahmen (Streifen und Galerie der anderen Stationen).
    var filteredPhotos: [PhotoInfo] { showsProjects ? [] : browser.visiblePhotos }

    /// Serien der gezeigten Aufnahmen, aufeinanderfolgende Einzelbilder zusammengefasst.
    var series: [Series] { showsProjects ? [] : browser.series }

    func setSeriesKind(_ id: Series.ID, to kind: SeriesKind) { browser.setSeriesKind(id, to: kind) }

    /// Aus der Auswahl eine neue Serie bilden (wenn die automatische Gruppierung nicht passt).
    func seriesFromSelection() -> Series? { browser.seriesFromSelection() }

    // MARK: Auswahl (Bearbeiten-Menü)

    func selectAll() { select(visibleURLs) }

    /// Nur die fokussierte bleibt ausgewählt (sie ist das Ziel der Tasten).
    func deselectAll() { selection = focused.map { [$0] } ?? [] }

    func invertSelection() { select(visibleURLs.filter { !selection.contains($0) }) }

    func select(stars n: Int) { select(visibleURLs.filter { rating($0).stars == n }) }

    func select(label l: String) { select(visibleURLs.filter { (rating($0).label ?? "") == l }) }

    private func select(_ urls: [URL]) {
        selection = Set(urls)
        if let f = focused, selection.contains(f) { return }
        focused = urls.first
    }

    // MARK: Filter

    /// Schnellwahl „ab n Sternen“ (0 = alle, -1 = abgelehnt, 99 = eigene Auswahl in der Filterleiste).
    var minStars: Int {
        get {
            let s = browser.filter.starsFilter
            if s == IngestSettings.allStars || s.isEmpty { return 0 }
            if s == [-1] { return -1 }
            return (1...5).first { s == Set($0...5) } ?? 99
        }
        set {
            switch newValue {
            case 0: browser.filter.starsFilter = IngestSettings.allStars
            case -1: browser.filter.starsFilter = [-1]
            case 1...5: browser.filter.starsFilter = Set(newValue...5)
            default: break
            }
        }
    }

    /// Kantenlänge der Vorschauen (Sichten und Galerie der anderen Stationen).
    var thumbSize: Double {
        get { browser.thumbSize }
        set {
            browser.thumbSize = newValue
            UserDefaults.standard.set(newValue, forKey: "gallery.thumbSize")
        }
    }
    static let thumbSizes = 90.0...640.0
    func scaleThumbs(_ f: Double) { thumbSize = min(max(thumbSize * f, Self.thumbSizes.lowerBound), Self.thumbSizes.upperBound) }

    /// Nach einer Bewertung zum nächsten Bild.
    var autoAdvance: Bool {
        get { browser.autoAdvance }
        set {
            browser.autoAdvance = newValue
            UserDefaults.standard.set(newValue, forKey: "autoAdvance")
        }
    }

    // MARK: Bewerten

    private func photo(_ u: URL) -> PhotoInfo? {
        browser.visibleByPath[u.path] ?? browser.photos.first { $0.url == u }
    }

    func rating(_ u: URL) -> Rating {
        if browser.cardRatings == nil, let r = browser.ratingsByURL[u] { return r }
        return photo(u).map { browser.rating(for: $0) } ?? browser.ratingsByURL[u] ?? Rating()
    }

    /// Bewertungen der gezeigten Aufnahmen. Schreiben ändert nur die Anzeige; die Datei sichert der Aufrufer.
    var ratings: [URL: Rating] {
        get { browser.ratingsByURL }
        set { browser.ratingsByURL = newValue }
    }

    /// Setzt die Sterne aller ausgewählten Aufnahmen (oder der fokussierten).
    func setStars(_ n: Int) {
        let t = targets
        // Gleiche Taste nochmal = zurücksetzen; beim Durchgehen mit Weiterspringen nicht.
        let reset = n != 0 && !autoAdvance && t.allSatisfy { rating($0).stars == n }
        browser.ratings.setStars(reset ? 0 : n, for: t, allowAutoAdvance: false)
    }

    /// Farbetikett; hat eine Aufnahme es schon, wird es bei ihr entfernt.
    func setLabel(_ l: String?) {
        let t = targets
        let has = t.filter { rating($0).label == l }
        let rest = t.filter { !has.contains($0) }
        if !has.isEmpty { browser.ratings.setColorLabel(nil, for: has, allowAutoAdvance: false) }
        if !rest.isEmpty { browser.ratings.setColorLabel(l, for: rest, allowAutoAdvance: false) }
    }

    // MARK: Karte

    /// Diese Sterne werden importiert (gemeinsam mit dem Import-Blatt; -1 = abgelehnt, 0 = ohne).
    var importStars = IngestSettings.load().stars {
        didSet {
            var s = IngestSettings.load()
            s.stars = importStars
            do { try s.save() } catch { ErrorReporter.report(error, tr("Import-Einstellungen speichern"), category: "Import") }
        }
    }

    /// Aufnahmen der Karte, die laut Import-Protokoll schon kopiert wurden (Häkchen).
    var imported: Set<URL> { card == nil ? [] : browser.importedURLs }

    /// Bereits importierte Aufnahmen beim Sichten der Karte ausblenden.
    var hideImported = false { didSet { browser.refilter() } }

    func hides(_ p: PhotoInfo) -> Bool { hideImported && browser.cardRatings != nil && browser.importedURLs.contains(p.url) }

    /// Erstes noch nicht importiertes Bild (nach aktueller Serien-Reihenfolge).
    var firstUnimportedURL: URL? {
        series.flatMap { $0.photos.map(\.url) }.first { !imported.contains($0) }
            ?? photos.first { !imported.contains($0.url) }?.url
    }

    /// Springt direkt zum ersten noch nicht importierten Bild.
    func jumpToFirstUnimported() {
        if let u = firstUnimportedURL { browser.selection.select(only: u) }
    }

    /// Aufnahmen der Karte, die der Import mitnimmt (schon importierte nicht).
    /// Unbewertete Videos (0 Sterne) werden standardmäßig mitgenommen, solange sie nicht abgelehnt sind.
    var importCandidates: [PhotoInfo] {
        let done = imported
        return photos.filter { p in
            guard !done.contains(p.url) else { return false }
            let s = browser.rating(for: p).stars
            if p.isVideo && s == 0 && !importStars.isEmpty { return true }
            return importStars.contains(s)
        }
    }

    /// Häkchen neu bestimmen, z. B. nach einem Import.
    func refreshImported() {
        if card != nil { browser.refreshImported() } else { browser.importedURLs = [] }
    }

    /// Abblenden: bewertet, aber zu wenig Sterne für den Import (unbewertete bleiben hell, bis man sie sichtet).
    func belowImport(_ u: URL) -> Bool {
        guard card != nil else { return false }
        let s = rating(u).stars
        return s != 0 && !importStars.contains(s)
    }

    // MARK: Laden

    func openFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = tr("Ordner mit Aufnahmen wählen")
        guard p.runModal() == .OK, let u = p.url else { return }
        load(u)
    }

    /// `cull`: Ordner wie eine Karte sichten (Sterne in der App, danach importieren).
    func load(_ folder: URL, recursive: Bool = false, title: String? = nil, cull: Bool = false) {
        if cull || CardRatings.cardRoot(of: folder) != nil {
            cullFolder = folder
        } else if cullFolder == nil {
            cullFolder = folder
        }
        // Speicherkarte oder übergeordneter Ordner (z. B. DCIM mit 100NCZ_8): alle Unterordner einbeziehen.
        let hasDirect = !Library.imageFiles(in: folder).isEmpty
        let hasSubs = !Session.subfolders(of: folder).isEmpty
        let recursive = recursive || cull || CardRatings.cardRoot(of: folder) != nil || (!hasDirect && hasSubs)
        show(source: .folder(folder, recursive: recursive), title: title)
    }

    /// Meldung, die das nächste Einlesen vor seine Statuszeile setzt (z. B. „3 Aufnahmen importiert“).
    @ObservationIgnored var pendingNote: String?
    /// Auswahl, die nach dem Neueinlesen wieder gelten soll.
    @ObservationIgnored private var restore: (source: PhotoSortUI.LibrarySource, selection: Set<URL>, focus: URL?)?

    /// Zeigt eine Quelle; `keepSelection` behält die Auswahl beim Neueinlesen.
    func show(source: LibrarySource, title: String? = nil, keepSelection: Bool = false) {
        let target: PhotoSortUI.LibrarySource
        switch source {
        case .projects:
            showsProjects = true
            status = ""
            return
        case .folder(let u, let recursive):
            let std = u.standardizedFileURL
            if recursive { recursiveFolders.insert(std) } else { recursiveFolders.remove(std) }
            target = .folder(std)
        case .album(let id): target = .album(id)
        case .smartAlbum(let id): target = .smartAlbum(id)
        case .other(let s): target = s
        }
        showsProjects = false
        titleOverride = title.map { (target, $0) }
        let kept = keepSelection ? (target, selection, focused) : nil
        if browser.activeSource == target { browser.loadSource(target) } else { browser.selectSource(target) }
        restore = kept
        // Die Karte gilt sofort, nicht erst mit den gelesenen Dateien (Import-Blatt, Menüs).
        if case .folder(let u) = target { browser.cardRatings = cardRatings(for: u) }
    }

    /// Nichts mehr zeigen (Session geschlossen, Karte ausgeworfen).
    func clear() {
        showsProjects = false
        titleOverride = nil
        restore = nil
        browser.clearSource()
    }

    // MARK: Rückmeldungen der Ansicht

    func willLoad(_ source: PhotoSortUI.LibrarySource) {
        showsProjects = false
        if restore?.source != source { restore = nil }
    }

    /// Die Liste steht: die gemerkte Auswahl wiederherstellen, sonst gilt die erste als von selbst gewählt.
    func didApply(_ source: PhotoSortUI.LibrarySource) {
        if let r = restore, r.source == source {
            restore = nil
            let shown = Set(visibleURLs)
            selection = r.selection.intersection(shown)
            if let f = r.focus, shown.contains(f) { focused = f }
            if focused == nil { focused = visibleURLs.first }
        } else {
            autoFocused = browser.selection.focus
        }
    }

    /// Aufnahmedaten und Häkchen sind gelesen.
    func didLoad(_ source: PhotoSortUI.LibrarySource) {
        if var card = browser.cardRatings {
            card.touch(browser.photos)
            do { try card.save() } catch { ErrorReporter.report(error, tr("Karten-Protokoll speichern"), category: "Karte") }
            browser.cardRatings = card
            // Teilweise importierte Karte: auf das erste neue Bild springen, solange noch nichts gewählt wurde.
            if !browser.importedURLs.isEmpty, focused == autoFocused, let next = firstUnimportedURL {
                browser.selection.select(only: next)
                autoFocused = next
            }
        }
        if let note = pendingNote {
            status = note + " · " + status
            pendingNote = nil
        }
    }
}
