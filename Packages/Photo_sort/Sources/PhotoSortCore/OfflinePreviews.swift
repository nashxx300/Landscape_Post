import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Eingehängte Laufwerke unter `/Volumes`. Fragt nur die Mount-Tabelle ab, nie das Laufwerk selbst: Ein getrenntes
/// Netzlaufwerk kann sonst minutenlang hängen.
public enum Volumes {
    /// „Lexar“ für `/Volumes/Lexar/Fotos/a.jpg`, sonst `nil` (interne Platte).
    public static func name(ofPath path: String) -> String? {
        guard path.hasPrefix("/Volumes/") else { return nil }
        let rest = path.dropFirst("/Volumes/".count).prefix { $0 != "/" }
        return rest.isEmpty ? nil : String(rest)
    }

    public static func mounted() -> Set<String> {
        var out = Set<String>()
        let n = getfsstat(nil, 0, MNT_NOWAIT)
        if n > 0 {
            var list = Array(repeating: statfs(), count: Int(n) + 8)
            let got = getfsstat(&list, Int32(list.count * MemoryLayout.stride(ofValue: list[0])), MNT_NOWAIT)
            for fs in list.prefix(Int(max(got, 0))) {
                let path = withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if let v = name(ofPath: path) { out.insert(v) }
            }
        }
        // Das Startvolume steht als Verweis auf „/“ in `/Volumes`.
        let fm = FileManager.default
        for v in (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []
        where (try? fm.destinationOfSymbolicLink(atPath: "/Volumes/\(v)")) != nil { out.insert(v) }
        return out
    }

    /// Namen der nicht eingehängten Laufwerke, auf denen diese Dateien liegen.
    public static func missing(in paths: some Sequence<String>, mounted: Set<String>) -> [String] {
        var out = Set<String>()
        for p in paths { if let v = name(ofPath: p), !mounted.contains(v) { out.insert(v) } }
        return out.sorted()
    }
}

/// Vorschaubilder ganzer Projekte auf dem Mac, damit sich die Fotos auch ohne Laufwerk ansehen und sortieren lassen.
/// Anders als der `ThumbnailDiskCache` wird hier nichts von selbst verdrängt, und der Schlüssel ist allein der Pfad:
/// Ohne Laufwerk sind Größe und Datum des Originals nicht bekannt.
public final class OfflinePreviews: @unchecked Sendable {
    public static let shared = OfflinePreviews()
    /// Lange Seite; dieselbe Größe wie die Vorschau im Einzelbild.
    public static let pixels = 2400
    /// Grobe Größe einer Vorschau, um den Platzbedarf abzuschätzen.
    public static let estimatedBytes: Int64 = 1_000_000

    public enum Outcome: Sendable { case created, current, unreachable, unreadable }

    public let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("Offline", isDirectory: true)
    }

    func file(for path: String) -> URL {
        let hex = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).jpg", isDirectory: false)
    }

    public func has(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(for: url.standardizedFileURL.path).path)
    }

    public func image(for url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(file(for: url.standardizedFileURL.path) as CFURL,
                                                   [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return Thumbnail.scaled(src, maxPixel: maxPixel)
    }

    /// Fehlt die Vorschau oder ist das Original neuer? `nil`, wenn das Original nicht da ist.
    public func needsUpdate(_ url: URL) -> Bool? {
        guard let original = Self.modified(url.path) else { return nil }
        guard let mine = Self.modified(file(for: url.standardizedFileURL.path).path) else { return true }
        return abs(mine.timeIntervalSince(original)) >= 1
    }

    /// Legt die Vorschau an, falls nötig. Wirft nur, wenn sich auf dem Mac nichts speichern lässt.
    public func update(_ url: URL) throws -> Outcome {
        guard let stale = needsUpdate(url), let date = Self.modified(url.path) else { return .unreachable }
        guard stale else { return .current }
        guard let image = Thumbnail.make(url, maxPixel: Self.pixels) else {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .unreachable
        }
        try prepareDirectory()
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return .unreadable }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return .unreadable }
        let target = file(for: url.standardizedFileURL.path)
        try (data as Data).write(to: target, options: .atomic)
        // Das Datum des Originals verrät später, ob die Vorschau noch stimmt.
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
        return .created
    }

    /// Anzahl und Größe der vorhandenen Vorschauen.
    public func usage(of paths: some Sequence<String>) -> (count: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        for p in Set(paths) {
            guard let size = (try? FileManager.default.attributesOfItem(atPath: file(for: p).path))?[.size] as? NSNumber else { continue }
            count += 1
            bytes += size.int64Value
        }
        return (count, bytes)
    }

    /// Entfernt Vorschauen, die zu keinem der Pfade gehören. Fasst nur eigene Dateien an.
    public func removeAll(except paths: some Sequence<String>) {
        let keep = Set(paths.map { file(for: $0).lastPathComponent })
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        where name.hasSuffix(".jpg") && name.count == 68 && !keep.contains(name) {
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Freier Platz auf dem Volume der Vorschauen; `nil`, wenn er sich nicht bestimmen lässt.
    public var freeBytes: Int64? {
        // Der Ordner entsteht erst mit der ersten Vorschau: den nächsten vorhandenen darüber fragen.
        var dir = directory
        while !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" { dir.deleteLastPathComponent() }
        guard let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        else { return nil }
        // Manche Volumes melden für „wichtige Nutzung“ 0.
        return [v.volumeAvailableCapacityForImportantUsage, v.volumeAvailableCapacity.map(Int64.init)].compactMap { $0 }.max()
    }

    private func prepareDirectory() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Lässt sich jederzeit neu erzeugen und gehört nicht in Time Machine.
        var dir = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
    }

    private static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}
