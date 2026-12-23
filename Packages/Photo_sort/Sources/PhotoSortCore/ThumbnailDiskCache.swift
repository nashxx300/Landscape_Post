import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Persistenter Festplatten-Cache für kleine Vorschaubilder (z. B. 400 / 800 px) in `~/Library/Caches/Photo_sort/thumbs/`.
/// Verhindert, dass beim Scrollen im Raster, im Filmstreifen oder beim erneuten Öffnen einer Session jedes 40-MB-RAW
/// erneut von einer externen SSD dekodiert werden muss. Schlüssel enthält Pfad, Dateigröße, Änderungsdatum und Zielgröße.
public final class ThumbnailDiskCache: @unchecked Sendable {
    public static let shared = ThumbnailDiskCache()

    /// Obergrenze der Cache-Größe auf der Platte (Standard 500 MB).
    public static let defaultMaxBytes: Int64 = 500 * 1024 * 1024

    public let directory: URL
    private let maxBytes: Int64
    private let ioQueue = DispatchQueue(label: "io.github.nashxx300.PhotoSort.thumbDiskCache", qos: .utility)
    private let lock = NSLock()
    private var writesSinceTrim = 0

    public init(directory: URL? = nil, maxBytes: Int64 = ThumbnailDiskCache.defaultMaxBytes) {
        if let directory {
            self.directory = directory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = caches
                .appendingPathComponent("Photo_sort", isDirectory: true)
                .appendingPathComponent("thumbs", isDirectory: true)
        }
        self.maxBytes = maxBytes
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    /// Liest ein gecachtes Thumbnail als sofort dekodiertes `CGImage` (~0,5–1 ms von der internen SSD).
    public func load(for url: URL, maxPixel: Int) -> CGImage? {
        guard let file = cacheURL(for: url, maxPixel: maxPixel),
              let src = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateImageAtIndex(src, 0, opts as CFDictionary)
    }

    /// Schreibt ein erzeugtes Thumbnail asynchron als JPEG auf die Platte (blockiert die Anzeige nicht).
    public func store(_ image: CGImage, for url: URL, maxPixel: Int) {
        guard let file = cacheURL(for: url, maxPixel: maxPixel) else { return }
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.writeSync(image, to: file)
            self.maybeScheduleTrim()
        }
    }

    /// Synchrones Schreiben (für Tests).
    public func storeSync(_ image: CGImage, for url: URL, maxPixel: Int) {
        guard let file = cacheURL(for: url, maxPixel: maxPixel) else { return }
        writeSync(image, to: file)
    }

    private func writeSync(_ image: CGImage, to file: URL) {
        let tmp = file.appendingPathExtension("tmp")
        guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return
        }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: tmp)
            return
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: file.path) {
            try? fm.removeItem(at: file)
        }
        try? fm.moveItem(at: tmp, to: file)
    }

    private func cacheURL(for url: URL, maxPixel: Int) -> URL? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              let mtime = attrs[.modificationDate] as? Date
        else { return nil }
        // „v2“: Frühere Einträge konnten hochgezogene 160-px-Vorschauen sein.
        let raw = "v2|\(url.standardizedFileURL.path)|\(size.int64Value)|\(Int64(mtime.timeIntervalSince1970))|\(maxPixel)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).jpg")
    }

    private func maybeScheduleTrim() {
        let shouldTrim = lock.withLock { () -> Bool in
            writesSinceTrim += 1
            if writesSinceTrim >= 200 {
                writesSinceTrim = 0
                return true
            }
            return false
        }
        if shouldTrim { trimIfNeeded() }
    }

    /// Entfernt die ältesten Cache-Dateien, falls das Verzeichnis `maxBytes` überschreitet.
    public func trimIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for u in urls where u.pathExtension == "jpg" {
            let vals = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentModificationDate ?? .distantPast
            entries.append((u, sz, dt))
            total += sz
        }
        guard total > maxBytes else { return }

        let target = Int64(Double(maxBytes) * 0.8)
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > target else { break }
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
