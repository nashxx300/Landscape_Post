import Foundation

/// Import-Protokoll: Welche Aufnahme wurde schon wohin kopiert?
/// Weil der Import umbenennt, reicht der Vergleich über Name und Größe im Ziel nicht. Schlüssel ist der
/// Originalname, die Aufnahmezeit und die Größe; ein Eintrag zählt nur, solange die Kopie noch existiert.
///
/// **Mehrere Macs:** Das Protokoll in Application Support kennt nur dieser Mac. Deshalb steht jeder Eintrag
/// zusätzlich im Zielordner (`roots`, Vorgabe: Primär- und Sekundärziel aus den Import-Einstellungen) in
/// `.photosort-importe.json`, mit Pfaden relativ zu diesem Ordner. Ein anderer Mac, der dieselbe Platte oder
/// dasselbe NAS sieht, liest es mit. Fehlt ein Eintrag ganz (Import mit einer älteren Version, Protokoll
/// gelöscht), sucht `target` im Zielordner nach einer Datei mit gleicher Größe und gleicher Aufnahmezeit.
public struct ImportLog: Sendable {
    public private(set) var entries: [String: String] = [:]
    /// Weitere Ziele je Schlüssel aus den gemeinsamen Protokollen, wenn das eigene schon einen Eintrag hat.
    private var alternates: [String: [String]] = [:]
    /// Index nach `Dateiname|Größe`, um Einträge trotz Zeitzonen-/Sommerzeitwechsel von `TimeZone.current` wiederzufinden.
    private var byNameAndSize: [String: [(t: Int, path: String)]] = [:]
    /// Neue Einträge je Zielordner, die `save` in dessen gemeinsames Protokoll schreibt (Schlüssel → relativer Pfad).
    private var sharedAdds: [URL: [String: String]] = [:]
    let url: URL
    /// Zielordner mit gemeinsamem Protokoll; in ihnen sucht `target` auch nach gleichen Aufnahmen.
    public let roots: [URL]

    public static let sharedFileName = ".photosort-importe.json"

    public static var defaultURL: URL {
        MetadataTemplate.supportDirectory.appendingPathComponent("Importe.json")
    }

    /// Zielordner aus den Import-Einstellungen (Primär- und, wenn eingeschaltet, Sekundärziel).
    public static func settingsRoots(_ s: IngestSettings = .load()) -> [URL] {
        var paths = [s.primary]
        if s.useSecondary { paths.append(s.secondary) }
        return paths.compactMap { $0 }.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// `roots`: Vorgabe sind die Zielordner aus den Import-Einstellungen, aber nur beim Protokoll der App
    /// (`defaultURL`); Tests mit eigenem Protokoll bekommen ohne Angabe keine.
    public init(url: URL = ImportLog.defaultURL, roots: [URL]? = nil) {
        self.url = url
        self.roots = roots ?? (url == Self.defaultURL ? Self.settingsRoots() : [])
        entries = StoreFile.load([String: String].self, from: url) ?? [:]
        for root in self.roots {
            for (k, rel) in Self.readShared(root) {
                let p = root.appendingPathComponent(rel).path
                if let own = entries[k] {
                    if own != p { alternates[k, default: []].append(p) }
                } else {
                    entries[k] = p
                }
            }
        }
        for (k, p) in entries { indexEntry(key: k, path: p) }
        for (k, ps) in alternates { for p in ps { indexEntry(key: k, path: p) } }
    }

    public static func key(_ info: PhotoInfo) -> String {
        let size = (try? info.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let t = Int(info.date?.timeIntervalSince1970 ?? 0)
        return "\(info.url.lastPathComponent)|\(t)|\(size)"
    }

    /// Ziel einer früheren Kopie, wenn es sie noch gibt.
    public func target(_ info: PhotoInfo) -> URL? {
        target(forKey: Self.key(info), source: info.url)
    }

    /// `source`: die Aufnahme selbst. Liegt sie schon in einem Zielordner, wird dort nicht nach Gleichen gesucht
    /// (sie würde sich selbst finden).
    public func target(forKey k: String, source: URL? = nil) -> URL? {
        let fm = FileManager.default
        for p in [entries[k]].compactMap({ $0 }) + (alternates[k] ?? []) where fm.fileExists(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        // EXIF-Datum ohne Zeitzone verschiebt sich bei Zeitzonen- oder Sommerzeitwechsel in 15-Min-Schritten (±26 h).
        guard let (ns, t) = Self.splitKey(k) else { return nil }
        for c in byNameAndSize[ns] ?? [] where Self.sameShot(c.t, t) && fm.fileExists(atPath: c.path) {
            return URL(fileURLWithPath: c.path)
        }
        // Nicht im Protokoll: im Zielordner nach gleicher Größe und Aufnahmezeit suchen (Name zählt nicht, der
        // Import benennt um).
        guard t != 0, !roots.isEmpty, let bar = ns.lastIndex(of: "|"), let size = Int(ns[ns.index(after: bar)...]), size > 0
        else { return nil }
        if let source, roots.contains(where: { Self.relative(source, to: $0) != nil }) { return nil }
        let ext = (String(ns[..<bar]) as NSString).pathExtension.lowercased()
        return LibraryIndex.shared.find(size: size, ext: ext, in: roots) { c in c.map { Self.sameShot($0, t) } ?? false }
    }

    static func sameShot(_ a: Int, _ b: Int) -> Bool {
        // Das gemeinsame Protokoll liegt auf der Platte: Unsinnige Zeiten dürfen nicht überlaufen.
        let (diff, overflow) = max(a, b).subtractingReportingOverflow(min(a, b))
        return !overflow && diff <= 26 * 3600 && diff % 900 == 0
    }

    public mutating func add(key: String, target: URL) {
        entries[key] = target.path
        indexEntry(key: key, path: target.path)
        for root in roots {
            if let rel = Self.relative(target, to: root) { sharedAdds[root, default: [:]][key] = rel; break }
        }
        LibraryIndex.shared.invalidate()
    }

    private mutating func indexEntry(key: String, path: String) {
        guard let (ns, t) = Self.splitKey(key) else { return }
        byNameAndSize[ns, default: []].append((t, path))
    }

    private static func splitKey(_ k: String) -> (nameSize: String, t: Int)? {
        guard let last = k.lastIndex(of: "|"),
              let prev = k[..<last].lastIndex(of: "|"),
              let t = Int(k[k.index(after: prev)..<last]) else { return nil }
        return ("\(k[..<prev])|\(k[k.index(after: last)...])", t)
    }

    /// Pfad von `url` relativ zu `root`, wenn er darin liegt (/tmp und /private/tmp gleichwertig).
    static func relative(_ url: URL, to root: URL) -> String? {
        for (u, r) in [(url.standardizedFileURL.path, root.standardizedFileURL.path),
                       (url.resolvingSymlinksInPath().path, root.resolvingSymlinksInPath().path)] {
            let prefix = r.hasSuffix("/") ? r : r + "/"
            if u.hasPrefix(prefix), u.count > prefix.count { return String(u.dropFirst(prefix.count)) }
        }
        return nil
    }

    static func readShared(_ root: URL) -> [String: String] {
        let all = StoreFile.load([String: String].self, from: root.appendingPathComponent(sharedFileName)) ?? [:]
        // Nur Pfade, die im Zielordner bleiben.
        return all.filter { !$0.value.hasPrefix("/") && !$0.value.split(separator: "/").contains("..") }
    }

    /// Schreibt das Protokoll dieses Macs und ergänzt die gemeinsamen in den Zielordnern. Diese werden vorher neu
    /// gelesen, damit Einträge eines anderen Macs erhalten bleiben. Ein nicht beschreibbarer Zielordner (NAS nur
    /// lesend) lässt den Import nicht scheitern.
    public func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        try StoreFile.write(enc.encode(entries), to: url)
        for (root, adds) in sharedAdds where !adds.isEmpty {
            var merged = Self.readShared(root)
            merged.merge(adds) { _, new in new }
            try? StoreFile.write(enc.encode(merged), to: root.appendingPathComponent(Self.sharedFileName))
        }
    }
}

/// Dateien der Zielordner nach Größe, für die Suche nach gleichen Aufnahmen. Einmal aufgebaut gilt der Index zwei
/// Minuten oder bis zum nächsten Import. Nur Bilder und Videos; Papierkörbe, versteckte Ordner und Vorschau-Ablagen
/// von Katalogen (`proxies`, `previews`, `thumbnails`, `Cache`, Ordner mit Endung wie `*.exfoto`) zählen nicht –
/// in einer gewachsenen Bibliothek sind das sonst Hunderttausende JPEGs.
final class LibraryIndex: @unchecked Sendable {
    static let shared = LibraryIndex()
    private let lock = NSLock()
    private var bySize: [String: (built: Date, files: [Int: [URL]])] = [:]
    /// Aufnahmezeit je Datei (Pfad|Größe); überlebt `invalidate`, eine Datei gleicher Größe ändert ihre Zeit nicht.
    private var times: [String: Int?] = [:]

    func invalidate() { lock.lock(); bySize = [:]; lock.unlock() }

    /// Erste Datei mit dieser Größe und Endung, deren Aufnahmezeit (Sekunden seit 1970) `matches` erfüllt.
    func find(size: Int, ext: String, in roots: [URL], matches: (Int?) -> Bool) -> URL? {
        for root in roots {
            for c in files(root)[size] ?? [] where c.pathExtension.lowercased() == ext && matches(time(c, size)) { return c }
        }
        return nil
    }

    private func time(_ url: URL, _ size: Int) -> Int? {
        let k = "\(url.path)|\(size)"
        lock.lock()
        if let t = times[k] { lock.unlock(); return t }
        lock.unlock()
        let t = PhotoInfo.read(url)?.date.map { Int($0.timeIntervalSince1970) }
        lock.lock(); times[k] = t; lock.unlock()
        return t
    }

    private func files(_ root: URL) -> [Int: [URL]] {
        let key = root.standardizedFileURL.path
        lock.lock()
        if let e = bySize[key], Date().timeIntervalSince(e.built) < 120 { lock.unlock(); return e.files }
        lock.unlock()
        var out: [Int: [URL]] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .isDirectoryKey]
        let skip: Set<String> = [SessionFolderRole.trash.defaultName, SessionFolderRole.trash.title,
                                 "proxies", "previews", "thumbnails", "cache", "caches"].reduce(into: []) { $0.insert($1.lowercased()) }
        if let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let u as URL in en {
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true {
                    if skip.contains(u.lastPathComponent.lowercased()) || !u.pathExtension.isEmpty { en.skipDescendants() }
                    continue
                }
                if v.isRegularFile == true, MediaTypes.allMediaExtensions.contains(u.pathExtension.lowercased()),
                   let s = v.fileSize, s > 0 { out[s, default: []].append(u) }
            }
        }
        lock.lock(); bySize[key] = (Date(), out); lock.unlock()
        return out
    }
}

/// Gespeicherte Einstellungen des Import-Blatts (Schnappschüsse): Ziel, Benennung, Filter
/// und Metadatenvorlage. Die Zähler gehören nicht dazu, sie laufen immer weiter.
public struct IngestPreset: Codable, Sendable {
    public var settings: IngestSettings
    public var metadata: MetadataTemplate

    public init(settings: IngestSettings, metadata: MetadataTemplate) {
        self.settings = settings
        self.metadata = metadata
        self.metadata.recents = [:]
    }

    public static var directory: URL {
        MetadataTemplate.supportDirectory.appendingPathComponent("Import-Vorgaben", isDirectory: true)
    }

    public static func names(in dir: URL = directory) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Datei einer Vorgabe; `nil`, wenn der Name aus dem Ordner herausführen würde.
    static func file(_ name: String, in dir: URL) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return dir.appendingPathComponent(name + ".json")
    }

    public static func load(_ name: String, in dir: URL = directory) -> IngestPreset? {
        guard let u = file(name, in: dir) else { return nil }
        return try? JSONDecoder().decode(IngestPreset.self, from: Data(contentsOf: u))
    }

    public func save(as name: String, in dir: URL = directory) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: dir.appendingPathComponent(NameTemplate.safe(name) + ".json"), options: .atomic)
    }

    public static func delete(_ name: String, in dir: URL = directory) {
        guard let u = file(name, in: dir) else { return }
        try? FileManager.default.trashItem(at: u, resultingItemURL: nil)
    }

    /// Übernimmt die Vorgabe, behält aber die aktuellen Zähler und die zuletzt benutzten Werte.
    public func apply(to s: inout IngestSettings, _ m: inout MetadataTemplate) {
        let (seqn, iseq, recents) = (s.seqn, s.iseq, m.recents)
        s = settings
        s.seqn = seqn
        s.iseq = iseq
        m = metadata
        m.recents = recents
    }
}
