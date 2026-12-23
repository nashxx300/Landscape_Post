import Foundation
import PhotoSortCore

/// Dateisystem-Zugriff für neue Ordner. Läuft immer abseits des Hauptthreads; Tests setzen eine Attrappe ein.
protocol FolderSystem: Sendable {
    func exists(at url: URL) -> Bool
    func createFolder(at url: URL) throws
}

struct FileManagerFolderSystem: FolderSystem {
    func exists(at url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    func createFolder(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

/// Seitenleisten-Aktionen: Ordner anlegen/umbenennen, Alben anlegen/umbenennen. Dateiarbeit im Hintergrund,
/// Fehler als Toast, Umbenennen mit Undo.
extension FileActionService {
    /// Lesbarer Text für Statusleiste und Toasts; ein Abbruch ist kein Fehler.
    nonisolated static func message(for error: Error) -> String {
        error is CancellationError ? L("Vorgang abgebrochen") : error.localizedDescription
    }

    /// Legt unter `parent` einen neuen Ordner an (`baseName`, bei Bedarf „… 2“, „… 3“). Liefert die URL oder `nil`
    /// bei einem Fehler (dann erscheint ein Toast). Prüfung und `createDirectory` laufen nicht auf dem Hauptthread.
    func createFolder(in parent: URL, baseName: String) async -> URL? {
        let system = folderSystem
        let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var n = 1
                var name = baseName
                var target = parent.appendingPathComponent(name, isDirectory: true)
                while system.exists(at: target) {
                    n += 1
                    name = "\(baseName) \(n)"
                    target = parent.appendingPathComponent(name, isDirectory: true)
                }
                try system.createFolder(at: target)
                return .success(target.standardizedFileURL)
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let url):
            browser.status = L("Ordner „\(url.lastPathComponent)“ erstellt")
            return url
        case .failure(let error):
            browser.fail(L("Ordner konnte nicht angelegt werden: \(Self.message(for: error))"))
            return nil
        }
    }

    /// Benennt einen Ordner im Hintergrund um und zieht Sitzung, Sammlungen und Tabs nach (Undo: „Ordner umbenennen“).
    /// Liefert die neue URL oder `nil` bei einem Fehler (Toast).
    func renameFolder(_ folder: URL, to newName: String) async -> URL? {
        let r = await Self.offMain(session: browser.session) { s in
            try PhotoFileOperations.renameFolder(folder, to: newName, session: &s)
        }
        switch r {
        case .success(let (renamed, s)):
            if let s {
                RecentSessionsStore.record(s.root)
                browser.session = s
            }
            handleFolderRenamedOrMoved(oldURL: folder, newURL: renamed,
                                       message: L("Ordner umbenannt in „\(renamed.lastPathComponent)“"))
            return renamed
        case .failure(let error):
            browser.fail(Self.message(for: error))
            return nil
        }
    }

    /// Legt ein Album der Sitzung an (Manifest wird im Hintergrund gespeichert). Liefert die Album-ID.
    func createAlbum(named name: String) async -> UUID? {
        let r = await Self.offMain(session: browser.session) { s -> UUID in
            guard s != nil else { throw PhotoSortError.message(L("Keine Sitzung geöffnet")) }
            return try s!.addAlbum(name).id
        }
        switch r {
        case .success(let (id, s)):
            if let s { browser.session = s }
            return id
        case .failure(let error):
            browser.fail(Self.message(for: error))
            return nil
        }
    }

    /// Benennt ein (intelligentes) Album um; Undo/Redo über den UndoManager des Fensters.
    func renameAlbum(id: UUID, from old: String, to new: String) async -> Bool {
        let ok = await applyAlbumName(id: id, name: new)
        if ok {
            registerAlbumRenameUndo(id: id, from: old, to: new)
            browser.announce(L("Album umbenannt in „\(new)“"), undoable: true)
        }
        return ok
    }

    private func applyAlbumName(id: UUID, name: String) async -> Bool {
        let r = await Self.offMain(session: browser.session) { s in
            guard s != nil else { throw PhotoSortError.message(L("Keine Sitzung geöffnet")) }
            try s!.renameAlbum(id, to: name)
        }
        switch r {
        case .success(let (_, s)):
            if let s { browser.session = s }
            return true
        case .failure(let error):
            browser.fail(Self.message(for: error))
            return false
        }
    }

    private func registerAlbumRenameUndo(id: UUID, from old: String, to new: String) {
        browser.registerUndo(L("Album umbenennen")) { model in
            // Gegenstück synchron registrieren (Redo), die Arbeit läuft danach im Hintergrund.
            model.files.registerAlbumRenameUndo(id: id, from: new, to: old)
            let prefix = model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")
            Task { @MainActor in
                if await model.files.applyAlbumName(id: id, name: old) {
                    model.status = L("\(prefix): Album „\(old)“")
                }
            }
        }
    }
}
