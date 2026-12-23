import Foundation

// Gemeinsame Typen des Jahreskalenders (docs/Konzept-Jahreskalender.md). Logik liegt in
// `FinishedPhotoScanner`, `CalendarEngine`, `CalendarRefresh` und `CalendarExporter`.

/// Felder des Kalenders: 0 = Titelbild, 1…12 = Jänner…Dezember.
public enum CalendarSlot {
    public static let all = Array(0...12)
    public static let names = [L("Titel"), L("Jänner"), L("Februar"), L("März"), L("April"), L("Mai"), L("Juni"), L("Juli"),
                               L("August"), L("September"), L("Oktober"), L("November"), L("Dezember")]
    /// So viele Fotos gehören auf ein Monatsblatt; das Titelbild ist immer eines.
    public static let photosPerMonth = 3...6
    /// Vorgabe für Must Have: Titel und vier Fotos je Monat.
    public static let defaultPhotoCount = 49
    public static let shortNames = [L("Titel"), L("Jän"), L("Feb"), L("Mär"), L("Apr"), L("Mai"), L("Jun"), L("Jul"), L("Aug"), L("Sep"), L("Okt"), L("Nov"), L("Dez")]
}

/// Druckformat des Kalenderbilds; bestimmt, ab wann eine Datei zu klein ist.
public enum CalendarPaper: String, Codable, CaseIterable, Sendable {
    case a4Landscape, a4Portrait, a3Landscape, a3Portrait

    public var title: String {
        switch self {
        case .a4Landscape: L("A4 quer")
        case .a4Portrait: L("A4 hoch")
        case .a3Landscape: L("A3 quer")
        case .a3Portrait: L("A3 hoch")
        }
    }
    public var isLandscape: Bool { self == .a4Landscape || self == .a3Landscape }
    /// Lange Seite in Zoll.
    public var longEdgeInches: Double { (self == .a4Landscape || self == .a4Portrait ? 297 : 420) / 25.4 }

    /// Auflösung beim Druck. `fullPage`: Titelbild über die ganze Seite. Monatsfotos teilen sich ein Blatt und werden
    /// höchstens halb so breit gedruckt.
    public func dpi(longEdge: Int, fullPage: Bool = true) -> Int { Int(exactDPI(longEdge, fullPage).rounded()) }
    /// Unter 200 dpi gilt eine Datei als zu klein.
    public func isTooSmall(longEdge: Int, fullPage: Bool = true) -> Bool { exactDPI(longEdge, fullPage) < 200 }
    private func exactDPI(_ longEdge: Int, _ fullPage: Bool) -> Double { Double(longEdge) / (longEdgeInches * (fullPage ? 1 : 0.5)) }
}

/// Eine fertige Datei eines Fotos (z. B. Web- oder Druckfassung).
public struct FinishedVersion: Codable, Equatable, Hashable, Sendable {
    public var path: String
    public var width: Int
    public var height: Int
    public var longEdge: Int { max(width, height) }
    public var url: URL { URL(filePath: path, directoryHint: .notDirectory) }

    public init(path: String, width: Int, height: Int) {
        self.path = path
        self.width = width
        self.height = height
    }
}

/// Ein bearbeitetes Foto, alle Fassungen zusammengefasst.
public struct FinishedPhoto: Equatable, Sendable {
    /// Bleibt über mehrere Suchläufe gleich: Pfad der Aufnahme, sonst Sitzungsordner + Name ohne Endung.
    public var key: String
    /// Aufnahme in der Sitzung; `nil`, wenn keine mit passendem Namen gefunden wurde.
    public var originalPath: String?
    /// Fertige Dateien, größte zuerst. Leer: nur als fertig markiert (grün), noch nicht ausgegeben.
    public var versions: [FinishedVersion]
    public var date: Date?
    public var hasEXIFDate: Bool
    public var stars: Int

    public init(key: String, originalPath: String?, versions: [FinishedVersion], date: Date?, hasEXIFDate: Bool, stars: Int) {
        self.key = key
        self.originalPath = originalPath
        self.versions = versions
        self.date = date
        self.hasEXIFDate = hasEXIFDate
        self.stars = stars
    }

    public var needsExport: Bool { versions.isEmpty }
    /// Vorgabe für die Anzeige: größte Fassung, sonst die Aufnahme.
    public var displayPath: String? { versions.first?.path ?? originalPath }
}

/// Gespeicherte Angaben zu einem Foto im Kalenderprojekt; Schlüssel in `CalendarSettings.photos` ist der Pfad,
/// der auch in den Stufen-Sammlungen steht (gezeigte Fassung).
public struct CalendarPhoto: Codable, Equatable, Sendable {
    public var key: String
    public var originalPath: String?
    public var versions: [FinishedVersion]
    /// Aufnahmezeit (für den Monat); `nil` = ohne Datum.
    public var date: Date?
    /// Beim letzten Aktualisieren dazugekommen.
    public var isNew: Bool
    /// Fassung von Hand gewählt: Aktualisieren stellt sie nicht auf eine größere um.
    public var versionPinned: Bool

    public init(_ p: FinishedPhoto, isNew: Bool = false, versionPinned: Bool = false) {
        key = p.key
        originalPath = p.originalPath
        versions = p.versions
        // Das Dateidatum sagt nichts über den Monat der Aufnahme.
        date = p.hasEXIFDate ? p.date : nil
        self.isNew = isNew
        self.versionPinned = versionPinned
    }
    public var needsExport: Bool { versions.isEmpty }
    /// Monat der Aufnahme (1…12); 0 = ohne Datum.
    public var month: Int { date.map { Calendar.current.component(.month, from: $0) } ?? 0 }
}

/// Kalender-Teil der Projekteinstellungen. `nil` in `CurationGroupSettings.calendar` = Fotobuch-Projekt.
public struct CalendarSettings: Codable, Equatable, Sendable {
    /// Nur Aufnahmen dieses Jahres; `nil` = alle Jahre.
    public var year: Int?
    public var paper: CalendarPaper
    /// Auch grün markierte Fotos ohne fertige Datei.
    public var includeMarked: Bool
    /// Quellordner, in denen jedes Foto als bearbeitet gilt (Standard-Pfade).
    public var allFinishedFolders: [String]
    /// Pfad → Feld, nur für das Titelbild (0) und Fotos, die von Hand in einem anderen Monat liegen. Alle übrigen Fotos in
    /// Must Have gehören zu ihrem Aufnahmemonat. Gilt nur in Must Have; immer über `slots(mustHave:)` lesen.
    public var assignedSlots: [String: Int] {
        get { assigned ?? [:] }
        set { assigned = newValue.isEmpty ? nil : newValue }
    }
    /// Optional, damit auch Projekte ohne diese Angabe lesbar sind.
    private var assigned: [String: Int]?
    public var photos: [String: CalendarPhoto]
    /// Ordner in den Quellen, deren Fotos nicht in den Kalender kommen (optional, damit ältere Projekte lesbar bleiben).
    public var excludedFolders: [String]?

    public init(year: Int?, paper: CalendarPaper = .a3Landscape, includeMarked: Bool = true, allFinishedFolders: [String] = [],
                assignedSlots: [String: Int] = [:], photos: [String: CalendarPhoto] = [:], excludedFolders: [String] = []) {
        self.excludedFolders = excludedFolders.isEmpty ? nil : excludedFolders
        self.year = year
        self.paper = paper
        self.includeMarked = includeMarked
        self.allFinishedFolders = allFinishedFolders
        self.photos = photos
        self.assignedSlots = assignedSlots
    }

    /// Fotos je Feld, nach Aufnahmezeit. Fotos ohne Datum und ohne Zuordnung haben keines.
    public func slots(mustHave: some Sequence<String>) -> [Int: [String]] {
        Self.slots(mustHave: mustHave, assigned: assignedSlots, photos: photos)
    }

    public static func slots(mustHave: some Sequence<String>, assigned: [String: Int], photos: [String: CalendarPhoto]) -> [Int: [String]] {
        var out: [Int: [String]] = [:]
        for path in mustHave {
            if let slot = assigned[path] ?? photos[path].map(\.month).flatMap({ $0 > 0 ? $0 : nil }) { out[slot, default: []].append(path) }
        }
        return out.mapValues { paths in
            paths.sorted { a, b in
                let da = photos[a]?.date ?? .distantFuture, db = photos[b]?.date ?? .distantFuture
                return da != db ? da < db : a < b
            }
        }
    }

    /// Legt ein Foto auf ein Feld; `nil` = wieder auf den Aufnahmemonat. Ein neues Titelbild verdrängt das alte in dessen Monat.
    public static func assign(_ path: String, to slot: Int?, in assigned: inout [String: Int], photos: [String: CalendarPhoto]) {
        if slot == 0 { assigned = assigned.filter { $0.value != 0 } }
        assigned[path] = slot == photos[path]?.month && slot != 0 ? nil : slot
    }
}

/// Vorschlag für Stufen und Felder.
public struct CalendarProposal: Equatable, Sendable {
    public var tiers: [CurationTier: [URL]]
    /// Fotos in Must Have je Feld.
    public var slots: [Int: [String]]
    public init(tiers: [CurationTier: [URL]], slots: [Int: [String]]) {
        self.tiers = tiers
        self.slots = slots
    }
}
