import AppKit
import Foundation
import Observation
import PhotoSortCore

/// Datei-Aktionen: Verschieben, Kopieren, Papierkorb, Umbenennen, Drag & Drop, Ordner-Änderungen – mit Undo.
/// Alle Dateizugriffe laufen im Hintergrund (Fotos liegen teils auf NAS/SMB).
@Observable @MainActor
public final class FileActionService {
    @ObservationIgnored unowned let browser: BrowserModel
    /// Dateisystem-Zugriff für neue Ordner (in Tests durch eine Attrappe ersetzbar).
    @ObservationIgnored var folderSystem: any FolderSystem = FileManagerFolderSystem()

    init(browser: BrowserModel) {
        self.browser = browser
    }

    /// Ergebnis einer Verschiebung für Undo/Redo: `origin → current` (wo das Foto herkam / wo es jetzt liegt).
    /// `ready` wartet auf eine noch laufende Hintergrundarbeit (Redo-Einträge werden synchron registriert).
    final class MoveRecord {
        var map: [URL: URL]
        var ready: Task<Void, Never>?
        init(map: [URL: URL]) { self.map = map }
    }

    /// Führt Dateiarbeit mit einer Kopie der Sitzung im Hintergrund aus.
    nonisolated static func offMain<T: Sendable>(
        session: Session?,
        _ work: @escaping @Sendable (inout Session?) throws -> T
    ) async -> Result<(T, Session?), Error> {
        await Task.detached(priority: .userInitiated) {
            var s = session
            do {
                let r = try work(&s)
                return .success((r, s))
            } catch {
                return .failure(error)
            }
        }.value
    }

    // MARK: - Panels

    public func copyPhotosWithPanel(_ targets: [URL]) {
        guard let dst = askFolder(prompt: L("Hierher kopieren"), count: targets.count) else { return }
        Task { await movePhotos(targets, to: dst, copy: true) }
    }

    public func movePhotosWithPanel(_ targets: [URL]) {
        guard let dst = askFolder(prompt: L("Hierher verschieben"), count: targets.count) else { return }
        Task { await movePhotos(targets, to: dst, copy: false) }
    }

    private func askFolder(prompt: String, count: Int) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = prompt
        p.message = L("Zielordner für \(count) Foto(s) wählen")
        if let f = browser.folder { p.directoryURL = f }
        guard p.runModal() == .OK, let dst = p.url else { return nil }
        return dst
    }

    // MARK: - Verschieben / Kopieren / Papierkorb

    public func movePhotos(_ targets: [URL], to destination: URL, copy: Bool) async {
        let session = browser.session
        if copy {
            let r = await copyWithActivity(L("\(BrowserModel.fotos(targets.count)) kopieren")) { p, s in
                try PhotoFileOperations.copyPhotos(targets, to: destination, progress: p, shouldStop: s)
            }
            switch r {
            case .success(let copied):
                browser.announce(L("\(copied.count) Foto(s) nach „\(destination.lastPathComponent)“ kopiert"))
            case .failure(let error):
                if error is CancellationError {
                    browser.status = L("Kopieren abgebrochen. Bereits kopierte Fotos bleiben in „\(destination.lastPathComponent)“.")
                } else {
                    browser.fail(error.localizedDescription)
                }
            }
            return
        }
        let r = await Self.offMain(session: session) { s in try PhotoFileOperations.movePhotos(targets, to: destination, session: &s) }
        switch r {
        case .success(let (moved, s)):
            if let s { browser.session = s }
            if !moved.isEmpty {
                var store = browser.collectionStore
                store.remapFiles(moved)
                browser.saveCollections(store)
                registerMoveUndo(MoveRecord(map: moved), name: L("\(BrowserModel.fotos(moved.count)) verschieben"))
                browser.announce(L("\(moved.count) Foto(s) nach „\(destination.lastPathComponent)“ verschoben"), undoable: true)
                browser.removePhotosFromCurrentView(Set(moved.keys))
            }
        case .failure(let error):
            browser.fail(error.localizedDescription)
        }
    }

    public func trashPhotos(_ targets: [URL], preferSessionTrash: Bool) async {
        let session = browser.session
        let r = await Self.offMain(session: session) { s in
            try PhotoFileOperations.trashPhotos(targets, session: &s, preferSessionTrash: preferSessionTrash)
        }
        switch r {
        case .success(let (trashed, s)):
            if let s { browser.session = s }
            if preferSessionTrash && browser.session != nil && !trashed.isEmpty {
                registerMoveUndo(MoveRecord(map: trashed), name: L("\(BrowserModel.fotos(trashed.count)) in den Sitzungs-Papierkorb legen"))
                browser.announce(L("\(trashed.count) Foto(s) in den Sitzungs-Papierkorb verschoben"), undoable: true)
            } else {
                browser.announce(L("\(trashed.count) Foto(s) in den macOS-Papierkorb gelegt"))
            }
            browser.removePhotosFromCurrentView(Set(trashed.keys))
        case .failure(let error):
            browser.fail(error.localizedDescription)
        }
    }

    public func restoreFromSessionTrash(_ targets: [URL]) async {
        guard let session = browser.session else { return }
        let r = await Self.offMain(session: session) { s in
            var local = s!
            let restored = try local.restore(targets)
            s = local
            return restored
        }
        switch r {
        case .success(let (restored, s)):
            if let s { browser.session = s }
            browser.status = L("\(restored.count) Foto(s) wiederhergestellt")
            browser.removePhotosFromCurrentView(Set(restored.keys))
        case .failure(let error):
            browser.fail(error.localizedDescription)
        }
    }

    /// Registriert Undo für eine Verschiebung; Undo schiebt zurück und registriert (synchron) das Redo.
    func registerMoveUndo(_ record: MoveRecord, name: String) {
        browser.registerUndo(name) { model in
            let redo = MoveRecord(map: [:])
            model.files.registerMoveUndo(redo, name: name)
            let prefix = model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")
            let previous = record.ready
            redo.ready = Task { @MainActor in
                await previous?.value
                redo.map = await model.files.revertMoves(record.map, prefix: prefix)
            }
        }
    }

    /// Schiebt jedes Foto (`current`) zurück in den Ordner seines Ursprungs. Gibt `current → neuer Ort` zurück.
    private func revertMoves(_ map: [URL: URL], prefix: String) async -> [URL: URL] {
        let session = browser.session
        let r = await Self.offMain(session: session) { s in
            var out: [URL: URL] = [:]
            var restored = 0
            for (origin, current) in map where FileManager.default.fileExists(atPath: current.path) {
                let res = try PhotoFileOperations.movePhotos([current], to: origin.deletingLastPathComponent(), session: &s)
                for (k, v) in res { out[k] = v }
                restored += 1
            }
            return (out, restored)
        }
        switch r {
        case .success(let ((out, restored), s)):
            if let s { browser.session = s }
            browser.status = L("\(prefix): \(restored) Foto(s) zurückverschoben")
            if let src = browser.activeSource { browser.loadSource(src) }
            return out
        case .failure(let error):
            browser.fail(L("\(prefix) fehlgeschlagen: \(error.localizedDescription)"))
            return [:]
        }
    }

    // MARK: - Umbenennen

    public func performRenamePhoto() async {
        guard let target = browser.renamePhotoTarget else { return }
        let input = browser.renamePhotoInput
        let r = await Self.offMain(session: browser.session) { s in
            try PhotoFileOperations.renamePhoto(target, to: input, session: &s)
        }
        switch r {
        case .success(let (renamed, s)):
            if let s { browser.session = s }
            var store = browser.collectionStore
            store.remapFiles([target: renamed])
            browser.saveCollections(store)
            registerRenameUndo(MoveRecord(map: [target: renamed]))
            browser.announce(L("Umbenannt in „\(renamed.lastPathComponent)“"), undoable: true)
            if let src = browser.activeSource { browser.loadSource(src) }
        case .failure(let error):
            browser.fail(error.localizedDescription)
        }
    }

    func registerRenameUndo(_ record: MoveRecord) {
        browser.registerUndo(L("Foto umbenennen")) { model in
            let redo = MoveRecord(map: [:])
            model.files.registerRenameUndo(redo)
            let prefix = model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")
            let previous = record.ready
            redo.ready = Task { @MainActor in
                await previous?.value
                guard let (oldURL, newURL) = record.map.first else { return }
                guard FileManager.default.fileExists(atPath: newURL.path) else { return }
                let r = await Self.offMain(session: model.session) { s in
                    try PhotoFileOperations.renamePhoto(newURL, to: oldURL.lastPathComponent, session: &s)
                }
                switch r {
                case .success(let (restored, s)):
                    if let s { model.session = s }
                    redo.map = [newURL: restored]
                    model.status = L("\(prefix): zurückbenannt in „\(oldURL.lastPathComponent)“")
                    if let src = model.activeSource { model.loadSource(src) }
                case .failure(let error):
                    model.fail(L("\(prefix) fehlgeschlagen: \(error.localizedDescription)"))
                }
            }
        }
    }

    // MARK: - Drag & Drop

    public func handleDrop(urls: [URL], onto targetFolder: URL, copy: Bool) {
        Task {
            let split = await Task.detached(priority: .userInitiated) { () -> ([URL], [URL]) in
                let fm = FileManager.default
                var folders: [URL] = []
                var files: [URL] = []
                for u in urls {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                        folders.append(u.standardizedFileURL)
                    } else {
                        files.append(u.standardizedFileURL)
                    }
                }
                return (folders, files)
            }.value
            let folders = split.0
            var files = split.1

            // Wenn ein einzelnes Foto aus der Mehrfachauswahl gezogen wurde, alle ausgewählten Fotos mitnehmen!
            let sel = browser.selection.selection
            if files.count == 1, sel.count > 1,
               sel.contains(where: { $0.standardizedFileURL == files[0] }) {
                files = browser.selection.targets
            }
            if !files.isEmpty {
                await movePhotos(files, to: targetFolder, copy: copy)
            }
            for dir in folders {
                if copy {
                    let r = await copyWithActivity(L("Ordner „\(dir.lastPathComponent)“ kopieren")) { p, s in
                        try PhotoFileOperations.copyFolder(dir, to: targetFolder, progress: p, shouldStop: s)
                    }
                    switch r {
                    case .success(let copied):
                        browser.status = L("Ordner „\(copied.lastPathComponent)“ nach „\(targetFolder.lastPathComponent)“ kopiert")
                    case .failure(let error):
                        browser.fail(Self.message(for: error))
                    }
                } else if case .failure(let error) = await moveFolderWithActivity(dir, to: targetFolder) {
                    browser.fail(Self.message(for: error))
                }
            }
        }
    }

    // MARK: - Ordner

    /// Ein Ordner wurde (von der Seitenleiste oder per Drop) umbenannt/verschoben: Sammlungen, Tabs, Quelle nachziehen.
    public func handleFolderRenamedOrMoved(oldURL: URL, newURL: URL, message: String) {
        var store = browser.collectionStore
        store.remapFolder(from: oldURL, to: newURL)
        browser.saveCollections(store)
        registerFolderUndo(MoveRecord(map: [oldURL: newURL]))
        for i in browser.tabs.indices {
            if let src = browser.tabs[i].source {
                browser.tabs[i].source = src.remappingFolder(from: oldURL, to: newURL)
            }
        }
        browser.remapSourceHistory(from: oldURL, to: newURL)
        if let src = browser.activeSource {
            let updated = src.remappingFolder(from: oldURL, to: newURL)
            if updated != src {
                browser.loadSource(updated)
            }
        }
        browser.status = message
    }

    func registerFolderUndo(_ record: MoveRecord) {
        let sameParent = record.map.first.map {
            $0.key.deletingLastPathComponent().standardizedFileURL == $0.value.deletingLastPathComponent().standardizedFileURL
        } ?? true
        browser.registerUndo(sameParent ? L("Ordner umbenennen") : L("Ordner verschieben")) { model in
            let redo = MoveRecord(map: [:])
            model.files.registerFolderUndo(redo)
            let prefix = model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")
            let previous = record.ready
            redo.ready = Task { @MainActor in
                await previous?.value
                guard let (oldURL, newURL) = record.map.first,
                      FileManager.default.fileExists(atPath: newURL.path) else { return }
                let same = oldURL.deletingLastPathComponent().standardizedFileURL == newURL.deletingLastPathComponent().standardizedFileURL
                let r = await Self.offMain(session: model.session) { s in
                    if same {
                        return try PhotoFileOperations.renameFolder(newURL, to: oldURL.lastPathComponent, session: &s)
                    }
                    return try PhotoFileOperations.moveFolder(newURL, to: oldURL.deletingLastPathComponent(), session: &s)
                }
                switch r {
                case .success(let (restored, s)):
                    if let s { model.session = s }
                    redo.map = [newURL: restored]
                    for i in model.tabs.indices {
                        if let src = model.tabs[i].source {
                            model.tabs[i].source = src.remappingFolder(from: newURL, to: restored)
                        }
                    }
                    model.remapSourceHistory(from: newURL, to: restored)
                    if let src = model.activeSource {
                        model.loadSource(src.remappingFolder(from: newURL, to: restored))
                    }
                    model.status = L("\(prefix): Ordner „\(oldURL.lastPathComponent)“ wiederhergestellt")
                case .failure(let error):
                    model.fail(L("\(prefix) fehlgeschlagen: \(error.localizedDescription)"))
                }
            }
        }
    }

    public func handleFolderTrashed(_ trashed: URL, fallbackParent: URL) {
        let std = trashed.standardizedFileURL
        for i in browser.tabs.indices {
            if let src = browser.tabs[i].source, src.contains(folder: std) {
                let remaining = src.folderURLs.filter { $0 != std }
                browser.tabs[i].source = LibrarySource.fromFolders(remaining) ?? .folder(fallbackParent)
            }
        }
        if let src = browser.activeSource, src.contains(folder: std) {
            let remaining = src.folderURLs.filter { $0 != std }
            browser.selectSource(LibrarySource.fromFolders(remaining) ?? .folder(fallbackParent))
        }
        browser.removeFromSourceHistory(folder: std)
        browser.status = L("Ordner „\(trashed.lastPathComponent)“ in den Papierkorb gelegt")
    }

    // MARK: - Sammlung exportieren

    public func exportCollection(_ col: VirtualCollection) {
        Task {
            let existing = await Task.detached(priority: .userInitiated) { col.existingURLs }.value
            guard !existing.isEmpty else {
                browser.status = L("Sammlung „\(col.name)“ enthält keine erreichbaren Dateien")
                return
            }
            let p = NSOpenPanel()
            p.canChooseDirectories = true
            p.canChooseFiles = false
            p.canCreateDirectories = true
            p.prompt = L("Hierher kopieren")
            p.message = L("Zielordner für Kopie aller \(existing.count) Bilder aus „\(col.name)“ wählen")
            guard p.runModal() == .OK, let dst = p.url else { return }
            let r = await copyWithActivity(L("Sammlung „\(col.name)“ kopieren")) { p, s in
                try PhotoFileOperations.copyPhotos(existing, to: dst, progress: p, shouldStop: s)
            }
            switch r {
            case .success(let copied):
                browser.status = L("\(copied.count) Foto(s) aus „\(col.name)“ nach „\(dst.lastPathComponent)“ kopiert")
            case .failure(let error):
                browser.fail(Self.message(for: error))
            }
        }
    }
}
