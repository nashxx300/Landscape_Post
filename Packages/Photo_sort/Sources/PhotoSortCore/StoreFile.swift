import Foundation

/// Liest und schreibt die eigenen Speicherdateien (Sammlungen, Entwicklungen, Protokolle …) so, dass eine beschädigte
/// Datei nie stillschweigend durch eine leere ersetzt wird: Sie wird vorher als „NAME.defekt-DATUM.EXT“ gesichert.
/// Gelingt auch das nicht (Datei nicht lesbar), verweigert `write` das Überschreiben.
public enum StoreFile {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var blocked = Set<String>()

    /// `nil`, wenn es die Datei nicht gibt oder sie nicht lesbar ist.
    public static func load<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) -> T? {
        let path = url.standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            setBlocked(path, false)
            return nil
        }
        do {
            let value = try decoder.decode(type, from: Data(contentsOf: url))
            setBlocked(path, false)
            return value
        } catch {
            keepCopy(of: url, path: path)
            return nil
        }
    }

    public static func write(_ data: Data, to url: URL) throws {
        let path = url.standardizedFileURL.path
        if lock.withLock({ blocked.contains(path) }), FileManager.default.fileExists(atPath: path) {
            throw PhotoSortError.message(L("\(url.lastPathComponent) ist nicht lesbar und wird deshalb nicht überschrieben"))
        }
        try data.write(to: url, options: .atomic)
    }

    /// Speichert und meldet einen Fehlschlag, statt ihn zu verschlucken.
    public static func saveReporting(_ what: String, _ save: () throws -> Void) {
        do { try save() } catch {
            StorageProblems.report(L("\(what) nicht gespeichert: \(error.localizedDescription)"))
        }
    }

    /// Der Name richtet sich nach dem Änderungsdatum: Mehrfaches Laden derselben Datei ergibt nur eine Sicherung.
    static func backupURL(for url: URL) -> URL {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? Date()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return url.deletingPathExtension().appendingPathExtension("defekt-\(f.string(from: date))")
            .appendingPathExtension(url.pathExtension)
    }

    private static func keepCopy(of url: URL, path: String) {
        let backup = backupURL(for: url)
        let fm = FileManager.default
        if fm.fileExists(atPath: backup.path) {
            setBlocked(path, false)
            return
        }
        do {
            try fm.copyItem(at: url, to: backup)
            setBlocked(path, false)
            StorageProblems.report(
                L("\(url.lastPathComponent) ist beschädigt und konnte nicht geladen werden. Die Datei wurde als „\(backup.lastPathComponent)“ im selben Ordner gesichert."),
                important: true)
        } catch {
            let isNew = lock.withLock { blocked.insert(path).inserted }
            if isNew {
                StorageProblems.report(
                    L("\(url.lastPathComponent) ist nicht lesbar. Änderungen daran werden nicht gespeichert, damit nichts verloren geht."),
                    important: true)
            }
        }
    }

    private static func setBlocked(_ path: String, _ value: Bool) {
        lock.withLock { if value { blocked.insert(path) } else { blocked.remove(path) } }
    }
}

/// Probleme beim Laden, Speichern und Verschieben, die der Kern nicht selbst anzeigen kann. Die Oberfläche holt sie mit
/// `drain()` ab, beim Start und nach jeder `didChange`-Meldung.
public enum StorageProblems {
    public struct Problem: Equatable, Sendable {
        public let message: String
        /// Als Dialog zeigen, nicht nur als kurze Meldung.
        public let important: Bool
    }

    public static let didChange = Notification.Name("PhotoSort.storageProblems")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: [Problem] = []

    public static func report(_ message: String, important: Bool = false) {
        let p = Problem(message: message, important: important)
        let added = lock.withLock {
            guard !pending.contains(p) else { return false }
            pending.append(p)
            return true
        }
        if added { NotificationCenter.default.post(name: didChange, object: nil) }
    }

    public static func drain() -> [Problem] {
        lock.withLock { defer { pending = [] }; return pending }
    }
}
