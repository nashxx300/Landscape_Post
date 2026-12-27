import AppKit
import Metal
import LandscapeCore
import LandscapeEditor
import PhotoSortUI
import SwiftUI
import UniformTypeIdentifiers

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
    /// Quellen, die nur die Seitenleiste kennt (Sammlung, mehrere Ordner, alle Bilder der Session).
    case other(PhotoSortUI.LibrarySource)
}

@MainActor @Observable
final class AppModel {
    /// Zuletzt exportierte Dateien (für „Export im Finder zeigen“).
    var lastExport: [URL] = []
    /// Ergebnis des letzten Exports (Abschlussblock), gültig laut `currentExportResult`.
    var exportResult: ExportResult?
    /// In dieser Sitzung exportierte Varianten mit dem Stand beim Export.
    var exportedStates: [URL: Project] = [:]
    /// Zählt Status-Änderungen außerhalb von Sichten, damit die Anzeige nachzieht.
    var statusRevision = 0
    /// Kopierte Anpassungen (⇧⌘C), angewendet mit ⇧⌘V.
    var clipboard: AdjustmentClipboard?
    /// Zusätzlich im Session-Streifen markierte Bilder (⌘-/⇧-Klick), Schlüssel wie `SessionStrip.key`.
    var stripMarked: Set<String> = []

    var station: Station = .library {
        didSet {
            if revertingStation { return }
            if !stations.contains(station) { station = .develop }
            if station != oldValue {
                if station == .library { libraryBaseline = library.focused }
                // Nur Entwickeln und Kombinieren werten die Wahl einer Aufnahme aus.
                if station != .develop && station != .combine { frameRequest = nil }
                noteState()
            }
            // Beim Wechsel von „Sichten“ (Raster oder Einzelbild) nach „Entwickeln“ oder „Export“ das dort gewählte Bild
            // öffnen. Gehört es zur offenen Variante oder wurde keines bewusst gewählt, bleibt diese offen.
            if oldValue == .library, station == .develop || station == .export, !restoringState, !placingStation,
               let f = library.focused,
               let photo = library.photos.first(where: { $0.url == f }),
               !photo.isVideo,
               project == nil || (f != libraryBaseline && f != library.autoFocused) {
                // Mehrere Export-Bilder: das gewählte als Einzelbild, damit jedes für sich exportiert wird.
                let singleOnly = station == .export && library.targets.count > 1
                if opening(photo, singleOnly: singleOnly) == .create, asksBeforeCopy(newCopies: 1) {
                    // Erst fragen: in Sichten bleiben, die gewählte Station folgt mit „Kopieren und bearbeiten“.
                    let target = station, baseline = libraryBaseline
                    revertingStation = true
                    station = .library
                    revertingStation = false
                    libraryBaseline = baseline
                    noteState()
                    switchTo(photo, singleOnly: singleOnly, keepStation: true, target: target)
                    return
                }
                switchTo(photo, singleOnly: singleOnly, keepStation: true)
            }
            if station == .export, oldValue != .export {
                let t = clipboardTargets(at: oldValue)
                exportExtras = t.others.filter { !$0.isVideo }
                exportOpen = t.open || exportExtras.isEmpty
            }
        }
    }
    /// Beim Betreten von Sichten gewählte Aufnahme.
    @ObservationIgnored private var libraryBaseline: URL?
    /// Die Station wird gerade zurückgenommen (Rückfrage vor dem Kopieren): nichts weiter tun.
    @ObservationIgnored private var revertingStation = false
    /// Die App setzt gerade selbst die Station (Variante geöffnet): nichts zusätzlich öffnen.
    @ObservationIgnored private var placingStation = false

    private func place(_ s: Station) {
        placingStation = true
        station = s
        placingStation = false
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

    // MARK: Bilder öffnen

    /// Ein Bild öffnen (Doppelklick, Streifen, Pfeiltasten, Wechsel aus Sichten): dort weitermachen, wo man zuletzt war.
    /// Gehört es zur offenen Variante, bleibt diese offen; sonst die zuletzt geänderte mit diesem Bild, sonst ein Entwurf.
    func open(_ photo: PhotoInfo) { switchTo(photo, singleOnly: false) }

    /// „Als Einzelbild bearbeiten“: die offene bzw. zuletzt geänderte Einzelbild-Variante, sonst ein Entwurf.
    func editSingle(_ photo: PhotoInfo) { switchTo(photo, singleOnly: true) }

    /// Was das Öffnen eines Bildes bedeutet.
    private enum Opening: Equatable {
        /// Die offene Variante bleibt, eine gespeicherte oder ein Entwurf wird geöffnet.
        case stay, variant(URL), draft
        /// Ohne Session bzw. von außerhalb: ausdrücklich anlegen (fragt nach Session bzw. Kopie).
        case create
    }

    private func opening(_ photo: PhotoInfo, singleOnly: Bool) -> Opening {
        let k = VariantIndex.key(photo.url)
        let stays = project.map { p in
            (!singleOnly || p.frames.count == 1) && p.frames.contains { VariantIndex.key($0.url) == k }
        } ?? false
        if stays { return .stay }
        if let e = variantIndex().latest(containing: photo.url, singleOnly: singleOnly) { return .variant(e.url) }
        if let s = session, !s.store(photo.url).hasPrefix("/") { return .draft }
        return .create
    }

    /// `keepStation`: Die Station hat man gerade selbst gewählt. `target`: Sie wurde für die Rückfrage zurückgenommen.
    private func switchTo(_ photo: PhotoInfo, singleOnly: Bool, keepStation: Bool = false, target: Station? = nil) {
        guard !photo.isVideo else { return }
        let before = station
        switch opening(photo, singleOnly: singleOnly) {
        case .stay: break
        case .variant(let u): guard load(u) else { return }
        case .draft:
            guard let s = session else { return }
            openDraft(photo, in: s)
        case .create:
            createProject(from: Series(photos: [photo], kind: .single, roles: [.base]), target: target)
            return
        }
        guard let p = project else { return }
        if !keepStation { place(before == .library || !hasContent(before, p) ? .develop : before) }
        let k = VariantIndex.key(photo.url)
        if p.frames.count > 1, let f = p.frames.first(where: { VariantIndex.key($0.url) == k }) { selectFrame(f.url) }
    }

    /// Gibt es die Station in diesem Ablauf und ist dort etwas zu sehen?
    private func hasContent(_ s: Station, _ p: Project) -> Bool {
        guard Station.list(p.workflow).contains(s) else { return false }
        return switch s {
        case .library: false
        case .develop, .combine: true
        case .light, .export: !p.layers.isEmpty
        }
    }

    /// Eine Aufnahme der offenen Serie wählen (Entwickeln) bzw. ihre Ebene (Kombinieren).
    func selectFrame(_ u: URL) {
        currentFrame = u
        if station == .develop || station == .combine { frameRequest = u }
    }

    /// Ein Bild ohne Variante ansehen: Die Variante entsteht erst mit der ersten Änderung.
    private func openDraft(_ photo: PhotoInfo, in s: Session) {
        guard finishEditing() else { return }
        var p = singleProject(photo)
        p.name = s.newVariantName(for: [photo.url])
        let old = storedVariant
        doc.create(p, at: s.newProjectURL(name: p.name), draft: true)
        variantChanged(from: old)
        noteState()
    }

    private func singleProject(_ photo: PhotoInfo) -> Project {
        var p = Project(series: Series(photos: [photo], kind: .single, roles: [.base]))
        p.workflow = .single
        p.ensureSingleLayer()
        return p
    }

    // MARK: Varianten der Session

    /// Aktueller Überblick über die Varianten der Session (liest nur geänderte Pakete neu).
    func variantIndex() -> VariantIndex {
        _ = sessionRevision
        guard let s = session else { return VariantIndex() }
        library.variantIndex.update(s.projectFiles()) { _ = s.relink(&$0) }
        return library.variantIndex
    }

    /// Gespeicherte Varianten mit dieser Aufnahme, zuletzt geänderte zuerst.
    func variants(for photo: URL) -> [VariantEntry] { variantIndex().variants(containing: photo) }

    /// Andere gespeicherte Fassungen mit gemeinsamen Aufnahmen.
    func siblings(of variant: URL) -> [VariantEntry] { variantIndex().siblings(of: variant) }

    /// Andere Fassungen der offenen Variante (auch eines Entwurfs).
    var siblings: [VariantEntry] {
        guard let p = project else { return [] }
        return variantIndex().variants(sharing: p.frames.map(\.url), excluding: projectURL)
    }

    /// Zuletzt geänderte Variante aus genau den Aufnahmen der Serie (für „Öffnen“ statt „Variante erstellen“).
    func existingVariant(for series: Series) -> URL? {
        variantIndex().variants(withExactly: series.photos.map(\.url)).first?.url
    }

    /// Die zuletzt offene andere Variante (gespeichert und noch vorhanden).
    var previousVariant: URL? {
        _ = sessionRevision
        guard let u = leftVariant, let s = session, u.path.hasPrefix(s.root.path + "/"),
              u.standardizedFileURL != projectURL?.standardizedFileURL,
              FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
    private var leftVariant: URL?

    /// Paket der offenen Variante, falls es sie auf der Platte gibt (nil bei einem Entwurf).
    private var storedVariant: URL? { doc.isDraft ? nil : doc.url }

    /// Nach jedem Wechsel der Variante: die vorige merken, die Wahl der Aufnahme verwerfen.
    private func variantChanged(from old: URL?) {
        if let old, old.standardizedFileURL != doc.url?.standardizedFileURL { leftVariant = old }
        frameRequest = nil
        currentFrame = nil
        // Die bisherige ist jetzt gespeichert: ihre letzte Änderung für Menü und Übersicht nachführen.
        refreshVariants()
    }

    /// Zwischengespeicherten Stand der Varianten (`library.variantEntries` …) erneuern. Die Oberfläche liest nur
    /// diesen; `variantIndex()` prüft die Platte und ist für das Öffnen selbst.
    func refreshVariants() { library.refreshPhotoVariants(session: session) }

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
    /// Die offene Variante gibt es noch nicht auf der Platte.
    var isDraft: Bool { doc.isDraft }
    /// Klick oder Pfeiltaste im Streifen auf eine Aufnahme der offenen Serie: Entwickeln wählt sie, Kombinieren wählt
    /// ihre Ebene. Die Station setzt den Wert danach auf nil.
    var frameRequest: URL?
    /// In Entwickeln bzw. Kombinieren gewählte Aufnahme. Die Stationen setzen den Wert, Streifen und Pfeiltasten
    /// richten sich danach; nil = Basis. Beim Wechsel der Variante wieder nil.
    var currentFrame: URL?
    /// Zählt „Ebenen aufbauen“ aus der Titelleiste; Kombinieren baut dann auf.
    var buildRequest = 0
    /// Was nach „Neue Session …“ weitergeht (Ordner ohne Session).
    var pendingPurpose: ImportPurpose?

    /// Offene Session, nil = einzelner Ordner. Liegt in der Sichten-Ansicht.
    var session: Session? {
        get { library.browser.session }
        set { library.browser.session = newValue }
    }
    /// Zählt Änderungen an der Session (Ordner, Alben), damit die Seitenleiste neu liest.
    var sessionRevision = 0 { didSet { refreshVariants() } }
    var sheet: SessionSheet?
    /// Hält das nächste Blatt zurück, bis das sichtbare zu ist.
    @ObservationIgnored var sheetChain = SheetChain<SessionSheet>()
    /// Für das nächste Import-Blatt: nur die Auswahl (true) oder nach Sternen (false); nil = von selbst.
    var importSelection: Bool?

    /// Import-Fenster öffnen. Ohne Angabe gilt überall dasselbe: Sind beim Sichten mehrere Aufnahmen markiert, nur diese,
    /// sonst alle der Karte.
    func openImport(selection: Bool? = nil) {
        importSelection = selection
        sheet = .importImages
    }
    /// Ein Import aus dem Finder (Drag & Drop) läuft.
    var isImporting = false
    var recentSessions: [URL] { Workspace.shared.recentSessions }
    /// Fenster, in dem dieses Modell läuft.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var isAsking = false

    init() {
        lightUI = LightModel(layers: LayerEditor(doc))
        library.host.app = self
        doc.report = { [weak self] in self?.library.status = $0 }
        ErrorReporter.handler = { [weak self] in self?.library.status = $0 }
        // Jeder Regler und Knopf setzt einen Rückgängig-Punkt: Dann soll das Masken-Overlay weg.
        doc.willCheckpoint = { [weak self] in self?.lightUI.controlUsed() }
        // Aus einem Entwurf ist eine Variante geworden: Listen und Arbeitsstand nachführen.
        doc.didMaterialize = { [weak self] _ in
            guard let self else { return }
            sessionRevision += 1
            noteState()
            if let p = project { library.status = tr("Variante „\(p.name)“ angelegt") }
        }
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
        // In Sichten gelten Rückgängig und Wiederholen den Bewertungen und Dateien.
        case .undo where station == .library: return library.browser.canUndo
        case .redo where station == .library: return library.browser.canRedo
        case .undo, .redo: return lightUI.layers.canPerform(c)
        case .copyAdjustments: return canCopyAdjustments
        case .applyAdjustments: return canApplyAdjustments
        default: return layersVisible && lightUI.layers.canPerform(c)
        }
    }

    func perform(_ c: CommandID) {
        guard canPerform(c) else { return }
        switch c {
        case .undo where station == .library: library.browser.undo()
        case .redo where station == .library: library.browser.redo()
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

    /// Offene Variante schließen (gespeichert ist sie schon; ein unveränderter Entwurf verfällt).
    func closeVariant() {
        let old = storedVariant
        doc.close()
        variantChanged(from: old)
    }

    /// Neue Variante aus einer Serie. Sie entsteht sofort in `Variants/` der Session.
    /// Aufnahmen außerhalb der Session werden vorher in den Capture-Ordner importiert, nach Rückfrage;
    /// ohne Session fragt die App, in welche Session die Variante soll. `target`: danach dorthin (Export).
    func createProject(from series: Series, target: Station? = nil) {
        start(.variant(series), target: target)
    }

    /// Schnellbearbeitung: Sie speichert Varianten, also gilt dasselbe wie bei `createProject` – erst eine Session,
    /// Aufnahmen von außerhalb vorher hineinkopieren.
    func startBulkEdit(_ photos: [PhotoInfo]) {
        let photos = photos.filter { !$0.isVideo }
        guard !photos.isEmpty else { return }
        start(.bulkEdit(photos))
    }

    /// Aus dem Fenster einer anderen Session hierher geschickt; dort wurde schon gefragt.
    func start(_ p: Workspace.PendingStart) {
        pendingCombine = p.method
        start(p.purpose, target: p.target, stars: p.stars, asks: false)
    }

    /// `stars`: Sterne von Aufnahmen, die dieses Fenster nicht zeigt. `asks`: vor dem Kopieren fragen, `nil` = wie eingestellt.
    func start(_ purpose: ImportPurpose, target: Station? = nil, stars given: [URL: Int] = [:], asks: Bool? = nil) {
        guard let s = session else {
            present(.chooseSession(purpose))
            return
        }
        let outside = purpose.photos.map(\.url).filter { s.store($0).hasPrefix("/") }
        if !outside.isEmpty, isImporting {
            library.status = tr("Es läuft noch ein Import – danach noch einmal versuchen.")
            return
        }
        // Ohne Datei entstünde eine Variante, die ins Leere zeigt.
        if let lost = OutsideImport.unreachable(outside).first {
            pendingCombine = nil
            library.status = tr("\(lost.lastPathComponent) ist nicht erreichbar. Ist die Karte bzw. das Laufwerk noch verbunden?")
            return
        }
        let method = pendingCombine
        pendingCombine = nil
        var request = CopyRequest(purpose: purpose, outside: outside, plan: nil, session: s, method: method, target: target)
        guard !outside.isEmpty else { return finish(request, copies: [:]) }
        var o = SessionImport.Options()
        o.name = s.manifest.naming.importName
        o.folder = s.manifest.naming.importFolder
        o.continuesNaming = true
        o.namingTemplates = [IngestSettings.load().fileName]
        o.nameMetadata = s.manifest.metadata
        // Schon in diese Session importierte Aufnahmen (laut Protokoll) nicht noch einmal unter dem Kameranamen
        // kopieren: Die Variante bekommt die vorhandene Kopie.
        o.importLog = ImportLog()
        o.importedWithin = s.root
        // Beim Sichten der Karte vergebene Sterne stehen nur in der App: in die Kopie mitnehmen.
        o.ratings = given.merging(shownStars(outside)) { _, own in own }
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let plan = SessionImport.plan(dropped: outside, session: s, options: o)
            await MainActor.run {
                self.isImporting = false
                request.plan = plan
                if asks ?? self.asksBeforeCopy(newCopies: plan.toCopy) {
                    self.present(.copyIntoSession(request))
                } else {
                    self.copyIntoSession(request)
                }
            }
        }
    }

    private func asksBeforeCopy(newCopies: Int) -> Bool {
        OutsideImport.shouldAsk(newCopies: newCopies, arguments: CommandLine.arguments,
                                suppressed: UserDefaults.standard.bool(forKey: OutsideImport.suppressKey))
    }

    /// Sterne der gezeigten Aufnahmen; beim Sichten einer Karte stehen sie nur in der App.
    private func shownStars(_ urls: [URL]) -> [URL: Int] {
        let shown = Set(library.photos.map(\.url))
        return Dictionary(uniqueKeysWithValues: Set(urls).filter(shown.contains).map { ($0, library.rating($0).stars) })
    }

    /// Dieselbe Rückfrage, aber mit einer anderen Session beantwortet: dort kopieren und weitermachen.
    func copy(_ r: CopyRequest, intoSessionAt root: URL) {
        Workspace.shared.start(.init(purpose: r.purpose, stars: shownStars(r.outside), method: r.method, target: r.target), in: root)
    }

    /// Aufnahmen von außerhalb in die Session kopieren, danach Variante bzw. Schnellbearbeitung.
    func copyIntoSession(_ r: CopyRequest) {
        guard !isImporting, let plan = r.plan else { return }
        if r.target == .export { place(.export) }
        isImporting = true
        library.status = plan.toCopy == 1 ? tr("Importiere 1 Aufnahme in die Session …")
            : tr("Importiere \(plan.toCopy) Aufnahmen in die Session …")
        Task.detached(priority: .userInitiated) {
            let result = Result { try plan.run() }
            await MainActor.run {
                self.isImporting = false
                switch result {
                case .success:
                    let copies = Dictionary(plan.items.map { ($0.source.standardizedFileURL, $0.target) }) { a, _ in a }
                    self.sessionRevision += 1
                    self.finish(r, copies: copies)
                case .failure(let e):
                    self.library.status = tr("Import fehlgeschlagen: \(e.localizedDescription)")
                }
            }
        }
    }

    private func finish(_ r: CopyRequest, copies: [URL: URL]) {
        switch r.purpose {
        case .variant(let series):
            guard OutsideImport.relocated(series.photos, outside: r.outside, copies: copies) != nil else {
                library.status = tr("Nicht alle Aufnahmen ließen sich in die Session kopieren.")
                return
            }
            makeVariant(series, remap: copies, method: r.method)
        case .bulkEdit(let photos):
            guard let moved = OutsideImport.relocated(photos, outside: r.outside, copies: copies) else {
                library.status = tr("Nicht alle Aufnahmen ließen sich in die Session kopieren.")
                return
            }
            present(.bulkEdit(moved))
        }
    }

    /// Ein Blatt zeigen; ist noch eines zu sehen, folgt dieses, sobald jenes zu ist.
    func present(_ s: SessionSheet) {
        if sheetChain.request(s) { sheet = s }
    }

    func sheetDismissed() {
        if let next = sheetChain.dismissed() { sheet = next }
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

    private func makeVariant(_ series: Series, remap: [URL: URL], method pending: CombineMethod?) {
        guard finishEditing(), let s = session else { return }
        var p = Project(series: series)
        p.remap(remap)
        if p.frames.count == 1 { p.workflow = .single; p.ensureSingleLayer() }
        p.name = s.newVariantName(for: p.frames.map(\.url))
        let method = p.frames.count > 1 ? pending : nil
        if let method { method.apply(&p) } else { PanoramaCheck.fixRoles(&p) }
        let u = s.newProjectURL(name: p.name)
        do {
            try p.save(to: u)
        } catch {
            library.status = tr("Variante anlegen fehlgeschlagen: \(error.localizedDescription)")
            return
        }
        let old = storedVariant
        doc.create(p, at: u)
        variantChanged(from: old)
        sessionRevision += 1
        library.status = tr("Variante „\(p.name)“ angelegt")
        if method != nil {
            // Gleich aufbauen: Die Aufnahmen liegen danach als Ebenen in Kombinieren.
            CombineModel.buildOnAppear = true
            place(.combine)
        } else if station != .export {
            // Beim Wechsel nach Export (fokussiertes Bild hatte noch keine Variante) dort bleiben.
            place(.develop)
        }
        noteState()
    }

    /// Öffnet eine Variante; die bisherige ist dann schon gespeichert. false = nicht geöffnet.
    @discardableResult
    func load(_ u: URL) -> Bool {
        if isOpen(u) { return true }
        guard finishEditing() else { return false }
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
            let old = storedVariant
            doc.open(p, at: u, needsSave: relinked > 0)
            variantChanged(from: old)
            if station == .library {
                place(p.workflow == .single || p.layers.isEmpty ? .develop : (p.adjustments.isEmpty ? .combine : .light))
            }
            if !stations.contains(station) { place(.develop) }
            noteState()
            return true
        } catch {
            library.status = tr("Öffnen fehlgeschlagen: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Varianten verwalten

    private func isOpen(_ u: URL) -> Bool { project != nil && projectURL?.standardizedFileURL == u.standardizedFileURL }

    /// Kopie anlegen und öffnen, z. B. für einen zweiten Look; das Original bleibt unverändert.
    func duplicateVariant(_ u: URL) {
        guard let s = session else { return }
        var u = u
        if isOpen(u) {
            guard finishEditing(), doc.persist(), let stored = doc.url else { return }
            u = stored
        }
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
        var u = u
        if open {
            guard finishEditing(), doc.persist(), let stored = doc.url else { return }
            u = stored
        }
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
            if leftVariant?.standardizedFileURL == u.standardizedFileURL { leftVariant = dst }
            sessionRevision += 1
        } catch {
            library.status = tr("Umbenennen fehlgeschlagen: \(error.localizedDescription)")
        }
    }

    /// Variante in den Papierkorb von macOS legen (von dort zurückholbar).
    func deleteVariant(_ u: URL) {
        // Ein Entwurf liegt noch nicht auf der Platte: einfach verwerfen.
        if isOpen(u), doc.isDraft {
            doc.discard()
            variantChanged(from: nil)
            if station != .library { station = .library }
            noteState()
            return
        }
        let a = NSAlert()
        a.messageText = tr("„\(u.deletingPathExtension().lastPathComponent)“ löschen?")
        a.informativeText = tr("Die Variante kommt in den Papierkorb von macOS. Die Aufnahmen bleiben in der Session.")
        a.addButton(withTitle: tr("In den Papierkorb"))
        a.addButton(withTitle: tr("Abbrechen"))
        a.buttons[0].hasDestructiveAction = true
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if leftVariant?.standardizedFileURL == u.standardizedFileURL { leftVariant = nil }
        if isOpen(u) {
            doc.discard()
            variantChanged(from: nil)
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
        st.variant = storedVariant.map { s.store($0) }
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
        case .other: "folder:" + s.store(s.baseURL(.capture))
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

/// Wofür Aufnahmen in einer Session gebraucht werden.
enum ImportPurpose {
    case variant(Series)
    case bulkEdit([PhotoInfo])
    var photos: [PhotoInfo] {
        switch self {
        case .variant(let s): s.photos
        case .bulkEdit(let p): p
        }
    }
}

/// Vorbereitete Kopie von Aufnahmen außerhalb der Session: was beim Bestätigen geschieht.
struct CopyRequest {
    var purpose: ImportPurpose
    var outside: [URL]
    var plan: SessionImport?
    var session: Session
    var method: CombineMethod?
    var target: Station?

    /// Zielordner, wie er in der Session heißt (bei mehreren der Capture-Ordner).
    var folderName: String {
        let copied = (plan?.items ?? []).filter { !$0.skip }
        let folders = Set(copied.map { $0.target.deletingLastPathComponent().standardizedFileURL })
        return session.store(folders.count == 1 ? folders.first! : session.baseURL(.capture))
    }
}

enum SessionSheet: Identifiable {
    case newSession, importImages, newAlbum, newSmartAlbum(SmartAlbum?), newFolder(URL), saveTemplate, renameAlbum(UUID)
    /// Ordner ohne Session: In welche Session soll die Variante bzw. die Schnellbearbeitung?
    case chooseSession(ImportPurpose)
    /// Aufnahmen von außerhalb der Session: erst fragen, dann kopieren.
    case copyIntoSession(CopyRequest)
    case renameVariant(URL)
    case bulkEdit([PhotoInfo])
    var id: String {
        switch self {
        case .chooseSession: "chooseSession"
        case .copyIntoSession: "copyIntoSession"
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
    /// Paket der offenen Variante, wenn sie das Einzelbild dieser Aufnahme ist (auch als Entwurf).
    func openSingle(_ photo: URL) -> URL? {
        guard let p = project, p.frames.count == 1, VariantIndex.key(p.frames[0].url) == VariantIndex.key(photo) else { return nil }
        return projectURL
    }

    /// Standardisierte URLs der Fotos, für die in der aktuellen Session bereits eine Einzelbild-Variante existiert.
    func existingSingleVariantURLs(of photos: [PhotoInfo]) -> Set<URL> {
        guard let s = session else { return [] }
        let keys = Set(singleVariants(s).keys)
        return Set(photos.filter { keys.contains(s.store($0.url)) }.map { $0.url.standardizedFileURL })
    }

    /// Aufnahmen, deren vorhandene Einzelbild-Variante bei der Schnellbearbeitung die alte Rechenart behält.
    func quickEditProcesses(_ photos: [PhotoInfo]) -> [URL: Int] {
        guard let s = session else { return [:] }
        let variants = singleVariants(s)
        var out: [URL: Int] = [:]
        for ph in photos {
            let p = openSingle(ph.url) != nil ? project : variants[s.store(ph.url)].flatMap { try? Project.load(from: $0) }
            if let p, p.quickEditProcess != DevelopSettings.currentProcess { out[ph.url.standardizedFileURL] = p.quickEditProcess ?? 1 }
        }
        return out
    }

    /// Speichert eine einzelne Bulk-Bearbeitung als `.landscape`-Variante (erstellt oder aktualisiert sie).
    @discardableResult
    func saveBulkVariant(for item: BulkItem, editor: BulkEditor) -> URL? {
        guard let s = session else { return nil }
        let dev = editor.settings(for: item)
        let sky = editor.skyLayer(for: item)

        // Die offene Variante vorher sichern (ein Entwurf wird dabei angelegt).
        if openSingle(item.photo.url) != nil { guard doc.persist() else { return nil } }
        let existing = openSingle(item.photo.url) ?? variantIndex().latest(containing: item.photo.url, singleOnly: true)?.url
        var p: Project
        let dst: URL
        if let u = existing, let loaded = try? Project.load(from: u) {
            p = loaded
            dst = u
        } else {
            p = singleProject(item.photo)
            p.name = s.newVariantName(for: [item.photo.url])
            dst = s.newProjectURL(name: p.name)
        }
        let process = p.quickEditProcess
        p.develop = dev
        p.develop.process = process
        // Die Himmels-Ebene der Automatik wird ersetzt, auch durch keine: Die Vorschau zeigt nur die neue.
        p.adjustments.removeAll { $0.name == AutoDevelopEngine.skyLayerName }
        if let sky { p.adjustments.append(sky) }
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
            + [UTType(filenameExtension: CaptureOne.databaseExtension)].compactMap { $0 }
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
            library.status = tr("Session öffnen fehlgeschlagen: \(error.localizedDescription)")
            Workspace.shared.forget(url)
        }
    }

    func openSession(_ s: Session, showLibrary: Bool = true) {
        if let old = session, old.root != s.root {
            // Tabs der vorigen Session schließen.
            // Dabei den gemerkten Stand der alten Session nicht überschreiben.
            restoringState = true
            library.browser.closeOtherTabs(keeping: library.browser.activeTabID)
            library.clear()
            restoringState = false
        }
        session = s
        sessionRevision += 1
        Workspace.shared.noteOpened(s.root)
        library.browser.recentSessions = Workspace.shared.recentSessions
        if let purpose = pendingPurpose {
            // Aus einem Ordner ohne Session: „Neue Session …“ für Variante bzw. Schnellbearbeitung.
            pendingPurpose = nil
            show(.folder(s.url(.capture), recursive: s.url(.capture) == s.baseURL(.capture)))
            station = .library
            start(purpose)
        } else if let p = Workspace.shared.takePendingStart(s.root) {
            show(.folder(s.url(.capture), recursive: s.url(.capture) == s.baseURL(.capture)))
            station = .library
            start(p)
        } else if showLibrary {
            restoreState(s)
        }
    }

    /// Ändert die Session und sichert die Steuerdatei; Fehler erscheinen in der Statuszeile.
    func updateSession(_ f: (inout Session) throws -> Void) {
        guard var s = session else { return }
        do {
            try f(&s)
        } catch {
            library.status = error.localizedDescription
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
                return r.shownTitle
            }
            return u.lastPathComponent
        case .album(let id): return s.manifest.albums.first { $0.id == id }?.name ?? tr("Album")
        case .smartAlbum(let id): return s.manifest.smartAlbums.first { $0.id == id }?.name ?? tr("Intelligentes Album")
        case .projects: return tr("Varianten")
        case .other: return ""
        }
    }

    func show(_ source: LibrarySource, keepSelection: Bool = false) {
        library.show(source: source, keepSelection: keepSelection)
        noteState()
    }

    /// ⌘R: aktuelle Ansicht neu einlesen.
    func reloadLibrary() {
        sessionRevision += 1
        if let src = library.source { show(src, keepSelection: true) }
    }

    func confirmEmptyTrash() {
        let a = NSAlert()
        a.messageText = tr("Session-Papierkorb leeren?")
        a.informativeText = tr("Die Dateien landen im Papierkorb von macOS und lassen sich dort noch zurückholen.")
        a.addButton(withTitle: tr("In den Papierkorb von macOS legen"))
        a.addButton(withTitle: tr("Abbrechen"))
        a.buttons[0].hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { emptyTrash() }
    }

    var isShowingTrash: Bool {
        guard let s = session, case .folder(let u, _) = library.source else { return false }
        return u.standardizedFileURL == s.url(.trash).standardizedFileURL
    }

    // MARK: Dateien

    private func afterMove(_ moved: [URL: URL], _ what: String) {
        remapOpenVariant(moved)
        library.status = "\(moved.count) \(moved.count == 1 ? tr("Aufnahme") : tr("Aufnahmen")) \(what)"
        reloadLibrary()
    }

    /// Die Sichten-Ansicht hat Dateien bewegt (Menü, Ziehen, Rückgängig): offene Variante und Übersicht nachführen.
    func filesMoved(_ moved: [URL: URL]) {
        remapOpenVariant(moved)
        sessionRevision += 1
    }

    private func remapOpenVariant(_ moved: [URL: URL]) {
        if project != nil && project!.frames.contains(where: { moved[$0.url.standardizedFileURL] != nil }) {
            // Ein Entwurf wird durch das Verschieben seiner Aufnahme nicht zur Variante.
            if doc.isDraft { doc.updateQuietly { $0.remap(moved) } } else { project!.remap(moved) }
        }
    }

    func moveToSelects() {
        let files = library.targets
        guard !files.isEmpty else { return }
        var moved: [URL: URL] = [:]
        updateSession { moved = try $0.moveToSelects(files) }
        afterMove(moved, tr("nach „Beste“ verschoben"))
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

    /// Löscht Aufnahmen samt Sidecars: auf der Karte endgültig, sonst in den Papierkorb (siehe `CardDeletion`).
    func deleteFilesFromCard(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        finishDeletion(CardDeletion().delete(urls))
    }

    /// Nach dem Import: erst vergleichen (mehrere GB, deshalb im Hintergrund), dann löschen, dann auswerfen.
    func deleteAfterImport(_ pairs: [(source: URL, target: URL)], thenEject card: URL?) {
        library.status += " · " + tr("Kopien werden verglichen …")
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { CardDeletion().deleteImported(pairs) }.value
            finishDeletion(outcome)
            if outcome.isComplete {
                if let card { ejectCard(card) }
            } else {
                warnDeletion(library.status)
            }
        }
    }

    func warnDeletion(_ text: String) {
        // Erst im nächsten Durchlauf, damit das Import-Blatt schließen kann.
        Task {
            let alert = NSAlert()
            alert.messageText = tr("Nicht alles gelöscht")
            alert.informativeText = text
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    private func finishDeletion(_ outcome: CardDeletion.Outcome) {
        // Nur was wirklich weg ist; der Fokus rückt dabei auf das nächste verbleibende Bild.
        library.browser.removePhotosFromCurrentView(Set(outcome.gone.map(\.standardizedFileURL)))
        var parts: [String] = []
        let permanent = outcome.permanent.count, trashed = outcome.deleted.count - permanent
        if permanent > 0 { parts.append(tr("\(permanent) von der Karte gelöscht")) }
        if trashed > 0 { parts.append(tr("\(trashed) in den Papierkorb gelegt")) }
        if !outcome.missing.isEmpty { parts.append(tr("\(outcome.missing.count) fehlten schon")) }
        func first(_ f: [CardDeletion.Failure]) -> String {
            f[0].url.lastPathComponent + ": " + f[0].reason + (f.count > 1 ? " …" : "")
        }
        if !outcome.failed.isEmpty {
            parts.append(tr("\(outcome.failed.count) nicht gelöscht: \(first(outcome.failed))"))
        }
        if !outcome.sidecarFailed.isEmpty {
            parts.append(tr("\(outcome.sidecarFailed.count) Sidecars nicht gelöscht: \(first(outcome.sidecarFailed))"))
        }
        if !outcome.kept.isEmpty {
            parts.append(tr("\(outcome.kept.count) behalten, Kopie weicht ab: \(outcome.kept[0].lastPathComponent)"))
        }
        let msg = parts.joined(separator: ", ")
        // Liest die Ansicht gerade neu ein (nach dem Import), steht die Meldung vor ihrer Statuszeile.
        library.pendingNote = msg
        library.status = msg
        sessionRevision += 1
    }

    /// Fragt mit Aufschlüsselung nach Fotos, Videos und Dateigröße nach und löscht bei Bestätigung.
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

        let place = DeletionPlace(targets)
        let one = targets.count == 1
        let name = targets[0].lastPathComponent
        let folderName = (library.cullFolder ?? library.folder)?.lastPathComponent ?? ""

        let alert = NSAlert()
        switch place {
        case .card:
            var cardName = tr("der Speicherkarte")
            if let root = CardRatings.cardRoot(of: targets[0]) {
                let vname = (try? root.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? root.lastPathComponent
                cardName = tr("der Speicherkarte „\(vname)“")
            }
            alert.messageText = one ? tr("„\(name)“ unwiderruflich löschen?") : tr("\(targets.count) Dateien unwiderruflich löschen?")
            alert.informativeText = tr("Möchtest du \(mediaDesc) (insgesamt \(sizeStr)) samt zugehöriger Sidecars direkt von \(cardName) löschen?\n\nDieser Vorgang landet nicht im Papierkorb und kann nicht rückgängig gemacht werden.")
            alert.alertStyle = .critical
            alert.addButton(withTitle: one ? tr("Datei löschen") : tr("\(targets.count) Dateien löschen"))
        case .folder:
            alert.messageText = one ? tr("„\(name)“ in den Papierkorb legen?") : tr("\(targets.count) Dateien in den Papierkorb legen?")
            alert.informativeText = tr("\(mediaDesc) (insgesamt \(sizeStr)) samt zugehöriger Sidecars aus dem Ordner „\(folderName)“.\n\nDie Dateien liegen dann im Papierkorb von macOS und können dort wiederhergestellt werden.")
            alert.alertStyle = .warning
            alert.addButton(withTitle: tr("In den Papierkorb"))
        case .mixed:
            let permanent = targets.filter { CardDeletion().isOnCard($0) }.count
            alert.messageText = tr("\(targets.count) Dateien löschen?")
            alert.informativeText = tr("\(mediaDesc) (insgesamt \(sizeStr)) samt zugehöriger Sidecars.\n\n\(permanent) Dateien auf der Speicherkarte werden unwiderruflich gelöscht. \(targets.count - permanent) Dateien kommen in den Papierkorb von macOS und können dort wiederhergestellt werden.")
            alert.alertStyle = .critical
            alert.addButton(withTitle: tr("\(targets.count) Dateien löschen"))
        }
        alert.addButton(withTitle: tr("Abbrechen"))
        if alert.runModal() == .alertFirstButtonReturn {
            deleteFilesFromCard(targets)
        }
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
            let r = try s.mergeCaptureOneAlbums()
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

    /// Beim Sichten der Karte auf einen Ordner einer Session gezogen (oder per Rechtsklick): dorthin kopieren, benannt und
    /// nummeriert wie die vorhandenen Aufnahmen. Die Karte bleibt unverändert und eingesteckt. `false` = kein Ordner einer
    /// Session.
    func importFromCard(_ urls: [URL], onto folder: URL) -> Bool {
        guard !urls.isEmpty else { return false }
        let own = session.flatMap { s in OutsideImport.lies(folder, on: s.root) ? s : nil }
        guard let s = own ?? Session.enclosing(folder) else { return false }
        let target = s.importTarget(for: folder)
        guard target.allowed else {
            library.status = tr("In „\(folder.lastPathComponent)“ kommen keine neuen Aufnahmen. Auf den Aufnahmeordner der Session ziehen.")
            return true
        }
        guard !isImporting else {
            library.status = tr("Es läuft noch ein Import – danach noch einmal versuchen.")
            return true
        }
        // Sterne aus dem Sichten stehen nur in der App: in die Kopie mitnehmen.
        let stars = shownStars(urls)
        isImporting = true
        library.status = tr("Importiere …")
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try SessionAddition.run(urls, to: s, into: target.into, stars: stars, progress: { p in
                    Task { @MainActor in
                        if self.isImporting { self.library.status = tr("Importiere \(p.completedFiles) von \(p.totalFiles) …") }
                    }
                })
            }
            await MainActor.run { self.didImportFromCard(result, into: s) }
        }
        return true
    }

    /// Per Rechtsklick in eine bestimmte Session; anders als beim Ziehen muss dort wirklich eine liegen.
    func importFromCard(_ urls: [URL], into folder: URL) {
        if !importFromCard(urls, onto: folder), !urls.isEmpty {
            library.status = tr("In „\(folder.lastPathComponent)“ liegt keine Session.")
        }
    }

    private func didImportFromCard(_ result: Result<SessionAddition, Error>, into s: Session) {
        isImporting = false
        switch result {
        case .failure(let e):
            library.status = tr("Import fehlgeschlagen: \(e.localizedDescription)")
        case .success(let done):
            library.status = done.summary
            guard !done.copied.isEmpty else { return }
            library.refreshImported()
            Task { await Workspace.shared.refreshSessionChoices() }
            for m in Workspace.shared.models where m.session?.root.standardizedFileURL == s.root.standardizedFileURL {
                // Zeigt ein anderes Fenster gerade die Session, neu einlesen; dieses bleibt bei der Karte.
                if m === self || m.library.card != nil { m.sessionRevision += 1 } else { m.reloadLibrary() }
            }
        }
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
        o.continuesNaming = true
        o.namingTemplates = [IngestSettings.load().fileName]
        o.nameMetadata = s.manifest.metadata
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
                    self.library.status = error.localizedDescription
                }
            }
        }
    }
}
