import Foundation
import SQLite3

/// Vorhandene Fremd-Sessions lesen, ohne sie zu verändern (docs/Sessions.md §3.7):
/// - Sterne und Farbetikett aus den Einstellungsdateien `CaptureOne/Settings*/NAME.EXT.cos` neben den Bildern.
///   Sie sind verlässlicher als die XMP-Sidecars, die nicht immer nachgeführt werden.
/// - Alben und intelligente Alben aus der Datenbank `NAME.cosessiondb` (SQLite, nur lesend geöffnet).
public enum ForeignSession {
    public static let databaseExtension = "cosessiondb"

    // MARK: Einstellungsdateien

    /// Neueste Einstellungsdatei eines Bildes; nil, wenn es keine gibt.
    /// Mehrere `Settings…`-Ordner entstehen bei Versionswechseln des anderen Programms.
    public static func settingsURL(for image: URL) -> URL? {
        let name = image.lastPathComponent + ".cos"
        let fm = FileManager.default
        var best: (URL, Date)?
        for dir in settingsFolders(in: image.deletingLastPathComponent()) {
            let u = dir.appendingPathComponent(name)
            guard fm.fileExists(atPath: u.path) else { continue }
            let d = modified(u)
            if best == nil || d > best!.1 { best = (u, d) }
        }
        return best?.0
    }

    /// Sterne und Etikett der ersten Variante; nil, wenn die Datei fehlt oder keine Werte trägt.
    public static func rating(settings url: URL) -> Rating? {
        guard let data = XMPSidecar.data(url), let text = String(data: data, encoding: .utf8) else { return nil }
        let stars = value("Basic_Rating", in: text).flatMap { Int($0) }
        let color = value("Color_Tag_Index", in: text).flatMap { Int($0) }
        guard stars != nil || color != nil else { return nil }
        return Rating(stars: max(-1, min(5, stars ?? 0)), label: color.flatMap { colorLabels[$0] })
    }

    /// Fremder Farbindex → Etikett der App. Orange und Rosa gibt es bei uns nicht; sie werden
    /// dem nächsten Etikett zugeordnet.
    static let colorLabels: [Int: String] = [1: "Rot", 2: "Gelb", 3: "Gelb", 4: "Grün", 5: "Blau", 6: "Lila", 7: "Lila"]

    private static func value(_ key: String, in text: String) -> String? {
        guard let r = text.range(of: "K=\"\(key)\" V=\"") else { return nil }
        let rest = text[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// `Settings…`-Ordner unter `ORDNER/CaptureOne`; zwischengespeichert, weil die Bibliothek für jedes Bild fragt.
    private static func settingsFolders(in folder: URL) -> [URL] {
        let key = folder.standardizedFileURL.path
        cacheLock.lock()
        if let hit = folderCache[key], hit.time.timeIntervalSinceNow > -10 {
            cacheLock.unlock()
            return hit.dirs
        }
        cacheLock.unlock()
        let c1 = folder.appendingPathComponent("CaptureOne")
        let dirs = ((try? FileManager.default.contentsOfDirectory(at: c1, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Settings") }
        cacheLock.lock()
        folderCache[key] = (Date(), dirs)
        cacheLock.unlock()
        return dirs
    }

    nonisolated(unsafe) private static var folderCache: [String: (time: Date, dirs: [URL])] = [:]
    private static let cacheLock = NSLock()

    static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    // MARK: Datenbank

    /// Datenbank einer Session: ohne Konfliktkopien (`…_Conflict.cosessiondb`); bevorzugt die mit dem
    /// Namen des Ordners, sonst die neueste.
    public static func database(in root: URL) -> URL? {
        let items = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == databaseExtension && !$0.lastPathComponent.contains("_Conflict") }
        if let same = items.first(where: { $0.deletingPathExtension().lastPathComponent == root.lastPathComponent }) {
            return same
        }
        return items.max { modified($0) < modified($1) }
    }

    /// Alben und intelligente Alben einer Fremd-Session.
    public struct Collections: Sendable {
        /// Album → Bilder (auch außerhalb der Session; Bilder im Papierkorb fehlen).
        public var albums: [(name: String, files: [URL])] = []
        public var smartAlbums: [SmartAlbum] = []
        /// Intelligente Alben, deren Regeln die App nicht abbilden kann.
        public var skipped: [String] = []
        public var imageCount = 0
    }

    public static func collections(db: URL, root: URL) throws -> Collections {
        let sql = try SQLiteReader(db)
        let ent = Dictionary(sql.rows("SELECT ZNAME, Z_ENT FROM ZENTITIES").compactMap { r -> (String, Int)? in
            guard let n = r[0], let e = r[1].flatMap({ Int($0) }) else { return nil }
            return (n, e)
        }, uniquingKeysWith: { a, _ in a })
        var out = Collections()
        out.imageCount = sql.rows("SELECT count(*) FROM ZIMAGE WHERE coalesce(ZISTRASHED, 0) = 0").first?[0].flatMap { Int($0) } ?? 0

        // Orte: relativ zur Session oder absolut (Mac-Wurzel + Pfad).
        var locations: [String: URL] = [:]
        for r in sql.rows("SELECT Z_PK, ZMACROOT, ZRELATIVEPATH, ZISRELATIVE FROM ZPATHLOCATION") {
            guard let pk = r[0] else { continue }
            let rel = r[2] ?? "", macRoot = r[1] ?? ""
            if r[3] == "1" {
                locations[pk] = rel.isEmpty ? root : root.appendingPathComponent(rel)
            } else {
                locations[pk] = URL(fileURLWithPath: macRoot.isEmpty ? "/" : macRoot).appendingPathComponent(rel)
            }
        }

        if let album = ent["AlbumCollection"] {
            for a in sql.rows("SELECT Z_PK, ZNAME FROM ZCOLLECTION WHERE Z_ENT = \(album) ORDER BY ZCOLLECTIONINDEX, Z_PK") {
                guard let pk = a[0] else { continue }
                // Varianten im Album (neuere Versionen) und Bilder im Album (ältere) zusammen.
                let files = sql.rows("""
                    SELECT DISTINCT i.ZIMAGELOCATION, i.ZIMAGEFILENAME FROM ZIMAGE i
                    WHERE coalesce(i.ZISTRASHED, 0) = 0 AND (
                      i.Z_PK IN (SELECT v.ZIMAGE FROM ZVARIANTINCOLLECTION vc JOIN ZVARIANT v ON v.Z_PK = vc.ZVARIANT WHERE vc.ZCOLLECTION = \(pk))
                      OR i.Z_PK IN (SELECT ic.ZIMAGE FROM ZIMAGEINCOLLECTION ic WHERE ic.ZCOLLECTION = \(pk)))
                    ORDER BY i.ZIMAGEFILENAME
                    """).compactMap { r -> URL? in
                    guard let loc = r[0].flatMap({ locations[$0] }), let name = r[1] else { return nil }
                    return loc.appendingPathComponent(name).standardizedFileURL
                }
                out.albums.append((a[1] ?? L("Album"), files))
            }
        }

        if let smart = ent["SmartCollection"] {
            for a in sql.rows("SELECT ZNAME, ZSMARTCRITERIA FROM ZCOLLECTION WHERE Z_ENT = \(smart) ORDER BY ZCOLLECTIONINDEX, Z_PK") {
                let name = a[0] ?? L("Intelligentes Album")
                // „Alle Bilder“ ohne Regel gibt es in jeder solchen Session; das zeigt die Bibliothek ohnehin.
                guard let crit = a[1], !crit.isEmpty else { continue }
                if let rule = smartRule(crit) {
                    out.smartAlbums.append(SmartAlbum(name: name, rule: rule))
                } else {
                    out.skipped.append(name)
                }
            }
        }
        return out
    }

    /// Übersetzt die Regel eines intelligenten Albums (XML mit `<Condition>`-Einträgen, UND-verknüpft).
    /// Abbildbar: Sterne „ist 5“ (gleichbedeutend mit „mindestens 5“) und Farbetikett „ist“. Sonst nil.
    static func smartRule(_ xml: String) -> SmartRule? {
        if xml.contains("Kind=\"OR\"") { return nil }
        var rule = SmartRule()
        rule.rejected = .include
        var any = false
        for cond in xml.components(separatedBy: "<Condition").dropFirst() {
            guard cond.contains("Enabled=\"YES\"") else { continue }
            guard let key = tag("Key", cond), let op = tag("Operator", cond).flatMap({ Int($0) }),
                  let crit = tag("Criterion", cond) else { return nil }
            switch key {
            case "IB_I_BASIC_RATING":
                guard let n = Int(crit) else { return nil }
                // 0 = „ist“; nur bei 5 Sternen gleichbedeutend mit „mindestens“, was die App kennt.
                guard op == 0 && n == 5 else { return nil }
                rule.minStars = n
            case let k where k.contains("COLOR_TAG"):
                guard op == 0, let i = Int(crit), let l = colorLabels[i] else { return nil }
                rule.label = l
            default:
                return nil
            }
            any = true
        }
        return any ? rule : nil
    }

    private static func tag(_ name: String, _ s: String) -> String? {
        guard let a = s.range(of: "<\(name)>"), let b = s.range(of: "</\(name)>", range: a.upperBound..<s.endIndex) else { return nil }
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: Sessions suchen

    /// Eine gefundene Fremd-Session.
    public struct Found: Sendable, Hashable {
        public var root: URL
        public var database: URL
        /// Schon in Landscape Post geöffnet (eigene Steuerdatei daneben).
        public var adopted: Bool
        public var name: String { root.lastPathComponent }
    }

    /// Sucht Fremd-Sessions unterhalb eines Ordners (z. B. der externen Platte). Steigt nicht in die
    /// Ordner Capture, Selects, Output, Trash und CaptureOne einer Session ab.
    public static func findSessions(under base: URL, maxDepth: Int = 4) -> [Found] {
        var out: [Found] = []
        let fm = FileManager.default
        let skip: Set<String> = ["capture", "selects", "output", "trash", "captureone", "cache", "settings"]
        func walk(_ dir: URL, _ depth: Int) {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                     options: [.skipsHiddenFiles])) ?? []
            if items.contains(where: { $0.pathExtension.lowercased() == databaseExtension }), let db = database(in: dir) {
                out.append(Found(root: dir.standardizedFileURL, database: db,
                                 adopted: items.contains { $0.pathExtension == Session.fileExtension }))
            }
            guard depth < maxDepth else { return }
            for u in items {
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard v?.isDirectory == true, v?.isPackage != true,
                      !skip.contains(u.lastPathComponent.lowercased()) else { continue }
                walk(u, depth + 1)
            }
        }
        walk(base, 0)
        return out.sorted { $0.root.path.localizedStandardCompare($1.root.path) == .orderedAscending }
    }

    /// Anzahl der Bilder laut Datenbank (ohne Papierkorb); nil, wenn sie sich nicht lesen lässt.
    public static func imageCount(db: URL) -> Int? {
        guard let sql = try? SQLiteReader(db) else { return nil }
        return sql.rows("SELECT count(*) FROM ZIMAGE WHERE coalesce(ZISTRASHED, 0) = 0").first?[0].flatMap { Int($0) }
    }
}

/// Minimaler, nur lesender Zugriff auf eine SQLite-Datei; Werte kommen als Text.
final class SQLiteReader {
    private var db: OpaquePointer?

    init(_ url: URL) throws {
        // Nur lesen; `immutable` als Rückfall, falls die Platte schreibgeschützt ist oder eine Sperre fehlt.
        for query in ["mode=ro", "immutable=1"] {
            let uri = url.absoluteString + "?" + query
            if sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
               sqlite3_exec(db, "SELECT count(*) FROM sqlite_master", nil, nil, nil) == SQLITE_OK {
                return
            }
            sqlite3_close(db)
            db = nil
        }
        throw PhotoSortError.message(L("Fremde Datenbank lässt sich nicht lesen: \(url.lastPathComponent)"))
    }

    deinit { sqlite3_close(db) }

    func rows(_ sql: String) -> [[String?]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        let n = sqlite3_column_count(stmt)
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((0..<n).map { i in sqlite3_column_text(stmt, i).map { String(cString: $0) } })
        }
        return out
    }
}
