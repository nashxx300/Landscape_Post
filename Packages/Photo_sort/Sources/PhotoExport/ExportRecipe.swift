import Foundation
import PhotoSortCore

/// Export-Rezept: Format, Größe, Schärfung und ein eigener
/// Unterordner. Mehrere Rezepte lassen sich anhaken; ein Export schreibt dann alle in einem Durchgang.
public struct ExportRecipe: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Angehakt: wird beim nächsten Export mitgeschrieben.
    public var enabled = false
    public var format = ExportFormat.tiff16
    public var colorSpace = ExportColorSpace.displayP3
    /// Lange Seite in Pixeln; nil = volle Auflösung.
    public var longSide: Int?
    public var quality = 0.92
    public var sharpening = OutputSharpening.none
    public var sharpenAmount = 1.0
    /// Unterordner des Rezepts unter dem Ziel, mit Platzhaltern; leer = direkt ins Ziel.
    public var folder = ""

    public init(name: String, enabled: Bool = false, format: ExportFormat = .tiff16,
                colorSpace: ExportColorSpace = .displayP3, longSide: Int? = nil, quality: Double = 0.92,
                sharpening: OutputSharpening = .none, sharpenAmount: Double = 1, folder: String = "") {
        self.name = name
        self.enabled = enabled
        self.format = format
        self.colorSpace = colorSpace
        self.longSide = longSide
        self.quality = quality
        self.sharpening = sharpening
        self.sharpenAmount = sharpenAmount
        self.folder = folder
    }

    /// Einstellungen für `ImageExporter.export` (ohne Metadaten).
    public var options: ExportOptions {
        var o = ExportOptions()
        o.format = format
        o.colorSpace = colorSpace
        o.longSide = longSide
        o.jpegQuality = quality
        o.sharpening = sharpening
        o.sharpenAmount = sharpenAmount
        return o
    }

    /// Kurzbeschreibung für die Liste: „JPEG · 2048 px · sRGB“.
    public var summary: String {
        [format.title, longSide.map { "\($0) px" } ?? L("voll"), colorSpace.title.components(separatedBy: " (").first ?? ""]
            .joined(separator: " · ")
    }

    /// Eingebaute Rezepte für den ersten Start.
    public static let defaults: [ExportRecipe] = [
        ExportRecipe(name: L("TIFF 16 Bit"), enabled: true),
        ExportRecipe(name: L("Druck"), format: .jpeg, colorSpace: .printRGB, quality: 0.95,
                     sharpening: .print, folder: L("Druck")),
        ExportRecipe(name: L("Web"), format: .jpeg, colorSpace: .sRGB, longSide: 2048,
                     sharpening: .screen, folder: L("Web")),
        ExportRecipe(name: L("4K Bildschirm"), format: .jpeg, colorSpace: .displayP3, longSide: 3840,
                     sharpening: .screen, folder: "4K"),
    ]
}

/// Gemeinsames Rezeptbuch für Photo_sort und Landscape Post:
/// `Application Support/Landscape Post/Export-Rezepte.json` (so teilen sich beide Apps dieselben Rezepte).
public struct ExportRecipeBook: Codable, Equatable, Sendable {
    public var recipes = ExportRecipe.defaults
    /// Rezept, dessen Einstellungen gerade bearbeitet werden.
    public var selected: UUID?
    /// Nach dem Export die neuen Dateien im Finder zeigen.
    public var revealAfterExport = false

    public init() { selected = recipes.first?.id }

    enum CodingKeys: String, CodingKey { case recipes, selected, revealAfterExport }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recipes = try c.decodeIfPresent([ExportRecipe].self, forKey: .recipes) ?? ExportRecipe.defaults
        if recipes.isEmpty { recipes = ExportRecipe.defaults }
        selected = try c.decodeIfPresent(UUID.self, forKey: .selected)
        revealAfterExport = try c.decodeIfPresent(Bool.self, forKey: .revealAfterExport) ?? false
    }

    public var enabled: [ExportRecipe] { recipes.filter(\.enabled) }

    /// Index des gewählten Rezepts (sonst das erste).
    public var selectedIndex: Int { recipes.firstIndex { $0.id == selected } ?? 0 }

    /// Aktive Rezepte für einen Export: alle angehakten, sonst das gewählte.
    public var activeRecipes: [ExportRecipe] {
        enabled.isEmpty ? [recipes[selectedIndex]] : enabled
    }

    /// Neues Rezept als Kopie des gewählten, mit freiem Namen; wird gewählt.
    public mutating func add() {
        var r = recipes.isEmpty ? ExportRecipe(name: L("Rezept")) : recipes[selectedIndex]
        r.id = UUID()
        let base = recipes.isEmpty ? L("Rezept") : r.name
        var name = base + L(" Kopie"), i = 2
        while recipes.contains(where: { $0.name == name }) { name = L("\(base) Kopie \(i)"); i += 1 }
        r.name = name
        r.enabled = false
        if !r.folder.isEmpty { r.folder = name }
        recipes.insert(r, at: min(selectedIndex + 1, recipes.count))
        selected = r.id
    }

    /// Entfernt das gewählte Rezept; das letzte bleibt immer.
    public mutating func removeSelected() {
        guard recipes.count > 1 else { return }
        let i = selectedIndex
        recipes.remove(at: i)
        selected = recipes[min(i, recipes.count - 1)].id
    }

    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/Export-Rezepte.json")
    }

    public static func load(from url: URL = url) -> ExportRecipeBook {
        StoreFile.load(ExportRecipeBook.self, from: url) ?? ExportRecipeBook()
    }

    public func save(to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try StoreFile.write(e.encode(self), to: url)
    }
}
