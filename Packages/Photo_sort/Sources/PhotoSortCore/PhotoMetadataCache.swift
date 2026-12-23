import Foundation

/// Persistenter Zwischenspeicher für bereits gelesene Aufnahmedaten (EXIF) und Bewertungen.
///
/// Damit erscheinen Sammlungen – auch mit tausenden Fotos auf Netzlaufwerken – sofort mit Datum,
/// Sortierung und Sternen. Die Werte werden danach im Hintergrund wie gewohnt frisch gelesen
/// und hier aktualisiert (`photo_metadata_cache.plist`, binär).
public final class PhotoMetadataCache: @unchecked Sendable {
    public static let shared = PhotoMetadataCache()

    private struct Entry: Codable {
        var info: PhotoInfo
        var rating: Rating?
    }

    private let url: URL
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var loaded = false
    private var dirty = false
    private var saveScheduled = false
    private let saveQueue = DispatchQueue(label: "PhotoSort.PhotoMetadataCache.save", qos: .utility)

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("photo_metadata_cache.plist")
    }

    public init(url: URL = PhotoMetadataCache.defaultURL) {
        self.url = url
    }

    /// Lädt die Datei von der Platte (einmalig). Kann vorab im Hintergrund aufgerufen werden.
    public func preload() {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
    }

    private func loadIfNeededLocked() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: url),
           let decoded = try? PropertyListDecoder().decode([String: Entry].self, from: data) {
            entries = decoded
        }
    }

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Gecachte Aufnahmedaten und Bewertung für einen Dateipfad.
    public func lookup(path: String) -> (info: PhotoInfo, rating: Rating?)? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
        guard let e = entries[path] else { return nil }
        return (e.info, e.rating)
    }

    public func contains(path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeededLocked()
        return entries[path] != nil
    }

    /// Speichert frisch gelesene Aufnahmedaten (und optional Bewertungen).
    public func store(_ infos: [PhotoInfo], ratings: [URL: Rating] = [:]) {
        guard !infos.isEmpty else { return }
        lock.lock()
        loadIfNeededLocked()
        for info in infos {
            let k = Self.key(info.url)
            let r = ratings[info.url.standardizedFileURL] ?? ratings[info.url] ?? entries[k]?.rating
            entries[k] = Entry(info: info, rating: r)
        }
        dirty = true
        lock.unlock()
        scheduleSave()
    }

    /// Aktualisiert nur die Bewertung (z. B. nach Sterne-/Farbvergabe in der App).
    public func updateRating(_ rating: Rating, for fileURL: URL) {
        lock.lock()
        loadIfNeededLocked()
        let k = Self.key(fileURL)
        guard entries[k] != nil else { lock.unlock(); return }
        entries[k]?.rating = rating
        dirty = true
        lock.unlock()
        scheduleSave()
    }

    /// Entfernt Einträge (z. B. für gelöschte/verschobene Dateien).
    public func remove(_ urls: [URL]) {
        lock.lock()
        loadIfNeededLocked()
        for u in urls { entries[Self.key(u)] = nil }
        dirty = true
        lock.unlock()
        scheduleSave()
    }

    /// Bündelt viele Änderungen zu einem Schreibvorgang (alle ~3 Sekunden).
    private func scheduleSave() {
        lock.lock()
        guard !saveScheduled else { lock.unlock(); return }
        saveScheduled = true
        lock.unlock()
        saveQueue.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.saveNow()
        }
    }

    public func saveNow() {
        lock.lock()
        saveScheduled = false
        guard dirty else { lock.unlock(); return }
        let snapshot = entries
        dirty = false
        lock.unlock()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = PropertyListEncoder()
            enc.outputFormat = .binary
            try enc.encode(snapshot).write(to: url, options: .atomic)
        } catch {
            // Cache-Fehler sind unkritisch.
        }
    }
}
