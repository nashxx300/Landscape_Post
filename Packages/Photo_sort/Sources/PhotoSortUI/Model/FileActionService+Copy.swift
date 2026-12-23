import Foundation
import PhotoSortCore

extension FileActionService {

    /// Führt einen Kopiervorgang im Hintergrund aus. Fortschritt und Abbruch erscheinen in der Aktivitätsanzeige.
    /// Ohne diese Anzeige wirkt eine lange Kopie wie ein Hänger.
    func copyWithActivity<T: Sendable>(
        _ title: String,
        _ work: @escaping @Sendable (_ progress: @escaping @Sendable (FileTransferProgress) -> Void,
                                     _ shouldStop: @escaping @Sendable () -> Bool) throws -> T
    ) async -> Result<T, Error> {
        let flag = ImportStopFlag()
        let activity = browser.activity
        let id = activity.begin(title: title, progress: 0, cancel: { flag.set() })

        let shown = ShownProgress()

        let result = await Task.detached(priority: .userInitiated) { () -> Result<T, Error> in
            do {
                return .success(try work({ p in
                    // Nach Bytes, sonst nach Dateien. Bytes sind bei großen RAW-Dateien genauer.
                    let fraction = p.totalBytes > 0
                        ? Double(p.copiedBytes) / Double(p.totalBytes)
                        : Double(p.completedFiles) / Double(max(p.totalFiles, 1))
                    Task { @MainActor in
                        // Meldungen kommen aus mehreren Threads; eine verspätete darf die Anzeige nicht zurücksetzen.
                        guard p.completedFiles > shown.files else { return }
                        shown.files = p.completedFiles
                        let bytes = L("\(p.copiedBytes.formatted(.byteCount(style: .file))) von \(p.totalBytes.formatted(.byteCount(style: .file)))")
                        activity.update(id, title: L("\(title): \(p.completedFiles) von \(p.totalFiles) · \(bytes)"),
                                        progress: fraction)
                    }
                }, { flag.isSet }))
            } catch {
                return .failure(error)
            }
        }.value

        activity.finish(id)
        return result
    }

    /// Kopiert einen Ordner (oder dupliziert ihn im selben Elternordner) im Hintergrund.
    func copyFolderWithActivity(_ folder: URL, to parent: URL,
                                then: @escaping @MainActor (Result<URL, Error>) -> Void) {
        Task {
            let r = await copyWithActivity(L("Ordner „\(folder.lastPathComponent)“ kopieren")) { p, s in
                try PhotoFileOperations.copyFolder(folder, to: parent, progress: p, shouldStop: s)
            }
            then(r)
        }
    }

    /// Verschiebt einen Ordner im Hintergrund. Zwischen zwei Laufwerken ist das eine Kopie mit Fortschritt und Abbruch.
    func moveFolderWithActivity(_ folder: URL, to parent: URL) async -> Result<URL, Error> {
        if let reason = PhotoFileOperations.protectionReason(folder, session: browser.session) {
            return .failure(PhotoSortError.message(L("Dieser Ordner ist geschützt und kann nicht verschoben werden (\(reason))")))
        }
        let r = await copyWithActivity(L("Ordner „\(folder.lastPathComponent)“ verschieben")) { p, s in
            try PhotoFileOperations.moveFolderFiles(folder, to: parent, progress: p, shouldStop: s)
        }
        if case .success(let moved) = r, moved != folder.standardizedFileURL {
            // Erst jetzt den aktuellen Sitzungsstand ändern: Während der Kopie kann weitergearbeitet worden sein.
            var session = browser.session
            PhotoFileOperations.applyMovedFolderReferences(from: folder, to: moved, session: &session)
            if let session { browser.session = session }
            handleFolderRenamedOrMoved(
                oldURL: folder, newURL: moved,
                message: L("Ordner „\(folder.lastPathComponent)“ nach „\(parent.lastPathComponent)“ verschoben")
            )
        }
        return r
    }
}

@MainActor private final class ShownProgress {
    var files = 0
    nonisolated init() {}
}
