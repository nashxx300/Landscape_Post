import Foundation

/// Platzhalter in Ordner- und Dateinamen. Deutsche Namen und die englischen bedeuten
/// dasselbe, Groß- und Kleinschreibung zählt nicht: `Reise-{iseq}_{datesortdash}_{event}` funktioniert
/// genauso wie `Reise-{importnr}_{datum}_{event}`.
public enum NameTemplate {
    public struct Values: Sendable {
        public var original = ""
        public var session = ""
        public var project = ""
        public var date = Date()
        /// Laufende Nummer im Zielordner ({zähler}).
        public var counter = 1
        public var format = ""
        /// Name des Export-Rezepts ({rezept}).
        public var recipe = ""
        /// Bildzähler über alle Importe ({seqn}), schon mit Stellen formatiert.
        public var seqn = ""
        /// Importzähler ({iseq}), schon formatiert.
        public var iseq = ""
        /// IPTC-Felder aus der Metadatenvorlage.
        public var metadata: [MetaField: String] = [:]
        public init(session: String = "", date: Date = Date()) {
            self.session = session
            self.date = date
        }
    }

    /// Platzhalter → Bedeutung, für die Liste „Variablen …“. Der erste Name ist der deutsche.
    public static let help: [(tokens: [String], text: String)] = [
        (["{original}", "{filenamebase}"], L("Originalname ohne Endung")),
        (["{datum}", "{datesortdash}"], L("Aufnahmetag JJJJ-MM-TT")),
        (["{datumkurz}", "{datesort}"], L("Aufnahmetag JJJJMMTT")),
        (["{jahr}", "{year4}"], L("Jahr")),
        (["{monat}", "{month0}"], L("Monat 01–12")),
        (["{tag}", "{day0}"], L("Tag 01–31")),
        (["{zeit}", "{timesort}"], L("Aufnahmezeit HHMMSS")),
        (["{nr}", "{seqn}"], L("Bildzähler, läuft über alle Importe weiter")),
        (["{importnr}", "{iseq}"], L("Importzähler, +1 pro Import")),
        (["{zähler}"], L("Laufende Nummer im Zielordner (4-stellig)")),
        (["{bildnr}", "{frame}"], L("Bildnummer der Kamera aus dem Dateinamen")),
        (["{session}"], L("Name der Sitzung")),
        (["{event}"], L("IPTC Event")),
        (["{stadt}", "{city}"], L("IPTC Stadt")),
        (["{ort}", "{location}"], L("IPTC Ort (Sublocation)")),
        (["{region}", "{state}"], L("IPTC Bundesland/Region")),
        (["{land}", "{country}"], L("IPTC Land")),
        (["{variante}"], L("Name der Variante (Export)")),
        (["{format}"], L("Dateiformat (Export)")),
        (["{rezept}", "{recipe}"], L("Name des Export-Rezepts (Export)")),
    ]

    public static var tokens: [String] { help.map { $0.tokens[0] } }

    /// Kleingeschriebener Name ohne Klammern → Wert.
    static func values(_ v: Values) -> [String: String] {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: v.date)
        func two(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        let year = String(format: "%04d", c.year ?? 0)
        let date = "\(year)-\(two(c.month))-\(two(c.day))"
        let time = two(c.hour) + two(c.minute) + two(c.second)
        var m: [String: String] = [:]
        func set(_ keys: [String], _ val: String) { for k in keys { m[k] = val } }
        set(["original", "filenamebase", "fbas"], v.original)
        set(["session"], v.session)
        set(["variante", "projekt", "project"], v.project)
        set(["datum", "date", "datesortdash"], date)
        set(["datumkurz", "datesort"], year + two(c.month) + two(c.day))
        set(["jahr", "year", "year4", "yr4"], year)
        set(["year2", "yr2"], String(year.suffix(2)))
        set(["monat", "month0", "mn0"], two(c.month))
        set(["tag", "day0"], two(c.day))
        set(["zeit", "time", "timesort"], time)
        set(["zähler", "counter"], String(format: "%04d", v.counter))
        set(["format"], v.format)
        set(["rezept", "recipe"], v.recipe)
        set(["nr", "seqn", "sequence", "auto"], v.seqn)
        set(["importnr", "iseq", "ingestseq"], v.iseq)
        set(["bildnr", "frame", "fnum"], frameNumber(v.original))
        for f in MetaField.allCases {
            // Ein „/“ im Event darf keinen Unterordner anlegen.
            let val = (v.metadata[f] ?? "").replacingOccurrences(of: "/", with: "-")
            set(f.tokens, f == .keywords ? keywordList(val).joined(separator: "-") : val)
        }
        return m
    }

    /// Bildnummer der Kamera: die letzten vier Ziffern des Dateinamens (`_DSC0948` → `0948`).
    static func frameNumber(_ name: String) -> String {
        let digits = name.reversed().prefix { $0.isNumber }
        return String(String(digits.reversed()).suffix(4))
    }

    static let marker: Character = "\u{1}"
    static let separators: Set<Character> = ["_", "-", " ", "."]

    public static func render(_ template: String, _ v: Values) -> String {
        let map = values(v)
        var out = ""
        var i = template.startIndex
        while i < template.endIndex {
            if template[i] == "{", let close = template[i...].firstIndex(of: "}"),
               let val = map[template[template.index(after: i)..<close].lowercased()] {
                out += val.isEmpty ? String(marker) : val
                i = template.index(after: close)
            } else {
                out.append(template[i])
                i = template.index(after: i)
            }
        }
        // Unterordner dürfen "/" enthalten; jede Ebene einzeln säubern.
        return out.split(separator: "/", omittingEmptySubsequences: true)
            .map { safe(dropEmpty(String($0))) }
            .filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// Entfernt leere Platzhalter samt ihrer Trenner: `Foto_␁_2026` → `Foto_2026`, `Foto_2026_␁` → `Foto_2026`.
    static func dropEmpty(_ s: String) -> String {
        guard s.contains(marker) else { return s }
        var out: [Character] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            guard chars[i] == marker else { out.append(chars[i]); i += 1; continue }
            i += 1
            // Trenner danach weglassen.
            while i < chars.count, separators.contains(chars[i]) || chars[i] == marker { i += 1 }
            // Am Anfang oder am Ende auch die Trenner davor.
            if i == chars.count || out.allSatisfy({ separators.contains($0) }) {
                while let l = out.last, separators.contains(l) { out.removeLast() }
            }
        }
        return String(out)
    }

    /// Platzhalter, die in der Vorlage vorkommen, aber leer sind (für Warnungen).
    public static func emptyTokens(_ template: String, _ v: Values) -> [String] {
        let map = values(v)
        var out: [String] = []
        var rest = template[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            let key = String(rest[rest.index(after: open)..<close])
            if map[key.lowercased()]?.isEmpty == true, !out.contains("{\(key)}") { out.append("{\(key)}") }
            rest = rest[rest.index(after: close)...]
        }
        return out
    }

    /// Kommt einer der Platzhalter (ohne Klammern, klein) in der Vorlage vor?
    public static func uses(_ template: String, _ keys: [String]) -> Bool {
        let t = template.lowercased()
        return keys.contains { t.contains("{\($0)}") }
    }

    public static let seqnKeys = ["nr", "seqn", "sequence", "auto"]
    public static let iseqKeys = ["importnr", "iseq", "ingestseq"]

    /// Längster Name in Bytes (UTF-8). macOS erlaubt 255; Platz bleibt für Endung und Zusatz wie „_2“.
    public static let maxNameBytes = 200

    /// Entfernt Zeichen, die im Finder stören, und kürzt zu lange Namen (sonst scheitert das Anlegen).
    public static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var r = s.components(separatedBy: bad).joined(separator: "-")
        while r.utf8.count > maxNameBytes { r.removeLast() }
        return r
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
    }

    /// Ersetzt Umlaute und ß für Dateinamen (ü → ue).
    public static func transliterate(_ s: String) -> String {
        var r = s
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("Ä", "Ae"), ("Ö", "Oe"), ("Ü", "Ue"), ("ß", "ss")] {
            r = r.replacingOccurrences(of: a, with: b)
        }
        return r
    }
}

/// Zähler `{seqn}`: Die Stellen ergeben sich aus dem Startwert (`0030` → 4 Stellen),
/// nach `9999` folgt `10000`. Text vor der Zahl bleibt erhalten (`PM-0030`).
public enum IngestSequence {
    public static func parse(_ s: String) -> (prefix: String, value: Int, width: Int) {
        let digits = String(s.reversed().prefix { $0.isNumber }.reversed())
        let prefix = String(s.dropLast(digits.count))
        return (prefix, Int(digits) ?? 1, max(digits.count, 1))
    }

    /// Wert `n` Schritte nach dem Startwert, im selben Format.
    public static func advance(_ s: String, by n: Int) -> String {
        let p = parse(s)
        let (next, overflow) = p.value.addingReportingOverflow(n)
        return p.prefix + String(format: "%0\(p.width)ld", overflow ? p.value : next)
    }
}
