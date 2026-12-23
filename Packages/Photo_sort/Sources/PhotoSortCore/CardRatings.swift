import Foundation

/// Sterne, die beim Sichten auf der Speicherkarte vergeben werden. Die Karte bleibt unverändert: Die App
/// merkt sich die Sterne in `Application Support/Landscape Post/Karten/<Karte>.json` und schreibt sie erst
/// beim Import ins XMP der Kopie. Schlüssel ist der Dateiname ohne Endung und die Aufnahmezeit: Die Z8
/// wiederholt Dateinamen, wenn ihr Zähler überläuft, und RAW und JPEG eines Bilds teilen sich die Sterne.
public struct CardRatings: Sendable {
    public struct Entry: Codable, Sendable {
        public var stars: Int
        public var seen: Date
    }

    /// Kennung der Karte (Volume-UUID, sonst Pfad).
    public let id: String
    public private(set) var entries: [String: Entry] = [:]
    let url: URL

    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/Karten", isDirectory: true)
    }

    /// Ordner mit `DCIM`, zu dem `url` gehört (die Karte), oder nil. Als Karte zählt ein Volume (nicht das
    /// Startvolume) mit `DCIM` auf oberster Ebene; `LP_CARD_ANY=1` lässt für Tests jeden Ordner mit `DCIM` zu.
    public static func cardRoot(of url: URL) -> URL? {
        var u = url.standardizedFileURL
        while u.path != "/" {
            if u.lastPathComponent == "DCIM" {
                let parent = u.deletingLastPathComponent()
                if ProcessInfo.processInfo.environment["LP_CARD_ANY"] != nil { return parent }
                let vol = (try? parent.resourceValues(forKeys: [.volumeURLKey]))?.volume
                if let vol, vol.standardizedFileURL.path == parent.standardizedFileURL.path, parent.path != "/" { return parent }
                return nil
            }
            if FileManager.default.fileExists(atPath: u.appendingPathComponent("DCIM").path) {
                return cardRoot(of: u.appendingPathComponent("DCIM"))
            }
            u = u.deletingLastPathComponent()
        }
        return nil
    }

    public static func cardID(_ root: URL) -> String {
        if let uuid = (try? root.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString,
           ProcessInfo.processInfo.environment["LP_CARD_ANY"] == nil {
            return uuid
        }
        return NameTemplate.safe(root.path.replacingOccurrences(of: "/", with: "_"))
    }

    /// Bewertungen der Karte, zu der `url` gehört; nil, wenn `url` auf keiner Karte liegt.
    public static func forCard(containing url: URL) -> CardRatings? {
        cardRoot(of: url).map { CardRatings(id: cardID($0)) }
    }

    /// Bewertungen für einen Ordner, der wie eine Karte gesichtet wird (z. B. Kopie der Karte auf der SSD);
    /// der Ordner bleibt ebenso unverändert.
    public static func forFolder(_ url: URL) -> CardRatings {
        CardRatings(id: "Ordner" + NameTemplate.safe(url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "_")))
    }

    /// Karte, zu der `url` gehört, sonst der Ordner, wenn er schon gesichtet wurde.
    public static func forSource(_ url: URL) -> CardRatings? {
        if let c = forCard(containing: url) { return c }
        let f = forFolder(url)
        return f.entries.isEmpty ? nil : f
    }

    public init(id: String, directory: URL = CardRatings.directory) {
        self.id = id
        url = directory.appendingPathComponent(id + ".json")
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        entries = StoreFile.load([String: Entry].self, from: url, decoder: dec) ?? [:]
    }

    public static func key(_ info: PhotoInfo) -> String {
        let t = Int(info.date?.timeIntervalSince1970 ?? 0)
        return "\(info.url.deletingPathExtension().lastPathComponent)|\(t)"
    }

    public func stars(_ info: PhotoInfo) -> Int? { entries[Self.key(info)]?.stars }

    public mutating func set(_ stars: Int, for info: PhotoInfo) {
        entries[Self.key(info)] = Entry(stars: stars, seen: Date())
    }

    /// Setzt einen Eintrag auf einen früheren Stand; `nil` entfernt ihn (dann gilt wieder die Kamera-Bewertung).
    public mutating func restore(_ stars: Int?, forKey key: String) {
        entries[key] = stars.map { Entry(stars: $0, seen: Date()) }
    }

    /// Markiert Dateien als noch vorhanden und vergisst, was 60 Tage nicht mehr gesehen wurde.
    public mutating func touch(_ infos: [PhotoInfo]) {
        let now = Date()
        for i in infos { if entries[Self.key(i)] != nil { entries[Self.key(i)]!.seen = now } }
        entries = entries.filter { now.timeIntervalSince($0.value.seen) < 60 * 86400 }
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        try StoreFile.write(enc.encode(entries), to: url)
    }

    /// Bewertung beim Import: gespeicherte Sterne, sonst XMP neben der Datei oder die Kamera-Bewertung.
    public var lookup: @Sendable (PhotoInfo) -> Int? {
        let e = entries
        return { e[Self.key($0)]?.stars }
    }
}
