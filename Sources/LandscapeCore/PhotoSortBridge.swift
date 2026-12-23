@_exported import PhotoSortCore
import Foundation

/// Verbindet optionale Erweiterungen von LandscapeCore (wie die Panorama-Erkennung) mit PhotoSortCore.
public enum PhotoSortIntegration {
    public static func configure() {
        Series.panoramaDetector = PanoramaCheck.looksLikePanorama
    }
}

extension Session {
    /// Ersetzt fehlende RAW-Pfade eines Projekts durch ihren Ort in der Session. Liefert die Anzahl.
    @discardableResult
    public func relink(_ p: inout Project) -> Int {
        let fm = FileManager.default
        let missing = p.frames.indices.filter { !fm.fileExists(atPath: p.frames[$0].url.path) }
        guard !missing.isEmpty else { return 0 }
        let images = allImages() + trashImages()
        var n = 0
        for i in missing {
            if let u = locate(p.frames[i].info, in: images) { p.frames[i].info.url = u; n += 1 }
        }
        return n
    }
}

extension Project {
    /// Pfade nach einer Dateibewegung nachführen.
    public mutating func remap(_ moved: [URL: URL]) {
        for i in frames.indices {
            if let n = moved[frames[i].url.standardizedFileURL] { frames[i].info.url = n }
        }
    }
}
