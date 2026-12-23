import Foundation
import ImageIO

/// Import von der Speicherkarte (oder einem Ordner) in den Capture-Ordner einer Session:
/// filtern nach Sternen, umbenennen mit Zählern, IPTC-Vorlage ins XMP, auf Wunsch in
/// eine neue Session, deren Ordnername aus der Vorlage entsteht. Die Quelle bleibt unverändert; es wird kopiert.
public struct SessionImport: Sendable {
    public enum FileTypes: String, Codable, CaseIterable, Sendable {
        case all, raw, nonRaw, video
        public var title: String {
            switch self {
            case .all: L("Alle")
            case .raw: L("Nur RAW")
            case .nonRaw: L("Nur JPEG/TIFF/HEIF")
            case .video: L("Nur Videos")
            }
        }
        /// Für Auswahlen ohne Beschriftung daneben: „Alle“ allein sagt nicht, wovon.
        public var filterTitle: String { self == .all ? L("Alle Dateitypen") : title }
        public func accepts(_ u: URL) -> Bool {
            let ext = u.pathExtension.lowercased()
            let raw = MediaTypes.rawExtensions.contains(ext)
            let isVid = MediaTypes.videoExtensions.contains(ext)
            switch self {
            case .all: return true
            case .raw: return raw
            case .nonRaw: return !raw && !isVid
            case .video: return isVid
            }
        }
    }

    public struct Options: Sendable {
        /// Unterordner im Capture-Ordner, mit Platzhaltern; leer = direkt in den Capture-Ordner.
        public var folder = ""
        public var name = "{original}"
        /// Was mit gleichem Namen und gleicher Größe schon im Ziel liegt, überspringen.
        public var skipExisting = true
        /// Zweite Kopie, z. B. auf einer externen SSD (gleiche Unterordner). Bei einer neuen Session: der
        /// Ordner, in dem die Sicherung der Session entsteht.
        public var backup: URL?
        /// Den Unterordner danach als Capture-Ordner festlegen.
        public var setAsCapture = true
        /// Nur Aufnahmen mit mindestens so vielen Sternen; 0 = alle (auch unbewertete und abgelehnte).
        public var minStars = 0
        /// Nur Aufnahmen mit genau diesen Sternen (-1 = abgelehnt, 0 = ohne Sterne); nil = `minStars` gilt.
        public var stars: Set<Int>?
        /// Nur diese Dateien (Auswahl beim Sichten); nil = alle.
        public var only: Set<URL>?
        /// Bewertungen aus dem Sichten, die Vorrang vor Sidecar und Kamera haben.
        public var ratings: [URL: Int] = [:]
        /// Bewertungen der Karte (siehe `CardRatings`); nil = keine gespeichert.
        public var ratingLookup: (@Sendable (PhotoInfo) -> Int?)?
        public var fileTypes = FileTypes.all
        /// Unbewertete Videos (0 Sterne) auch bei gesetztem Sternefilter mitimportieren (solange nicht abgelehnt).
        public var includeUnratedVideos = true
        /// Startwerte der Zähler {seqn} und {iseq}.
        public var seqn = "0001"
        /// Je Aufnahmetag eine Sitzung, wenn der Name ein Datum enthält.
        public var sessionPerDay = true
        public var iseq = "001"
        /// IPTC-Felder, die ins XMP der Kopie geschrieben werden und als Platzhalter dienen.
        public var metadata: [MetaField: String] = [:]
        public var addKeywords = true
        /// Werte für die Platzhalter im Namen, wenn sie nicht ins XMP sollen (nil = `metadata`).
        public var nameMetadata: [MetaField: String]?
        /// Import-Protokoll: Was darin steht und noch existiert, wird bei `skipExisting` übersprungen;
        /// `run` trägt neue Kopien ein.
        public var importLog: ImportLog?
        /// Nur Kopien in diesem Ordner (z. B. der offenen Session) zählen als schon importiert; nil = alle.
        public var importedWithin: URL?
        /// Umlaute in Ordner- und Dateinamen ersetzen (ü → ue).
        public var transliterate = false
        public init() {}
    }

    public struct Item: Sendable {
        public var source: URL
        public var target: URL
        public var backup: URL?
        public var skip: Bool
        /// Sterne für das XMP der Kopie; nil = nichts schreiben.
        public var rating: Int?
        public var size: Int
        /// Schlüssel im Import-Protokoll.
        public var logKey: String? = nil
        /// Laut Protokoll schon importiert (`target` = frühere Kopie).
        public var alreadyImported = false
    }

    public var items: [Item]
    public var folders: [URL]
    public var videoFolders: [URL] = []
    /// Neue Session, die `run` anlegt (noch nicht auf der Platte).
    public var newSessionRoot: URL?
    /// Bei mehrtägigen Karten mit `{datum}` im Session-Namen: eine neue Session pro Tag.
    public var newSessionRoots: [URL] = []
    /// Tage, für die es schon eine Session gibt (laut Import-Protokoll nur mit Aufnahmen dieses Tages): Die
    /// Aufnahmen kommen dorthin statt in eine weitere Session mit demselben Datum.
    public var joinedSessionRoots: [URL] = []
    /// Alle Ziel-Sessions nach Aufnahmetag, neue und bestehende.
    public var dayRoots: [URL] = []
    /// Den Ordner der neuen Session gab es schon; der Name hat deshalb `_2` usw. bekommen.
    public var sessionNameTaken = false
    /// Ordner, in dem die Sicherung der neuen Session entsteht.
    public var newSessionBackup: URL?
    /// Aufnahmen, die der Filter (Sterne, Dateityp, Auswahl) weggelassen hat.
    public var filtered = 0
    /// Nächste Werte der Zähler nach diesem Import.
    public var nextSeqn: String
    public var nextISeq: String
    var metadata: [MetaField: String] = [:]
    var addKeywords = true
    var importLog: ImportLog?

    /// Laut Import-Protokoll schon früher importiert.
    public var alreadyImported: Int { items.filter(\.alreadyImported).count }

    public var toCopy: Int { items.filter { !$0.skip }.count }
    public var videoToCopy: Int { items.filter { !$0.skip && MediaTypes.isVideo($0.source) }.count }
    public var photoToCopy: Int { items.filter { !$0.skip && !MediaTypes.isVideo($0.source) }.count }
    public var bytes: Int { items.filter { !$0.skip }.reduce(0) { $0 + $1.size } }

    /// Scannt alle unterstützten Medien in `source` (ohne Filter).
    public static func scanSource(_ source: URL) -> [PhotoInfo] {
        let files = Session.imagesRecursive(in: source)
        var infos = Library.scan(files)
        let read = Set(infos.map(\.url))
        infos += files.filter { !read.contains($0) }.compactMap(PhotoInfo.stub)
        return infos
    }

    /// Filtert bereits gescannte Aufnahmen nach Optionen.
    static func filter(_ rawInfos: [PhotoInfo], options o: Options) -> ([PhotoInfo], Int) {
        var infos = rawInfos.filter { o.fileTypes.accepts($0.url) }
        if let only = o.only {
            let keep = Set(only.map(key))
            infos = infos.filter { keep.contains(key($0.url)) }
        }
        if let set = o.stars {
            infos = infos.filter { i in
                let s = stars(i, o)
                if i.isVideo && o.includeUnratedVideos && s == 0 && !set.isEmpty { return true }
                return set.contains(s)
            }
        } else if o.minStars > 0 {
            infos = infos.filter { i in
                let s = stars(i, o)
                if i.isVideo && o.includeUnratedVideos && s == 0 { return true }
                return s >= o.minStars
            }
        }
        return (infos, rawInfos.count - infos.count)
    }

    /// Plant den Import aus bereits gescannten Aufnahmen in eine bestehende Session.
    public static func plan(rawInfos: [PhotoInfo], session: Session, options o: Options) -> SessionImport {
        let (infos, filtered) = filter(rawInfos, options: o)
        var p = plan(infos: infos, session: session, options: o, into: nil)
        p.filtered = filtered
        return p
    }

    /// Plant den Import aus bereits gescannten Aufnahmen in eine neue Session.
    public static func plan(rawInfos: [PhotoInfo], newSessionIn parent: URL, sessionName: String, options o: Options) -> SessionImport {
        let (infos, filtered) = filter(rawInfos, options: o)
        return buildNewSessionPlan(infos: infos, filtered: filtered, newSessionIn: parent, sessionName: sessionName, options: o)
    }

    /// Plant den Import: Zielnamen, Duplikate. Die Unterordner richten sich nach dem Aufnahmetag
    /// der jeweiligen Datei, mehrtägige Karten werden also auf mehrere Ordner verteilt.
    public static func plan(source: URL, session: Session, options o: Options) -> SessionImport {
        plan(files: Session.imagesRecursive(in: source), session: session, options: o)
    }

    /// Enthält das Muster den Aufnahmetag? Nur dann lassen sich Sitzungen je Tag unterscheiden.
    public static func nameContainsDay(_ template: String) -> Bool {
        NameTemplate.uses(template, ["datum", "date", "datesortdash", "datumkurz", "datesort", "tag", "day0"])
    }

    /// Plant den Import in eine neue Session `parent/<Name>`; der Name entsteht aus `sessionName` mit dem
    /// Datum der ersten Aufnahme. Gibt es den Ordner schon, kommt `_2` dazu. Die Aufnahmen liegen dann
    /// direkt in `Capture/` (bzw. im Unterordner aus `options.folder`).
    public static func plan(source: URL, newSessionIn parent: URL, sessionName: String, options o: Options) -> SessionImport {
        let (infos, filtered) = scan(Session.imagesRecursive(in: source), o)
        return buildNewSessionPlan(infos: infos, filtered: filtered, newSessionIn: parent, sessionName: sessionName, options: o)
    }

    private static func buildNewSessionPlan(infos: [PhotoInfo], filtered: Int, newSessionIn parent: URL,
                                            sessionName: String, options o: Options) -> SessionImport {
        let skippedInfos: [PhotoInfo]
        let freshInfos: [PhotoInfo]
        if o.skipExisting, let log = o.importLog {
            var skipped: [PhotoInfo] = []
            var fresh: [PhotoInfo] = []
            for i in infos {
                if log.target(forKey: ImportLog.key(i), source: i.url) != nil { skipped.append(i) }
                else { fresh.append(i) }
            }
            skippedInfos = skipped
            freshInfos = fresh
        } else {
            skippedInfos = []
            freshInfos = infos
        }

        let splitByDay = o.sessionPerDay && Self.nameContainsDay(sessionName) && !freshInfos.isEmpty

        func infoDate(_ i: PhotoInfo) -> Date {
            i.date ?? (try? i.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
        }
        func dayKey(_ d: Date) -> String {
            NameTemplate.render("{datum}", NameTemplate.Values(date: d))
        }

        if splitByDay {
            let grouped = Dictionary(grouping: freshInfos) { dayKey(infoDate($0)) }
            let existing = daySessions(o.importLog, in: parent, day: { dayKey($0) })
            if grouped.count > 1 || grouped.keys.contains(where: { existing[$0] != nil }) {
                let sortedDays = grouped.keys.sorted()
                var allItems: [Item] = []
                var allFolders: [URL] = []
                var allVideoFolders: [URL] = []
                var roots: [URL] = []
                var joined: [URL] = []
                var dayRoots: [URL] = []
                var anyTaken = false
                var iseq = o.iseq
                var seqn = o.seqn
                var usedRoots = Set<String>()

                for day in sortedDays {
                    let dayInfos = grouped[day] ?? []
                    if let root = existing[day], let session = try? Session.open(root) {
                        // Nachzügler eines Tages (z. B. erst später bewertet): in dessen Session.
                        var dayOpts = o
                        dayOpts.backup = nil
                        dayOpts.seqn = seqn
                        dayOpts.skipExisting = false
                        var sub = plan(infos: dayInfos, session: session, options: dayOpts, into: nil)
                        if let b = o.backup {
                            let broot = b.appendingPathComponent(root.lastPathComponent, isDirectory: true)
                            for idx in sub.items.indices {
                                let rel = String(sub.items[idx].target.path.dropFirst(root.path.count + 1))
                                sub.items[idx].backup = broot.appendingPathComponent(rel)
                            }
                        }
                        allItems += sub.items
                        for f in sub.folders where !allFolders.contains(f) { allFolders.append(f) }
                        for f in sub.videoFolders where !allVideoFolders.contains(f) { allVideoFolders.append(f) }
                        seqn = sub.nextSeqn
                        joined.append(root)
                        dayRoots.append(root)
                        continue
                    }
                    let dayDate = dayInfos.map(infoDate).min() ?? Date()
                    var v = NameTemplate.Values(date: dayDate)
                    v.iseq = iseq
                    v.metadata = o.nameMetadata ?? o.metadata
                    var name = NameTemplate.render(sessionName, v).replacingOccurrences(of: "/", with: "-")
                    if o.transliterate { name = NameTemplate.transliterate(name) }
                    if name.isEmpty { name = L("Import ") + day }
                    var root = Session.unique(parent.appendingPathComponent(name, isDirectory: true))
                    if usedRoots.contains(root.path) {
                        var n = 2
                        while usedRoots.contains(root.path) || FileManager.default.fileExists(atPath: root.path) {
                            root = parent.appendingPathComponent("\(name)_\(n)", isDirectory: true)
                            n += 1
                        }
                    }
                    usedRoots.insert(root.path)
                    if root.lastPathComponent != name { anyTaken = true }
                    roots.append(root)
                    dayRoots.append(root)

                    let folders = Dictionary(uniqueKeysWithValues: SessionFolderRole.allCases.map { ($0, $0.defaultName) })
                    let session = Session(root: root, manifest: SessionManifest(name: root.lastPathComponent, folders: folders))
                    var dayOpts = o
                    dayOpts.backup = nil
                    dayOpts.iseq = iseq
                    dayOpts.seqn = seqn
                    dayOpts.skipExisting = false
                    var sub = plan(infos: dayInfos, session: session, options: dayOpts, into: nil)
                    if let b = o.backup {
                        let broot = b.appendingPathComponent(root.lastPathComponent, isDirectory: true)
                        for idx in sub.items.indices {
                            let rel = String(sub.items[idx].target.path.dropFirst(root.path.count + 1))
                            sub.items[idx].backup = broot.appendingPathComponent(rel)
                        }
                    }
                    allItems += sub.items
                    for f in sub.folders where !allFolders.contains(f) { allFolders.append(f) }
                    for f in sub.videoFolders where !allVideoFolders.contains(f) { allVideoFolders.append(f) }
                    seqn = sub.nextSeqn
                    iseq = IngestSequence.advance(iseq, by: 1)
                }

                // Bereits importierte Aufnahmen als übersprungen anhängen, damit die Zählung im Import-Blatt stimmt.
                if let log = o.importLog {
                    for i in skippedInfos {
                        let k = ImportLog.key(i)
                        let prev = log.target(forKey: k, source: i.url) ?? i.url
                        allItems.append(Item(source: i.url, target: prev, backup: nil, skip: true,
                                             rating: nil, size: size(i.url) ?? 0, logKey: k, alreadyImported: true))
                    }
                }

                var p = SessionImport(items: allItems, folders: allFolders, nextSeqn: seqn, nextISeq: iseq)
                p.videoFolders = allVideoFolders
                p.filtered = filtered
                p.newSessionRoots = roots
                p.newSessionRoot = roots.last
                p.joinedSessionRoots = joined
                p.dayRoots = dayRoots
                p.sessionNameTaken = anyTaken
                p.newSessionBackup = o.backup
                p.metadata = o.metadata
                p.addKeywords = o.addKeywords
                p.importLog = o.importLog
                return p
            }
        }

        let sessionDate = (freshInfos.isEmpty ? infos : freshInfos).compactMap(\.date).min() ?? Date()
        var v = NameTemplate.Values(date: sessionDate)
        v.iseq = o.iseq
        v.metadata = o.nameMetadata ?? o.metadata
        var name = NameTemplate.render(sessionName, v).replacingOccurrences(of: "/", with: "-")
        if o.transliterate { name = NameTemplate.transliterate(name) }
        if name.isEmpty { name = L("Import ") + NameTemplate.render("{datum}", v) }
        let root = Session.unique(parent.appendingPathComponent(name, isDirectory: true))
        let folders = Dictionary(uniqueKeysWithValues: SessionFolderRole.allCases.map { ($0, $0.defaultName) })
        let session = Session(root: root, manifest: SessionManifest(name: root.lastPathComponent, folders: folders))
        var no = o
        no.backup = nil
        var p = plan(infos: infos, session: session, options: no, into: nil)
        p.filtered = filtered
        p.newSessionRoot = root
        p.newSessionRoots = [root]
        p.dayRoots = [root]
        p.sessionNameTaken = root.lastPathComponent != name
        p.nextISeq = IngestSequence.advance(o.iseq, by: 1)
        if let b = o.backup {
            let broot = b.appendingPathComponent(root.lastPathComponent, isDirectory: true)
            p.newSessionBackup = b
            for i in p.items.indices {
                let rel = String(p.items[i].target.path.dropFirst(root.path.count + 1))
                p.items[i].backup = broot.appendingPathComponent(rel)
            }
        }
        return p
    }

    /// Bestehende Session je Aufnahmetag: eine Session direkt in `parent`, in die laut Import-Protokoll bisher nur
    /// Aufnahmen dieses einen Tages kopiert wurden (gemischte Sessions zählen nicht). Gibt es mehrere, die mit den
    /// meisten Aufnahmen. `day` macht aus dem Aufnahmezeitpunkt den Schlüssel des Tages.
    static func daySessions(_ log: ImportLog?, in parent: URL, day: (Date) -> String) -> [String: URL] {
        guard let log else { return [:] }
        // Im Protokoll stehen die Pfade so, wie sie beim Kopieren hießen (/private/tmp und /tmp gleichwertig).
        let prefixes = Set([parent.path, parent.standardizedFileURL.path, parent.resolvingSymlinksInPath().path].map { $0 + "/" })
        var days: [String: [String: Int]] = [:]   // Session-Ordner → Tag → Anzahl
        for (key, target) in log.entries {
            let parts = key.split(separator: "|")
            guard let prefix = prefixes.first(where: { target.hasPrefix($0) }),
                  parts.count >= 3, let t = TimeInterval(parts[parts.count - 2]), t > 0,
                  let name = target.dropFirst(prefix.count).split(separator: "/").first else { continue }
            days[String(name), default: [:]][day(Date(timeIntervalSince1970: t)), default: 0] += 1
        }
        var best: [String: (root: URL, count: Int)] = [:]
        for (name, perDay) in days where perDay.count == 1 {
            let (d, n) = perDay.first!
            let root = parent.appendingPathComponent(name, isDirectory: true)
            guard (try? Session.open(root)) != nil, n > (best[d]?.count ?? 0) else { continue }
            best[d] = (root, n)
        }
        return best.mapValues(\.root)
    }

    /// Plant den Import einzelner Dateien und Ordner, z. B. aus dem Finder gezogen.
    /// `into`: Zielordner statt des Capture-Ordners; der Unterordner aus `options.folder` kommt darunter.
    public static func plan(dropped: [URL], session: Session, options o: Options, into: URL? = nil) -> SessionImport {
        var files: [URL] = []
        for u in dropped {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if dir.boolValue { files += Session.imagesRecursive(in: u) }
            else if MediaTypes.allMediaExtensions.contains(u.pathExtension.lowercased()) { files.append(u) }
        }
        // Was schon in der Session liegt, nicht noch einmal kopieren.
        files = files.filter { session.store($0).hasPrefix("/") }
        return plan(files: files, session: session, options: o, into: into)
    }

    static func plan(files: [URL], session: Session, options o: Options, into: URL? = nil) -> SessionImport {
        let (infos, filtered) = scan(files, o)
        var p = plan(infos: infos, session: session, options: o, into: into)
        p.filtered = filtered
        return p
    }

    /// Liest die Aufnahmedaten und wendet die Filter an; liefert auch, wie viele weggefallen sind.
    static func scan(_ files: [URL], _ o: Options) -> ([PhotoInfo], Int) {
        var list = files.filter { o.fileTypes.accepts($0) }
        if let only = o.only {
            let keep = Set(only.map(key))
            list = list.filter { keep.contains(key($0)) }
        }
        var infos = Library.scan(list)
        // Dateien, die ImageIO nicht lesen kann, trotzdem mitnehmen (Datum dann vom Dateisystem).
        let read = Set(infos.map(\.url))
        infos += list.filter { !read.contains($0) }.compactMap(PhotoInfo.stub)
        if let set = o.stars {
            infos = infos.filter { i in
                let s = stars(i, o)
                if i.isVideo && o.includeUnratedVideos && s == 0 && !set.isEmpty { return true }
                return set.contains(s)
            }
        } else if o.minStars > 0 {
            infos = infos.filter { i in
                let s = stars(i, o)
                if i.isVideo && o.includeUnratedVideos && s == 0 { return true }
                return s >= o.minStars
            }
        }
        return (infos, files.count - infos.count)
    }

    static func stars(_ i: PhotoInfo, _ o: Options) -> Int {
        override(i.url, o) ?? o.ratingLookup?(i) ?? Library.rating(for: i).stars
    }

    /// Pfad ohne Umwege über Symlinks (/var → /private/var), damit Auswahl und Bewertungen passen.
    static func key(_ u: URL) -> String { u.resolvingSymlinksInPath().path }

    static func override(_ u: URL, _ o: Options) -> Int? {
        guard !o.ratings.isEmpty else { return nil }
        let k = key(u)
        return o.ratings.first { key($0.key) == k }?.value
    }

    static func plan(infos: [PhotoInfo], session: Session, options o: Options, into: URL?) -> SessionImport {
        var dates: [URL: Date] = [:]
        for i in infos { if let d = i.date { dates[i.url] = d } }
        func date(_ f: URL) -> Date {
            dates[f] ?? (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
        }
        let infoByURL = Dictionary(infos.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        let fm = FileManager.default
        var items: [Item] = []
        var used = Set<String>()
        var counters: [String: Int] = [:]
        var folders: [URL] = []
        var videoFolders: [URL] = []
        // RAW und JPEG mit gleichem Namen bekommen dieselbe Nummer.
        var pairSeqn: [String: String] = [:]
        var seqnCount = 0
        let usesSeqn = NameTemplate.uses(o.name, NameTemplate.seqnKeys) || NameTemplate.uses(o.folder, NameTemplate.seqnKeys)
        let sorted = infos.map { ($0.url, date($0.url)) }
            .sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.lastPathComponent < $1.0.lastPathComponent }
        for (f, d) in sorted {
            let logKey = infoByURL[f].map(ImportLog.key)
            if o.skipExisting, let k = logKey, let prev = o.importLog?.target(forKey: k, source: f),
               o.importedWithin.map({ prev.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path + "/") }) ?? true {
                // Schon früher importiert: keine Nummer verbrauchen.
                items.append(Item(source: f, target: prev, backup: nil, skip: true, rating: nil, size: size(f) ?? 0,
                                  logKey: k, alreadyImported: true))
                continue
            }
            var v = NameTemplate.Values(session: session.name, date: d)
            v.original = f.deletingPathExtension().lastPathComponent
            v.metadata = o.nameMetadata ?? o.metadata
            v.iseq = IngestSequence.advance(o.iseq, by: 0)
            let pair = f.deletingPathExtension().path
            if let s = pairSeqn[pair] {
                v.seqn = s
            } else {
                v.seqn = IngestSequence.advance(o.seqn, by: seqnCount)
                pairSeqn[pair] = v.seqn
                if usesSeqn { seqnCount += 1 }
            }
            let isVid = MediaTypes.isVideo(f)
            let base = into ?? (isVid ? session.baseURL(.videos) : session.baseURL(.capture))
            var sub = NameTemplate.render(o.folder, v)
            if o.transliterate { sub = NameTemplate.transliterate(sub) }
            let dir = sub.isEmpty ? base : base.appendingPathComponent(sub, isDirectory: true)
            if isVid && into == nil {
                if !videoFolders.contains(dir) { videoFolders.append(dir) }
            } else {
                if !folders.contains(dir) { folders.append(dir) }
            }
            counters[dir.path, default: 0] += 1
            v.counter = counters[dir.path]!
            var name = NameTemplate.render(o.name, v)
            if o.transliterate { name = NameTemplate.transliterate(name) }
            if name.isEmpty { name = v.original }
            let ext = f.pathExtension
            var target = dir.appendingPathComponent(name + "." + ext)
            let fsize = size(f) ?? 0
            var skip = false
            if fm.fileExists(atPath: target.path) {
                // Schon importiert? Auch unter NAME_2, NAME_3 … (früherer Namenskonflikt).
                var k = 2, cand = target
                while o.skipExisting && fm.fileExists(atPath: cand.path) && !skip {
                    if size(cand) == fsize && !used.contains(cand.path) { skip = true; target = cand }
                    cand = dir.appendingPathComponent("\(name)_\(k).\(ext)")
                    k += 1
                }
                if !skip { target = Session.unique(target) }
            }
            // Zwei Quelldateien mit demselben Zielnamen (z. B. zwei Kartenordner 100NZ_8 / 101NZ_8).
            var i = 2
            while !skip && used.contains(target.path) {
                target = dir.appendingPathComponent("\(name)_\(i).\(ext)")
                i += 1
            }
            used.insert(target.path)
            var bk: URL?
            if let b = o.backup {
                bk = (sub.isEmpty ? b : b.appendingPathComponent(sub)).appendingPathComponent(target.lastPathComponent)
            }
            let rating = infoByURL[f].map { stars($0, o) } ?? override(f, o)
            items.append(Item(source: f, target: target, backup: bk, skip: skip, rating: rating, size: fsize, logKey: logKey))
        }
        var p = SessionImport(items: items, folders: folders,
                              nextSeqn: IngestSequence.advance(o.seqn, by: seqnCount),
                              nextISeq: IngestSequence.advance(o.iseq, by: 0))
        p.videoFolders = videoFolders
        p.metadata = o.metadata
        p.addKeywords = o.addKeywords
        p.importLog = o.importLog
        return p
    }

    /// Größe der Datei selbst, auch wenn `u` ein Symlink ist.
    static func size(_ u: URL) -> Int? {
        (try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    /// Kopiert alle Dateien samt XMP-Sidecar parallel und schreibt Sterne, Vorlage und Originalnamen ins XMP der Kopie;
    /// legt vorher die neue Session an. `progress(erledigt, gesamt)`. Liefert die importierten Ziele.
    /// `shouldStop` wird vor jeder Datei gefragt; dann bleibt es bei dem, was schon kopiert ist.
    public func run(workers: Int = 4,
                    progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in },
                    byteProgress: (@Sendable (Int64, Int64) -> Void)? = nil,
                    shouldStop: @escaping @Sendable () -> Bool = { false },
                    warning: @escaping @Sendable (String) -> Void = { _ in }) throws -> [URL] {
        let fm = FileManager.default
        let roots = newSessionRoots.isEmpty ? [newSessionRoot].compactMap({ $0 }) : newSessionRoots
        for root in roots {
            _ = try Session.create(name: root.lastPathComponent, in: root.deletingLastPathComponent())
        }
        for root in roots + joinedSessionRoots {
            if let b = newSessionBackup, !fm.fileExists(atPath: b.appendingPathComponent(root.lastPathComponent).path) {
                _ = try Session.create(name: root.lastPathComponent, in: b)
            }
        }
        let todo = items.filter { !$0.skip }
        if todo.isEmpty {
            try? importLog?.save()
            return []
        }

        // Zielordner vorab einmalig anlegen, damit Worker nicht um createDirectory konkurrieren.
        var createdDirs = Set<String>()
        for it in todo {
            for t in [it.target] + [it.backup].compactMap({ $0 }) {
                let dir = t.deletingLastPathComponent()
                if createdDirs.insert(dir.path).inserted {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                }
            }
        }

        let totalBytes = todo.reduce(Int64(0)) { acc, it in
            acc + Int64(it.size) * (it.backup != nil ? 2 : 1)
        }
        let stateLock = NSLock()
        let sidecarLock = NSLock()
        var log = importLog
        var done: [URL] = []
        var errors: [String] = []
        var completed = 0
        var copiedBytes: Int64 = 0

        let workerCount = min(max(workers, 1), todo.count)
        let queue = DispatchQueue(label: "PhotoSort.SessionImport", qos: .userInitiated, attributes: .concurrent)
        let sem = DispatchSemaphore(value: workerCount)
        let group = DispatchGroup()

        for it in todo {
            if shouldStop() { break }
            sem.wait()
            if shouldStop() {
                sem.signal()
                break
            }
            group.enter()
            queue.async {
                defer {
                    sem.signal()
                    group.leave()
                }
                if shouldStop() { return }
                let localFM = FileManager()
                do {
                    // Ein Symlink auf der Karte würde sonst als Symlink kopiert; die „Kopie“ verschwände mit der Karte.
                    let source = it.source.resolvingSymlinksInPath()
                    for (k, planned) in ([it.target] + [it.backup].compactMap({ $0 })).enumerated() {
                        var t = planned
                        if localFM.fileExists(atPath: t.path) {
                            // Gleicher Inhalt: dieselbe Aufnahme ist schon da (Größe allein reicht nicht, unkomprimierte
                            // RAWs sind oft alle gleich groß). Sonst liegt dort eine andere Datei: nie
                            // überschreiben und nie als importiert zählen. Die Sicherung bekommt einen freien Namen.
                            if Self.size(t) == it.size, localFM.contentsEqual(atPath: source.path, andPath: t.path) { continue }
                            guard k > 0 else { throw PhotoSortError.message(L("\(t.lastPathComponent) gibt es im Ziel schon")) }
                            t = Session.unique(t)
                        }
                        try localFM.copyItem(at: source, to: t)
                        guard Self.size(t) == it.size else {
                            try? localFM.removeItem(at: t)
                            throw PhotoSortError.message(L("Kopie unvollständig"))
                        }
                        let side = Library.sidecarURL(for: it.source)
                        let tside = Library.sidecarURL(for: t)
                        // RAW und JPEG teilen sich ggf. ein Sidecar; Zugriff seriell absichern.
                        sidecarLock.lock()
                        do {
                            if localFM.fileExists(atPath: side.path), !localFM.fileExists(atPath: tside.path) {
                                try localFM.copyItem(at: side, to: tside)
                            }
                            try self.writeXMP(it, tside)
                            sidecarLock.unlock()
                        } catch {
                            // Das Bild selbst ist kopiert; die Sicherungskopie darf daran nicht scheitern.
                            sidecarLock.unlock()
                            warning("\(t.lastPathComponent): \(error.localizedDescription)")
                        }
                        stateLock.lock()
                        copiedBytes += Int64(it.size)
                        stateLock.unlock()
                    }
                    stateLock.lock()
                    done.append(it.target)
                    if let k = it.logKey { log?.add(key: k, target: it.target) }
                    completed += 1
                    let c = completed
                    let cb = copiedBytes
                    stateLock.unlock()
                    progress(c, todo.count)
                    byteProgress?(cb, totalBytes)
                } catch {
                    stateLock.lock()
                    errors.append("\(it.source.lastPathComponent): \(error.localizedDescription)")
                    completed += 1
                    let c = completed
                    let cb = copiedBytes
                    stateLock.unlock()
                    progress(c, todo.count)
                    byteProgress?(cb, totalBytes)
                }
            }
        }
        group.wait()

        try? log?.save()
        if !errors.isEmpty && done.isEmpty { throw PhotoSortError.message(L("Import fehlgeschlagen: ") + errors.joined(separator: "; ")) }
        // Reihenfolge des Plans, nicht die zufällige der parallelen Kopien.
        let finished = Set(done)
        return todo.map(\.target).filter { finished.contains($0) }
    }

    func writeXMP(_ it: Item, _ sidecar: URL) throws {
        let renamed = it.source.deletingPathExtension().lastPathComponent != it.target.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        let hasSidecar = fm.fileExists(atPath: sidecar.path)
        let needRating = (it.rating ?? 0) != 0
        guard !metadata.isEmpty || renamed || needRating else { return }
        // Ohne geändertes Sidecar nichts anlegen, wenn es nichts zu schreiben gibt.
        if !hasSidecar && metadata.isEmpty && !renamed && !needRating { return }
        try XMPSidecar.update(sidecar) { meta in
            if let r = it.rating,
               r != 0 || CGImageMetadataCopyTagWithPath(meta, nil, "xmp:Rating" as CFString) != nil {
                CGImageMetadataSetValueWithPath(meta, nil, "xmp:Rating" as CFString, String(r) as CFString)
            }
            // RAW und JPEG teilen sich ein Sidecar; der Name der RAW gewinnt.
            let raw = MediaTypes.rawExtensions.contains(it.source.pathExtension.lowercased())
            if renamed, raw || CGImageMetadataCopyTagWithPath(meta, nil, "xmpMM:PreservedFileName" as CFString) == nil {
                CGImageMetadataSetValueWithPath(meta, nil, "xmpMM:PreservedFileName" as CFString,
                                                it.source.lastPathComponent as CFString)
            }
            XMPSidecar.apply(metadata, addKeywords: addKeywords, to: meta)
        }
    }
}
