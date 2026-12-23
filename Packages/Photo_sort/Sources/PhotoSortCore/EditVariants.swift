import Foundation

/// Fremdes Bildprogramm für „Bearbeiten mit“. Es gibt sein Ergebnis nicht zurück: Photo_sort erkennt die
/// exportierte Datei am Namen des Originals (siehe `EditVariantStore.match`).
public enum ExternalEditor: String, Codable, CaseIterable, Identifiable, Sendable {
    case rawDeveloper = "dxo"
    case imageEditor = "luminar"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rawDeveloper: L("RAW-Entwickler")
        case .imageEditor: L("Bildeditor")
        }
    }

    /// App-Kennungen, neueste zuerst.
    public var bundleIdentifiers: [String] {
        switch self {
        case .rawDeveloper: (6...12).reversed().map { "com.dxo.PhotoLab\($0)" } + ["com.dxo.PhotoLab"]
        case .imageEditor: ["com.skylum.luminarneo", "com.skylum.LuminarNeo"]
        }
    }

    /// Anfang des App-Namens im Programme-Ordner (mit oder ohne Versionsnummer).
    public func matchesAppName(_ name: String) -> Bool {
        let n = name.lowercased().replacingOccurrences(of: " ", with: "")
        guard n.hasSuffix(".app") else { return false }
        switch self {
        case .rawDeveloper: return n.hasPrefix("dxophotolab")
        case .imageEditor: return n.hasPrefix("luminarneo")
        }
    }
}

/// Merkt sich bearbeitete Fassungen („Varianten“) zu Originalen und offene Bearbeitungen, deren Export noch erwartet wird.
/// Pfade absolut und standardisiert. Gespeichert in `edit_variants.json`.
public struct EditVariantStore: Codable, Equatable, Sendable {
    public struct Link: Codable, Equatable, Sendable {
        public var original: String
        public var editor: ExternalEditor
        public var added: Date
        public init(original: String, editor: ExternalEditor, added: Date) {
            self.original = original
            self.editor = editor
            self.added = added
        }
    }

    /// Eine an ein Programm übergebene Datei. Exporte bis `Self.pendingLifetime` danach werden noch erkannt.
    public struct Pending: Codable, Equatable, Sendable {
        public var original: String
        public var editor: ExternalEditor
        public var started: Date
        /// Ordner, in denen der Export gesucht wird (Output zuerst).
        public var folders: [String]
        public init(original: String, editor: ExternalEditor, started: Date, folders: [String]) {
            self.original = original
            self.editor = editor
            self.started = started
            self.folders = folders
        }
    }

    /// Variante → Original.
    public var links: [String: Link] = [:]
    public var pending: [Pending] = []

    public init() {}

    /// Drei Tage nach dem Öffnen gilt eine Bearbeitung als abgeschlossen.
    public static let pendingLifetime: TimeInterval = 3 * 24 * 3600
    /// Dateizeiten können etwas vor dem Klick liegen (Zeitstempel grob, Uhr eines NAS).
    static let clockSlack: TimeInterval = 5

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("edit_variants.json")
    }

    public static func load(from url: URL = defaultURL) -> EditVariantStore {
        // Muss zu `save` passen; sonst scheitert das Laden, sobald ein Datum gespeichert ist.
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return StoreFile.load(EditVariantStore.self, from: url, decoder: dec) ?? EditVariantStore()
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try StoreFile.write(enc.encode(self), to: url)
    }

    // MARK: Abfragen

    static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    public func original(of variant: URL) -> URL? {
        links[Self.key(variant)].map { URL(filePath: $0.original) }
    }

    public func link(of variant: URL) -> Link? { links[Self.key(variant)] }

    /// Varianten je Original, nach Zeitpunkt der Übernahme.
    public var variantsByOriginal: [URL: [URL]] {
        var out: [URL: [(URL, Date)]] = [:]
        for (v, l) in links { out[URL(filePath: l.original), default: []].append((URL(filePath: v), l.added)) }
        return out.mapValues { $0.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.path < $1.0.path }.map(\.0) }
    }

    public var hasPending: Bool { !pending.isEmpty }

    // MARK: Ändern

    /// Merkt eine Übergabe; eine ältere für dasselbe Original und Programm wird ersetzt.
    public mutating func begin(_ original: URL, editor: ExternalEditor, folders: [URL], at date: Date) {
        let key = Self.key(original)
        pending.removeAll { $0.original == key && $0.editor == editor }
        var seen = Set<String>()
        let dirs = folders.map(Self.key).filter { seen.insert($0).inserted }
        pending.append(Pending(original: key, editor: editor, started: date, folders: dirs))
    }

    /// Entfernt abgelaufene Übergaben.
    public mutating func expire(now: Date) {
        pending.removeAll { now.timeIntervalSince($0.started) > Self.pendingLifetime }
    }

    /// Vergisst Verknüpfungen, deren Variante oder Original fehlt. Gibt die Zahl der entfernten zurück.
    @discardableResult
    public mutating func prune(exists: (String) -> Bool) -> Int {
        let before = links.count
        links = links.filter { exists($0.key) && exists($0.value.original) }
        return before - links.count
    }

    /// Führt Verknüpfungen nach dem Umbenennen oder Verschieben einer Datei nach.
    public mutating func remap(from old: URL, to new: URL) {
        let o = Self.key(old), n = Self.key(new)
        if let l = links.removeValue(forKey: o) { links[n] = l }
        for (k, l) in links where l.original == o { links[k]?.original = n }
        for i in pending.indices where pending[i].original == o { pending[i].original = n }
    }

    /// Nimmt neu gefundene Exporte als Varianten auf und gibt sie zurück.
    public mutating func adopt(_ files: [FoundFile], at date: Date) -> [(variant: URL, link: Link)] {
        var out: [(URL, Link)] = []
        for f in files {
            let key = Self.key(f.url)
            guard links[key] == nil, let p = match(f) else { continue }
            // Export aus einer Variante: an das eigentliche Original hängen, Stapel bleiben einstufig.
            var root = p.original, hops = 0
            while let up = links[root]?.original, hops < 8 { root = up; hops += 1 }
            let l = Link(original: root, editor: p.editor, added: date)
            links[key] = l
            out.append((f.url, l))
        }
        return out
    }

    // MARK: Erkennen

    /// Eine Datei in einem beobachteten Ordner.
    public struct FoundFile: Equatable, Sendable {
        public var url: URL
        public var modified: Date
        public init(url: URL, modified: Date) {
            self.url = url
            self.modified = modified
        }
    }

    /// Die Übergabe, zu der eine Datei gehört: gleicher Name wie das Original (Zusatz nach Trennzeichen erlaubt, etwa
    /// „IMG_1234_Programm.jpg“ oder „IMG_1234-Bearbeitet.tif“), im beobachteten Ordner, nach der Übergabe geschrieben.
    /// Bei mehreren passenden die zuletzt begonnene.
    public func match(_ file: FoundFile) -> Pending? {
        let path = Self.key(file.url)
        let dir = Self.key(file.url.deletingLastPathComponent())
        let ext = file.url.pathExtension.lowercased()
        guard Self.variantExtensions.contains(ext) else { return nil }
        return pending
            .filter { p in
                p.original != path && p.folders.contains(dir)
                    && file.modified >= p.started.addingTimeInterval(-Self.clockSlack)
                    && Self.isNamedAfter(file.url, original: URL(filePath: p.original))
            }
            .max { $0.started < $1.started }
    }

    /// Dateiarten, die ein Export sein können (auch DNG).
    public static let variantExtensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "png", "heic", "dng"]

    static func isNamedAfter(_ file: URL, original: URL) -> Bool {
        let stem = original.deletingPathExtension().lastPathComponent.lowercased()
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        guard !stem.isEmpty, name.hasPrefix(stem) else { return false }
        guard let next = name.dropFirst(stem.count).first else { return true }
        return !(next.isLetter || next.isNumber)
    }

    /// Ordner, in denen nach dem Export gesucht wird: Output, der Ordner des Originals und dessen Programm-Unterordner.
    public static func watchFolders(for original: URL, output: URL) -> [URL] {
        let dir = original.deletingLastPathComponent()
        return [output, dir, dir.appending(path: "DxO", directoryHint: .isDirectory)]
    }

    /// Output-Ordner für ein Original außerhalb einer Sitzung: ein vorhandenes `Output` neben oder über dem Ordner
    /// (wie bei Fremd-Sitzungen), sonst `Output` im Ordner des Originals.
    public static func outputFolder(for original: URL, exists: (URL) -> Bool) -> URL {
        let dir = original.deletingLastPathComponent()
        let candidates = [dir.deletingLastPathComponent(), dir.deletingLastPathComponent().deletingLastPathComponent()]
            .map { $0.appending(path: "Output", directoryHint: .isDirectory) }
        return candidates.first(where: exists) ?? dir.appending(path: "Output", directoryHint: .isDirectory)
    }
}

/// Anordnung von Original und Varianten im Raster: Varianten folgen ihrem Original und sind zugeklappt verborgen.
public enum VariantStacks {
    /// - Parameters:
    ///   - visible: gefilterte, sortierte Liste
    ///   - originalOf: Variante → Original
    ///   - expanded: aufgeklappte Originale
    /// - Returns: neue Reihenfolge und je Original die Zahl der Fotos im Stapel (mit Original)
    public static func arrange(_ visible: [URL], originalOf: [URL: URL], expanded: Set<URL>) -> (order: [URL], counts: [URL: Int]) {
        let present = Set(visible)
        var children: [URL: [URL]] = [:]
        for u in visible {
            if let o = originalOf[u], o != u, present.contains(o) { children[o, default: []].append(u) }
        }
        guard !children.isEmpty else { return (visible, [:]) }
        var order: [URL] = []
        order.reserveCapacity(visible.count)
        for u in visible {
            if let o = originalOf[u], present.contains(o), o != u { continue }
            order.append(u)
            if expanded.contains(u) { order += children[u] ?? [] }
        }
        return (order, children.mapValues { $0.count + 1 })
    }
}
