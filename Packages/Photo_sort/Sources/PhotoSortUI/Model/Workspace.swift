import Foundation
import PhotoSortCore

/// Arbeitsbereiche (Spez. E1): Import (⌘1), Sichten (⌘2), Fotobuch (⌘3).
public enum Workspace: String, CaseIterable, Identifiable, Sendable {
    case `import`, library, photobook

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .import: L("Import")
        case .library: L("Sichten")
        case .photobook: L("Fotobuch & Kalender")
        }
    }

    /// Entsprechender Arbeitsbereich für den `KeyRouter`.
    public var keyWorkspace: KeyWorkspace {
        switch self {
        case .import: .importieren
        case .library: .sichten
        case .photobook: .fotobuch
        }
    }
}

extension BrowserModel {
    /// Wechselt den Arbeitsbereich (⌘1/⌘2/⌘3). Ein laufender Import bleibt dabei aktiv (Statusleiste, Toast am Ende).
    public func switchWorkspace(_ target: Workspace) {
        workspace = target
    }

    /// „ (⌥↑)“ zum Anhängen an Menütexte; leer, wenn die Aktion keine Taste hat.
    func keyHint(_ action: ShortcutAction) -> String {
        let s = shortcutSettings.shortcut(for: action)
        return s.isAssigned ? " (\(s.displayString))" : ""
    }

    /// In der Seitenleiste etwas geöffnet: Es erscheint in „Sichten“, also dorthin wechseln. Projekt und Entwurf bleiben offen.
    func showLibrary() {
        endReview()
        if workspace != .library { switchWorkspace(.library) }
    }

    /// Einstieg „Fotobuch-Assistent“ (Zauberstab, Werkzeugleiste, Leerzustand): Arbeitsbereich Fotobuch mit einem neuen
    /// Projekt, dessen Quellordner aus der aktuellen Ansicht vorgeschlagen werden.
    public func startPhotobookProject() {
        switchWorkspace(.photobook)
        photobook.startNewProject()
    }

    /// Wie `startPhotobookProject`, für einen Jahreskalender.
    public func startCalendarProject() {
        switchWorkspace(.photobook)
        photobook.startNewCalendar()
    }

    /// Einstieg „Projekt bearbeiten“ (Kontextmenü): Arbeitsbereich Fotobuch mit dem Projekt, seinen gespeicherten
    /// Ordnern und Einstellungen.
    public func editPhotobookProject(_ group: String) {
        switchWorkspace(.photobook)
        photobook.openProject(group)
    }

    /// Ist die aktuelle Ansicht ein Sitzungsordner (oder leer)? Dann hat eine erkannte Karte Vorrang als Importquelle.
    var isViewingSessionFolder: Bool {
        guard let s = session, let f = folder else { return folder == nil }
        let rootPath = s.root.standardizedFileURL.path
        let curPath = f.standardizedFileURL.path
        return curPath == rootPath || curPath.hasPrefix(rootPath + "/")
    }

    /// Vorgaben für den Import aus dem aktuellen Zustand der Ansicht.
    var importContext: ImportModel.Context {
        ImportModel.Context(
            initialSource: folder,
            preloadedPhotos: photos.isEmpty ? nil : photos,
            initialSelection: selection.selection,
            preferOnlySelection: selection.selection.count > 1,
            activeSession: session,
            initialCardRatings: cardRatings,
            preferCard: isViewingSessionFolder
        )
    }

    func makeImporter() -> ImportModel {
        let model = ImportModel()
        model.activity = activity
        model.toasts = toasts
        model.onFinished = { [weak self] result in
            self?.handleImportFinished(result)
            self?.importer.reload()
        }
        return model
    }

    /// Nach einem Import: Importstatus der Fotos neu lesen und in der Statuszeile melden.
    func handleImportFinished(_ result: PhotoSortImportResult) {
        refreshImported()
        status = result.stopped
            ? L("Import abgebrochen: \(result.copied.count) von \(result.plan.toCopy) kopiert")
            : L("\(result.copied.count) Aufnahmen importiert")
    }

    /// Beim Öffnen des Arbeitsbereichs Import: ohne laufenden Import und ohne bisherige Quelle den Kontext
    /// der Ansicht übernehmen, Karten im Hintergrund suchen und planen. Sonst bleibt der Stand erhalten.
    public func prepareImportWorkspace() async {
        let m = importer
        guard !m.running, m.source == nil else { return }
        m.reset(context: importContext)
        await m.begin()
    }

    /// Tab: Seitenleiste und Inspektor gemeinsam ein-/ausblenden. Ist eine von beiden sichtbar, werden
    /// beide ausgeblendet; sonst werden beide eingeblendet.
    public func toggleBothSidebars() {
        let hide = showSidebar || showInspector
        showSidebar = !hide
        showInspector = !hide
    }

    /// ⌘E: Auswahl (sonst das fokussierte Foto) an Landscape Post übergeben.
    public func openSelectionInLandscapePost() {
        var urls = selection.targets
        if urls.isEmpty, let focus = selection.focus { urls = [focus] }
        guard !urls.isEmpty else {
            status = L("Zuerst ein Foto auswählen, dann an Landscape Post übergeben")
            return
        }
        guard hasLandscapePost else {
            fail(L("Landscape Post ist auf diesem Mac nicht installiert."))
            return
        }
        LandscapePostLauncher.open(landscapePostURLs(for: urls)) { [weak self] msg in self?.status = msg }
    }

    /// Meldet einen Fehler in der Statuszeile und als Meldung, die bis zum Schließen stehen bleibt.
    func fail(_ message: String) {
        status = message
        toasts.showError(message)
    }

    /// „Must Have“ eines Fotobuchs ausgeben.
    func exportPhotobook(group: String) {
        guard let col = collectionStore.collections(inGroup: group).first(where: { $0.tier == .mustHave }) else { return }
        exportPhotobook(collection: col)
    }

    /// Eine Sammlung als Fotobuch ausgeben. Fehlt ein Laufwerk, entstünde ein unvollständiges Buch.
    func exportPhotobook(collection col: VirtualCollection) {
        guard offline.requireVolumes(for: col.urls, L("Ausgeben braucht die Originale.")) else { return }
        Task {
            let urls = await Task.detached(priority: .userInitiated) { col.existingURLs }.value
            guard !urls.isEmpty else {
                fail(L("Die Fotos sind nicht erreichbar. Ist das Laufwerk angeschlossen?"))
                return
            }
            curation.exportPhotobook(title: col.name, urls: urls)
        }
    }

    /// Startbild „Womit anfangen?“: im Arbeitsbereich Sichten ist nichts geöffnet.
    var isStartScreen: Bool { workspace == .library && activeSource == nil && folder == nil }

    /// Meldet eine Aktion in der Statuszeile und als Toast; mit `undoable` mit „Rückgängig“-Knopf.
    func announce(_ message: String, undoable: Bool = false) {
        status = message
        toasts.show(
            message,
            actionTitle: undoable ? L("Rückgängig") : nil,
            action: undoable ? { [weak self] in self?.undo() } : nil
        )
    }
}
