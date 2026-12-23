import CoreGraphics
import Foundation

/// Ein Foto für die Ausgabe des Jahreskalenders.
public struct CalendarExportItem: Sendable {
    /// 0 = Titel, 1…12 = Monat; `nil` = Ersatz (Nice) oder Must Have ohne Monat.
    public var slot: Int?
    /// Laufende Nummer im Monat; `nil` beim Titel und ohne Monat.
    public var number: Int?
    public var photo: FinishedVersion
    /// Name ohne Endung, steht hinten im Dateinamen.
    public var title: String

    /// Ohne `title` gilt der Name der fertigen Datei.
    public init(slot: Int?, number: Int? = nil, photo: FinishedVersion, title: String? = nil) {
        self.number = number
        self.slot = slot
        self.photo = photo
        self.title = title ?? photo.url.deletingPathExtension().lastPathComponent
    }
}

/// Gibt die Kalenderbilder als sRGB-JPEGs aus (docs/Konzept-Jahreskalender.md, Kap. 6).
public enum CalendarExporter {
    /// Unterordner für Fotos ohne Feld.
    public static let spareFolderName = L("Ersatz")

    /// `00_Titel_NAME.jpg`, `01_Jänner_01_NAME.jpg`, `01_Jänner_02_NAME.jpg` …; ohne Feld `NAME.jpg`.
    public static func fileName(slot: Int?, number: Int? = nil, title: String) -> String {
        let name = NameTemplate.safe(title).nilIfEmpty ?? L("Foto")
        guard let slot, CalendarSlot.all.contains(slot) else { return name + ".jpg" }
        return String(format: "%02d_", slot) + CalendarSlot.names[slot] + "_" + (number.map { String(format: "%02d_", $0) } ?? "") + name + ".jpg"
    }

    /// Schreibt die Fotos nach `destination`, ohne Feld nach `destination/Ersatz`. Vergrößert nie, überschreibt nie und
    /// lässt die Quellen unverändert. Abbruch über den Task; schon geschriebene Dateien bleiben.
    /// - Parameter maxLongEdge: längste Kante in Pixeln, 0 = Größe der fertigen Datei.
    public static func export(
        items: [CalendarExportItem],
        destination: URL,
        maxLongEdge: Int = 0,
        jpegQuality: Double = 0.95,
        progress: @escaping @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) async -> PhotobookExportResult {
        var exported: [URL] = [], errors: [String] = []
        var cancelled = false
        for (i, item) in items.enumerated() {
            if Task.isCancelled { cancelled = true; break }
            let name = item.photo.url.lastPathComponent
            progress(i, items.count, name)
            let hasSlot = item.slot.map { CalendarSlot.all.contains($0) } ?? false
            let folder = hasSlot ? destination : destination.appendingPathComponent(spareFolderName, isDirectory: true)
            do {
                exported.append(try autoreleasepool {
                    try write(item.photo.url, to: folder.appendingPathComponent(fileName(slot: item.slot, number: item.number, title: item.title)),
                              maxLongEdge: maxLongEdge, quality: jpegQuality)
                })
            } catch {
                errors.append("\(name): \(error.localizedDescription)")
            }
            progress(i + 1, items.count, name)
        }
        return PhotobookExportResult(exported: exported, usedExternalCount: exported.count, errors: errors, cancelled: cancelled)
    }

    private static func write(_ source: URL, to target: URL, maxLongEdge: Int, quality: Double) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw PhotoSortError.message(L("Datei fehlt")) }
        // Ein RAW wäre das unbearbeitete Original.
        guard !MediaTypes.rawExtensions.contains(source.pathExtension.lowercased()) else {
            throw PhotoSortError.message(L("Noch nicht ausgegeben"))
        }
        guard let image = QuickDevelopRenderer.renderForExport(
            url: source, settings: QuickDevelopSettings(), maxLongEdge: maxLongEdge) else {
            throw PhotoSortError.message(L("Konnte nicht gerendert werden"))
        }
        let folder = target.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Erst daneben schreiben: keine halben Dateien, und Verschieben ersetzt nie eine vorhandene.
        let tmp = folder.appendingPathComponent(".\(UUID().uuidString).jpg")
        defer { try? fm.removeItem(at: tmp) }
        guard PhotobookExporter.writeJPEG(cgImage: image, to: tmp, quality: quality) else {
            throw PhotoSortError.message(L("JPEG konnte nicht geschrieben werden"))
        }
        let free = Session.unique(target)
        try fm.moveItem(at: tmp, to: free)
        return free
    }
}
