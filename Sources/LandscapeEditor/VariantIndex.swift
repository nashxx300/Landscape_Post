import Foundation
import LandscapeCore

/// Eine gespeicherte Variante im Überblick, ohne sie zu öffnen.
public struct VariantEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        /// Aus genau einer Aufnahme.
        case single
        /// Aus mehreren Aufnahmen.
        case series
    }
    public var id: URL { url }
    /// Paket der Variante.
    public let url: URL
    /// Dateiname ohne Endung.
    public let name: String
    public let kind: Kind
    /// Aufnahmen der Variante (nach dem Wiederfinden verschobener Dateien).
    public let photos: [URL]
    /// Vergleichsschlüssel der Aufnahmen, siehe `VariantIndex.key`.
    public let keys: Set<String>
    /// Neueste Änderung im Paket.
    public let modified: Date
    public let layerCount: Int
    public let adjustmentCount: Int
}

/// Überblick über die Varianten einer Session: welche Aufnahmen sie enthalten und wann sie zuletzt geändert wurden.
/// Unveränderte Pakete werden nicht neu gelesen.
public struct VariantIndex: Sendable {
    /// Alle lesbaren Varianten, zuletzt geänderte zuerst.
    public private(set) var entries: [VariantEntry] = []
    /// Wie oft `update` ein Paket gelesen hat (für Tests).
    public private(set) var loadCount = 0

    private struct Cached: Sendable {
        var modified: Date
        /// nil = nicht lesbar.
        var entry: VariantEntry?
        /// Aufnahmen, die beim Lesen vorhanden waren bzw. fehlten; ändert sich das, wird neu gelesen.
        var present: [String] = []
        var missing: [String] = []
    }
    private var cache: [URL: Cached] = [:]

    public init() {}

    /// Vergleich über den Pfad (Ordnerinhalte können relative URLs liefern, Varianten speichern absolute).
    public static func key(_ u: URL) -> String { u.standardizedFileURL.resolvingSymlinksInPath().path }

    /// Liest neue und geänderte Pakete, vergisst verschwundene. `relink` sucht verschobene Aufnahmen und wird nur
    /// gerufen, wenn eine fehlt.
    public mutating func update(_ packages: [URL], relink: ((inout Project) -> Void)? = nil) {
        var next: [URL: Cached] = [:]
        let fm = FileManager.default
        for u in packages {
            let k = u.standardizedFileURL
            let modified = Self.modified(u)
            if let c = cache[k], c.modified == modified,
               c.present.allSatisfy({ fm.fileExists(atPath: $0) }), !c.missing.contains(where: { fm.fileExists(atPath: $0) }) {
                next[k] = c
                continue
            }
            loadCount += 1
            var c = Cached(modified: modified, entry: nil)
            if var p = try? Project.load(from: u) {
                if let relink, p.frames.contains(where: { !fm.fileExists(atPath: $0.url.path) }) { relink(&p) }
                for f in p.frames {
                    if fm.fileExists(atPath: f.url.path) { c.present.append(f.url.path) } else { c.missing.append(f.url.path) }
                }
                c.entry = VariantEntry(url: u, name: u.deletingPathExtension().lastPathComponent,
                                       kind: p.frames.count == 1 ? .single : .series, photos: p.frames.map(\.url),
                                       keys: Set(p.frames.map { Self.key($0.url) }), modified: modified,
                                       layerCount: p.layers.count, adjustmentCount: p.allAdjustments.count)
            }
            next[k] = c
        }
        cache = next
        entries = next.values.compactMap(\.entry).sorted {
            $0.modified != $1.modified ? $0.modified > $1.modified
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Neueste Änderung im Paket: Das Datum des Ordners allein ändert sich nicht, wenn eine Maske überschrieben wird.
    static func modified(_ package: URL) -> Date {
        let fm = FileManager.default
        var newest = (try? fm.attributesOfItem(atPath: package.path))?[.modificationDate] as? Date ?? .distantPast
        let files = fm.enumerator(at: package, includingPropertiesForKeys: [.contentModificationDateKey])
        while let f = files?.nextObject() as? URL {
            if let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d > newest {
                newest = d
            }
        }
        return newest
    }

    /// Varianten, die die Aufnahme enthalten, zuletzt geänderte zuerst.
    public func variants(containing photo: URL) -> [VariantEntry] {
        let k = Self.key(photo)
        return entries.filter { $0.keys.contains(k) }
    }

    /// Zuletzt geänderte Variante mit dieser Aufnahme; `singleOnly`: nur Einzelbild-Varianten.
    public func latest(containing photo: URL, singleOnly: Bool = false) -> VariantEntry? {
        let k = Self.key(photo)
        return entries.first { $0.keys.contains(k) && (!singleOnly || $0.kind == .single) }
    }

    /// Varianten aus genau diesen Aufnahmen (Reihenfolge egal).
    public func variants(withExactly photos: [URL]) -> [VariantEntry] {
        let k = Set(photos.map(Self.key))
        return entries.filter { $0.keys == k }
    }

    /// Varianten mit mindestens einer dieser Aufnahmen, ohne `excluding`.
    public func variants(sharing photos: [URL], excluding: URL? = nil) -> [VariantEntry] {
        let k = Set(photos.map(Self.key)), skip = excluding.map(Self.key)
        return entries.filter { !$0.keys.isDisjoint(with: k) && Self.key($0.url) != skip }
    }

    /// Andere Fassungen: Varianten mit gemeinsamen Aufnahmen.
    public func siblings(of variant: URL) -> [VariantEntry] {
        let k = Self.key(variant)
        guard let e = entries.first(where: { Self.key($0.url) == k }) else { return [] }
        return variants(sharing: e.photos, excluding: variant)
    }
}
