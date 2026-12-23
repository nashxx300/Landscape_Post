import AppKit
import PhotoSortCore
import SwiftUI

/// Hilfsfunktion für die Thumbnail-Pixelgröße passend zur Kachelgröße in Punkten.
public enum PhotoSortSizing {
    public static func pixels(_ points: Double) -> Int {
        points <= 200 ? 400 : points <= 380 ? 800 : 1400
    }
}

/// Lädt Vorschaubilder im Hintergrund (eingebettetes JPEG der RAWs) und hält sie im Speicher sowie
/// (für Raster-/Filmstreifen-Miniaturen bis 800 px) persistent auf der lokalen SSD (`ThumbnailDiskCache`).
public final class ThumbnailCache: @unchecked Sendable {
    public static let shared = ThumbnailCache()
    /// RAM-Cache für Miniaturen und Bildschirm-Vorschauen (400 / 800 / 1600 / 2400 px).
    private let cache = NSCache<NSString, CGImage>()
    /// Eigener kleiner RAM-Cache für Vollauflösung (`size == 0`, ~180 MB je 45-MP-Bild),
    /// damit 100-%-Zooms niemals die schnellen Raster-/Filmstreifen-Miniaturen verdrängen.
    private let fullResCache = NSCache<NSString, CGImage>()
    /// Schnelle Queue für Raster, Filmstreifen und Lupe-Vorschau (mit Prioritäten).
    private let queue = OperationQueue()
    /// Eigene Queue für schwere Vollauflösungs-Dekodierungen, blockiert niemals Vorschauen.
    private let fullResQueue = OperationQueue()
    /// Laufende und wartende Ladevorgänge je Schlüssel: Wer dasselbe Bild will, hängt sich an, statt es ein zweites
    /// Mal zu dekodieren (Vorabladen und Anzeige im Einzelbild).
    private var jobs: [String: Job] = [:]
    private var nextWaiter = 0
    /// Ersatz, wenn das Original nicht erreichbar ist (Tests setzen einen eigenen Ordner).
    var offline = OfflinePreviews.shared
    private let lock = NSLock()

    private final class Job: @unchecked Sendable {
        var waiters: [Int: CheckedContinuation<CGImage?, Never>] = [:]
        weak var operation: BlockOperation?
    }

    public init() {
        cache.countLimit = 4000
        let physical = ProcessInfo.processInfo.physicalMemory
        cache.totalCostLimit = Int(min(physical / 8, 4 << 30))

        fullResCache.countLimit = 4
        fullResCache.totalCostLimit = Int(min(physical / 16, 1 << 30))

        let cores = ProcessInfo.processInfo.activeProcessorCount
        queue.maxConcurrentOperationCount = min(max(cores, 6), 10)
        queue.qualityOfService = .userInitiated

        fullResQueue.maxConcurrentOperationCount = 2
        fullResQueue.qualityOfService = .utility
    }

    public func cached(_ url: URL, size: Int) -> CGImage? {
        let k = key(url, size) as NSString
        return size == 0 ? fullResCache.object(forKey: k) : cache.object(forKey: k)
    }

    /// Lädt das Bild in voller Auflösung für die 100-%-Ansicht (gecached mit Schlüssel `size == 0`).
    public func loadFullResolution(_ url: URL) async -> CGImage? {
        await load(url, size: 0, priority: .normal)
    }

    /// Liefert nil, wenn die Aufgabe abgebrochen wurde (Zelle aus dem Bild gerollt, weitergeblättert).
    public func load(_ url: URL, size: Int, priority: Operation.QueuePriority = .normal) async -> CGImage? {
        if let c = cached(url, size: size) { return c }
        let k = key(url, size)
        let id = lock.withLock { nextWaiter += 1; return nextWaiter }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    cont.resume(returning: nil)
                    return
                }
                if let job = jobs[k] {
                    job.waiters[id] = cont
                    if let op = job.operation, priority.rawValue > op.queuePriority.rawValue {
                        op.queuePriority = priority
                    }
                    lock.unlock()
                    return
                }
                let job = Job()
                job.waiters[id] = cont
                let op = BlockOperation { [weak self] in
                    self?.run(job, url: url, size: size, key: k)
                }
                op.queuePriority = priority
                job.operation = op
                jobs[k] = job
                lock.unlock()
                let targetQueue = size == 0 ? fullResQueue : queue
                targetQueue.addOperation(op)
            }
        } onCancel: {
            let cont = lock.withLock { () -> CheckedContinuation<CGImage?, Never>? in
                guard let job = jobs[k] else { return nil }
                let c = job.waiters.removeValue(forKey: id)
                if job.waiters.isEmpty {
                    job.operation?.cancel()
                    jobs[k] = nil
                }
                return c
            }
            cont?.resume(returning: nil)
        }
    }

    private func run(_ job: Job, url: URL, size: Int, key k: String) {
        let wanted = lock.withLock {
            if job.waiters.isEmpty, jobs[k] === job { jobs[k] = nil }
            return !job.waiters.isEmpty
        }
        guard wanted else { return }

        var img: CGImage?
        if size == 0 {
            img = Thumbnail.fullResolution(url)
        } else if size <= 800, let fromDisk = ThumbnailDiskCache.shared.load(for: url, maxPixel: size) {
            img = fromDisk
        } else {
            img = Thumbnail.make(url, maxPixel: size)
            if let img, size <= 800 {
                ThumbnailDiskCache.shared.store(img, for: url, maxPixel: size)
            }
        }

        // Laufwerk nicht da: Offline-Vorschau. Nicht für 100 %, dort täuschte sie eine Schärfe vor, die sie nicht zeigt.
        if img == nil, size > 0 { img = offline.image(for: url, maxPixel: size) }

        if let img {
            let cost = img.bytesPerRow * img.height
            let targetCache = size == 0 ? fullResCache : cache
            targetCache.setObject(img, forKey: k as NSString, cost: cost)
        }
        let waiters = lock.withLock {
            // Nach einem Abbruch kann unter dem Schlüssel schon ein neuer Auftrag stehen.
            if jobs[k] === job { jobs[k] = nil }
            return Array(job.waiters.values)
        }
        for w in waiters { w.resume(returning: img) }
    }

    private func key(_ url: URL, _ size: Int) -> String { "\(size)|\(url.path)" }
}

public struct ThumbnailImage: View {
    public let url: URL
    public var size: Int
    /// `.fill` füllt die Kachel (der Aufrufer beschneidet), `.fit` zeigt das ganze Foto.
    var contentMode: ContentMode
    @State private var image: CGImage?
    @State private var shown: URL?

    public init(url: URL, size: Int = 400, contentMode: ContentMode = .fit) {
        self.url = url
        self.size = size
        self.contentMode = contentMode
    }

    public var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: "\(size)|\(url.path)") {
            let cached = ThumbnailCache.shared.cached(url, size: size)
            if cached != nil || shown != url { image = cached; shown = url }
            if cached == nil, let img = await ThumbnailCache.shared.load(url, size: size) { image = img }
        }
    }
}

public extension Rating {
    static func color(_ label: String?) -> Color? {
        DK.Label.color(named: label)
    }
}

public struct StarsView: View {
    public let stars: Int

    public init(stars: Int) {
        self.stars = stars
    }

    public var body: some View {
        if stars < 0 {
            Image(systemName: "xmark").foregroundStyle(DK.Feedback.error)
        } else {
            HStack(spacing: 1) {
                ForEach(0..<5, id: \.self) { i in
                    Image(systemName: i < stars ? "star.fill" : "star")
                        .foregroundStyle(i < stars ? DK.Rating.star : DK.Rating.starEmpty)
                }
            }
        }
    }
}

/// Sterne zum Importieren oder Filtern einzeln ankreuzen (✕ = abgelehnt, 0 = ohne Sterne), dazu schnelle Vorgaben.
public struct StarFilterPicker: View {
    @Binding public var stars: Set<Int>
    /// Als Filter: Sind alle Stufen gewählt, ist nichts gefiltert. Die Knöpfe sind dann grau, und der erste Klick
    /// wählt nur diese Stufe. Beim Import bleiben es Häkchen („was wird kopiert“).
    private let isFilter: Bool

    public init(stars: Binding<Set<Int>>, isFilter: Bool = false) {
        self._stars = stars
        self.isFilter = isFilter
    }

    /// Filter nach einem Klick auf `n`; die letzte abgewählte Stufe hebt den Filter auf.
    static func filter(_ stars: Set<Int>, toggling n: Int) -> Set<Int> {
        if stars == IngestSettings.allStars { return [n] }
        let next = stars.symmetricDifference([n])
        return next.isEmpty ? IngestSettings.allStars : next
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(-1...5, id: \.self) { n in
                let on = stars.contains(n) && !(isFilter && stars == IngestSettings.allStars)
                Button {
                    if isFilter { stars = Self.filter(stars, toggling: n) } else { stars.formSymmetricDifference([n]) }
                } label: {
                    Text(n < 0 ? "✕" : n == 0 ? "0" : "\(n)★").font(DK.Font.micro).frame(minWidth: 22)
                        .padding(.horizontal, DK.Space.xs).padding(.vertical, 2)
                        .foregroundStyle(on ? DK.Text.onPhoto : DK.Text.secondary)
                        .background(on ? DK.State.accent : DK.Line.strong, in: .rect(cornerRadius: DK.Radius.thumb + 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(n < 0 ? "Abgelehnt" : n == 0 ? "Ohne Sterne" : n == 1 ? "1 Stern" : "\(n) Sterne")
            }
            Menu {
                Button("Alle") { stars = IngestSettings.allStars }
                ForEach(1...5, id: \.self) { n in Button("ab \(n) ★") { stars = Set(n...5) } }
                Button("Keine") { stars = [] }
            } label: { Image(systemName: "line.3.horizontal.decrease") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(Tip.Browser.starPresets)
        }
        .fixedSize()
    }
}
