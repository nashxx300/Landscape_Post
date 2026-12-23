import Foundation
import ImageIO

/// IPTC-Felder der Metadatenvorlage.
public enum MetaField: String, Codable, CaseIterable, Sendable {
    case event, keywords, description, sublocation, city, state, country, countryCode, creator, copyright

    public var title: String {
        switch self {
        case .event: L("Anlass")
        case .keywords: L("Stichwörter")
        case .description: L("Beschreibung")
        case .sublocation: L("Ort")
        case .city: L("Stadt")
        case .state: L("Region")
        case .country: L("Land")
        case .countryCode: L("Ländercode")
        case .creator: L("Fotograf")
        case .copyright: L("Copyright")
        }
    }

    /// Platzhalter ohne Klammern, klein (deutsch zuerst, dann englisch).
    public var tokens: [String] {
        switch self {
        case .event: ["event"]
        case .keywords: ["stichwörter", "keywords", "keyw"]
        case .description: ["beschreibung", "caption"]
        case .sublocation: ["ort", "location", "loc", "sublocation"]
        case .city: ["stadt", "city"]
        case .state: ["region", "state"]
        case .country: ["land", "country", "cnty"]
        case .countryCode: ["ländercode", "countrycode"]
        case .creator: ["fotograf", "creator", "byline"]
        case .copyright: ["copyright"]
        }
    }

    /// Felder, die in einer Namensvorlage als Platzhalter vorkommen (z. B. {event}, {stadt}).
    public static func used(in template: String) -> Set<MetaField> {
        let t = template.lowercased()
        return Set(allCases.filter { f in f.tokens.contains { t.contains("{\($0)}") } })
    }

    enum Kind { case text, langAlt, bag, seq }

    /// XMP-Pfad und Art des Werts.
    var xmp: (path: String, kind: Kind) {
        switch self {
        case .event: ("Iptc4xmpExt:Event", .langAlt)
        case .keywords: ("dc:subject", .bag)
        case .description: ("dc:description", .langAlt)
        case .sublocation: ("Iptc4xmpCore:Location", .text)
        case .city: ("photoshop:City", .text)
        case .state: ("photoshop:State", .text)
        case .country: ("photoshop:Country", .text)
        case .countryCode: ("Iptc4xmpCore:CountryCode", .text)
        case .creator: ("dc:creator", .seq)
        case .copyright: ("dc:rights", .langAlt)
        }
    }
}

/// Stichwörter aus einem Feld: durch Komma oder Semikolon getrennt.
func keywordList(_ s: String) -> [String] {
    s.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// Metadatenvorlage: Jedes Feld hat einen Wert und ein Häkchen; nur angehakte Felder werden geschrieben.
public struct MetadataTemplate: Codable, Equatable, Sendable {
    public var values: [MetaField: String] = [:]
    public var enabled: Set<MetaField> = []
    /// Stichwörter zu vorhandenen ergänzen (sonst ersetzen).
    public var addKeywords = true
    /// Zuletzt benutzte Werte pro Feld (▼), neueste zuerst.
    public var recents: [MetaField: [String]] = [:]

    public init() {}

    /// Angehakte, nicht leere Felder.
    public var active: [MetaField: String] {
        var out: [MetaField: String] = [:]
        for f in enabled { if let v = values[f]?.trimmingCharacters(in: .whitespaces), !v.isEmpty { out[f] = v } }
        return out
    }

    public subscript(_ f: MetaField) -> String {
        get { values[f] ?? "" }
        set { values[f] = newValue }
    }

    /// Merkt sich die aktiven Werte als zuletzt benutzt (höchstens 10 pro Feld).
    public mutating func noteUsed() {
        for (f, v) in active {
            var r = recents[f] ?? []
            r.removeAll { $0 == v }
            r.insert(v, at: 0)
            recents[f] = Array(r.prefix(10))
        }
    }

    /// Kurzfassung für das Import-Blatt: „Event: Gruenfink · Stadt: Musterstadt“.
    public var summary: String {
        let a = active
        let parts = MetaField.allCases.compactMap { f in a[f].map { "\(f.title): \($0)" } }
        return parts.isEmpty ? L("keine") : parts.joined(separator: " · ")
    }

    // MARK: Ablage

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post", isDirectory: true)
    }

    /// Ordner für benannte Vorlagen (Sichern … / Laden …).
    public static var directory: URL { supportDirectory.appendingPathComponent("Metadaten-Vorlagen", isDirectory: true) }

    /// Die aktuelle, app-weite Vorlage.
    public static var currentURL: URL { supportDirectory.appendingPathComponent("Metadaten.json") }

    public static func load(from url: URL = currentURL) -> MetadataTemplate {
        StoreFile.load(MetadataTemplate.self, from: url) ?? MetadataTemplate()
    }

    public func save(to url: URL = currentURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try StoreFile.write(enc.encode(self), to: url)
    }
}

/// Liest und schreibt XMP-Sidecars; was die App nicht kennt, bleibt erhalten.
public enum XMPSidecar {
    static let namespaces: [(prefix: String, uri: String)] = [
        ("xmp", "http://ns.adobe.com/xap/1.0/"),
        ("xmpMM", "http://ns.adobe.com/xap/1.0/mm/"),
        ("dc", "http://purl.org/dc/elements/1.1/"),
        ("photoshop", "http://ns.adobe.com/photoshop/1.0/"),
        ("Iptc4xmpCore", "http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"),
        ("Iptc4xmpExt", "http://iptc.org/std/Iptc4xmpExt/2008-02-29/"),
    ]

    static func uri(_ prefix: String) -> CFString { namespaces.first { $0.prefix == prefix }!.uri as CFString }

    /// Größtes Sidecar, das gelesen wird. Echte XMP-Dateien haben wenige KB.
    public static let maxBytes = 16 << 20

    /// Inhalt des Sidecars; `nil`, wenn es fehlt oder größer als `maxBytes` ist.
    public static func data(_ sidecar: URL) -> Data? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: sidecar.path))?[.size] as? Int,
              size <= maxBytes else { return nil }
        return try? Data(contentsOf: sidecar)
    }

    /// Öffnet das Sidecar zum Ändern (leer, wenn es noch keins gibt) und schreibt es danach zurück.
    public static func update(_ sidecar: URL, _ change: (CGMutableImageMetadata) -> Void) throws {
        let meta: CGMutableImageMetadata
        if let data = data(sidecar), let m = CGImageMetadataCreateFromXMPData(data as CFData),
           let mm = CGImageMetadataCreateMutableCopy(m) {
            meta = mm
        } else if let size = (try? FileManager.default.attributesOfItem(atPath: sidecar.path))?[.size] as? Int, size > 0 {
            // Vorhanden, aber nicht lesbar (z. B. von einem anderen Programm): nicht durch ein leeres ersetzen.
            throw PhotoSortError.message(L("XMP \(sidecar.lastPathComponent) ist nicht lesbar und bleibt unverändert"))
        } else {
            meta = CGImageMetadataCreateMutable()
        }
        for ns in namespaces {
            var err: Unmanaged<CFError>?
            CGImageMetadataRegisterNamespaceForPrefix(meta, ns.uri as CFString, ns.prefix as CFString, &err)
        }
        change(meta)
        guard let out = CGImageMetadataCreateXMPData(meta, nil) else {
            throw PhotoSortError.message(L("XMP für \(sidecar.lastPathComponent) konnte nicht erzeugt werden"))
        }
        try (out as Data).write(to: sidecar, options: .atomic)
    }

    static func set(_ meta: CGMutableImageMetadata, _ path: String, _ kind: MetaField.Kind, _ values: [String]) {
        let parts = path.split(separator: ":").map(String.init)
        let type: CGImageMetadataType
        let value: CFTypeRef
        switch kind {
        case .text:
            CGImageMetadataSetValueWithPath(meta, nil, path as CFString, values.first! as CFString)
            return
        case .langAlt:
            // Sprachvarianten lassen sich nur über den Pfad mit Sprachkennung anlegen.
            CGImageMetadataRemoveTagWithPath(meta, nil, path as CFString)
            CGImageMetadataSetValueWithPath(meta, nil, (path + "[x-default]") as CFString, values.first! as CFString)
            return
        case .bag:
            type = .arrayUnordered
            value = values as CFArray
        case .seq:
            type = .arrayOrdered
            value = values as CFArray
        }
        CGImageMetadataRemoveTagWithPath(meta, nil, path as CFString)
        if let tag = CGImageMetadataTagCreate(uri(parts[0]), parts[0] as CFString, parts[1] as CFString, type, value) {
            CGImageMetadataSetTagWithPath(meta, nil, path as CFString, tag)
        }
    }

    /// Schreibt die Felder der Vorlage. Stichwörter werden ergänzt oder ersetzt.
    public static func apply(_ fields: [MetaField: String], addKeywords: Bool, to meta: CGMutableImageMetadata) {
        for (f, v) in fields {
            let (path, kind) = f.xmp
            switch f {
            case .keywords:
                var list = keywordList(v)
                if addKeywords {
                    let old = strings(meta, path)
                    list = old + list.filter { !old.contains($0) }
                }
                if !list.isEmpty { set(meta, path, .bag, list) }
            case .creator:
                set(meta, path, kind, keywordList(v))
            default:
                set(meta, path, kind, [v])
            }
        }
    }

    /// Werte eines Felds (Text, Liste oder Sprachvarianten).
    public static func strings(_ meta: CGImageMetadata, _ path: String) -> [String] {
        guard let tag = CGImageMetadataCopyTagWithPath(meta, nil, path as CFString),
              let v = CGImageMetadataTagCopyValue(tag) else { return [] }
        if let s = v as? String { return [s] }
        if let a = v as? [Any] {
            return a.compactMap { x in
                if let s = x as? String { return s }
                if CFGetTypeID(x as CFTypeRef) == CGImageMetadataTagGetTypeID() {
                    return CGImageMetadataTagCopyValue(x as! CGImageMetadataTag) as? String
                }
                return nil
            }
        }
        return []
    }

    /// Liest ein Sidecar (für Prüfungen und Anzeige).
    public static func read(_ sidecar: URL) -> CGImageMetadata? {
        guard let data = data(sidecar) else { return nil }
        return CGImageMetadataCreateFromXMPData(data as CFData)
    }

    /// Wert eines Felds der Vorlage aus einem Sidecar.
    public static func value(_ f: MetaField, in sidecar: URL) -> [String] {
        guard let m = read(sidecar) else { return [] }
        return strings(m, f.xmp.path)
    }
}

/// App-weite Import-Einstellungen, die über alle Sessions gelten: Zähler,
/// Ziel und Benennung des letzten Imports.
public struct IngestSettings: Codable, Equatable, Sendable {
    /// Nächster Wert von {seqn}.
    public var seqn = "0001"
    /// Nächster Wert von {iseq}.
    public var iseq = "001"
    /// Primärziel: Ordner, in dem neue Sessions entstehen.
    public var primary: String?
    /// Sekundärziel (Sicherung), nur wenn `useSecondary`.
    public var secondary: String?
    public var useSecondary = false
    public var sessionName = "{datesortdash}_{event}"
    /// Steht ein Datum im Namen: je Aufnahmetag eine eigene Sitzung statt einer für den ganzen Import.
    public var sessionPerDay = false
    public var rename = true
    public var fileName = "{event}_{datesortdash}_{seqn}"
    /// Welche Sterne importiert werden (-1 = abgelehnt, 0 = ohne Sterne). Vorgabe:
    /// 1 Stern = Ausschuss, nicht importieren.
    public var stars: Set<Int> = [2, 3, 4, 5]
    public var fileTypes = SessionImport.FileTypes.all
    public var transliterate = false
    public var applyMetadata = true
    /// Schon importierte überspringen (Import-Protokoll).
    public var onlyNew = true
    /// Importierte Dateien nach erfolgreichem Kopieren von der Karte löschen.
    public var deleteAfterImport = false
    /// Karte nach dem Import auswerfen.
    public var eject = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let d = IngestSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seqn = try c.decodeIfPresent(String.self, forKey: .seqn) ?? d.seqn
        iseq = try c.decodeIfPresent(String.self, forKey: .iseq) ?? d.iseq
        primary = try c.decodeIfPresent(String.self, forKey: .primary)
        secondary = try c.decodeIfPresent(String.self, forKey: .secondary)
        useSecondary = try c.decodeIfPresent(Bool.self, forKey: .useSecondary) ?? d.useSecondary
        sessionName = try c.decodeIfPresent(String.self, forKey: .sessionName) ?? d.sessionName
        // Einstellungen von vor 1.2.1 kannten nur „je Tag“; dabei bleibt es für sie.
        sessionPerDay = try c.decodeIfPresent(Bool.self, forKey: .sessionPerDay) ?? true
        rename = try c.decodeIfPresent(Bool.self, forKey: .rename) ?? d.rename
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? d.fileName
        if let set = try c.decodeIfPresent(Set<Int>.self, forKey: .stars) {
            stars = set
        } else if let min = try decoder.container(keyedBy: Legacy.self).decodeIfPresent(Int.self, forKey: .minStars) {
            stars = min > 0 ? Set(Swift.min(min, 5)...5) : IngestSettings.allStars   // früher „ab n ★“
        } else {
            stars = d.stars
        }
        fileTypes = try c.decodeIfPresent(SessionImport.FileTypes.self, forKey: .fileTypes) ?? d.fileTypes
        transliterate = try c.decodeIfPresent(Bool.self, forKey: .transliterate) ?? d.transliterate
        applyMetadata = try c.decodeIfPresent(Bool.self, forKey: .applyMetadata) ?? d.applyMetadata
        onlyNew = try c.decodeIfPresent(Bool.self, forKey: .onlyNew) ?? d.onlyNew
        deleteAfterImport = try c.decodeIfPresent(Bool.self, forKey: .deleteAfterImport) ?? d.deleteAfterImport
        eject = try c.decodeIfPresent(Bool.self, forKey: .eject) ?? d.eject
    }

    private enum Legacy: String, CodingKey { case minStars }

    /// Alle Stufen von abgelehnt bis 5 Sterne.
    public static let allStars = Set(-1...5)

    public static var url: URL { MetadataTemplate.supportDirectory.appendingPathComponent("Import.json") }

    public static func load(from url: URL = url) -> IngestSettings {
        StoreFile.load(IngestSettings.self, from: url) ?? IngestSettings()
    }

    public func save(to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try StoreFile.write(enc.encode(self), to: url)
    }
}
extension MetaField: CodingKeyRepresentable {}

extension XMPSidecar {
    /// Schreibt IPTC-Felder und Aufnahmezeit in eine fertige Bilddatei (JPEG, TIFF, PNG, HEIF), ohne die
    /// Bilddaten neu zu kodieren.
    public static func embed(_ fields: [MetaField: String], created: Date?, into url: URL) throws {
        guard !fields.isEmpty || created != nil else { return }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(src) else {
            throw PhotoSortError.cannotLoad(url)
        }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)." + url.pathExtension)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let dst = CGImageDestinationCreateWithURL(tmp as CFURL, type, 1, nil) else { throw PhotoSortError.cannotLoad(url) }
        let meta = CGImageMetadataCreateMutable()
        for ns in namespaces {
            var err: Unmanaged<CFError>?
            CGImageMetadataRegisterNamespaceForPrefix(meta, ns.uri as CFString, ns.prefix as CFString, &err)
        }
        apply(fields, addKeywords: false, to: meta)
        if let d = created {
            let f = ISO8601DateFormatter()
            f.timeZone = .current
            f.formatOptions = [.withInternetDateTime]
            CGImageMetadataSetValueWithPath(meta, nil, "photoshop:DateCreated" as CFString, f.string(from: d) as CFString)
        }
        if (type as String) == "public.png" {
            // PNG übernimmt XMP nur beim Neuschreiben; es ist verlustfrei, also unbedenklich.
            guard let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw PhotoSortError.cannotLoad(url) }
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil)
            CGImageDestinationAddImageAndMetadata(dst, img, meta, props)
            guard CGImageDestinationFinalize(dst) else {
                throw PhotoSortError.message(L("Metadaten für \(url.lastPathComponent) konnten nicht geschrieben werden"))
            }
        } else {
            let opts: [CFString: Any] = [kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: true]
            var err: Unmanaged<CFError>?
            guard CGImageDestinationCopyImageSource(dst, src, opts as CFDictionary, &err) else {
                throw PhotoSortError.message(L("Metadaten für \(url.lastPathComponent) konnten nicht geschrieben werden"))
            }
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    }
}
