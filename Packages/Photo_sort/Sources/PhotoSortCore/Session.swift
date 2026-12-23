import Foundation

/// Aufgabe eines Session-Ordners.
public enum SessionFolderRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case capture, selects, projects, output, videos, trash
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .capture: L("Aufnahmen")
        case .selects: L("Auswahl")
        case .projects: L("Varianten")
        case .output: L("Ausgabe")
        case .videos: L("Videos")
        case .trash: L("Papierkorb")
        }
    }

    /// Ordnername auf der Festplatte (damit vorhandene Sessions anderer Programme direkt passen).
    public var defaultName: String {
        switch self {
        case .capture: "Capture"
        case .selects: "Selects"
        case .projects: "Variants"
        case .output: "Output"
        case .videos: L("Videos")
        case .trash: "Trash"
        }
    }

    public var symbol: String {
        switch self {
        case .capture: "camera"
        case .selects: "star.square"
        case .projects: "square.stack.3d.up"
        case .output: "square.and.arrow.up"
        case .videos: "video"
        case .trash: "trash"
        }
    }
}

/// Virtuelle Sammlung: verweist nur auf Dateien, verschiebt nichts.
public struct SessionAlbum: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Pfade wie in `SessionManifest.folders` (relativ zur Session, außerhalb absolut).
    public var files: [String] = []
    public init(name: String, files: [String] = []) {
        self.name = name
        self.files = files
    }
}

/// Regel eines intelligenten Albums; alle gesetzten Bedingungen müssen zutreffen.
public struct SmartRule: Codable, Equatable, Sendable {
    public enum Rejected: String, Codable, CaseIterable, Sendable {
        case include, exclude, only
        public var title: String {
            switch self {
            case .include: L("mit Abgelehnten")
            case .exclude: L("ohne Abgelehnte")
            case .only: L("nur Abgelehnte")
            }
        }
    }
    public var minStars = 0
    public var label: String?
    public var rejected = Rejected.exclude
    public var nameContains = ""
    public var rawOnly = false
    public init() {}

    public func matches(_ url: URL, _ r: Rating) -> Bool {
        switch rejected {
        case .exclude where r.isRejected: return false
        case .only where !r.isRejected: return false
        default: break
        }
        if minStars > 0 && r.stars < minStars { return false }
        if let l = label, r.label != l { return false }
        if !nameContains.isEmpty && !url.lastPathComponent.localizedCaseInsensitiveContains(nameContains) { return false }
        if rawOnly && !MediaTypes.rawExtensions.contains(url.pathExtension.lowercased()) { return false }
        return true
    }
}

public struct SmartAlbum: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var rule: SmartRule
    public init(name: String, rule: SmartRule) {
        self.name = name
        self.rule = rule
    }
}

/// Benennung mit Platzhaltern (siehe `NameTemplate`).
public struct SessionNaming: Codable, Equatable, Sendable {
    /// Leer: Aufnahmen kommen direkt in den Capture-Ordner (das Datum steht im Session-Namen).
    public var importFolder = ""
    public var importName = "{original}"
    public var outputFolder = ""
    public var outputName = "{variante}"
    public init() {}

    enum CodingKeys: String, CodingKey { case importFolder, importName, outputFolder, outputName }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let folder = try c.decodeIfPresent(String.self, forKey: .importFolder) ?? ""
        // Frühere Vorgabe „{datum} {session}“ auf die neue umstellen.
        importFolder = folder == "{datum} {session}" ? "{datum}" : folder
        importName = try c.decodeIfPresent(String.self, forKey: .importName) ?? "{original}"
        outputFolder = try c.decodeIfPresent(String.self, forKey: .outputFolder) ?? ""
        outputName = try c.decodeIfPresent(String.self, forKey: .outputName) ?? "{variante}"
    }
}

/// Arbeitsstand eines Session-Fensters, damit beim nächsten Öffnen alles wieder so aussieht.
public struct SessionState: Codable, Equatable, Sendable {
    /// Gezeigte Quelle der Bibliothek: "folder:PFAD", "tree:PFAD" (mit Unterordnern), "album:ID",
    /// "smart:ID" oder "variants"; Pfade wie überall relativ zur Session.
    public var source: String?
    /// Offene Variante (Pfad des Pakets).
    public var variant: String?
    /// Station 0–4.
    public var station = 0
    public init() {}
}

/// Inhalt der Steuerdatei `NAME.lpsession`.
public struct SessionManifest: Codable, Equatable, Sendable {
    public var version = 1
    public var name: String
    public var created = Date()
    /// Ordner pro Aufgabe, relativ zur Session (außerhalb absolut).
    public var folders: [SessionFolderRole: String]
    public var favorites: [String] = []
    public var albums: [SessionAlbum] = []
    public var smartAlbums: [SmartAlbum] = []
    public var naming = SessionNaming()
    /// Datei im Papierkorb → Ordner, aus dem sie kam.
    public var trashOrigins: [String: String] = [:]
    public var state = SessionState()
    /// IPTC-Werte des letzten Imports; spätere Importe schlagen sie vor, der Export übernimmt sie.
    public var metadata: [MetaField: String] = [:]

    public init(name: String, folders: [SessionFolderRole: String]) {
        self.name = name
        self.folders = folders
    }

    enum CodingKeys: String, CodingKey { case version, name, created, folders, favorites, albums, smartAlbums, naming, trashOrigins, state, metadata }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decode(String.self, forKey: .name)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        let raw = try c.decode([String: String].self, forKey: .folders)
        folders = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in SessionFolderRole(rawValue: k).map { ($0, v) } })
        for r in SessionFolderRole.allCases where folders[r] == nil { folders[r] = r.defaultName }
        favorites = try c.decodeIfPresent([String].self, forKey: .favorites) ?? []
        albums = try c.decodeIfPresent([SessionAlbum].self, forKey: .albums) ?? []
        smartAlbums = try c.decodeIfPresent([SmartAlbum].self, forKey: .smartAlbums) ?? []
        naming = try c.decodeIfPresent(SessionNaming.self, forKey: .naming) ?? SessionNaming()
        trashOrigins = try c.decodeIfPresent([String: String].self, forKey: .trashOrigins) ?? [:]
        state = try c.decodeIfPresent(SessionState.self, forKey: .state) ?? SessionState()
        metadata = try c.decodeIfPresent([MetaField: String].self, forKey: .metadata) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(name, forKey: .name)
        try c.encode(created, forKey: .created)
        try c.encode(Dictionary(uniqueKeysWithValues: folders.map { ($0.rawValue, $1) }), forKey: .folders)
        try c.encode(favorites, forKey: .favorites)
        try c.encode(albums, forKey: .albums)
        try c.encode(smartAlbums, forKey: .smartAlbums)
        try c.encode(naming, forKey: .naming)
        try c.encode(trashOrigins, forKey: .trashOrigins)
        try c.encode(state, forKey: .state)
        if !metadata.isEmpty { try c.encode(metadata, forKey: .metadata) }
    }
}

/// Vorlage für neue Sessions: Ordnernamen, Alben (ohne Inhalt), intelligente Alben, Benennung.
public struct SessionTemplate: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var folderNames: [String: String] = [:]
    public var albumNames: [String] = []
    public var smartAlbums: [SmartAlbum] = []
    public var naming = SessionNaming()
    public var id: String { name }
    public init(name: String) { self.name = name }

    /// Eingebaute Vorlage mit dem Ampelsystem (Picks, Vielleicht, Abgelehnt).
    public static var standard: SessionTemplate {
        var t = SessionTemplate(name: L("Standard"))
        var picks = SmartRule(); picks.minStars = 4
        var green = SmartRule(); green.label = "Grün"
        var yellow = SmartRule(); yellow.label = "Gelb"
        var rej = SmartRule(); rej.rejected = .only
        t.smartAlbums = [SmartAlbum(name: "Picks 4+", rule: picks), SmartAlbum(name: L("Grün"), rule: green),
                         SmartAlbum(name: L("Gelb – vielleicht"), rule: yellow), SmartAlbum(name: L("Abgelehnt"), rule: rej)]
        return t
    }

    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/Session-Vorlagen", isDirectory: true)
    }

    /// Eingebaute und gesicherte Vorlagen.
    public static func all() -> [SessionTemplate] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let saved = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(SessionTemplate.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return [standard] + saved.filter { $0.name != standard.name }
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: Self.directory.appendingPathComponent(NameTemplate.safe(name) + ".json"), options: .atomic)
    }
}

/// Eine Session: ein Ordner mit Capture, Selects, Projects, Output, Trash und der Steuerdatei.
public struct Session: Equatable, Sendable {
    public static let fileExtension = "lpsession"
    public static let projectFileExtension = "landscape"
    public let root: URL
    public var manifest: SessionManifest

    public var name: String { manifest.name }
    public var manifestURL: URL { root.appendingPathComponent(manifest.name + "." + Self.fileExtension) }

    init(root: URL, manifest: SessionManifest) {
        self.root = root.standardizedFileURL
        self.manifest = manifest
    }

    // MARK: Anlegen, Öffnen, Sichern

    /// Legt `parent/NAME/` mit allen Ordnern an.
    public static func create(name: String, in parent: URL, template: SessionTemplate = .standard) throws -> Session {
        let clean = NameTemplate.safe(name)
        guard !clean.isEmpty else { throw PhotoSortError.message(L("Name der Sitzung fehlt")) }
        let root = parent.appendingPathComponent(clean, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: root.path),
           let items = try? fm.contentsOfDirectory(atPath: root.path), items.contains(where: { $0.hasSuffix("." + fileExtension) }) {
            throw PhotoSortError.message(L("In \(root.path) liegt schon eine Sitzung"))
        }
        var folders: [SessionFolderRole: String] = [:]
        for r in SessionFolderRole.allCases {
            let n = NameTemplate.safe(template.folderNames[r.rawValue] ?? r.defaultName)
            folders[r] = n.isEmpty ? r.defaultName : n
        }
        var m = SessionManifest(name: clean, folders: folders)
        m.albums = template.albumNames.map { SessionAlbum(name: $0) }
        m.smartAlbums = template.smartAlbums.map { SmartAlbum(name: $0.name, rule: $0.rule) }
        m.naming = template.naming
        let s = Session(root: root, manifest: m)
        for r in SessionFolderRole.allCases {
            try fm.createDirectory(at: s.url(r), withIntermediateDirectories: true)
        }
        try s.save()
        return s
    }

    /// Öffnet eine `.lpsession`-Datei oder einen Session-Ordner. Ein Ordner mit einer Fremd-Session
    /// (`*.cosessiondb`) ohne eigene Steuerdatei wird übernommen.
    public static func open(_ url: URL) throws -> Session {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { throw PhotoSortError.cannotLoad(url) }
        let file: URL
        if isDir.boolValue {
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            if let f = items.first(where: { $0.pathExtension == fileExtension }) {
                file = f
            } else if let c1 = ForeignSession.database(in: url) {
                return try adoptForeignSession(root: url, name: c1.deletingPathExtension().lastPathComponent)
            } else {
                throw PhotoSortError.message(L("\(url.lastPathComponent) ist keine Sitzung (keine .\(fileExtension)-Datei)"))
            }
        } else if url.pathExtension.lowercased() == ForeignSession.databaseExtension {
            // Fremde Datenbank gewählt: deren Ordner öffnen (übernimmt ihn beim ersten Mal).
            return try open(url.deletingLastPathComponent())
        } else {
            file = url
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var m = try dec.decode(SessionManifest.self, from: Data(contentsOf: file))
        // Wurde die Session im Finder umbenannt, gilt der Name der Steuerdatei.
        m.name = file.deletingPathExtension().lastPathComponent
        let s = Session(root: file.deletingLastPathComponent(), manifest: m)
        // Die Steuerdatei kann aus fremder Hand stammen: Beim Öffnen entsteht außerhalb der Sitzung nichts.
        for r in SessionFolderRole.allCases where !fm.fileExists(atPath: s.url(r).path) && s.contains(s.url(r)) {
            try? fm.createDirectory(at: s.url(r), withIntermediateDirectories: true)
        }
        return s
    }

    static func adoptForeignSession(root: URL, name: String) throws -> Session {
        let fm = FileManager.default
        var folders: [SessionFolderRole: String] = [:]
        for r in SessionFolderRole.allCases { folders[r] = r.defaultName }
        // Andere Programme lassen die Namen frei wählen; gängige Varianten erkennen.
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        if !names.contains("Capture"), let c = names.first(where: { $0.lowercased().hasPrefix("capture") && !$0.hasSuffix("db") }) {
            folders[.capture] = c
        }
        if !names.contains("Trash"), let t = names.first(where: { $0.lowercased().contains("trash") }) { folders[.trash] = t }
        var m = SessionManifest(name: name, folders: folders)
        m.smartAlbums = SessionTemplate.standard.smartAlbums
        var s = Session(root: root, manifest: m)
        for r in SessionFolderRole.allCases where !fm.fileExists(atPath: s.url(r).path) {
            try fm.createDirectory(at: s.url(r), withIntermediateDirectories: true)
        }
        // Alben aus der Datenbank; scheitert das, bleibt die Session trotzdem nutzbar.
        _ = try? s.mergeForeignAlbums(save: false)
        try s.save()
        return s
    }

    /// Übernimmt Alben und intelligente Alben aus der Fremd-Datenbank der Session. Gleichnamige Alben
    /// werden ersetzt (die fremde Datenbank gilt), andere bleiben. Rückgabe: übernommene Alben und nicht abbildbare
    /// intelligente Alben. Die Datenbank bleibt unverändert.
    @discardableResult
    public mutating func mergeForeignAlbums(save doSave: Bool = true) throws -> (albums: Int, smart: Int, skipped: [String]) {
        guard let db = ForeignSession.database(in: root) else {
            throw PhotoSortError.message(L("Keine fremde Datenbank in \(root.lastPathComponent)"))
        }
        let c = try ForeignSession.collections(db: db, root: root)
        for a in c.albums {
            let files = a.files.map { store($0) }
            if let i = manifest.albums.firstIndex(where: { $0.name == a.name }) {
                manifest.albums[i].files = files
            } else {
                manifest.albums.append(SessionAlbum(name: a.name, files: files))
            }
        }
        for a in c.smartAlbums {
            if let i = manifest.smartAlbums.firstIndex(where: { $0.name == a.name }) {
                manifest.smartAlbums[i].rule = a.rule
            } else {
                manifest.smartAlbums.append(a)
            }
        }
        if doSave { try save() }
        return (c.albums.count, c.smartAlbums.count, c.skipped)
    }

    /// Liegt neben der Session eine Fremd-Datenbank?
    public var hasForeignDatabase: Bool { ForeignSession.database(in: root) != nil }

    public func save() throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(manifest).write(to: manifestURL, options: .atomic)
    }

    /// Vorlage aus dieser Session (Alben ohne Inhalt).
    public func makeTemplate(name: String) -> SessionTemplate {
        var t = SessionTemplate(name: name)
        for r in SessionFolderRole.allCases {
            let p = manifest.folders[r] ?? r.defaultName
            // Nur die oberste Ebene übernehmen (Capture/2026-10-17 … → Capture).
            if !p.hasPrefix("/") { t.folderNames[r.rawValue] = String(p.split(separator: "/").first ?? Substring(r.defaultName)) }
        }
        t.albumNames = manifest.albums.map(\.name)
        t.smartAlbums = manifest.smartAlbums
        t.naming = manifest.naming
        return t
    }

    // MARK: Pfade

    public func resolve(_ path: String) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path).standardizedFileURL
            : root.appendingPathComponent(path).standardizedFileURL
    }

    /// Relativ, wenn innerhalb der Session, sonst absolut.
    public func store(_ url: URL) -> String {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        let r = root.resolvingSymlinksInPath().path
        if p == r { return "." }
        if p.hasPrefix(r + "/") { return String(p.dropFirst(r.count + 1)) }
        return url.standardizedFileURL.path
    }

    /// Liegt der Ort wirklich in der Sitzung (Verknüpfungen aufgelöst)? Er muss noch nicht existieren.
    func contains(_ url: URL) -> Bool {
        var dir = url.standardizedFileURL, rest: [String] = []
        while !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" {
            rest.append(dir.lastPathComponent)
            dir.deleteLastPathComponent()
        }
        let p = rest.reversed().reduce(dir.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.path
        let r = root.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r + "/")
    }

    public func url(_ role: SessionFolderRole) -> URL { resolve(manifest.folders[role] ?? role.defaultName) }

    /// Oberster Ordner einer Aufgabe; beim Capture-Ziel `Capture/2026-10-17 …` ist das `Capture`.
    public func baseURL(_ role: SessionFolderRole) -> URL {
        let p = manifest.folders[role] ?? role.defaultName
        if p.hasPrefix("/") { return resolve(p) }
        return resolve(p.split(separator: "/").first.map(String.init) ?? role.defaultName)
    }

    public var favoriteURLs: [URL] { manifest.favorites.map(resolve) }

    public mutating func setFolder(_ role: SessionFolderRole, _ url: URL) throws {
        manifest.folders[role] = store(url)
        try save()
    }

    public mutating func addFavorite(_ url: URL) throws {
        let s = store(url)
        guard !manifest.favorites.contains(s) else { return }
        manifest.favorites.append(s)
        try save()
    }

    public mutating func removeFavorite(_ url: URL) throws {
        let s = store(url)
        manifest.favorites.removeAll { $0 == s }
        try save()
    }

    /// Unterordner (eine Ebene, ohne Pakete und versteckte Ordner wie `CaptureOne`).
    public static func subfolders(of url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter {
            let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return v?.isDirectory == true && v?.isPackage != true && !ignoredFolders.contains($0.lastPathComponent)
        }
        .map { URL(fileURLWithPath: $0.path) }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static let ignoredFolders: Set<String> = ["CaptureOne", "Capture One", "Cache", "Settings"]

    /// Alle Bilder unterhalb eines Ordners (rekursiv).
    public static func imagesRecursive(in folder: URL) -> [URL] {
        var out = Library.imageFiles(in: folder)
        for sub in subfolders(of: folder) { out += imagesRecursive(in: sub) }
        return out
    }

    /// Ordner, deren Bilder zur Session gehören: Capture (rekursiv), Selects, Favoriten.
    /// Ausgabe, Projekte und Papierkorb zählen nicht mit.
    public var searchRoots: [URL] {
        var seen = Set<String>(), out: [URL] = []
        for u in [baseURL(.capture), url(.capture), url(.selects), url(.videos)] + favoriteURLs where seen.insert(u.path).inserted {
            out.append(u)
        }
        // Verschachtelte Wurzeln nur einmal durchsuchen.
        return out.filter { u in !out.contains { $0 != u && u.path.hasPrefix($0.path + "/") } }
    }

    public func allImages() -> [URL] {
        var seen = Set<String>()
        return searchRoots.flatMap(Self.imagesRecursive).filter { seen.insert($0.path).inserted }
    }

    // MARK: Projekte

    public func projectFiles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url(.projects), includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { $0.pathExtension == Session.projectFileExtension }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Namensvorschlag für eine neue Variante: Ort aus dem Capture-Unterordner (ohne Datum vorne)
    /// bzw. Session-Name, bei einem Einzelbild der Dateiname, dazu ein Zähler: „Drei Zinnen 1“, „Drei Zinnen 2“ …
    public func newVariantName(for files: [URL]) -> String {
        var base = name
        if files.count == 1, let f = files.first {
            // Einzelbild: nach der Aufnahme benennen („_DSC0938 1“).
            base = f.deletingPathExtension().lastPathComponent
        } else if let dir = files.first?.deletingLastPathComponent().standardizedFileURL,
           dir.path.hasPrefix(baseURL(.capture).path + "/") {
            // „2026-10-17 Drei Zinnen“ → „Drei Zinnen“; nur ein Datum → Session-Name.
            let folder = dir.lastPathComponent
            if let r = folder.range(of: #"^\d{4}-\d{2}-\d{2}[ _-]*"#, options: .regularExpression) {
                if r.upperBound < folder.endIndex { base = String(folder[r.upperBound...]) }
            } else {
                base = folder
            }
        }
        base = NameTemplate.safe(base)
        let taken = Set(projectFiles().map { $0.deletingPathExtension().lastPathComponent })
        var n = 1
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// Name für eine Kopie: „Drei Zinnen 1“ → nächste freie Nummer „Drei Zinnen 2“; ohne Zahl am Ende „NAME 2“.
    public func nextVariantName(after name: String) -> String {
        var base = name, n = 2
        if let r = name.range(of: #" \d+$"#, options: .regularExpression) {
            base = String(name[..<r.lowerBound])
            n = min(Int(name[r].dropFirst()) ?? 1, 1_000_000_000) + 1
        }
        let taken = Set(projectFiles().map { $0.deletingPathExtension().lastPathComponent })
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// Arbeitsstand in die Steuerdatei schreiben (nur wenn er sich geändert hat).
    public mutating func saveState(_ st: SessionState) throws {
        guard st != manifest.state else { return }
        manifest.state = st
        try save()
    }

    /// Freier Paketname im Projekte-Ordner.
    public func newProjectURL(name: String) -> URL {
        Self.unique(url(.projects).appendingPathComponent(NameTemplate.safe(name) + "." + Session.projectFileExtension))
    }

    /// Platzhalter-Werte für die Ausgabe.
    func outputValues(project: String, format: String, recipe: String, date: Date) -> NameTemplate.Values {
        var v = NameTemplate.Values(session: name, date: date)
        v.project = project
        v.format = format
        v.recipe = recipe
        v.original = project
        return v
    }

    /// Ziel eines Exports: `Output/{Unterordner}` nach der Benennung der Session (der Unterordner wird pro
    /// Durchgang gewählt). Leer = direkt in Output.
    public func outputDirectory(project: String, format: String = "", recipe: String = "", date: Date = Date()) -> URL {
        let v = outputValues(project: project, format: format, recipe: recipe, date: date)
        let sub = NameTemplate.render(manifest.naming.outputFolder, v)
        return sub.isEmpty ? url(.output) : url(.output).appendingPathComponent(sub, isDirectory: true)
    }

    /// Zielpfad `Output/{Unterordner}/{Rezept-Ordner}/{Name}.ext`; überschreibt nichts.
    public func outputURL(project: String, format: String, ext: String, recipe: String = "",
                          recipeFolder: String = "", date: Date = Date()) -> URL {
        let v = outputValues(project: project, format: format, recipe: recipe, date: date)
        var dir = outputDirectory(project: project, format: format, recipe: recipe, date: date)
        let sub = NameTemplate.render(recipeFolder, v)
        if !sub.isEmpty { dir = dir.appendingPathComponent(sub, isDirectory: true) }
        var n = NameTemplate.render(manifest.naming.outputName, v)
        if n.isEmpty { n = NameTemplate.safe(project) }
        return Self.unique(dir.appendingPathComponent(n + "." + ext))
    }

    /// Vorhandene Unterordner von Output (eine Ebene), neueste zuerst – zur Auswahl als Ziel.
    public func outputSubfolders() -> [String] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        let items = (try? fm.contentsOfDirectory(at: url(.output), includingPropertiesForKeys: keys,
                                                 options: [.skipsHiddenFiles])) ?? []
        return items.compactMap { u -> (String, Date)? in
            let r = try? u.resourceValues(forKeys: Set(keys))
            guard r?.isDirectory == true else { return nil }
            return (u.lastPathComponent, r?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Hängt `_2`, `_3` … an, bis der Name frei ist.
    public static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let c = dir.appendingPathComponent(ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)")
            if !fm.fileExists(atPath: c.path) { return c }
            i += 1
        }
    }

    /// „Papierkorb leeren“ räumt den ganzen Ordner aus. Er muss deshalb echt innerhalb der Sitzung liegen und darf
    /// keinen anderen Sitzungsordner enthalten (verstellte oder beschädigte Steuerdatei).
    func isSafeTrash(_ u: URL) -> Bool {
        let t = u.resolvingSymlinksInPath().path, r = root.resolvingSymlinksInPath().path
        guard t.hasPrefix(r + "/") else { return false }
        return !SessionFolderRole.allCases.contains { role in
            guard role != .trash else { return false }
            let o = url(role).resolvingSymlinksInPath().path
            return o == t || o.hasPrefix(t + "/")
        }
    }

    /// Legt eine Sitzung in den Papierkorb von macOS, wenn sie nur aus ihrem Gerüst besteht (Steuerdatei und leere eigene
    /// Ordner). Für einen abgebrochenen Import, der sie selbst angelegt hat. Liegt irgendetwas anderes darin, bleibt sie.
    @discardableResult
    public static func trashIfSkeleton(_ root: URL) -> Bool {
        let fm = FileManager.default
        guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
              let names = try? fm.contentsOfDirectory(atPath: root.path),
              names.contains(where: { $0.hasSuffix("." + fileExtension) }),
              let s = try? open(root),
              let top = try? fm.contentsOfDirectory(at: s.root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        else { return false }
        let own = Set(SessionFolderRole.allCases.map { s.baseURL($0).resolvingSymlinksInPath().path })
        func onlyEmptyFolders(_ dir: URL) -> Bool {
            guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return false }
            for case let u as URL in e where u.lastPathComponent != ".DS_Store" {
                guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return false }
            }
            return true
        }
        for u in top where u.lastPathComponent != ".DS_Store" && u.lastPathComponent != s.manifestURL.lastPathComponent {
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard v?.isSymbolicLink != true, v?.isDirectory == true, own.contains(u.resolvingSymlinksInPath().path),
                  onlyEmptyFolders(u) else { return false }
        }
        return (try? fm.trashItem(at: s.root, resultingItemURL: nil)) != nil
    }

    // MARK: Dateien verschieben

    /// Dateien, die zu einer Aufnahme gehören und mitwandern: XMP-Sidecar und Fremd-Einstellungen.
    public static func companions(of url: URL) -> [URL] {
        companionsByFile(for: [url])[url] ?? []
    }

    /// Schnelle Stapel-Suche nach Begleitdateien: liest jedes Quellverzeichnis und `CaptureOne/Settings*`
    /// nur einmal statt pro Datei (wichtig bei Netzlaufwerken / NAS).
    public static func companionsByFile(for urls: [URL]) -> [URL: [URL]] {
        let fm = FileManager.default
        var byDir: [URL: [URL]] = [:]
        for u in urls {
            byDir[u.deletingLastPathComponent(), default: []].append(u)
        }
        var result: [URL: [URL]] = [:]
        for (dir, group) in byDir {
            let dirEntries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            var xmpByName: [String: URL] = [:]
            for entry in dirEntries where entry.pathExtension.lowercased() == "xmp" {
                xmpByName[entry.lastPathComponent] = entry
            }

            var settingsFiles: [URL] = []
            let c1 = dir.appendingPathComponent("CaptureOne")
            for sub in (try? fm.contentsOfDirectory(at: c1, includingPropertiesForKeys: nil)) ?? []
            where sub.lastPathComponent.hasPrefix("Settings") {
                settingsFiles += (try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil)) ?? []
            }

            for u in group {
                var out: [URL] = []
                let sideName = Library.sidecarURL(for: u).lastPathComponent
                let extSideName = u.appendingPathExtension("xmp").lastPathComponent
                for name in [sideName, extSideName] {
                    if let hit = xmpByName[name] { out.append(hit) }
                }
                if !settingsFiles.isEmpty {
                    let prefix = u.lastPathComponent + "."
                    for f in settingsFiles where f.lastPathComponent.hasPrefix(prefix) {
                        out.append(f)
                    }
                }
                result[u] = out
            }
        }
        return result
    }

    /// Verschiebt Aufnahmen samt Begleitdateien; liefert alt → neu. Alben und Papierkorb-Herkunft werden
    /// nachgeführt. Gleichnamige Dateien im Ziel werden nicht überschrieben (`_2` …).
    @discardableResult
    public mutating func move(_ files: [URL], to folder: URL) throws -> [URL: URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var moved: [URL: URL] = [:]
        var errors: [String] = []
        for src in files {
            let src = src.standardizedFileURL
            guard src.deletingLastPathComponent().path != folder.standardizedFileURL.path else { continue }
            let dst = Self.unique(folder.appendingPathComponent(src.lastPathComponent))
            do {
                let comps = Self.companions(of: src)
                try fm.moveItem(at: src, to: dst)
                for c in comps {
                    do { try moveCompanion(c, of: src, to: dst) } catch {
                        StorageProblems.report(L("Begleitdatei \(c.lastPathComponent) (Sterne, Einstellungen) blieb zurück: \(error.localizedDescription)"))
                    }
                }
                moved[src] = dst
            } catch {
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            }
        }
        remap(moved)
        try save()
        try PhotoFileOperations.finishPartly(L("Nicht verschoben: "), errors, anyDone: !moved.isEmpty)
        return moved
    }

    private func moveCompanion(_ c: URL, of src: URL, to dst: URL) throws {
        let fm = FileManager.default
        let srcDir = src.deletingLastPathComponent(), dstDir = dst.deletingLastPathComponent()
        let srcBase = src.deletingPathExtension().lastPathComponent, dstBase = dst.deletingPathExtension().lastPathComponent
        var target: URL
        if c.deletingLastPathComponent().resolvingSymlinksInPath() == srcDir.resolvingSymlinksInPath() {
            // NAME.xmp oder NAME.EXT.xmp: Basisnamen übernehmen (falls umbenannt).
            let n = c.lastPathComponent
            target = dstDir.appendingPathComponent(n.hasPrefix(src.lastPathComponent)
                ? dst.lastPathComponent + n.dropFirst(src.lastPathComponent.count)
                : dstBase + n.dropFirst(srcBase.count))
        } else {
            // CaptureOne/SettingsNNN/NAME.EXT.cos → gleicher Unterpfad im Ziel.
            // Pfade können über /private aufgelöst sein: die letzten drei Ebenen übernehmen.
            let rel = c.pathComponents.suffix(3).joined(separator: "/")
            let renamed = rel.replacingOccurrences(of: src.lastPathComponent, with: dst.lastPathComponent)
            target = dstDir.appendingPathComponent(renamed)
        }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        target = Self.unique(target)
        try fm.moveItem(at: c, to: target)
    }

    /// Verweise in Alben und Papierkorb-Herkunft auf neue Orte umstellen.
    mutating func remap(_ moved: [URL: URL]) {
        guard !moved.isEmpty else { return }
        let map = Dictionary(moved.map { (store($0.key), store($0.value)) }, uniquingKeysWith: { a, _ in a })
        for i in manifest.albums.indices {
            manifest.albums[i].files = manifest.albums[i].files.map { map[$0] ?? $0 }
        }
        var origins: [String: String] = [:]
        for (k, v) in manifest.trashOrigins {
            if let n = map[k] {
                // Aus dem Papierkorb herausbewegt: Herkunft vergessen.
                if resolve(n).deletingLastPathComponent().path.hasPrefix(url(.trash).path) { origins[n] = v }
            } else {
                origins[k] = v
            }
        }
        manifest.trashOrigins = origins
    }

    /// ⌘J: in den Selects-Ordner verschieben.
    @discardableResult
    public mutating func moveToSelects(_ files: [URL]) throws -> [URL: URL] {
        try move(files, to: url(.selects))
    }

    /// In den Session-Papierkorb; der Herkunftsordner wird gemerkt.
    @discardableResult
    public mutating func moveToTrash(_ files: [URL]) throws -> [URL: URL] {
        let origins = Dictionary(files.map { ($0.standardizedFileURL, store($0.deletingLastPathComponent())) },
                                 uniquingKeysWith: { a, _ in a })
        let moved = try move(files, to: url(.trash))
        for (src, dst) in moved { manifest.trashOrigins[store(dst)] = origins[src] }
        try save()
        return moved
    }

    /// Aus dem Papierkorb an den Herkunftsort; ohne bekannte Herkunft in den Capture-Ordner.
    @discardableResult
    public mutating func restore(_ files: [URL]) throws -> [URL: URL] {
        var byTarget: [String: [URL]] = [:]
        for f in files {
            let capture = manifest.folders[.capture] ?? SessionFolderRole.capture.defaultName
            var target = manifest.trashOrigins[store(f)] ?? capture
            // Außerhalb der Sitzung nur zurück in einen vorhandenen Ordner; die Angabe steht in der Steuerdatei.
            if !contains(resolve(target)), !FileManager.default.fileExists(atPath: resolve(target).path) { target = capture }
            byTarget[target, default: []].append(f)
        }
        var all: [URL: URL] = [:]
        for (target, fs) in byTarget {
            let m = try move(fs, to: resolve(target))
            all.merge(m) { a, _ in a }
        }
        for src in all.keys { manifest.trashOrigins[store(src)] = nil }
        try save()
        return all
    }

    /// Legt den Inhalt des Session-Papierkorbs in den Papierkorb von macOS.
    @discardableResult
    public mutating func emptyTrash() throws -> Int {
        let fm = FileManager.default
        guard isSafeTrash(url(.trash)) else {
            throw PhotoSortError.message(L("Der Papierkorb-Ordner dieser Sitzung liegt außerhalb oder enthält andere Sitzungsordner. Es wurde nichts gelöscht."))
        }
        let items = (try? fm.contentsOfDirectory(at: url(.trash), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for i in items { try fm.trashItem(at: i, resultingItemURL: nil) }
        manifest.trashOrigins = [:]
        try save()
        return items.count
    }

    /// Bilder im Papierkorb, die noch einen Eintrag für die Herkunft haben, und alle anderen.
    public func trashImages() -> [URL] { Self.imagesRecursive(in: url(.trash)) }

    // MARK: Alben

    public mutating func addAlbum(_ name: String, files: [URL] = []) throws -> SessionAlbum {
        let a = SessionAlbum(name: name, files: files.map(store))
        manifest.albums.append(a)
        try save()
        return a
    }

    public mutating func add(_ files: [URL], toAlbum id: UUID) throws {
        guard let i = manifest.albums.firstIndex(where: { $0.id == id }) else { return }
        for f in files.map(store) where !manifest.albums[i].files.contains(f) { manifest.albums[i].files.append(f) }
        try save()
    }

    public mutating func remove(_ files: [URL], fromAlbum id: UUID) throws {
        guard let i = manifest.albums.firstIndex(where: { $0.id == id }) else { return }
        let s = Set(files.map(store))
        manifest.albums[i].files.removeAll { s.contains($0) }
        try save()
    }

    public func albumFiles(_ id: UUID) -> [URL] {
        guard let a = manifest.albums.first(where: { $0.id == id }) else { return [] }
        return a.files.map(resolve).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public mutating func renameAlbum(_ id: UUID, to name: String) throws {
        if let i = manifest.albums.firstIndex(where: { $0.id == id }) { manifest.albums[i].name = name }
        if let i = manifest.smartAlbums.firstIndex(where: { $0.id == id }) { manifest.smartAlbums[i].name = name }
        try save()
    }

    public mutating func deleteAlbum(_ id: UUID) throws {
        manifest.albums.removeAll { $0.id == id }
        manifest.smartAlbums.removeAll { $0.id == id }
        try save()
    }

    public mutating func setSmartAlbum(_ a: SmartAlbum) throws {
        if let i = manifest.smartAlbums.firstIndex(where: { $0.id == a.id }) {
            manifest.smartAlbums[i] = a
        } else {
            manifest.smartAlbums.append(a)
        }
        try save()
    }

    /// Bilder der Session, auf die die Regel zutrifft.
    public func smartAlbumFiles(_ id: UUID) -> [URL] {
        guard let a = manifest.smartAlbums.first(where: { $0.id == id }) else { return [] }
        let files = allImages()
        var keep = [Bool](repeating: false, count: files.count)
        keep.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: files.count) { i in
                b[i] = a.rule.matches(files[i], Library.rating(at: files[i]))
            }
        }
        return files.indices.filter { keep[$0] }.map { files[$0] }
    }

    // MARK: Wiederfinden

    /// Sucht eine Aufnahme in der Session über den Dateinamen; bei mehreren Treffern über die Aufnahmezeit.
    public func locate(_ info: PhotoInfo, in images: [URL]? = nil) -> URL? {
        let name = info.url.lastPathComponent
        let candidates = (images ?? allImages() + trashImages()).filter { $0.lastPathComponent == name }
        if candidates.count <= 1 { return candidates.first }
        if let d = info.date, let hit = candidates.first(where: { PhotoInfo.read($0)?.date == d }) { return hit }
        return candidates.first
    }

    /// Ersetzt fehlende RAW-Pfade eines Projekts (in LandscapeCore erweitert).
}

extension Library {
    /// Bewertung einer Datei: Sidecar, sonst eingebettete Bewertung.
    public static func rating(at url: URL) -> Rating {
        if FileManager.default.fileExists(atPath: sidecarURL(for: url).path) || ForeignSession.settingsURL(for: url) != nil,
           let info = PhotoInfo.stub(url) {
            return rating(for: info)
        }
        return PhotoInfo.read(url).map(rating(for:)) ?? Rating()
    }
}

extension PhotoInfo {
    /// Nur die URL, ohne die Datei zu lesen.
    public static func stub(_ url: URL) -> PhotoInfo? {
        PhotoInfo(url: url, date: nil, width: 0, height: 0, orientation: 1, camera: nil, lens: nil, focalLength: nil,
                  exposureTime: nil, fNumber: nil, iso: nil, exposureBias: nil, embeddedRating: nil,
                  isVideo: MediaTypes.isVideo(url))
    }
}
