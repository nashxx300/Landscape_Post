import Foundation

/// Fortschritt einer laufenden Datei- oder Ordnerkopie (Dateien & Bytes).
public struct FileTransferProgress: Sendable {
    public let completedFiles: Int
    public let totalFiles: Int
    public let copiedBytes: Int64
    public let totalBytes: Int64
    public let currentFile: String

    public init(completedFiles: Int, totalFiles: Int, copiedBytes: Int64, totalBytes: Int64, currentFile: String) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.copiedBytes = copiedBytes
        self.totalBytes = totalBytes
        self.currentFile = currentFile
    }
}

/// Datei- und Ordner-Operationen für das Sortieren von Fotos und Ordnern.
/// Begleitdateien (`NAME.xmp`, `NAME.EXT.xmp`, `CaptureOne/Settings*/*.cos`) wandern immer mit.
public enum PhotoFileOperations {

    /// Ging nichts, ist es ein Fehler. Ging ein Teil, muss der Aufrufer die verschobenen Fotos erfahren (Sammlungen,
    /// Rückgängig, Ansicht); der Rest wird nur gemeldet.
    static func finishPartly(_ prefix: String, _ errors: [String], anyDone: Bool) throws {
        guard !errors.isEmpty else { return }
        let text = prefix + errors.joined(separator: "; ")
        guard anyDone else { throw PhotoSortError.message(text) }
        StorageProblems.report(text, important: true)
    }

    // MARK: - Fotos

    /// Benennt eine Aufnahme samt Begleitdateien im selben Ordner um.
    /// Enthält `newName` keine Dateiendung, bleibt die bisherige Endung erhalten.
    @discardableResult
    public static func renamePhoto(_ url: URL, to newName: String, session: inout Session?) throws -> URL {
        let fm = FileManager.default
        let src = url.standardizedFileURL
        let dir = src.deletingLastPathComponent()
        let ext = src.pathExtension

        var clean = NameTemplate.safe(newName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !clean.isEmpty else {
            throw PhotoSortError.message(L("Neuer Dateiname darf nicht leer sein"))
        }
        if !ext.isEmpty && !clean.lowercased().hasSuffix("." + ext.lowercased()) {
            clean += "." + ext
        }

        let target = dir.appendingPathComponent(clean).standardizedFileURL
        guard target.path != src.path else { return src }
        if fm.fileExists(atPath: target.path) {
            throw PhotoSortError.message(L("Eine Datei mit dem Namen „\(clean)“ existiert bereits"))
        }

        let comps = Session.companions(of: src)
        try fm.moveItem(at: src, to: target)
        for c in comps {
            do { try transferCompanion(c, of: src, to: target, copy: false) } catch {
                        StorageProblems.report(L("Begleitdatei \(c.lastPathComponent) (Sterne, Einstellungen) blieb zurück: \(error.localizedDescription)"))
                    }
        }

        if var s = session {
            s.remap([src: target])
            try? s.save()
            session = s
        }
        return target
    }

    /// Kopiert Aufnahmen samt Begleitdateien parallel in einen Zielordner (überschreibt nichts).
    @discardableResult
    public static func copyPhotos(
        _ files: [URL],
        to folder: URL,
        workers: Int = 4,
        progress: (@Sendable (FileTransferProgress) -> Void)? = nil,
        shouldStop: (@Sendable () -> Bool)? = nil
    ) throws -> [URL: URL] {
        let fm = FileManager.default
        let dstDir = folder.standardizedFileURL
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let standardized = files.map(\.standardizedFileURL)
        let companionsMap = Session.companionsByFile(for: standardized)

        struct PhotoJob: Sendable {
            let src: URL
            let dst: URL
            let companions: [URL]
            let size: Int64
        }

        var used = Set<String>()
        var jobs: [PhotoJob] = []
        jobs.reserveCapacity(standardized.count)
        var totalBytes: Int64 = 0

        for src in standardized {
            var dst = Session.unique(dstDir.appendingPathComponent(src.lastPathComponent)).standardizedFileURL
            // Ohne Groß-/Kleinschreibung vergleichen: APFS behandelt „IMG_1.JPG“ und „img_1.jpg“ als dieselbe Datei.
            if used.contains(dst.path.lowercased()) {
                let ext = src.pathExtension
                let base = src.deletingPathExtension().lastPathComponent
                var k = 2
                repeat {
                    let name = ext.isEmpty ? "\(base)_\(k)" : "\(base)_\(k).\(ext)"
                    dst = dstDir.appendingPathComponent(name).standardizedFileURL
                    k += 1
                } while used.contains(dst.path.lowercased()) || fm.fileExists(atPath: dst.path)
            }
            used.insert(dst.path.lowercased())
            let sz = Int64((try? src.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            totalBytes += sz
            jobs.append(PhotoJob(src: src, dst: dst, companions: companionsMap[src] ?? [], size: sz))
        }

        if jobs.isEmpty { return [:] }

        let lock = NSLock()
        var copied: [URL: URL] = [:]
        var errors: [String] = []
        var completed = 0
        var copiedBytes: Int64 = 0
        var cancelled = false

        let workerCount = min(max(workers, 1), jobs.count)
        let queue = DispatchQueue(label: "PhotoSort.copyPhotos", qos: .userInitiated, attributes: .concurrent)
        let sem = DispatchSemaphore(value: workerCount)
        let group = DispatchGroup()

        for job in jobs {
            if shouldStop?() == true {
                lock.lock()
                cancelled = true
                lock.unlock()
                break
            }
            sem.wait()
            if shouldStop?() == true {
                sem.signal()
                lock.lock()
                cancelled = true
                lock.unlock()
                break
            }
            group.enter()
            queue.async {
                defer {
                    sem.signal()
                    group.leave()
                }
                if shouldStop?() == true {
                    lock.lock()
                    cancelled = true
                    lock.unlock()
                    return
                }
                let localFM = FileManager()
                do {
                    try localFM.copyItem(at: job.src, to: job.dst)
                    for c in job.companions {
                        do { try transferCompanion(c, of: job.src, to: job.dst, copy: true, fm: localFM) } catch {
                        StorageProblems.report(L("Begleitdatei \(c.lastPathComponent) (Sterne, Einstellungen) blieb zurück: \(error.localizedDescription)"))
                    }
                    }
                    lock.lock()
                    copied[job.src] = job.dst
                    completed += 1
                    copiedBytes += job.size
                    let snap = FileTransferProgress(
                        completedFiles: completed,
                        totalFiles: jobs.count,
                        copiedBytes: copiedBytes,
                        totalBytes: totalBytes,
                        currentFile: job.src.lastPathComponent
                    )
                    lock.unlock()
                    progress?(snap)
                } catch {
                    lock.lock()
                    errors.append("\(job.src.lastPathComponent): \(error.localizedDescription)")
                    completed += 1
                    let snap = FileTransferProgress(
                        completedFiles: completed,
                        totalFiles: jobs.count,
                        copiedBytes: copiedBytes,
                        totalBytes: totalBytes,
                        currentFile: job.src.lastPathComponent
                    )
                    lock.unlock()
                    progress?(snap)
                }
            }
        }
        group.wait()

        if cancelled {
            throw CancellationError()
        }
        if !errors.isEmpty {
            throw PhotoSortError.message(L("Nicht kopiert: ") + errors.joined(separator: "; "))
        }
        return copied
    }

    /// Verschiebt Aufnahmen samt Begleitdateien in einen Zielordner.
    /// Ist eine Session aktiv, werden Alben und Papierkorb-Herkunft nachgeführt.
    @discardableResult
    public static func movePhotos(_ files: [URL], to folder: URL, session: inout Session?) throws -> [URL: URL] {
        if var s = session {
            let moved = try s.move(files, to: folder)
            session = s
            return moved
        }
        let fm = FileManager.default
        let dstDir = folder.standardizedFileURL
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        var moved: [URL: URL] = [:]
        var errors: [String] = []

        for raw in files {
            let src = raw.standardizedFileURL
            guard src.deletingLastPathComponent().path != dstDir.path else { continue }
            let dst = Session.unique(dstDir.appendingPathComponent(src.lastPathComponent)).standardizedFileURL
            do {
                let comps = Session.companions(of: src)
                try fm.moveItem(at: src, to: dst)
                for c in comps {
                    do { try transferCompanion(c, of: src, to: dst, copy: false) } catch {
                        StorageProblems.report(L("Begleitdatei \(c.lastPathComponent) (Sterne, Einstellungen) blieb zurück: \(error.localizedDescription)"))
                    }
                }
                moved[src] = dst
            } catch {
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            }
        }
        try finishPartly(L("Nicht verschoben: "), errors, anyDone: !moved.isEmpty)
        return moved
    }

    /// Legt Aufnahmen in den Sitzungs-Papierkorb (falls Session aktiv und nicht bereits dort)
    /// oder in den macOS-Papierkorb. Begleitdateien wandern mit.
    @discardableResult
    public static func trashPhotos(
        _ files: [URL],
        session: inout Session?,
        preferSessionTrash: Bool = true
    ) throws -> [URL: URL] {
        if preferSessionTrash, var s = session {
            let trashPath = s.url(.trash).standardizedFileURL.path
            let notInTrash = files.filter { !$0.standardizedFileURL.path.hasPrefix(trashPath + "/") }
            if !notInTrash.isEmpty {
                let moved = try s.moveToTrash(notInTrash)
                session = s
                return moved
            }
        }

        let fm = FileManager.default
        var trashed: [URL: URL] = [:]
        var errors: [String] = []
        for raw in files {
            let src = raw.standardizedFileURL
            do {
                let comps = Session.companions(of: src)
                var outURL: NSURL?
                try fm.trashItem(at: src, resultingItemURL: &outURL)
                for c in comps {
                    try? fm.trashItem(at: c, resultingItemURL: nil)
                }
                trashed[src] = (outURL as URL?) ?? src
            } catch {
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            }
        }
        try finishPartly(L("Nicht gelöscht: "), errors, anyDone: !trashed.isEmpty)
        return trashed
    }

    // MARK: - Ordner

    /// Gibt den Schutzgrund zurück, falls ein Ordner nicht verändert werden darf, sonst `nil`.
    /// Bei `forRename: true` darf auch der geöffnete Sitzungs-Stammordner umbenannt werden.
    public static func protectionReason(_ folder: URL, session: Session?, forRename: Bool = false) -> String? {
        let std = folder.standardizedFileURL
        let path = std.path
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let protectedPaths: Set<String> = [
            "/", "/Users", "/Volumes", "/Applications", "/System", "/Library", home,
        ]
        if protectedPaths.contains(path) {
            return L("Systemordner ist geschützt")
        }
        // Direktes Volume unter /Volumes/<Name>
        if std.deletingLastPathComponent().path == "/Volumes" {
            return L("Laufwerk-Wurzelordner ist geschützt")
        }

        if let s = session {
            if std == s.root.standardizedFileURL {
                return forRename ? nil : L("Aktuell geöffnete Sitzung")
            }
            for role in SessionFolderRole.allCases {
                if std == s.baseURL(role).standardizedFileURL || std == s.url(role).standardizedFileURL {
                    return L("Aktiver Sitzungsordner (\(role.title))")
                }
            }
        }
        return nil
    }

    /// Prüft, ob ein Ordner geschützt ist (Systemwurzeln, Laufwerke oder Sitzungs-Stammordner).
    public static func isProtectedFolder(_ folder: URL, session: Session?) -> Bool {
        protectionReason(folder, session: session, forRename: false) != nil
    }

    /// Benennt einen Ordner um und aktualisiert Session-Favoriten und Alben-Verweise.
    @discardableResult
    public static func renameFolder(_ folder: URL, to newName: String, session: inout Session?) throws -> URL {
        let src = folder.standardizedFileURL
        if let reason = protectionReason(src, session: session, forRename: true) {
            throw PhotoSortError.message(L("Dieser Ordner kann nicht umbenannt werden (\(reason))"))
        }
        let clean = NameTemplate.safe(newName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !clean.isEmpty else {
            throw PhotoSortError.message(L("Neuer Ordnername darf nicht leer sein"))
        }
        let target = src.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: true).standardizedFileURL
        guard target.path != src.path else { return src }
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            throw PhotoSortError.message(L("Ein Ordner mit dem Namen „\(clean)“ existiert bereits"))
        }
        let wasSessionRoot = session?.root.standardizedFileURL == src
        try fm.moveItem(at: src, to: target)
        if wasSessionRoot {
            if let reopened = try? Session.open(target) {
                session = reopened
            }
        } else {
            updateSessionFolderReferences(from: src, to: target, session: &session)
        }
        return target
    }

    /// Kopiert einen Ordner samt Inhalt parallel in einen Zielordner (oder dupliziert ihn mit `_2` im selben Elternordner).
    @discardableResult
    public static func copyFolder(
        _ folder: URL,
        to destinationParent: URL,
        workers: Int = 4,
        progress: (@Sendable (FileTransferProgress) -> Void)? = nil,
        shouldStop: (@Sendable () -> Bool)? = nil
    ) throws -> URL {
        let src = folder.standardizedFileURL
        let dstParent = destinationParent.standardizedFileURL
        if dstParent.path == src.path || dstParent.path.hasPrefix(src.path + "/") {
            throw PhotoSortError.message(L("Ein Ordner kann nicht in sich selbst kopiert werden"))
        }
        let fm = FileManager.default
        try fm.createDirectory(at: dstParent, withIntermediateDirectories: true)
        let target = Session.unique(dstParent.appendingPathComponent(src.lastPathComponent, isDirectory: true)).standardizedFileURL
        do {
            try copyFolderContents(from: src, to: target, workers: workers, progress: progress, shouldStop: shouldStop)
        } catch let error as CancellationError {
            // Kein halber Ordner, der wie eine vollständige Kopie aussieht. `target` wurde eben erst neu angelegt.
            try? fm.removeItem(at: target)
            throw error
        }
        return target
    }

    /// Verschiebt einen Ordner in einen Zielordner und aktualisiert Session-Favoriten und Alben-Verweise.
    @discardableResult
    public static func moveFolder(_ folder: URL, to destinationParent: URL, session: inout Session?) throws -> URL {
        let src = folder.standardizedFileURL
        guard !isProtectedFolder(src, session: session) else {
            throw PhotoSortError.message(L("Dieser Ordner ist geschützt und kann nicht verschoben werden"))
        }
        let target = try moveFolderFiles(src, to: destinationParent)
        if target != src {
            updateSessionFolderReferences(from: src, to: target, session: &session)
        }
        return target
    }

    /// Verschiebt die Dateien eines Ordners (ohne Session-Referenzen anzufassen, damit Aufrufe im Hintergrund laufen können).
    /// Auf demselben Volume wird atomar verschoben; über Volumegrenzen (z. B. NAS → SSD) wird parallel kopiert und danach gelöscht.
    @discardableResult
    public static func moveFolderFiles(
        _ folder: URL,
        to destinationParent: URL,
        workers: Int = 4,
        progress: (@Sendable (FileTransferProgress) -> Void)? = nil,
        shouldStop: (@Sendable () -> Bool)? = nil
    ) throws -> URL {
        let src = folder.standardizedFileURL
        let dstParent = destinationParent.standardizedFileURL
        if dstParent.path == src.path || dstParent.path.hasPrefix(src.path + "/") {
            throw PhotoSortError.message(L("Ein Ordner kann nicht in sich selbst verschoben werden"))
        }
        if dstParent.path == src.deletingLastPathComponent().path {
            return src
        }
        let fm = FileManager.default
        try fm.createDirectory(at: dstParent, withIntermediateDirectories: true)
        let target = Session.unique(dstParent.appendingPathComponent(src.lastPathComponent, isDirectory: true)).standardizedFileURL
        if sameVolume(src, dstParent) {
            try fm.moveItem(at: src, to: target)
        } else {
            do {
                try copyFolderContents(from: src, to: target, workers: workers, progress: progress, shouldStop: shouldStop)
            } catch {
                // Original ist noch vollständig; die unfertige Kopie wieder entfernen.
                try? fm.removeItem(at: target)
                throw error
            }
            // Erst hier, nach einer vollständigen und fehlerfreien Kopie, wird das Original gelöscht.
            try fm.removeItem(at: src)
        }
        return target
    }

    /// Aktualisiert Session-Favoriten und Alben-Verweise nach dem Verschieben eines Ordners.
    public static func applyMovedFolderReferences(from oldFolder: URL, to newFolder: URL, session: inout Session?) {
        updateSessionFolderReferences(from: oldFolder.standardizedFileURL, to: newFolder.standardizedFileURL, session: &session)
    }

    private static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let va = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let vb = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let va, let vb else { return false }
        return va == vb
    }

    private static func copyFolderContents(
        from src: URL,
        to target: URL,
        workers: Int,
        progress: (@Sendable (FileTransferProgress) -> Void)?,
        shouldStop: (@Sendable () -> Bool)?
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: true)

        let resolvedSrc = src.resolvingSymlinksInPath().standardizedFileURL

        struct FileJob: Sendable {
            let src: URL
            let dst: URL
            let size: Int64
        }

        var fileJobs: [FileJob] = []
        var totalBytes: Int64 = 0

        // Nicht lesbare Unterordner müssen ein Fehler sein: Beim Verschieben wird das Original danach gelöscht.
        var listingError: Error?
        guard let enumerator = fm.enumerator(
            at: resolvedSrc,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.producesRelativePathURLs],
            errorHandler: { _, error in
                listingError = error
                return false
            }
        ) else {
            throw PhotoSortError.message(L("Ordner „\(src.lastPathComponent)“ ist nicht lesbar"))
        }
        for case let item as URL in enumerator {
            if shouldStop?() == true {
                throw CancellationError()
            }
            let dstItem = target.appendingPathComponent(item.relativePath)
            let vals = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if vals.isSymbolicLink == true {
                let linkDest = try fm.destinationOfSymbolicLink(atPath: item.path)
                try fm.createSymbolicLink(atPath: dstItem.path, withDestinationPath: linkDest)
            } else if vals.isDirectory == true {
                try fm.createDirectory(at: dstItem, withIntermediateDirectories: true)
            } else {
                let sz = Int64(vals.fileSize ?? 0)
                totalBytes += sz
                fileJobs.append(FileJob(src: item.absoluteURL, dst: dstItem, size: sz))
            }
        }
        if let listingError {
            throw PhotoSortError.message(L("Ordner nicht vollständig lesbar: \(listingError.localizedDescription)"))
        }

        if fileJobs.isEmpty {
            progress?(FileTransferProgress(completedFiles: 0, totalFiles: 0, copiedBytes: 0, totalBytes: 0, currentFile: ""))
            return
        }

        let lock = NSLock()
        var errors: [String] = []
        var completed = 0
        var copiedBytes: Int64 = 0
        var cancelled = false

        let workerCount = min(max(workers, 1), fileJobs.count)
        let queue = DispatchQueue(label: "PhotoSort.copyFolder", qos: .userInitiated, attributes: .concurrent)
        let sem = DispatchSemaphore(value: workerCount)
        let group = DispatchGroup()

        for job in fileJobs {
            if shouldStop?() == true {
                lock.lock()
                cancelled = true
                lock.unlock()
                break
            }
            sem.wait()
            if shouldStop?() == true {
                sem.signal()
                lock.lock()
                cancelled = true
                lock.unlock()
                break
            }
            group.enter()
            queue.async {
                defer {
                    sem.signal()
                    group.leave()
                }
                if shouldStop?() == true {
                    lock.lock()
                    cancelled = true
                    lock.unlock()
                    return
                }
                let localFM = FileManager()
                do {
                    try localFM.copyItem(at: job.src, to: job.dst)
                    lock.lock()
                    completed += 1
                    copiedBytes += job.size
                    let snap = FileTransferProgress(
                        completedFiles: completed,
                        totalFiles: fileJobs.count,
                        copiedBytes: copiedBytes,
                        totalBytes: totalBytes,
                        currentFile: job.src.lastPathComponent
                    )
                    lock.unlock()
                    progress?(snap)
                } catch {
                    lock.lock()
                    errors.append("\(job.src.lastPathComponent): \(error.localizedDescription)")
                    completed += 1
                    let snap = FileTransferProgress(
                        completedFiles: completed,
                        totalFiles: fileJobs.count,
                        copiedBytes: copiedBytes,
                        totalBytes: totalBytes,
                        currentFile: job.src.lastPathComponent
                    )
                    lock.unlock()
                    progress?(snap)
                }
            }
        }
        group.wait()

        if cancelled {
            throw CancellationError()
        }
        if !errors.isEmpty {
            throw PhotoSortError.message(L("Nicht kopiert: ") + errors.joined(separator: "; "))
        }
    }

    /// Legt einen Ordner in den macOS-Papierkorb und entfernt ihn ggf. aus den Sitzungsfavoriten.
    public static func trashFolder(_ folder: URL, session: inout Session?) throws {
        let src = folder.standardizedFileURL
        guard !isProtectedFolder(src, session: session) else {
            throw PhotoSortError.message(L("Dieser Ordner ist geschützt und kann nicht gelöscht werden"))
        }
        try FileManager.default.trashItem(at: src, resultingItemURL: nil)
        if var s = session {
            let stored = s.store(src)
            let updated = s.manifest.favorites.filter { fav in
                !(fav == stored || s.resolve(fav).standardizedFileURL.path.hasPrefix(src.path + "/"))
            }
            if updated.count != s.manifest.favorites.count {
                s.manifest.favorites = updated
                try? s.save()
            }
            session = s
        }
    }

    /// Zählt enthaltene Dateien in einem Ordner (für Sicherheitsabfrage beim Löschen).
    public static func itemCount(in folder: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var count = 0
        for case let u as URL in enumerator {
            if (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                count += 1
            }
        }
        return count
    }

    // MARK: - Hilfsfunktionen

    private static func transferCompanion(_ c: URL, of src: URL, to dst: URL, copy: Bool, fm: FileManager = .default) throws {
        let srcDir = src.deletingLastPathComponent()
        let dstDir = dst.deletingLastPathComponent()
        let srcBase = src.deletingPathExtension().lastPathComponent
        let dstBase = dst.deletingPathExtension().lastPathComponent
        var target: URL

        if c.deletingLastPathComponent().resolvingSymlinksInPath() == srcDir.resolvingSymlinksInPath() {
            let n = c.lastPathComponent
            target = dstDir.appendingPathComponent(
                n.hasPrefix(src.lastPathComponent)
                    ? dst.lastPathComponent + n.dropFirst(src.lastPathComponent.count)
                    : dstBase + n.dropFirst(srcBase.count)
            )
        } else {
            let rel = c.pathComponents.suffix(3).joined(separator: "/")
            let renamed = rel.replacingOccurrences(of: src.lastPathComponent, with: dst.lastPathComponent)
            target = dstDir.appendingPathComponent(renamed)
        }

        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        target = Session.unique(target)
        if copy {
            try fm.copyItem(at: c, to: target)
        } else {
            try fm.moveItem(at: c, to: target)
        }
    }

    private static func updateSessionFolderReferences(from oldFolder: URL, to newFolder: URL, session: inout Session?) {
        guard var s = session else { return }
        let oldPath = oldFolder.standardizedFileURL.path
        let newPath = newFolder.standardizedFileURL.path

        func rewrite(_ stored: String) -> String {
            let resolved = s.resolve(stored).standardizedFileURL.path
            if resolved == oldPath {
                return s.store(newFolder)
            }
            if resolved.hasPrefix(oldPath + "/") {
                let suffix = String(resolved.dropFirst(oldPath.count + 1))
                return s.store(URL(fileURLWithPath: newPath).appendingPathComponent(suffix))
            }
            return stored
        }

        s.manifest.favorites = s.manifest.favorites.map(rewrite)
        for i in s.manifest.albums.indices {
            s.manifest.albums[i].files = s.manifest.albums[i].files.map(rewrite)
        }
        try? s.save()
        session = s
    }
}
