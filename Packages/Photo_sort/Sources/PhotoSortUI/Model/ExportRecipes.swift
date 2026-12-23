import Foundation
import PhotoSortCore

/// Benannte Einstellungen des Fotobuch-Exports („Rezept“). Der Zielordner gehört nicht dazu.
public struct PhotobookExportRecipe: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var maxLongEdge: Int
    public var jpegQuality: Double
    public var chronologicalNumbering: Bool
    public var preferExternalOutput: Bool
    public var applyQuickDevelop: Bool

    public var id: String { name }

    public init(name: String, maxLongEdge: Int, jpegQuality: Double, chronologicalNumbering: Bool,
                preferExternalOutput: Bool, applyQuickDevelop: Bool) {
        self.name = name
        self.maxLongEdge = maxLongEdge
        self.jpegQuality = jpegQuality
        self.chronologicalNumbering = chronologicalNumbering
        self.preferExternalOutput = preferExternalOutput
        self.applyQuickDevelop = applyQuickDevelop
    }

    /// Standard-Rezept, abgeleitet aus den Vorgaben von `PhotobookExportOptions`.
    public static let standard: PhotobookExportRecipe = {
        let o = PhotobookExportOptions(destinationFolder: URL(fileURLWithPath: "/"))
        return PhotobookExportRecipe(
            name: L("Fotobuch (JPEG, sRGB, \(o.maxLongEdge) px)"),
            maxLongEdge: o.maxLongEdge, jpegQuality: o.jpegQuality,
            chronologicalNumbering: o.chronologicalNumbering,
            preferExternalOutput: o.preferExternalOutput, applyQuickDevelop: o.applyQuickDevelop
        )
    }()

    public var isStandard: Bool { name == Self.standard.name }

    /// Übernimmt die Werte in die Export-Optionen (Zielordner bleibt unberührt).
    public func apply(to options: inout PhotobookExportOptions) {
        options.maxLongEdge = maxLongEdge
        options.jpegQuality = jpegQuality
        options.chronologicalNumbering = chronologicalNumbering
        options.preferExternalOutput = preferExternalOutput
        options.applyQuickDevelop = applyQuickDevelop
    }
}

/// Speicher der Export-Rezepte in den UserDefaults (JSON). Das Standard-Rezept ist immer vorhanden,
/// kann nicht überschrieben oder gelöscht werden und steht an erster Stelle.
public struct ExportRecipeStore {
    public static let recipesKey = "PhotoSort.exportRecipes"
    public static let lastUsedKey = "PhotoSort.exportRecipes.lastUsed"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Selbst gespeicherte Rezepte (ohne Standard).
    public func userRecipes() -> [PhotobookExportRecipe] {
        guard let data = defaults.data(forKey: Self.recipesKey),
              let list = try? JSONDecoder().decode([PhotobookExportRecipe].self, from: data) else { return [] }
        return list.filter { !$0.isStandard }
    }

    /// Standard-Rezept, danach die eigenen in der Reihenfolge des Speicherns.
    public func all() -> [PhotobookExportRecipe] { [.standard] + userRecipes() }

    /// Speichert unter dem Namen des Rezepts; gleicher Name ersetzt. Leere Namen und der Name des
    /// Standard-Rezepts werden abgelehnt (`false`).
    @discardableResult
    public func save(_ recipe: PhotobookExportRecipe) -> Bool {
        var r = recipe
        r.name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.name.isEmpty, !r.isStandard else { return false }
        var list = userRecipes()
        if let i = list.firstIndex(where: { $0.name == r.name }) { list[i] = r } else { list.append(r) }
        write(list)
        return true
    }

    /// Löscht ein eigenes Rezept (das Standard-Rezept nicht).
    public func delete(name: String) {
        write(userRecipes().filter { $0.name != name })
        if lastUsedName == name { lastUsedName = nil }
    }

    /// Zuletzt gewähltes Rezept; fehlt es, gilt das Standard-Rezept.
    public var lastUsedName: String? {
        get { defaults.string(forKey: Self.lastUsedKey) }
        nonmutating set {
            if let newValue { defaults.set(newValue, forKey: Self.lastUsedKey) } else { defaults.removeObject(forKey: Self.lastUsedKey) }
        }
    }

    public func lastUsed() -> PhotobookExportRecipe {
        all().first { $0.name == lastUsedName } ?? .standard
    }

    private func write(_ list: [PhotobookExportRecipe]) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.recipesKey) }
    }
}
