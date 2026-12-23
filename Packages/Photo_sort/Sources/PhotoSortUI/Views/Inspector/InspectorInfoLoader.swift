import CoreGraphics
import Foundation
import Observation
import PhotoSortCore

/// Lädt Histogramm und Dateigröße des angezeigten Fotos abseits des Hauptthreads.
/// Ein Wechsel des Fotos bricht die laufende Berechnung ab; bis das Ergebnis da ist, zeigt das Histogramm ein Skeleton.
@Observable @MainActor
final class InspectorInfoLoader {
    private(set) var url: URL?
    private(set) var histogram: HistogramData?
    private(set) var fileSize: Int64?
    /// Aufnahmedaten und Bewertungen von Fotos, deren Ordner nicht geöffnet ist (Fotobuch, Kalender).
    private(set) var outside: [URL: (info: PhotoInfo, rating: Rating)] = [:]
    @ObservationIgnored private var outsideTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Ersetzbar für Tests (kein Dateizugriff).
    @ObservationIgnored var loadImage: @Sendable (URL) async -> CGImageBox? = { url in
        await ThumbnailCache.shared.load(url, size: 256).map(CGImageBox.init)
    }

    /// Liest nach, was die geöffnete Quelle nicht kennt; bei sehr großer Auswahl nur die ersten 200.
    func loadOutside(_ urls: [URL]) {
        outsideTask?.cancel()
        guard !urls.isEmpty else { return }
        let wanted = Array(urls.prefix(200))
        outsideTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { () -> [URL: (info: PhotoInfo, rating: Rating)] in
                var out: [URL: (info: PhotoInfo, rating: Rating)] = [:]
                for u in wanted {
                    if Task.isCancelled { break }
                    let info = PhotoInfo.read(u) ?? Library.placeholder(for: u)
                    out[u] = (info, Library.rating(for: info))
                }
                return out
            }
            let read = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            self?.outside = read
        }
    }

    func show(_ newURL: URL?) {
        guard newURL != url else { return }
        task?.cancel()
        url = newURL
        histogram = nil
        fileSize = nil
        guard let newURL else { return }
        let loader = loadImage
        task = Task { [weak self] in
            async let size = Task.detached(priority: .utility) { () -> Int64? in
                (try? newURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
            }.value
            let data: HistogramData?
            if let box = await loader(newURL) {
                data = await HistogramData.compute(from: box.image)
            } else {
                data = nil
            }
            let s = await size
            guard !Task.isCancelled, let self, self.url == newURL else { return }
            self.histogram = data ?? Self.empty
            self.fileSize = s
        }
    }

    /// Leeres Histogramm, wenn das Bild nicht lesbar war (kein endloses Skeleton).
    nonisolated static let empty = HistogramData(
        red: Array(repeating: 0, count: HistogramData.binCount), green: Array(repeating: 0, count: HistogramData.binCount),
        blue: Array(repeating: 0, count: HistogramData.binCount), luma: Array(repeating: 0, count: HistogramData.binCount))
}

/// `CGImage` ist nicht `Sendable`; die Hülle reicht es unverändert über Task-Grenzen.
struct CGImageBox: @unchecked Sendable {
    let image: CGImage
}
