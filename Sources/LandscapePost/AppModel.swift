import AppKit
import Metal
import LandscapeCore
import LandscapeEditor
import SwiftUI
import UniformTypeIdentifiers
@preconcurrency import Vision

enum Station: Int, CaseIterable, Identifiable {
    case library, develop, combine, light, export
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .library: tr("Sichten")
        case .develop: tr("Entwickeln")
        case .combine: tr("Kombinieren")
        case .light: tr("Licht & Farbe")
        case .export: tr("Export")
        }
    }

    /// Stationen des Ablaufs; ohne offene Variante alle (die übrigen zeigen dann den Hinweis „Variante öffnen“).
    static func list(_ w: Workflow?) -> [Station] {
        switch w {
        case .single: [.library, .develop, .export]
        default: allCases
        }
    }
}

/// Was die Bibliothek gerade zeigt.
enum LibrarySource: Hashable {
    /// Ordner; `recursive` = mit Unterordnern (z. B. ganzer Capture-Ordner).
    case folder(URL, recursive: Bool)
    case album(UUID)
    case smartAlbum(UUID)
    case projects
}

/// Zustand des Ordners in Station 1.
@MainActor @Observable
final class LibraryModel {
    var folder: URL?
    var source: LibrarySource?
    /// Titel der Ansicht (Ordner- oder Albumname).
    var title = ""
    var photos: [PhotoInfo] = []
    var ratings: [URL: Rating] = [:] { didSet { visibleCache = nil } }
    var series: [Series] = [] { didSet { visibleCache = nil } }
    /// Gespeicherte Varianten-Dateien (.landscapepost) je standardisierter Foto-URL.
    var photoVariants: [URL: [URL]] = [:]
    var selection: Set<URL> = []
    var focused: URL?
    /// Filter (Sterne, Farben, Dateiname).
    var filter = PhotoFilter() { didSet { visibleCache = nil } }
    /// Schnellwahl „ab n Sternen“ (0 = alle, -1 = abgelehnt, 99 = eigene Auswahl im Filter).
    var minStars: Int {
        get {
            if filter.stars.isEmpty { return 0 }
            if filter.stars == [-1] { return -1 }
            return (1...5).first { filter.stars == Set($0...5) } ?? 99
        }
        set {
            switch newValue {
            case 0: filter.stars = []
            case -1: filter.stars = [-1]
            case 1...5: filter.stars = Set(newValue...5)
            default: break
            }
        }
    }
    /// Kantenlänge der Vorschauen in der Galerie (Punkte).
    var thumbSize = UserDefaults.standard.object(forKey: "gallery.thumbSize") as? Double ?? 170 {
        didSet { UserDefaults.standard.set(thumbSize, forKey: "gallery.thumbSize") }
    }
    static let thumbSizes = 90.0...640.0
    func scaleThumbs(_ f: Double) { thumbSize = min(max(thumbSize * f, Self.thumbSizes.lowerBound), Self.thumbSizes.upperBound) }
    var isScanning = false
    var status = ""

    func setSeriesKind(_ id: Series.ID, to kind: SeriesKind) {
        guard let i = series.firstIndex(where: { $0.id == id }) else { return }
        series[i].setKind(kind)
    }

    func refreshPhotoVariants(session: Session?) {
        guard let session else { photoVariants = [:]; return }
        let files = session.projectFiles()
        Task.detached(priority: .utility) {
            var map: [URL: [URL]] = [:]
            for pf in files {
                guard let proj = try? Project.load(from: pf) else { continue }
                for f in proj.frames {
                    let key = f.url.standardizedFileURL
                    if !(map[key]?.contains(pf) ?? false) {
                        map[key, default: []].append(pf)
                    }
                }
            }
            let result = map
            await MainActor.run { self.photoVariants = result }
        }
    }
    /// Gezeigter Ordner liegt auf einer Speicherkarte oder wird wie eine gesichtet: Sterne kommen in die App,
    /// die Quelle bleibt unverändert.
    var card: CardRatings? { didSet { visibleCache = nil } }
    /// Ordner, der wie eine Karte gesichtet wird (nil = nur Karten).
    var cullFolder: URL?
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
    /// Diese Sterne werden importiert (gemeinsam mit dem Import-Blatt; -1 = abgelehnt, 0 = ohne).
    var importStars = IngestSettings.load().stars {
        didSet {
            var s = IngestSettings.load()
            s.stars = importStars
            do { try s.save() } catch { ErrorReporter.report(error, tr("Import-Einstellungen speichern"), category: "Import") }
        }
    }
    /// Nach einer Bewertung zum nächsten Bild.
    var autoAdvance = UserDefaults.standard.object(forKey: "autoAdvance") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoAdvance, forKey: "autoAdvance") }
    }

    /// Aufnahmen der Karte, die laut Import-Protokoll schon kopiert wurden (Häkchen).
    var imported: Set<URL> = [] { didSet { visibleCache = nil } }
    /// Bereits importierte Aufnahmen beim Sichten der Karte ausblenden.
    var hideImported = false { didSet { visibleCache = nil } }

    /// Erstes noch nicht importiertes Bild (nach aktueller Serien-Reihenfolge).
    var firstUnimportedURL: URL? {
        series.flatMap { $0.photos.map(\.url) }.first { !imported.contains($0) }
            ?? photos.first { !imported.contains($0.url) }?.url
    }

    /// Springt direkt zum ersten noch nicht importierten Bild.
    func jumpToFirstUnimported() {
        if let u = firstUnimportedURL {
            focused = u
            selection = [u]
        }
    }

    /// Aufnahmen der Karte, die der Import mitnimmt (schon importierte nicht).
    /// Unbewertete Videos (0 Sterne) werden standardmäßig mitgenommen, solange sie nicht abgelehnt sind.
    var importCandidates: [PhotoInfo] {
        photos.filter { p in
            guard !imported.contains(p.url) else { return false }
            let s = rating(p.url).stars
            if p.isVideo && s == 0 && !importStars.isEmpty { return true }
            return importStars.contains(s)
        }
    }

    /// Häkchen neu bestimmen, z. B. nach einem Import.
    func refreshImported() {
        guard card != nil else { imported = []; return }
        let infos = photos
        Task.detached(priority: .utility) {
            let log = ImportLog()
            let done = Set(infos.filter { log.target($0) != nil }.map(\.url))
            await MainActor.run {
                self.imported = done
                // Beim Öffnen einer teilweise importierten Karte automatisch auf das erste neue Bild springen,
                // solange der Fokus noch auf dem allerersten Bild (oder leer) steht.
                let firstPhoto = self.series.first?.photos.first?.url ?? self.photos.first?.url
                if !done.isEmpty, (self.focused == nil || (self.focused == firstPhoto && done.contains(firstPhoto!))),
                   let next = self.firstUnimportedURL {
                    self.focused = next
                    self.selection = [next]
                }
            }
        }
    }

    /// Abblenden: bewertet, aber zu wenig Sterne für den Import (unbewertete bleiben hell, bis man sie sichtet).
    func belowImport(_ u: URL) -> Bool {
        let s = rating(u).stars
        return card != nil && s != 0 && !importStars.contains(s)
    }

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
        self.folder = folder
        if cull || CardRatings.cardRoot(of: folder) != nil {
            cullFolder = folder
        } else if cullFolder == nil {
            cullFolder = folder
        }
        // Speicherkarte oder übergeordneter Ordner (z. B. DCIM mit 100NCZ_8): alle Unterordner einbeziehen.
        let hasDirect = !Library.imageFiles(in: folder).isEmpty
        let hasSubs = !Session.subfolders(of: folder).isEmpty
        let recursive = recursive || cull || CardRatings.cardRoot(of: folder) != nil || (!hasDirect && hasSubs)
        show(source: .folder(folder, recursive: recursive), title: title ?? folder.lastPathComponent) {
            recursive ? Session.imagesRecursive(in: folder) : Library.imageFiles(in: folder)
        }
    }

    private var loadGeneration = 0
    /// Meldung, die das nächste Einlesen vor seine Statuszeile setzt (z. B. „3 Aufnahmen importiert“).
    var pendingNote: String?

    /// Zeigt Dateien einer Quelle; `files` läuft im Hintergrund.
    func show(source: LibrarySource, title: String, keepSelection: Bool = false,
              files: @escaping @Sendable () -> [URL]) {
        self.source = source
        self.title = title
        if case .folder = source {} else { folder = nil }
        if case .folder(let u, _) = source {
            card = CardRatings.forCard(containing: u) ?? (cullFolder != nil && (u == cullFolder || u.path.hasPrefix(cullFolder!.path + "/")) ? CardRatings.forFolder(cullFolder!) : nil)
        } else { card = nil }
        let cardStars = card?.lookup
        let keep = keepSelection ? selection : []
        photos = []; series = []; selection = keep; focused = nil
        guard source != .projects else { status = ""; return }
        isScanning = true
        status = tr("Lese \(title) …")
        loadGeneration += 1
        let gen = loadGeneration
        Task.detached(priority: .userInitiated) {
            let t0 = Date()
            let urls = files()
            let stubs = urls.compactMap(PhotoInfo.stub)
            let stubRatings = Dictionary(uniqueKeysWithValues: stubs.map { i in
                var r = Rating()
                if let s = cardStars?(i) { r.stars = s }
                return (i.url, r)
            })
            let stillSame = await MainActor.run { self.loadGeneration == gen }
            guard stillSame else { return }
            await MainActor.run {
                self.photos = stubs
                self.ratings = stubRatings
                self.refreshImported()
                self.status = tr("Lese Aufnahmedaten (\(stubs.count)) …")
            }
            let infos = Library.scan(urls)
            let ratings = Dictionary(uniqueKeysWithValues: infos.map { i in
                var r = Library.rating(for: i)
                if let s = cardStars?(i) { r.stars = s }
                return (i.url, r)
            })
            // Erst nach Zeit/Objektiv gruppieren und anzeigen, dann mit Bildvergleich verfeinern.
            let quick = SeriesDetector.detect(infos)
            let current = await MainActor.run { self.loadGeneration == gen }
            guard current else { return }
            let isCard = cardStars != nil
            await MainActor.run {
                self.photos = infos
                self.ratings = ratings
                if var card = self.card {
                    card.touch(infos)
                    do { try card.save() } catch { ErrorReporter.report(error, tr("Karten-Protokoll speichern"), category: "Karte") }
                    self.card = card
                }
                self.refreshImported()
                self.series = quick
                self.isScanning = false
                let multi = quick.filter { $0.photos.count > 1 }.count
                let secs = Date().timeIntervalSince(t0)
                self.status = (self.pendingNote.map { $0 + " · " } ?? "")
                    + String(format: tr("%d Aufnahmen, %d Serien (%.1f s)"), infos.count, multi, secs)
                self.pendingNote = nil
            }
            // Auf Speicherkarten oder bei sehr großen Ordnern keine 845× Full-RAW-Thumbnails für FeaturePrints dekodieren:
            // das würde die Karte minutenlang blockieren und sichtbare Vorschaubilder ausbremsen.
            guard !isCard && infos.count <= 150 else { return }
            let (features, thumbs) = Self.featurePrints(infos)
            let refined = SeriesDetector.detect(infos, features: features, thumbnails: thumbs)
            let secs = Date().timeIntervalSince(t0)
            await MainActor.run {
                guard self.loadGeneration == gen else { return }
                self.series = refined
                let multi = refined.filter { $0.photos.count > 1 }.count
                self.status = String(format: tr("%d Aufnahmen, %d Serien (%.1f s)"), infos.count, multi, secs)
            }
        }
    }

    nonisolated static func featurePrints(_ infos: [PhotoInfo]) -> ([URL: VNFeaturePrintObservation], [URL: CGImage]) {
        var out: [URL: VNFeaturePrintObservation] = [:]
        var thumbs: [URL: CGImage] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: infos.count) { i in
            guard let th = Thumbnail.make(infos[i].url, maxPixel: 360) else { return }
            let f = SeriesDetector.featurePrint(th)
            lock.lock()
            thumbs[infos[i].url] = th
            if let f { out[infos[i].url] = f }
            lock.unlock()
        }
        return (out, thumbs)
    }

    func rating(_ u: URL) -> Rating { ratings[u] ?? Rating() }

    /// Ausgewählte Aufnahmen, sonst die fokussierte.
    var targets: [URL] {
        let t = selection.isEmpty ? Set([focused].compactMap { $0 }) : selection
        return photos.map(\.url).filter { t.contains($0) }
    }

    /// Setzt die Sterne aller ausgewählten Aufnahmen (oder der fokussierten).
    func setStars(_ n: Int) {
        let targets = selection.isEmpty ? Set([focused].compactMap { $0 }) : selection
        for u in targets {
            var r = rating(u)
            // Gleiche Taste nochmal = zurücksetzen; beim Durchgehen mit Weiterspringen nicht.
            r.stars = (r.stars == n && n != 0 && !autoAdvance) ? 0 : n
            ratings[u] = r
            if card != nil, let info = photos.first(where: { $0.url == u }) {
                card!.set(r.stars, for: info)
                // RAW und JPEG desselben Bilds teilen sich die Sterne.
                let k = CardRatings.key(info)
                for p in photos where p.url != u && CardRatings.key(p) == k { ratings[p.url, default: Rating()].stars = r.stars }
            } else {
                do { try Library.setRating(r, for: u) } catch { status = "\(error)" }
            }
        }
        if card != nil { do { try card!.save() } catch { status = "\(error)" } }
    }

    func setLabel(_ l: String?) {
        guard card == nil else { return }   // Auf der Karte gibt es nur Sterne.
        let targets = selection.isEmpty ? Set([focused].compactMap { $0 }) : selection
        for u in targets {
            var r = rating(u)
            r.label = r.label == l ? nil : l
            ratings[u] = r
            do { try Library.setRating(r, for: u) } catch { status = "\(error)" }
        }
    }

    /// Gefilterte Serien; aufeinanderfolgende Einzelbilder zu einem Abschnitt zusammengefasst.
    var visibleSeries: [Series] { visible.series }

    /// Gezeigte Aufnahmen in der Reihenfolge der Galerie.
    var visibleURLs: [URL] { visible.urls }

    /// Raster, Serienliste, Filmstreifen und jede Taste fragen nach den gezeigten Serien, oft mehrmals je
    /// Tastendruck: nur neu bestimmen, wenn sich Serien, Filter, Sterne oder die Import-Häkchen geändert haben.
    @ObservationIgnored private var visibleCache: (series: [Series], urls: [URL])?

    private var visible: (series: [Series], urls: [URL]) {
        if let c = visibleCache {
            // Auch aus dem Zwischenspeicher: Lesen meldet die Ansicht für Änderungen an.
            _ = (series, ratings, filter, card, imported, hideImported)
            return c
        }
        let s = mergedSeries
        let c = (s, s.flatMap { $0.photos.map(\.url) })
        visibleCache = c
        return c
    }

    private var mergedSeries: [Series] {
        var out: [Series] = []
        for s in filteredSeries {
            if s.photos.count == 1, let last = out.last, last.kind == .single {
                out[out.count - 1].photos += s.photos
                out[out.count - 1].roles += s.roles
            } else {
                var c = s
                if c.photos.count == 1 { c.kind = .single }
                out.append(c)
            }
        }
        return out
    }

    private var filteredSeries: [Series] {
        let hideDone = card != nil && hideImported && !imported.isEmpty
        guard filter.isActive || hideDone else { return series }
        return series.compactMap { s in
            let keep = s.photos.indices.filter { i in
                let p = s.photos[i]
                if hideDone && imported.contains(p.url) { return false }
                return !filter.isActive || passes(p)
            }
            guard !keep.isEmpty else { return nil }
            var c = s
            c.photos = keep.map { s.photos[$0] }
            c.roles = keep.map { s.roles[$0] }
            return c
        }
    }

    /// Aus der Auswahl eine neue Serie bilden (wenn die automatische Gruppierung nicht passt).
    func seriesFromSelection() -> Series? {
        let chosen = photos.filter { selection.contains($0.url) }
        guard !chosen.isEmpty else { return nil }
        var o = SeriesDetector.Options()
        o.maxGap = .infinity
        o.maxFeatureDistance = .infinity
        o.maxFeatureDistanceBracket = .infinity
        return SeriesDetector.detect(chosen, options: o).max { $0.photos.count < $1.photos.count }
    }
}

@MainActor @Observable
final class AppModel {
    /// Zuletzt exportierte Dateien (für „Export im Finder zeigen“).
    var lastExport: [URL] = []
    /// Zählt Status-Änderungen außerhalb von Sichten, damit die Anzeige nachzieht.
    var statusRevision = 0
    /// Kopierte Anpassungen (⇧⌘C), angewendet mit ⇧⌘V.
    var clipboard: AdjustmentClipboard?
    /// Zusätzlich im Session-Streifen markierte Bilder (⌘-/⇧-Klick), Schlüssel wie `SessionStrip.key`.
    var stripMarked: Set<String> = []

    var station: Station = .library {
        didSet {
            if !stations.contains(station) { station = .develop }
            if station != oldValue { noteState() }
            // Beim Wechsel von „Sichten“ (Raster oder Einzelbild) nach „Entwickeln“ oder „Export“ das dort fokussierte
            // Bild öffnen (sofern keine mehrteilige Serie offen ist – außer mehrere Bilder sollen exportiert werden).
            if oldValue == .library, station == .develop || station == .export,
               let f = library.focused,
               let photo = library.photos.first(where: { $0.url == f }),
               !photo.isVideo,
               project == nil || project?.workflow == .single || (station == .export && library.targets.count > 1),
               project?.frames.first?.url.standardizedFileURL != f.standardizedFileURL {
                editSingle(photo)
            }
            if station == .export, oldValue != .export {
                let t = clipboardTargets(at: oldValue)
                exportExtras = t.others.filter { !$0.isVideo }
                exportOpen = t.open || exportExtras.isEmpty
            }
        }
    }
    /// Weitere Bilder für den Export: beim Wechsel nach Export die Auswahl in Sichten bzw. die im Streifen markierten.
    var exportExtras: [PhotoInfo] = []
    /// Die offene Variante gehört zum Export (in Sichten nur, wenn sie zur Auswahl gehört).
    var exportOpen = true
    /// Stationen im Ablauf der offenen Variante, in dieser Reihenfolge.
    var stations: [Station] { Station.list(project?.workflow) }
    /// „2 Entwickeln“ – nummeriert nach dem Ablauf (Einzelbild: Export ist 3).
    func title(_ s: Station) -> String {
        "\((stations.firstIndex(of: s) ?? s.rawValue) + 1) \(s.name)"
    }

    /// Ablauf der Variante wechseln; ein Einzelbild bekommt seine eine Ebene, Stationen außerhalb führen nach Entwickeln.
    func setWorkflow(_ w: Workflow) {
        guard let p = project, p.workflow != w else { return }
        checkpoint()
        project?.workflow = w
        if w == .single { project?.ensureSingleLayer() }
        if !stations.contains(station) { station = .develop }
    }

    /// Doppelklick in Sichten: das Bild als Einzelbild bearbeiten. Gibt es dafür schon eine Variante, geht diese auf.
    func editSingle(_ photo: PhotoInfo) {
        if let s = session, let u = singleVariants(s)[s.store(photo.url)] {
            load(u)
            if station != .export { station = .develop }
            return
        }
        createProject(from: Series(photos: [photo], kind: .single, roles: [.base]))
    }
    /// Offene Variante mit Engines, Rückgängig und Autosave (LandscapeEditor).
    let doc = Document()
    /// Ebenen & Masken (gewählte Ebene, Werkzeug, Pinsel), gemeinsam für Entwickeln und Licht & Farbe.
    let lightUI: LightModel
    /// Zuschnitt des fertigen Bildes (Werkzeug in Licht & Farbe bzw. bei Einzelbildern in Entwickeln).
    let cropUI = CropModel()
    let library = LibraryModel()
    /// Offene Variante (im Code `Project`). Jede Änderung wird kurz danach automatisch gespeichert.
    var project: Project? {
        get { doc.project }
        set { doc.project = newValue }
    }
    /// Paket der offenen Variante in `Variants/` der Session.
    var projectURL: URL? { doc.url }
    /// Serie, aus der nach „Neue Session …“ eine Variante entstehen soll (Ordner ohne Session).
    var pendingSeries: Series?

    /// Offene Session, nil = einzelner Ordner.
    var session: Session?
    /// Zählt Änderungen an der Session (Ordner, Alben), damit die Seitenleiste neu liest.
    var sessionRevision = 0
    var sheet: SessionSheet?
    /// Für das nächste Import-Blatt: nur die Auswahl (true) oder nach Sternen (false); nil = von selbst.
    var importSelection: Bool?
    /// Ein Import aus dem Finder (Drag & Drop) läuft.
    var isImporting = false
    var recentSessions: [URL] { Workspace.shared.recentSessions }
    /// Fenster, in dem dieses Modell läuft.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var isAsking = false

    init() {
        lightUI = LightModel(layers: LayerEditor(doc))
        doc.report = { [weak self] in self?.library.status = $0 }
        ErrorReporter.handler = { [weak self] in self?.library.status = $0 }
        // Jeder Regler und Knopf setzt einen Rückgängig-Punkt: Dann soll das Masken-Overlay weg.
        doc.willCheckpoint = { [weak self] in self?.lightUI.controlUsed() }
    }

    /// Fenster ohne Inhalt: zeigt die Session-Auswahl.
    var isEmpty: Bool { session == nil && project == nil && library.source == nil }

    func bringToFront() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Ebenen, Masken und Pinsel (Station 3).
    var engine: CompositeEngine { doc.engine }
    /// Ebenen & Masken: gemalte Masken und Malebenen.
    var light: LightEngine { doc.light }
    /// Zählt Maskenänderungen (Malen, Rückgängig), damit Ansichten neu rendern.
    var maskRevision: Int {
        get { doc.maskRevision }
        set { doc.maskRevision = newValue }
    }
    /// Zählt Malvorgänge in Station 4.
    var lightRevision: Int {
        get { doc.lightRevision }
        set { doc.lightRevision = newValue }
    }

    // MARK: Befehle (Katalog in LandscapeEditor)

    /// Ebenen & Masken ist in Entwickeln und Licht & Farbe zu sehen; nur dort wirken Ebenen-Befehle.
    private var layersVisible: Bool { station == .develop || station == .light }

    func canPerform(_ c: CommandID) -> Bool {
        switch c {
        case .undo, .redo: return lightUI.layers.canPerform(c)
        case .copyAdjustments: return canCopyAdjustments
        case .applyAdjustments: return canApplyAdjustments
        default: return layersVisible && lightUI.layers.canPerform(c)
        }
    }

    func perform(_ c: CommandID) {
        guard canPerform(c) else { return }
        switch c {
        case .copyAdjustments: copyAdjustments()
        case .applyAdjustments: applyAdjustments()
        default: _ = lightUI.perform(c, self)
        }
    }

    func title(_ c: CommandID) -> String { lightUI.layers.title(c) }

    // MARK: Verlauf und Speichern (im Document)

    var canUndo: Bool { doc.canUndo }
    var canRedo: Bool { doc.canRedo }
    func checkpoint() { doc.checkpoint() }
    func checkpointMask(_ layer: UUID) { doc.checkpointMask(layer) }
    func checkpointMasks(_ layers: [UUID]) { doc.checkpointMasks(layers) }
    func checkpointRebuild(_ layers: [UUID]) { doc.checkpointRebuild(layers) }
    func checkpointLight(_ id: UUID) { doc.checkpointLight(id) }
    func undo() { doc.undo() }
    func redo() { doc.redo() }
    @discardableResult func saveNow() -> Bool { doc.saveNow() }

    /// Vor dem Verlassen der Variante (andere Variante, Schließen, Beenden): speichern.
    /// Nur wenn das scheitert, fragt die App; false = Vorgang abbrechen.
    func finishEditing() -> Bool {
        guard !saveNow(), let p = project else { return true }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        window?.makeKeyAndOrderFront(nil)
        let a = NSAlert()
        a.messageText = tr("„\(p.name)“ konnte nicht gespeichert werden.")
        a.informativeText = library.status + tr("\nDie letzten Änderungen gehen verloren, wenn du fortfährst.")
        a.addButton(withTitle: tr("Abbrechen"))
        a.addButton(withTitle: tr("Trotzdem fortfahren"))
        a.buttons[1].hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Offene Variante schließen (gespeichert ist sie schon).
    func closeVariant() { doc.close() }

    /// Neue Variante aus einer Serie. Sie entsteht sofort in `Variants/` der Session.
    /// Aufnahmen außerhalb der Session werden vorher in den Capture-Ordner importiert;
    /// ohne Session fragt die App, in welche Session die Variante soll.
    func createProject(from series: Series) {
        guard let s = session else {
            sheet = .chooseSession(series)
            return
        }
        let outside = series.photos.map(\.url).filter { s.store($0).hasPrefix("/") }
        guard !outside.isEmpty else { return makeVariant(series, remap: [:]) }
        guard !isImporting else { return }
        var o = SessionImport.Options()
        o.name = s.manifest.naming.importName
        o.folder = s.manifest.naming.importFolder
        // Schon in diese Session importierte Aufnahmen (laut Protokoll) nicht noch einmal unter dem Kameranamen
        // kopieren: Die Variante bekommt die vorhandene Kopie.
        o.importLog = ImportLog()
        o.importedWithin = s.root
        isImporting = true
        library.status = tr("Importiere \(outside.count) Aufnahmen in die Session …")
        Task.detached(priority: .userInitiated) {
            let plan = SessionImport.plan(dropped: outside, session: s, options: o)
            let result = Result { try plan.run() }
            await MainActor.run {
                self.isImporting = false
                switch result {
                case .success:
                    let map = Dictionary(plan.items.map { ($0.source.standardizedFileURL, $0.target) }) { a, _ in a }
                    self.sessionRevision += 1
                    self.makeVariant(series, remap: map)
                case .failure(let e):
                    self.pendingCombine = nil
                    self.library.status = tr("Import fehlgeschlagen: \(e.localizedDescription)")
                }
            }
        }
    }

    /// Verrechnung für die nächste neue Variante (Rechtsklick „Kombinieren“): Rollen danach setzen, in Kombinieren aufbauen.
    @ObservationIgnored var pendingCombine: CombineMethod?

    /// Rechtsklick in Sichten: aus der Auswahl eine Variante mit der gewählten Verrechnung, gleich in Kombinieren
    /// aufgebaut. Die angeklickte Aufnahme wird die Basis (bei einer Montage der Hintergrund).
    func combine(_ clicked: URL, as method: CombineMethod) {
        let urls = Set(library.selection.contains(clicked) ? library.targets : [clicked])
        var photos = library.photos.filter { urls.contains($0.url) && !$0.isVideo }
        guard photos.count >= 2 else {
            library.status = tr("Zum Kombinieren mindestens zwei Aufnahmen auswählen")
            return
        }
        if let i = photos.firstIndex(where: { $0.url == clicked }) { photos.insert(photos.remove(at: i), at: 0) }
        pendingCombine = method
        createProject(from: Series(photos: photos, kind: .focus,
                                   roles: [.base] + [Role](repeating: .focus, count: photos.count - 1)))
    }

    /// Erstellt eine Time-Blend-Variante mit automatischer Vorselektion von 4 bis 8 Schlüsselbildern.
    func createTimeBlendProject(from series: Series) {
        var s = series
        s.kind = .timeBlend
        s.roles = SeriesDetector.selectTimeBlendKeyframes(s.photos, count: min(6, s.photos.count))
        createProject(from: s)
    }

    private func makeVariant(_ series: Series, remap: [URL: URL]) {
        guard finishEditing(), let s = session else { return }
        var p = Project(series: series)
        p.remap(remap)
        if p.frames.count == 1 { p.workflow = .single; p.ensureSingleLayer() }
        p.name = s.newVariantName(for: p.frames.map(\.url))
        let method = p.frames.count > 1 ? pendingCombine : nil
        pendingCombine = nil
        if let method { method.apply(&p) } else { PanoramaCheck.fixRoles(&p) }
        let u = s.newProjectURL(name: p.name)
        do {
            try p.save(to: u)
        } catch {
            library.status = tr("Variante anlegen fehlgeschlagen: \(error.localizedDescription)")
            return
        }
        doc.create(p, at: u)
        sessionRevision += 1
        library.status = tr("Variante „\(p.name)“ angelegt")
        if method != nil {
            // Gleich aufbauen: Die Aufnahmen liegen danach als Ebenen in Kombinieren.
            CombineModel.buildOnAppear = true
            station = .combine
        } else if station != .export {
            // Beim Wechsel nach Export (fokussiertes Bild hatte noch keine Variante) dort bleiben.
            station = .develop
        }
        noteState()
    }

    /// Öffnet eine Variante; die bisherige ist dann schon gespeichert.
    func load(_ u: URL) {
        if project != nil, projectURL?.standardizedFileURL == u.standardizedFileURL { return }
        guard finishEditing() else { return }
        do {
            var p = try Project.load(from: u)
            // Variante aus einer Session: diese mit öffnen, verschobene RAWs dort suchen.
            let sessionRoot = u.deletingLastPathComponent().deletingLastPathComponent()
            if session.map({ !u.path.hasPrefix($0.root.path + "/") }) ?? true,
               let s = try? Session.open(sessionRoot) {
                openSession(s, showLibrary: false)
            }
            let relinked = session.map { $0.relink(&p) } ?? 0
            if relinked > 0 { library.status = tr("Verschobene Aufnahmen in der Session gefunden") }
            doc.open(p, at: u, needsSave: relinked > 0)
            if station == .library {
                station = p.workflow == .single || p.layers.isEmpty ? .develop : (p.adjustments.isEmpty ? .combine : .light)
            }
            if !stations.contains(station) { station = .develop }
            noteState()
        } catch {
            library.status = tr("Öffnen fehlgeschlagen: \(error)")
        }
    }

    // MARK: Varianten verwalten

    private func isOpen(_ u: URL) -> Bool { project != nil && projectURL?.standardizedFileURL == u.standardizedFileURL }

    /// Kopie anlegen und öffnen, z. B. für einen zweiten Look; das Original bleibt unverändert.
    func duplicateVariant(_ u: URL) {
        guard let s = session else { return }
        if isOpen(u) { guard finishEditing() else { return } }
        do {
            var p = try Project.load(from: u)
            p.name = s.nextVariantName(after: p.name)
            let dst = s.newProjectURL(name: p.name)
            try FileManager.default.copyItem(at: u, to: dst)
            try p.save(to: dst)
            sessionRevision += 1
            load(dst)
            library.status = tr("Kopie „\(p.name)“ geöffnet")
        } catch {
            library.status = tr("Duplizieren fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    func renameVariant(_ u: URL, to name: String) {
        guard let s = session else { return }
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != u.deletingPathExtension().lastPathComponent else { return }
        let open = isOpen(u)
        if open { guard finishEditing() else { return } }
        do {
            var p = try Project.load(from: u)
            p.name = name
            let dst = s.newProjectURL(name: name)
            try FileManager.default.moveItem(at: u, to: dst)
            try p.save(to: dst)
            if open {
                doc.moved(to: dst, name: p.name)
                noteState()
            }
            sessionRevision += 1
        } catch {
            library.status = tr("Umbenennen fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    /// Variante in den Papierkorb von macOS legen (von dort zurückholbar).
    func deleteVariant(_ u: URL) {
        let a = NSAlert()
        a.messageText = tr("„\(u.deletingPathExtension().lastPathComponent)“ löschen?")
        a.informativeText = tr("Die Variante kommt in den Papierkorb von macOS. Die Aufnahmen bleiben in der Session.")
        a.addButton(withTitle: tr("In den Papierkorb"))
        a.addButton(withTitle: tr("Abbrechen"))
        a.buttons[0].hasDestructiveAction = true
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if isOpen(u) {
            doc.discard()
            if station != .library { station = .library }
            noteState()
        }
        NSWorkspace.shared.recycle([u]) { _, error in
            Task { @MainActor in
                if let error { self.library.status = tr("Löschen fehlgeschlagen: \(error.localizedDescription)") }
                self.sessionRevision += 1
            }
        }
    }

    // MARK: Arbeitsstand der Session

    /// Merkt Ansicht der Bibliothek, offene Variante und Station in der Steuerdatei.
    func noteState() {
        guard var s = session, !restoringState else { return }
        var st = SessionState()
        st.station = station.rawValue
        st.variant = projectURL.map { s.store($0) }
        st.source = library.source.map { encode($0, s) }
        do { try s.saveState(st) } catch { return }
        session = s
    }

    @ObservationIgnored private var restoringState = false

    private func encode(_ src: LibrarySource, _ s: Session) -> String {
        switch src {
        case .folder(let u, let rec): (rec ? "tree:" : "folder:") + s.store(u)
        case .album(let id): "album:" + id.uuidString
        case .smartAlbum(let id): "smart:" + id.uuidString
        case .projects: "variants"
        }
    }

    private func decode(_ str: String?, _ s: Session) -> LibrarySource? {
        guard let str, let colon = str.firstIndex(of: ":") ?? (str == "variants" ? str.endIndex : nil) else { return nil }
        let kind = str[..<colon], rest = colon < str.endIndex ? String(str[str.index(after: colon)...]) : ""
        switch kind {
        case "folder", "tree":
            let u = s.resolve(rest)
            return FileManager.default.fileExists(atPath: u.path) ? .folder(u, recursive: kind == "tree") : nil
        case "album": return UUID(uuidString: rest).flatMap { id in s.manifest.albums.contains { $0.id == id } ? .album(id) : nil }
        case "smart": return UUID(uuidString: rest).flatMap { id in s.manifest.smartAlbums.contains { $0.id == id } ? .smartAlbum(id) : nil }
        case "variants": return .projects
        default: return nil
        }
    }

    /// Stellt den Arbeitsstand wieder her, den die Session beim letzten Mal hatte.
    func restoreState(_ s: Session) {
        let st = s.manifest.state
        restoringState = true
        show(decode(st.source, s) ?? .folder(s.url(.capture), recursive: s.url(.capture) == s.baseURL(.capture)))
        station = .library
        if let v = st.variant.map(s.resolve), FileManager.default.fileExists(atPath: v.path) {
            load(v)
            station = Station(rawValue: st.station) ?? .library
        }
        restoringState = false
    }
}

// MARK: - Session

enum SessionSheet: Identifiable {
    case newSession, importImages, newAlbum, newSmartAlbum(SmartAlbum?), newFolder(URL), saveTemplate, renameAlbum(UUID)
    /// Ordner ohne Session: In welche Session soll die neue Variante?
    case chooseSession(Series)
    case renameVariant(URL)
    case bulkEdit([PhotoInfo])
    var id: String {
        switch self {
        case .chooseSession: "chooseSession"
        case .renameVariant(let u): "renameVariant\(u.path)"
        case .bulkEdit(let ps): "bulkEdit\(ps.count)"

        case .newSession: "new"
        case .importImages: "import"
        case .newAlbum: "album"
        case .newSmartAlbum(let a): "smart\(a?.id.uuidString ?? "")"
        case .newFolder(let u): "folder\(u.path)"
        case .saveTemplate: "template"
        case .renameAlbum(let id): "rename\(id)"
        }
    }
}

extension AppModel {
    /// Standardisierte URLs aller Fotos, für die in der aktuellen Session bereits eine Einzelbild-Variante existiert.
    func existingSingleVariantPhotoURLs() -> Set<URL> {
        guard let s = session else { return [] }
        let keys = Set(singleVariants(s).keys)
        return Set(library.photos.filter { keys.contains(s.store($0.url)) }.map { $0.url.standardizedFileURL })
    }

    /// Speichert eine einzelne Bulk-Bearbeitung als `.landscape`-Variante (erstellt oder aktualisiert sie).
    @discardableResult
    func saveBulkVariant(for item: BulkItem, editor: BulkEditor) -> URL? {
        guard let s = session else { return nil }
        let key = s.store(item.photo.url)
        let dev = editor.settings(for: item)
        let sky = editor.skyLayer(for: item)

        let existing = singleVariants(s)[key]
        var p: Project
        let dst: URL
        if let u = existing, let loaded = try? Project.load(from: u) {
            p = loaded
            dst = u
        } else {
            let series = Series(photos: [item.photo], kind: .single, roles: [.base])
            p = Project(series: series)
            p.workflow = .single
            p.ensureSingleLayer()
            p.name = s.newVariantName(for: [item.photo.url])
            dst = s.newProjectURL(name: p.name)
        }
        p.develop = dev
        if let sky {
            p.adjustments.removeAll { $0.name == AutoDevelopEngine.skyLayerName }
            p.adjustments.append(sky)
        }
        editor.applyWildlife(for: item, to: &p.adjustments)
        do {
            try p.save(to: dst)
            if projectURL?.standardizedFileURL == dst.standardizedFileURL {
                doc.open(p, at: dst)
            }
            sessionRevision += 1
            return dst
        } catch {
            library.status = tr("Variante speichern fehlgeschlagen: \(error.localizedDescription)")
            return nil
        }
    }

    /// Speichert alle angehakten Bilder der Bulk-Bearbeitung als `.landscape`-Varianten in der Session.
    @discardableResult
    func applyBulkVariants(editor: BulkEditor) -> Int {
        guard finishEditing(), session != nil else { return 0 }
        var count = 0
        for item in editor.items where item.included {
            if saveBulkVariant(for: item, editor: editor) != nil { count += 1 }
        }
        library.status = count == 1 ? tr("1 Variante per Schnellbearbeitung gespeichert") : tr("\(count) Varianten per Schnellbearbeitung gespeichert")
        return count
    }
}

extension AppModel {
    /// Andere Session in diesem Fenster (Haken „In neuem Fenster öffnen“ aus).
    func replaceSession(with s: Session) {
        guard finishEditing() else { return }
        closeVariant()
        openSession(s)
    }

    /// Auswahldialog für Sessions; nil = abgebrochen.
    static func chooseSession() -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowedContentTypes = [UTType(filenameExtension: Session.fileExtension) ?? .json, .folder]
            + [UTType(filenameExtension: ForeignSession.databaseExtension)].compactMap { $0 }
        p.message = tr("Session öffnen: .lpsession-Datei oder Session-Ordner (auch aus anderen Programmen)")
        guard p.runModal() == .OK, let u = p.url else { return nil }
        return u
    }

    func openSessionPanel() {
        guard let u = Self.chooseSession() else { return }
        showSession(at: u)
    }

    /// Jede Session hat ihr eigenes Fenster. Ein leeres Fenster übernimmt sie selbst,
    /// sonst geht ein neues auf; ist sie schon offen, kommt ihr Fenster nach vorne.
    func showSession(at url: URL) {
        if let other = Workspace.shared.model(showing: Session.rootURL(for: url)) {
            other.bringToFront()
        } else if isEmpty {
            openSession(at: url)
        } else {
            Workspace.shared.openSession(url)
        }
    }

    func openSession(at url: URL) {
        do {
            openSession(try Session.open(url))
        } catch {
            library.status = tr("Session öffnen fehlgeschlagen: \(error)")
            Workspace.shared.forget(url)
        }
    }

    func openSession(_ s: Session, showLibrary: Bool = true) {
        session = s
        sessionRevision += 1
        Workspace.shared.noteOpened(s.root)
        if let series = pendingSeries {
            // Aus einem Ordner ohne Session: „Neue Session …“ für eine Variante.
            pendingSeries = nil
            show(.folder(s.url(.capture), recursive: s.url(.capture) == s.baseURL(.capture)))
            station = .library
            createProject(from: series)
        } else if showLibrary {
            restoreState(s)
        }
    }

    func closeSession() {
        session = nil
        sessionRevision += 1
        library.source = nil
        library.folder = nil
        library.photos = []
        library.series = []
        Workspace.shared.storeOpenSessions()
    }

    /// Ändert die Session und sichert die Steuerdatei; Fehler erscheinen in der Statuszeile.
    func updateSession(_ f: (inout Session) throws -> Void) {
        guard var s = session else { return }
        do {
            try f(&s)
        } catch {
            library.status = "\(error)"
        }
        session = s
        sessionRevision += 1
    }

    // MARK: Anzeigen

    func title(of source: LibrarySource) -> String {
        guard let s = session else {
            if case .folder(let u, _) = source { return u.lastPathComponent }
            return ""
        }
        switch source {
        case .folder(let u, _):
            for r in SessionFolderRole.allCases where s.baseURL(r) == u || s.url(r) == u && r != .capture {
                return loc(r.title)
            }
            return u.lastPathComponent
        case .album(let id): return s.manifest.albums.first { $0.id == id }?.name ?? tr("Album")
        case .smartAlbum(let id): return s.manifest.smartAlbums.first { $0.id == id }?.name ?? tr("Intelligentes Album")
        case .projects: return tr("Varianten")
        }
    }

    func show(_ source: LibrarySource, keepSelection: Bool = false) {
        let t = title(of: source)
        switch source {
        case .folder(let u, let rec):
            library.folder = u
            library.show(source: source, title: t, keepSelection: keepSelection) {
                rec ? Session.imagesRecursive(in: u) : Library.imageFiles(in: u)
            }
        case .album(let id):
            let files = session?.albumFiles(id) ?? []
            library.show(source: source, title: t, keepSelection: keepSelection) { files }
        case .smartAlbum(let id):
            guard let s = session else { return }
            library.show(source: source, title: t, keepSelection: keepSelection) { s.smartAlbumFiles(id) }
        case .projects:
            library.show(source: source, title: t) { [] }
        }
        noteState()
    }

    /// ⌘R: aktuelle Ansicht neu einlesen.
    func reloadLibrary() {
        sessionRevision += 1
        if let src = library.source { show(src, keepSelection: true) }
    }

    var isShowingTrash: Bool {
        guard let s = session, case .folder(let u, _) = library.source else { return false }
        return u.standardizedFileURL == s.url(.trash).standardizedFileURL
    }

    // MARK: Dateien

    private func afterMove(_ moved: [URL: URL], _ what: String) {
        if project != nil && project!.frames.contains(where: { moved[$0.url.standardizedFileURL] != nil }) {
            project!.remap(moved)
        }
        library.status = "\(moved.count) \(moved.count == 1 ? tr("Aufnahme") : tr("Aufnahmen")) \(what)"
        reloadLibrary()
    }

    func moveSelected(to folder: URL) {
        let files = library.targets
        guard !files.isEmpty else { return }
        var moved: [URL: URL] = [:]
        updateSession { moved = try $0.move(files, to: folder) }
        afterMove(moved, tr("nach \(folder.lastPathComponent) verschoben"))
    }

    func moveToSelects() {
        let files = library.targets
        guard !files.isEmpty else { return }
        var moved: [URL: URL] = [:]
        updateSession { moved = try $0.moveToSelects(files) }
        afterMove(moved, tr("in die Auswahl verschoben"))
    }

    func moveToTrash() {
        let files = library.targets
        guard !files.isEmpty else { return }
        var moved: [URL: URL] = [:]
        updateSession { moved = try $0.moveToTrash(files) }
        afterMove(moved, tr("in den Papierkorb gelegt"))
    }

    func restoreFromTrash() {
        let files = library.targets
        guard !files.isEmpty else { return }
        var moved: [URL: URL] = [:]
        updateSession { moved = try $0.restore(files) }
        afterMove(moved, tr("wiederhergestellt"))
    }

    func emptyTrash() {
        var n = 0
        updateSession { n = try $0.emptyTrash() }
        library.status = tr("\(n) Dateien in den Papierkorb von macOS gelegt")
        reloadLibrary()
    }

    /// Löscht Dateien und zugehörige Sidecars (.xmp, .dop usw.) von der Speicherkarte oder dem Quellordner.
    func deleteFilesFromCard(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let fm = FileManager.default
        let deleteSet = Set(urls.map { $0.standardizedFileURL })
        let order = library.visibleURLs
        let nextFocus: URL? = {
            if let f = library.focused, let idx = order.firstIndex(of: f) {
                return order[(idx + 1)...].first { !deleteSet.contains($0.standardizedFileURL) }
                    ?? order[..<idx].last { !deleteSet.contains($0.standardizedFileURL) }
            }
            return order.first { !deleteSet.contains($0.standardizedFileURL) }
        }()

        var deletedCount = 0
        var lastError: Error?
        for u in urls {
            let base = u.deletingPathExtension()
            let sidecars = [
                base.appendingPathExtension("xmp"),
                base.appendingPathExtension("XMP"),
                u.appendingPathExtension("xmp"),
                u.appendingPathExtension("XMP"),
                u.appendingPathExtension("dop"),
                u.appendingPathExtension("DOP"),
                base.appendingPathExtension("thm"),
                base.appendingPathExtension("THM")
            ]
            for s in sidecars where fm.fileExists(atPath: s.path) {
                try? fm.removeItem(at: s)
            }
            if fm.fileExists(atPath: u.path) {
                do {
                    try fm.removeItem(at: u)
                    deletedCount += 1
                } catch {
                    lastError = error
                }
            }
        }
        library.photos.removeAll { deleteSet.contains($0.url.standardizedFileURL) }
        for i in library.series.indices.reversed() {
            let keep = library.series[i].photos.indices.filter { !deleteSet.contains(library.series[i].photos[$0].url.standardizedFileURL) }
            if keep.isEmpty {
                library.series.remove(at: i)
            } else {
                library.series[i].photos = keep.map { library.series[i].photos[$0] }
                library.series[i].roles = keep.map { library.series[i].roles[$0] }
            }
        }
        library.selection.subtract(urls)
        if let nextFocus {
            library.focused = nextFocus
            if library.selection.isEmpty { library.selection = [nextFocus] }
        } else {
            library.focused = nil
        }
        if let err = lastError, deletedCount == 0 {
            library.status = tr("Löschen fehlgeschlagen: \(err.localizedDescription)")
        } else {
            let msg = tr("\(deletedCount) \(deletedCount == 1 ? tr("Datei") : tr("Dateien")) von der Karte gelöscht")
            library.pendingNote = msg
            library.status = msg
        }
        sessionRevision += 1
    }

    /// Löscht die aktuell ausgewählten Dateien (oder die fokussierte) direkt von der Speicherkarte.
    func deleteSelectedFromCard() {
        let targets = library.targets
        guard !targets.isEmpty else { return }
        deleteFilesFromCard(targets)
    }

    /// Öffnet einen Bestätigungsdialog mit Aufschlüsselung nach Fotos, Videos und Dateigröße und löscht bei Bestätigung.
    func confirmDeleteFromCard() {
        let targets = library.targets
        guard !targets.isEmpty else { return }
        let targetSet = Set(targets)
        let infos = library.photos.filter { targetSet.contains($0.url) }
        let vids = infos.filter(\.isVideo).count
        let pics = targets.count - vids
        let bytes = targets.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        let sizeStr = bytes >= 1_000_000_000
            ? String(format: "%.2f GB", Double(bytes) / 1e9)
            : String(format: "%.1f MB", Double(bytes) / 1e6)

        var parts: [String] = []
        if pics > 0 { parts.append("\(pics) \(pics == 1 ? tr("Foto") : tr("Fotos"))") }
        if vids > 0 { parts.append("\(vids) \(vids == 1 ? tr("Video") : tr("Videos"))") }
        let mediaDesc = parts.joined(separator: tr(" und "))

        let cardName: String
        if let f = library.folder, let root = CardRatings.cardRoot(of: f) {
            let vname = (try? root.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? root.lastPathComponent
            cardName = tr("der Speicherkarte „\(vname)“")
        } else if let f = library.cullFolder ?? library.folder {
            cardName = tr("dem Ordner „\(f.lastPathComponent)“")
        } else {
            cardName = tr("der Speicherkarte")
        }

        let alert = NSAlert()
        alert.messageText = targets.count > 1
            ? tr("\(targets.count) Dateien unwiderruflich löschen?")
            : tr("„\(targets[0].lastPathComponent)“ unwiderruflich löschen?")
        alert.informativeText = tr("Möchtest du \(mediaDesc) (insgesamt \(sizeStr)) samt zugehöriger Sidecars direkt von \(cardName) löschen?\n\nDieser Vorgang landet nicht im Papierkorb und kann nicht rückgängig gemacht werden.")
        alert.alertStyle = .critical
        alert.addButton(withTitle: targets.count > 1 ? tr("\(targets.count) Dateien löschen") : tr("Datei löschen"))
        alert.addButton(withTitle: tr("Abbrechen"))
        if alert.runModal() == .alertFirstButtonReturn {
            deleteFilesFromCard(targets)
        }
    }

    func addSelected(toAlbum id: UUID) {
        let files = library.targets
        updateSession { try $0.add(files, toAlbum: id) }
        library.status = tr("\(files.count) zum Album hinzugefügt")
    }

    func removeSelectedFromAlbum() {
        guard case .album(let id) = library.source else { return }
        let files = library.targets
        updateSession { try $0.remove(files, fromAlbum: id) }
        reloadLibrary()
    }

    func addFavoritePanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = tr("Ordner als Session-Favorit hinzufügen")
        guard p.runModal() == .OK, let u = p.url else { return }
        updateSession { try $0.addFavorite(u) }
    }

    /// Alben und intelligente Alben erneut aus der Fremd-Datenbank der Session holen (die fremde Datenbank gilt
    /// bei gleichem Namen). Sterne und Etiketten liest die Bibliothek ohnehin laufend aus deren Einstellungsdateien.
    func mergeForeignAlbums() {
        updateSession { s in
            let r = try s.mergeForeignAlbums()
            var msg = tr("Aus fremder Session: \(r.albums) \(r.albums == 1 ? tr("Album") : tr("Alben")), \(r.smart) intelligente")
            if !r.skipped.isEmpty { msg += tr(" · nicht übernommen: ") + r.skipped.joined(separator: ", ") }
            library.status = msg
        }
        reloadLibrary()
    }

    func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Letzten Export im Finder zeigen, sonst den Ausgabe-Ordner der Session öffnen.
    func revealExport() {
        let fm = FileManager.default
        let done = lastExport.filter { fm.fileExists(atPath: $0.path) }
        if !done.isEmpty { revealInFinder(done) } else if let s = session { openFolder(s.url(.output)) }
    }

    /// Ordner im Finder öffnen; fehlt er noch, den nächsten vorhandenen darüber.
    func openFolder(_ url: URL) {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 { u.deleteLastPathComponent() }
        // Eine fremde Session kann als Ordner ein Programm angeben: Das wird nur gezeigt, nie gestartet.
        if ForeignFiles.isPlainFolder(u) { NSWorkspace.shared.open(u) } else { revealInFinder([u]) }
    }

    /// Ordner im Capture-Bereich, in den eine Ablage aus dem Finder geht: der gezeigte Unterordner
    /// oder nil (= Capture-Ordner mit Unterordner nach der Import-Benennung).
    var dropFolder: URL? {
        guard let s = session, case .folder(let u, _) = library.source else { return nil }
        let base = s.baseURL(.capture).standardizedFileURL
        return u.standardizedFileURL.path.hasPrefix(base.path + "/") ? u : nil
    }

    /// Aus dem Finder gezogene Fotos und Ordner in die Session aufnehmen, wie beim Import:
    /// kopieren, XMP mitnehmen, bereits Importiertes überspringen.
    /// `into` nil: in den Capture-Ordner, Unterordner nach der Import-Benennung (z. B. `{datum}`).
    func importDropped(_ urls: [URL], into folder: URL?) {
        guard let s = session, !isImporting else { return }
        var o = SessionImport.Options()
        o.name = s.manifest.naming.importName
        o.folder = folder == nil ? s.manifest.naming.importFolder : ""
        o.setAsCapture = folder == nil
        o.importLog = ImportLog()
        o.importedWithin = s.root
        isImporting = true
        library.status = tr("Importiere …")
        Task.detached(priority: .userInitiated) {
            let plan = SessionImport.plan(dropped: urls, session: s, options: o, into: folder)
            do {
                let done = try plan.run { n, total in
                    Task { @MainActor in self.library.status = tr("Importiere \(n) von \(total) …") }
                }
                await MainActor.run {
                    self.isImporting = false
                    if plan.items.isEmpty {
                        self.library.status = tr("Keine neuen Fotos (schon in der Session oder kein Bildformat)")
                        return
                    }
                    if o.setAsCapture, let f = plan.folders.last { self.updateSession { try $0.setFolder(.capture, f) } }
                    let skipped = plan.items.count - plan.toCopy
                    let note = tr("\(done.count) importiert") + (skipped > 0 ? tr(", \(skipped) schon vorhanden") : "")
                    self.library.status = note
                    if let f = folder ?? plan.folders.last ?? plan.videoFolders.last {
                        self.library.pendingNote = note
                        self.show(.folder(f, recursive: false))
                    }
                    self.sessionRevision += 1
                }
            } catch {
                await MainActor.run {
                    self.isImporting = false
                    self.library.status = "\(error)"
                }
            }
        }
    }
}
