import Foundation
import ImageIO
import os

/// Sucht bearbeitete Fotos für den Jahreskalender (docs/Konzept-Jahreskalender.md, Kap. 2). Liest nur, schreibt nie.
public enum FinishedPhotoScanner {
    public struct Result: Sendable {
        public var photos: [FinishedPhoto]
        /// Fotos je gewähltem Quellordner; bei überlappenden Quellen zählt ein Foto in jeder.
        public var counts: [URL: Int]
        /// Fertige Dateien (alle Fassungen) der Fotos in `photos`.
        public var finishedFiles: Int
        /// Fotos in `photos`, die nur grün markiert und noch nicht ausgegeben sind.
        public var markedOnly: Int
        /// Bearbeitete Fotos, die wegen des Jahres fehlen.
        public var outsideYear: Int
        public var unreachableFolders: [URL]

        public init(photos: [FinishedPhoto] = [], counts: [URL: Int] = [:], finishedFiles: Int = 0, markedOnly: Int = 0,
                    outsideYear: Int = 0, unreachableFolders: [URL] = []) {
            self.photos = photos
            self.counts = counts
            self.finishedFiles = finishedFiles
            self.markedOnly = markedOnly
            self.outsideYear = outsideYear
            self.unreachableFolders = unreachableFolders
        }
    }

    /// Durchsucht die Ordner samt Unterordnern. Dateizugriffe: nie auf dem Main-Thread aufrufen.
    ///
    /// Liegt eine Quelle innerhalb einer Sitzung, werden Aufnahmen und Ausgaben der ganzen Sitzung zugeordnet, gezeigt
    /// werden aber nur Fotos, deren Aufnahme oder eine Fassung in der Quelle liegt. Beim Aufnahmeordner selbst gehört
    /// der ganze Output dazu.
    /// - Parameters:
    ///   - allFinishedFolders: Ordner (Standard-Pfade), in denen jedes Foto außer RAW als fertig gilt.
    ///   - excludedFolders: Ordner (Standard-Pfade), die nicht zählen. Liegt die Aufnahme darin, fehlt das ganze Foto;
    ///     liegt nur eine Fassung darin (z. B. `Output/Web`), fehlt diese Fassung.
    ///   - year: nur Aufnahmen dieses Jahres; Fotos ohne EXIF-Datum bleiben dabei.
    ///   - isCancelled: nach einem Abbruch ist das Ergebnis leer.
    ///   - progress: erledigte und alle zu prüfenden Fotos; kommt von Hintergrund-Threads, erst nach dem Auflisten.
    public static func scan(folders: [URL], allFinishedFolders: Set<String>, excludedFolders: Set<String> = [],
                            includeMarked: Bool, year: Int?,
                            isCancelled: @Sendable () -> Bool = { false },
                            progress: (@Sendable (Int, Int) -> Void)? = nil) -> Result {
        let tree = SessionTree(allFinished: allFinishedFolders)
        var result = Result()

        // 1. Ordner auflisten, Dateien je Sitzung sammeln.
        var sources: [(url: URL, path: String)] = []
        for url in folders where result.counts[url] == nil {
            if isCancelled() { return Result() }
            result.counts[url] = 0
            let path = url.standardizedFileURL.path
            guard tree.list(path).readable else { result.unreachableFolders.append(url); continue }
            let place = tree.place(of: path)
            guard !place.excluded else { continue }
            if let root = place.root, root != path {
                tree.walk(root, tree.place(of: root), onlyRoot: root, isCancelled: isCancelled)
            }
            tree.walk(path, place, isCancelled: isCancelled)
            sources.append((url, path))
        }

        // 2. Fassungen den Aufnahmen zuordnen. Von Fotos ohne Fassung bleiben nur solche, die ein Etikett haben können.
        var candidates: [Candidate] = []
        var sourcesOfFolder: [String: Set<Int>] = [:]
        func covering(_ file: String) -> Set<Int> {
            let dir = (file as NSString).deletingLastPathComponent
            if let hit = sourcesOfFolder[dir] { return hit }
            let hit = Set(sources.indices.filter { isInside(dir, sources[$0].path) })
            sourcesOfFolder[dir] = hit
            return hit
        }
        func isExcluded(_ file: String) -> Bool { excludedFolders.contains { isInside(file, $0) } }
        for (root, files) in tree.groups.sorted(by: { $0.key < $1.key }) {
            if isCancelled() { return Result() }
            let session = MatchedSession(root: root, files: files)
            let captureSources = Set(sources.indices.filter { i in
                SessionTree.captureNames.contains { sources[i].path.lowercased() == root.lowercased() + "/" + $0 }
            })
            for (i, shot) in session.shots.enumerated() {
                // Erst nach dem Zuordnen: Sonst stünden die Fassungen einer ausgeschlossenen Aufnahme für sich.
                if isExcluded(shot.main) { continue }
                let versions = (session.versions[i] ?? []).filter { !isExcluded($0) }
                var from = covering(shot.main)
                for v in versions { from.formUnion(covering(v)) }
                if !versions.isEmpty { from.formUnion(captureSources) }
                let labelled = includeMarked ? (shot.files + shot.derived).filter { tree.mayHaveLabel($0) } : []
                guard !from.isEmpty, !versions.isEmpty || !labelled.isEmpty else { continue }
                candidates.append(Candidate(key: shot.main, original: shot.main, labelFiles: labelled, versions: versions,
                                            twinKey: root + "/" + shot.stem.lowercased(), sources: from))
            }
            for (key, all) in session.unmatched {
                let versions = all.filter { !isExcluded($0) }
                if versions.isEmpty { continue }
                let from = versions.reduce(into: captureSources) { $0.formUnion(covering($1)) }
                guard !from.isEmpty else { continue }
                candidates.append(Candidate(key: key, original: nil, labelFiles: [], versions: versions, twinKey: nil, sources: from))
            }
        }

        // 3. Dateien lesen, nur für diese Kandidaten.
        let list = candidates, total = candidates.count
        let next = OSAllocatedUnfairLock(initialState: 0)
        let out = OSAllocatedUnfairLock(initialState: [FinishedPhoto?](repeating: nil, count: total))
        let progressLock = NSLock()
        nonisolated(unsafe) var done = 0
        DispatchQueue.concurrentPerform(iterations: min(8, total)) { _ in
            while !isCancelled() {
                let i = next.withLock { n -> Int in
                    defer { n += 1 }
                    return n
                }
                guard i < total else { break }
                let photo = autoreleasepool { read(list[i], allFinished: allFinishedFolders) }
                out.withLock { $0[i] = photo }
                // Unter der Sperre melden, damit die Zahlen nie rückwärts laufen.
                progressLock.withLock {
                    done += 1
                    progress?(done, total)
                }
            }
        }
        if isCancelled() { return Result() }

        // 4. Kopien derselben Aufnahme (z. B. in Capture und Selects) nur einmal.
        var found: [(photo: FinishedPhoto, sources: Set<Int>)] = []
        var twins: [String: Int] = [:]
        for (c, photo) in zip(candidates, out.withLock { $0 }) {
            guard let photo else { continue }
            if let twin = c.twinKey, photo.hasEXIFDate, let date = photo.date {
                let id = "\(twin)|\(date.timeIntervalSince1970)"
                if let i = twins[id] {
                    found[i].sources.formUnion(c.sources)
                    if found[i].photo.needsExport && !photo.needsExport { found[i].photo = photo }
                    continue
                }
                twins[id] = found.count
            }
            found.append((photo, c.sources))
        }

        // 5. Jahr, Zählung, Reihenfolge.
        let calendar = Calendar(identifier: .gregorian)
        for (photo, from) in found {
            if let year, photo.hasEXIFDate, let d = photo.date, calendar.component(.year, from: d) != year {
                result.outsideYear += 1
                continue
            }
            result.photos.append(photo)
            result.finishedFiles += photo.versions.count
            if photo.needsExport { result.markedOnly += 1 }
            for i in from { result.counts[sources[i].url, default: 0] += 1 }
        }
        result.photos.sort { a, b in
            let (x, y) = (a.date ?? .distantFuture, b.date ?? .distantFuture)
            return x != y ? x < y : (a.displayPath ?? a.key) < (b.displayPath ?? b.key)
        }
        return result
    }

    /// Ordner, die eine Suche in `folders` wirklich liest: Liegt eine Quelle in einer Sitzung, gehört die ganze Sitzung dazu.
    /// Dateizugriffe: nie auf dem Main-Thread aufrufen.
    public static func searchedFolders(for folders: [URL]) -> [URL] {
        let tree = SessionTree()
        return folders.map { url in
            let path = url.standardizedFileURL.path
            return URL(filePath: tree.place(of: path).root ?? path, directoryHint: .isDirectory)
        }
    }

    /// Unterordner, die die Suche beachtet (ohne Papierkorb, Pakete und Vorschau-Ablagen).
    /// Dateizugriffe: nie auf dem Main-Thread aufrufen.
    public static func subfolders(of folder: URL) -> [URL] {
        SessionTree().list(folder.standardizedFileURL.path).folders
            .map { URL(filePath: $0, directoryHint: .isDirectory) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private struct Candidate: Sendable {
        var key: String
        var original: String?
        /// Dateien, deren Etikett zu prüfen ist, falls es keine Fassung gibt.
        var labelFiles: [String]
        var versions: [String]
        /// Sitzung und Name der Aufnahme, um Kopien zu erkennen.
        var twinKey: String?
        var sources: Set<Int>
    }

    /// Liest Maße, Datum und Sterne; `nil`, wenn das Foto doch nicht bearbeitet ist.
    private static func read(_ c: Candidate, allFinished: Set<String>) -> FinishedPhoto? {
        // Nicht lesbare Dateien (leer, abgebrochene Ausgabe) zählen nicht als Fassung.
        // Eigene Ausgaben (Fotobuch, Kalender) auch nicht, außer der Ordner ist ausdrücklich als bearbeitet markiert.
        let infos = c.versions
            .filter { v in allFinished.contains { isInside(v, $0) } || !PhotobookExporter.isOwnExport(fileURL(v)) }
            .compactMap { PhotoInfo.read(fileURL($0)) }
            .filter { $0.width > 0 && $0.height > 0 }
            .sorted { a, b in
                let (x, y) = (a.width * a.height, b.width * b.height)
                return x != y ? x > y : a.url.path < b.url.path
            }
        // Das Etikett steht nur in Sidecars; die Aufnahme selbst bleibt dafür zu.
        if infos.isEmpty, !c.labelFiles.contains(where: {
            Library.rating(for: Library.placeholder(for: fileURL($0))).label == "Grün"
        }) { return nil }

        let original = c.original.map { PhotoInfo.read(fileURL($0)) ?? Library.placeholder(for: fileURL($0)) }
        // Wie in der Anzeige: eigene Sterne der fertigen Datei (Sidecar) gehen vor denen der Aufnahme.
        let own = infos.lazy.map { Library.rating(for: Library.placeholder(for: $0.url)).stars }.first { $0 != 0 }
        let stars = own ?? original.map { Library.rating(for: $0).stars }
            ?? infos.lazy.map { Library.rating(for: $0).stars }.first { $0 != 0 } ?? 0
        let all = (original.map { [$0] } ?? []) + infos
        let exif = all.lazy.compactMap { captureDate($0) }.first
        return FinishedPhoto(
            key: c.key, originalPath: c.original,
            versions: infos.map { FinishedVersion(path: $0.url.path, width: $0.width, height: $0.height) },
            date: exif ?? all.lazy.compactMap { fileDate($0.url) }.first, hasEXIFDate: exif != nil, stars: stars)
    }

    /// Aufnahmezeit. Bei fertigen Dateien ist das allgemeine TIFF-Datum, das `PhotoInfo` ersatzweise nimmt, der Zeitpunkt
    /// der Bearbeitung; dort zählen nur EXIF-Aufnahmezeit und IPTC-Erstelldatum (schreibt Landscape Post).
    static func captureDate(_ info: PhotoInfo) -> Date? {
        if MediaTypes.rawExtensions.contains(info.url.pathExtension.lowercased()) { return info.date }
        guard info.width > 0,
              let src = CGImageSourceCreateWithURL(info.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        if (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] != nil,
           let date = info.date { return date }
        guard let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any],
              let day = iptc[kCGImagePropertyIPTCDateCreated] as? String, day.count == 8 else { return nil }
        let time = String((iptc[kCGImagePropertyIPTCTimeCreated] as? String ?? "").prefix(6))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss"
        return f.date(from: day + (time.count == 6 ? time : "120000"))
    }

    /// Dateidatum als Notnagel: das ältere von Erstellung und Änderung, weil Kopieren eines davon erneuert.
    private static func fileDate(_ url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return [v?.creationDate, v?.contentModificationDate].compactMap { $0 }.min()
    }

    static func fileURL(_ path: String) -> URL { URL(filePath: path, directoryHint: .notDirectory) }

    public static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }
}

// MARK: - Sitzungen und Namen (auch für PhotobookExporter.findExternalOutput)

/// Listet Verzeichnisse auf (jedes nur einmal) und ordnet die Fotos ihren Sitzungen zu. Öffnet keine Bilddatei.
///
/// Sitzung ist ein Ordner mit Steuerdatei, `Capture` oder `Output`. `Session.open` taugt hier nicht, weil es fehlende
/// Ordner anlegt.
final class SessionTree {
    static let outputNames: Set<String> = ["output", "ausgabe"]
    static let captureNames: Set<String> = ["capture", "aufnahmen"]
    private static let sessionNames = outputNames.union(captureNames)
        .union(["selects", "auswahl", "variants", "varianten", "videos"])
    private static let excludedNames: Set<String> = ["trash", "papierkorb", "captureone", "proxies", "previews", "thumbnails",
                                                     "cache", "caches"]
    private static let packageExtensions: Set<String> = [Session.projectFileExtension, "exfoto", "photoslibrary", "cocatalog",
                                                         "lrdata", "lrlibrary", "app"]
    private static let databaseExtensions: Set<String> = [Session.fileExtension, ForeignSession.databaseExtension]

    struct Listing {
        var readable = false
        var photos: [String] = []
        var folders: [String] = []
        /// Namen (klein) mit XMP-Sidecar.
        var sidecars: Set<String> = []
        var hasForeignSettings = false
        var hasDatabase = false
        var hasCapture = false
        var hasOutput = false
    }

    /// Lage eines Ordners: zu welcher Sitzung er gehört und ob er im Ausgabeordner liegt.
    struct Place {
        var root: String?
        var hasDatabase = false
        /// Ordnernamen (klein) unterhalb der Sitzung.
        var below: [String] = []
        var inOutput = false
        var excluded = false
    }

    struct Files {
        var captures: [String] = []
        /// Fertige Dateien aus einem Ausgabeordner.
        var output: [String] = []
        /// Fertige Dateien aus „Alle Fotos hier sind bearbeitet“.
        var loose: [String] = []
    }

    /// Dateien je Sitzung; ohne Sitzung je Ordner.
    private(set) var groups: [String: Files] = [:]
    private let allFinished: [String]
    private var listings: [String: Listing] = [:]
    private var collected: Set<String> = []

    init(allFinished: Set<String> = []) {
        self.allFinished = allFinished.map { URL(filePath: $0, directoryHint: .isDirectory).standardizedFileURL.path }
    }

    func list(_ dir: String) -> Listing {
        if let hit = listings[dir] { return hit }
        var l = Listing()
        if let items = try? FileManager.default.contentsOfDirectory(
            at: URL(filePath: dir, directoryHint: .isDirectory),
            includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            l.readable = true
            for u in items {
                let name = u.lastPathComponent, low = name.lowercased(), ext = u.pathExtension.lowercased()
                let path = dir == "/" ? "/" + name : dir + "/" + name
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if low == "captureone" { l.hasForeignSettings = true }
                    if Self.excludedNames.contains(low) || Self.packageExtensions.contains(ext) { continue }
                    // Nur Ordner mit Punkt im Namen können Pakete sein; „2026.10.18“ ist keines.
                    if !ext.isEmpty, (try? u.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { continue }
                    if Self.captureNames.contains(low) { l.hasCapture = true }
                    if Self.outputNames.contains(low) { l.hasOutput = true }
                    l.folders.append(path)
                } else if MediaTypes.supportedExtensions.contains(ext) {
                    l.photos.append(path)
                } else if ext == "xmp" {
                    l.sidecars.insert(PhotoName.stem(low))
                } else if Self.databaseExtensions.contains(ext) {
                    l.hasDatabase = true
                }
            }
            l.photos.sort()
            l.folders.sort()
        }
        listings[dir] = l
        return l
    }

    /// Lage eines Ordners, von der Wurzel her bestimmt. Sie hängt damit nicht davon ab, welcher Ordner als Quelle gewählt
    /// ist, und die Schlüssel der Fotos bleiben gleich.
    func place(of dir: String) -> Place {
        var place = Place(), path = ""
        for name in dir.split(separator: "/") {
            path += "/" + name
            place = enter(path, from: place)
        }
        // Außerhalb einer Sitzung zählt nur der Name des Ordners selbst, nicht ein „Caches“ weiter oben.
        let own = (dir as NSString).lastPathComponent.lowercased()
        if Self.excludedNames.contains(own) || Self.packageExtensions.contains((own as NSString).pathExtension) {
            place.excluded = true
        }
        return place
    }

    private func enter(_ dir: String, from parent: Place) -> Place {
        if parent.excluded { return parent }
        let name = (dir as NSString).lastPathComponent.lowercased()
        var p = parent
        if let root = p.root {
            p.below.append(name)
            if !belongs(p, to: root) {
                p = Place()
            } else if Self.excludedNames.contains(name) {
                p.excluded = true
                return p
            } else if Self.outputNames.contains(name) {
                p.inOutput = true
            }
        }
        // `Capture/Output` gehört zur Sitzung darüber und macht `Capture` nicht zu einer eigenen.
        let inSessionFolder = p.below.first.map { Self.sessionNames.contains($0) } ?? false
        let l = list(dir)
        if l.hasDatabase || (l.hasCapture && !Self.captureNames.contains(name)) || (l.hasOutput && !inSessionFolder && !p.inOutput) {
            p = Place(root: dir, hasDatabase: l.hasDatabase)
        }
        return p
    }

    /// Ohne Steuerdatei gehören nur die üblichen Sitzungsordner und höchstens zwei Ebenen anderer Ordner dazu. Sonst
    /// würde ein einzelner Ordner „Output“ weit oben alles darunter zu einer Sitzung machen. Direkt im Benutzerordner
    /// oder auf oberster Ebene eines Laufwerks zählen nur die üblichen Namen.
    private func belongs(_ p: Place, to root: String) -> Bool {
        if p.hasDatabase || Self.sessionNames.contains(p.below[0]) { return true }
        return p.below.count <= 2 && root.split(separator: "/").count > 2
    }

    /// Sammelt die Dateien ab `dir`; mit `onlyRoot` nur die dieser Sitzung, ohne darin liegende andere.
    func walk(_ dir: String, _ place: Place, onlyRoot: String? = nil, isCancelled: () -> Bool = { false }) {
        if isCancelled() || place.excluded { return }
        let l = list(dir)
        if !l.photos.isEmpty, collected.insert(dir).inserted {
            let finishedHere = allFinished.contains { FinishedPhotoScanner.isInside(dir, $0) }
            for f in l.photos {
                let isRAW = MediaTypes.rawExtensions.contains((f as NSString).pathExtension.lowercased())
                if place.inOutput {
                    if !isRAW { groups[place.root ?? dir, default: Files()].output.append(f) }
                } else if finishedHere && !isRAW {
                    groups[place.root ?? dir, default: Files()].loose.append(f)
                } else {
                    groups[place.root ?? dir, default: Files()].captures.append(f)
                }
            }
        }
        for sub in l.folders {
            let p = enter(sub, from: place)
            if let onlyRoot, p.root != onlyRoot { continue }
            walk(sub, p, onlyRoot: onlyRoot, isCancelled: isCancelled)
        }
    }

    /// Ohne XMP-Sidecar und ohne Fremd-Ordner daneben kann eine Aufnahme kein Etikett haben.
    func mayHaveLabel(_ file: String) -> Bool {
        let l = list((file as NSString).deletingLastPathComponent)
        return l.hasForeignSettings || l.sidecars.contains(PhotoName.stem(file).lowercased())
    }
}

enum PhotoName {
    static func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// Längster Name einer Aufnahme, zu dem `stem` passt: gleich oder mit Zusatz wie „ 1“, „ 1_2“, „_Programm-1“.
    /// Groß-/Kleinschreibung zählt nicht; `isCapture` bekommt die Namen klein.
    static func capture(for stem: String, isCapture: (String) -> Bool) -> String? {
        let name = stem.lowercased()
        if isCapture(name) { return name }
        for end in name.indices.dropFirst().reversed() where isSuffix(name[end...]) {
            let short = String(name[..<end])
            if isCapture(short) { return short }
        }
        return nil
    }

    /// Zusatz beim Ausgeben: beginnt mit einem Trennzeichen (`_0041` fällt nie auf `_004`) und enthält keine Nummer ab
    /// drei Stellen. Die gehört zu einer anderen Aufnahme (`Wien_0041` ist keine Fassung von `Wien`).
    static func isSuffix(_ s: Substring) -> Bool {
        guard let first = s.first, !first.isLetter, !first.isNumber else { return false }
        return s.split { !$0.isLetter && !$0.isNumber }.allSatisfy { $0.reversed().prefix { $0.isNumber }.count < 3 }
    }
}

/// Aufnahmen einer Sitzung mit den zugehörigen fertigen Dateien.
struct MatchedSession {
    struct Shot {
        var stem: String
        /// RAW, falls vorhanden, sonst die Bilddatei.
        var main: String
        /// Alle Dateien der Aufnahme (RAW + JPEG).
        var files: [String]
        /// Daneben abgelegte Entwicklungen wie `NAME_Programm.tif`; ihr Etikett zählt für die Aufnahme.
        var derived: [String]
    }

    private(set) var shots: [Shot] = []
    /// Fertige Dateien je Aufnahme (Index in `shots`).
    private(set) var versions: [Int: [String]] = [:]
    /// Fertige Dateien ohne Aufnahme; Schlüssel ist Ordner + Name ohne Endung.
    private(set) var unmatched: [(key: String, files: [String])] = []

    init(root: String, files: SessionTree.Files) {
        func isRAW(_ f: String) -> Bool { MediaTypes.rawExtensions.contains((f as NSString).pathExtension.lowercased()) }

        // Aufnahme = Ordner + Name. Entwicklungen neben dem RAW sind keine eigene Aufnahme.
        var byStem: [String: [Int]] = [:]
        let folders = Dictionary(grouping: files.captures) { ($0 as NSString).deletingLastPathComponent }
        for (_, inFolder) in folders.sorted(by: { $0.key < $1.key }) {
            let names = Dictionary(grouping: inFolder) { PhotoName.stem($0).lowercased() }
            let raws = Set(names.filter { $0.value.contains(where: isRAW) }.keys)
            var own: [String] = []
            var derived: [String: [String]] = [:]
            for name in names.keys.sorted() {
                if !raws.contains(name), let raw = PhotoName.capture(for: name, isCapture: raws.contains) {
                    derived[raw, default: []] += names[name]!.sorted()
                } else {
                    own.append(name)
                }
            }
            for name in own {
                let group = names[name]!.sorted { isRAW($0) != isRAW($1) ? isRAW($0) : $0 < $1 }
                byStem[name, default: []].append(shots.count)
                shots.append(Shot(stem: name, main: group[0], files: group, derived: derived[name] ?? []))
            }
        }

        var alone: [String: (key: String, files: [String])] = [:]
        func add(_ f: String, folder: String, inOutput: Bool) {
            let stem = PhotoName.stem(f)
            if let name = PhotoName.capture(for: stem, isCapture: { byStem[$0] != nil }), let found = byStem[name] {
                versions[found.count == 1 ? found[0] : Self.sameTime(f, found, shots), default: []].append(f)
            } else if inOutput, let r = stem.range(of: "^[0-9]{3,}_", options: .regularExpression),
                      byStem[stem[r.upperBound...].lowercased()] != nil {
                // Nummerierter Fotobuch-Export (001_NAME.jpg) aus einer Version ohne Kennzeichen: kein bearbeitetes Foto.
                return
            } else {
                alone[folder + "/" + stem.lowercased(), default: (folder + "/" + stem, [])].files.append(f)
            }
        }
        for f in files.output.sorted() { add(f, folder: root, inOutput: true) }
        // Außerhalb von Output sind gleiche Namen in verschiedenen Ordnern verschiedene Fotos (IMG_0001 aus zwei Jahren).
        for f in files.loose.sorted() { add(f, folder: (f as NSString).deletingLastPathComponent, inOutput: false) }
        unmatched = alone.values.sorted { $0.key < $1.key }
    }

    /// Gleicher Name in mehreren Aufnahmeordnern: Die Aufnahmezeit entscheidet, sonst die erste.
    private static func sameTime(_ file: String, _ candidates: [Int], _ shots: [Shot]) -> Int {
        func date(_ path: String) -> Date? {
            PhotoInfo.read(FinishedPhotoScanner.fileURL(path)).flatMap { FinishedPhotoScanner.captureDate($0) }
        }
        guard let d = date(file) else { return candidates[0] }
        return candidates.first { i in date(shots[i].main).map { abs($0.timeIntervalSince(d)) < 2 } ?? false } ?? candidates[0]
    }
}

/// Schlägt fertige Dateien zu Aufnahmen nach. Merkt sich Verzeichnisse und Maße, solange das Objekt lebt.
final class FinishedFileIndex: @unchecked Sendable {
    private let lock = NSLock()
    private let tree = SessionTree()
    private var places: [String: SessionTree.Place] = [:]
    /// Je Sitzung: Aufnahmedatei → fertige Dateien.
    private var sessions: [String: [String: [String]]] = [:]
    private var longEdges: [String: Int] = [:]
    private let created = Date()
    private let ignoredFolder: String?

    /// - Parameter ignoring: Dateien direkt in diesem Ordner zählen nicht.
    init(ignoring folder: URL? = nil) { ignoredFolder = folder?.standardizedFileURL.path }

    nonisolated(unsafe) private static var recent = FinishedFileIndex()
    private static let recentLock = NSLock()
    /// Für Einzelabfragen: höchstens 10 Sekunden alt, weil die Oberfläche für jedes Foto nacheinander fragt.
    static var shared: FinishedFileIndex {
        recentLock.withLock {
            if recent.created.timeIntervalSinceNow < -10 { recent = FinishedFileIndex() }
            return recent
        }
    }

    /// Größte fertige Datei der Aufnahme, wenn ihre lange Kante für `maxLongEdge` (0 = Originalgröße) reicht.
    func finished(for url: URL, maxLongEdge: Int) -> URL? {
        lock.withLock {
            let file = url.standardizedFileURL.path, dir = (file as NSString).deletingLastPathComponent
            let place = places[dir] ?? tree.place(of: dir)
            places[dir] = place
            guard let root = place.root, !place.excluded, !place.inOutput,
                  let versions = session(root)[file],
                  let best = versions.max(by: { longEdge($0) < longEdge($1) }), longEdge(best) > 0 else { return nil }
            let original = longEdge(file)
            var needed = maxLongEdge > 0 ? maxLongEdge : original
            if original > 0 { needed = min(needed, original) }
            guard Double(longEdge(best)) >= Double(needed) * PhotobookExporter.externalSizeTolerance,
                  FileManager.default.fileExists(atPath: best) else { return nil }
            return FinishedPhotoScanner.fileURL(best)
        }
    }

    private func session(_ root: String) -> [String: [String]] {
        if let hit = sessions[root] { return hit }
        tree.walk(root, tree.place(of: root), onlyRoot: root)
        let s = MatchedSession(root: root, files: tree.groups[root] ?? SessionTree.Files())
        var out: [String: [String]] = [:]
        for (i, all) in s.versions {
            let versions = all.filter {
                ($0 as NSString).deletingLastPathComponent != ignoredFolder
                    && !PhotobookExporter.isOwnExport(FinishedPhotoScanner.fileURL($0))
            }
            for f in s.shots[i].files { out[f] = versions }
        }
        sessions[root] = out
        return out
    }

    private func longEdge(_ path: String) -> Int {
        if let hit = longEdges[path] { return hit }
        let e = PhotoInfo.read(FinishedPhotoScanner.fileURL(path)).map { max($0.width, $0.height) } ?? 0
        longEdges[path] = e
        return e
    }
}
