import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Gecachte Bildanalyse-Metriken für die automatische Vorauswahl (100 % lokal via Vision + Pixel-Analyse).
public struct PhotoAnalysisMetrics: Codable, Equatable, Sendable {
    /// Apple Vision Ästhetik-Wert im Bereich ca. -1.0 bis +1.0.
    public var aestheticScore: Float
    /// Von Vision als Utility/Ausschuss erkannt (Screenshot, Beleg, verdeckte Linse, Testbild).
    public var isUtility: Bool
    /// Normierte Schärfe (0.0 = sehr unscharf, 1.0 = sehr scharf).
    public var sharpness: Float
    /// Normierte Belichtungsqualität (0.0 = stark über-/unterbelichtet, 1.0 = ausgewogen).
    public var exposureQuality: Float
    /// Anzahl erkannter Gesichter.
    public var faceCount: Int
    /// Beste erkannte Gesichtsqualität (0.0 bis 1.0).
    public var faceQuality: Float
    /// Rohdaten des Vision-FeaturePrint-Vektors (Float32-Array für Mikrosekunden-Distanz via vDSP).
    public var featurePrintData: Data?
    /// Gecachtes Aufnahmedatum (spart bei Cache-Treffern das erneute Öffnen der RAW-Datei).
    public var cachedDate: Date?
    /// Gecachter Kameraname.
    public var cachedCamera: String?
    /// `true`, wenn `cachedDate` aus den EXIF-/TIFF-Daten stammt, `false` bei Datei-Erstelldatum.
    /// `nil` bei älteren Cache-Einträgen (wird beim nächsten Analyse-Lauf ergänzt).
    public var cachedDateIsEXIF: Bool?
    /// Lange Seite des analysierten Bildes. `nil` bei älteren Einträgen: Bei JPEG & Co. kann das eine
    /// 160-px-Vorschau gewesen sein, sie werden deshalb neu analysiert.
    public var analyzedPixels: Int?

    public init(
        aestheticScore: Float = 0,
        isUtility: Bool = false,
        sharpness: Float = 0.5,
        exposureQuality: Float = 0.7,
        faceCount: Int = 0,
        faceQuality: Float = 0,
        featurePrintData: Data? = nil,
        cachedDate: Date? = nil,
        cachedCamera: String? = nil,
        cachedDateIsEXIF: Bool? = nil,
        analyzedPixels: Int? = nil
    ) {
        self.aestheticScore = aestheticScore
        self.isUtility = isUtility
        self.sharpness = sharpness
        self.exposureQuality = exposureQuality
        self.faceCount = faceCount
        self.faceQuality = faceQuality
        self.featurePrintData = featurePrintData
        self.cachedDate = cachedDate
        self.cachedCamera = cachedCamera
        self.cachedDateIsEXIF = cachedDateIsEXIF
        self.analyzedPixels = analyzedPixels
    }
}

/// Vollständiger Datensatz eines Fotos für die Vorauswahl-Verteilung.
public struct PhotoCurationRecord: Sendable {
    public let url: URL
    public let date: Date?
    public let camera: String?
    public let isRAW: Bool
    public let userStars: Int
    public let metrics: PhotoAnalysisMetrics
    /// `true`, wenn `date` das echte Aufnahmedatum aus EXIF ist (nicht das Datei-Erstelldatum).
    public let hasEXIFDate: Bool

    /// Handyfoto – alle Handys werden gleich behandelt, unabhängig vom Gerät.
    public var isPhone: Bool {
        if isRAW { return false }
        let cam = (camera ?? "").lowercased()
        let phoneMarkers = ["iphone", "pixel", "galaxy", "sm-", "huawei", "xiaomi", "oneplus", "redmi", "oppo", "motorola", "nokia"]
        if phoneMarkers.contains(where: { cam.contains($0) }) { return true }
        // HEIC ohne Kameramodell stammt praktisch immer vom Handy
        return cam.isEmpty && ["heic", "heif"].contains(url.pathExtension.lowercased())
    }

    public init(
        url: URL,
        date: Date?,
        camera: String?,
        isRAW: Bool,
        userStars: Int,
        metrics: PhotoAnalysisMetrics,
        hasEXIFDate: Bool = true
    ) {
        self.url = url
        self.date = date
        self.hasEXIFDate = hasEXIFDate && date != nil
        self.camera = camera
        self.isRAW = isRAW
        self.userStars = userStars
        self.metrics = metrics
    }
}

/// Einstellungen des Vorauswahl- & Fotobuch-Assistenten.
public struct CurationOptions: Codable, Equatable, Sendable {
    public var mustHaveCount: Int = 80
    public var niceCount: Int = 150
    public var additionalCount: Int = 250
    public var balanceByDay: Bool = true
    public var clusterSimilarMotifs: Bool = true
    public var respectRatings: Bool = true
    public var preferFaces: Bool = true
    public var utilityToRest: Bool = true
    public var preferRAWOverJPEG: Bool = true
    public var includeSubfolders: Bool = true
    public var excludeVideos: Bool = true
    /// Maximale FeaturePrint-Distanz für „gleiches Motiv“ (niedriger = strenger).
    /// Kalibriert an echten Kamera-Serien (Vision FeaturePrint Rev. 2, normierte 768-D-Vektoren):
    /// Serienbilder liegen bei ~0,2–0,7, zufällige Bildpaare bei ~0,85–1,1.
    /// Bei kurzen Abständen zwischen den Aufnahmen wird die Schwelle automatisch großzügiger (siehe `motifThreshold`).
    public var motifDistanceThreshold: Float = 0.55
    /// Zeitfenster (Sekunden), innerhalb dessen ähnliche Motive als eine Serie gebündelt werden.
    public var motifTimeWindow: TimeInterval = 600
    /// Vielfalt in Must Have / Nice: Zwei Fotos innerhalb von `motifDiversityWindow` Sekunden,
    /// deren Distanz unter diesem Wert liegt, gelten als „zu ähnlich“ für dieselbe Stufe.
    public var motifDiversityDistance: Float = 0.75
    public var motifDiversityWindow: TimeInterval = 900
    /// Handy-Anteil je Stufe (0…1). `nil` = automatisch nach dem Anteil der Handy-Motive.
    public var phoneShareOverride: Double?

    /// Maximaler Abstand (Sekunden) zwischen zwei Aufnahmen derselben Fokus-/Belichtungsreihe (2★/4★).
    public var bracketSeriesWindow: TimeInterval = 30

    /// Sterne-Schema: 2★ und 4★ markieren Fotos einer Fokus- oder Belichtungsreihe.
    public static func isBracketRating(_ stars: Int) -> Bool { stars == 2 || stars == 4 }
    /// Sterne-Schema: 1★ (und Ablehnen) = Ausschuss.
    public static func isRejectRating(_ stars: Int) -> Bool { stars < 0 || stars == 1 }

    /// Schwelle für „gleiches Motiv“ abhängig vom zeitlichen Abstand zweier Aufnahmen:
    /// Serienbilder (Sekunden auseinander) dürfen sich stärker unterscheiden (Schwenk, Zoom, Fahrt).
    public func motifThreshold(secondsApart dt: TimeInterval?) -> Float {
        guard let dt else { return motifDistanceThreshold }
        if dt <= 20 { return motifDistanceThreshold + 0.30 }
        if dt <= 90 { return motifDistanceThreshold + 0.18 }
        return motifDistanceThreshold
    }

    /// Nur Fotos berücksichtigen, deren EXIF-Aufnahmedatum im Zeitraum liegt.
    public var limitToDateRange: Bool = false
    /// Erster Tag des Zeitraums (inklusive, ab 00:00 Uhr).
    public var dateRangeStart: Date?
    /// Letzter Tag des Zeitraums (inklusive, bis 23:59:59 Uhr).
    public var dateRangeEnd: Date?
    /// Fotos ohne EXIF-Aufnahmedatum (z. B. Screenshots, Messenger-Bilder) trotz Zeitraum behalten.
    public var keepPhotosWithoutEXIFDate: Bool = true

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case mustHaveCount, niceCount, additionalCount, balanceByDay, clusterSimilarMotifs, respectRatings
        case preferFaces, utilityToRest, preferRAWOverJPEG, includeSubfolders, excludeVideos
        case motifDistanceThreshold, motifTimeWindow
        case limitToDateRange, dateRangeStart, dateRangeEnd, keepPhotosWithoutEXIFDate
        case phoneShareOverride
    }

    /// Tolerantes Dekodieren: fehlende Felder (ältere gespeicherte Projekte) behalten ihren Standardwert.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CurationOptions()
        mustHaveCount = try c.decodeIfPresent(Int.self, forKey: .mustHaveCount) ?? d.mustHaveCount
        niceCount = try c.decodeIfPresent(Int.self, forKey: .niceCount) ?? d.niceCount
        additionalCount = try c.decodeIfPresent(Int.self, forKey: .additionalCount) ?? d.additionalCount
        balanceByDay = try c.decodeIfPresent(Bool.self, forKey: .balanceByDay) ?? d.balanceByDay
        clusterSimilarMotifs = try c.decodeIfPresent(Bool.self, forKey: .clusterSimilarMotifs) ?? d.clusterSimilarMotifs
        respectRatings = try c.decodeIfPresent(Bool.self, forKey: .respectRatings) ?? d.respectRatings
        preferFaces = try c.decodeIfPresent(Bool.self, forKey: .preferFaces) ?? d.preferFaces
        utilityToRest = try c.decodeIfPresent(Bool.self, forKey: .utilityToRest) ?? d.utilityToRest
        preferRAWOverJPEG = try c.decodeIfPresent(Bool.self, forKey: .preferRAWOverJPEG) ?? d.preferRAWOverJPEG
        includeSubfolders = try c.decodeIfPresent(Bool.self, forKey: .includeSubfolders) ?? d.includeSubfolders
        excludeVideos = try c.decodeIfPresent(Bool.self, forKey: .excludeVideos) ?? d.excludeVideos
        // Ähnlichkeits-Schwellen sind interne, kalibrierte Werte – immer die aktuellen Standardwerte verwenden.
        motifDistanceThreshold = d.motifDistanceThreshold
        motifTimeWindow = d.motifTimeWindow
        limitToDateRange = try c.decodeIfPresent(Bool.self, forKey: .limitToDateRange) ?? d.limitToDateRange
        dateRangeStart = try c.decodeIfPresent(Date.self, forKey: .dateRangeStart)
        dateRangeEnd = try c.decodeIfPresent(Date.self, forKey: .dateRangeEnd)
        keepPhotosWithoutEXIFDate = try c.decodeIfPresent(Bool.self, forKey: .keepPhotosWithoutEXIFDate) ?? d.keepPhotosWithoutEXIFDate
        phoneShareOverride = try c.decodeIfPresent(Double.self, forKey: .phoneShareOverride)
    }

    /// Prüft, ob ein Foto den Zeitraum-Filter passiert.
    public func passesDateRange(_ rec: PhotoCurationRecord, calendar: Calendar = .current) -> Bool {
        guard limitToDateRange else { return true }
        guard rec.hasEXIFDate, let date = rec.date else { return keepPhotosWithoutEXIFDate }
        if let start = dateRangeStart, date < calendar.startOfDay(for: start) { return false }
        if let end = dateRangeEnd,
           let endExclusive = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)),
           date >= endExclusive {
            return false
        }
        return true
    }
}

/// Tages-Zusammenfassung einer berechneten Vorauswahl.
public struct CurationDayBreakdown: Identifiable, Equatable, Sendable {
    public let dayKey: String
    public let title: String
    public let total: Int
    public let mustHave: Int
    public let nice: Int
    public let additional: Int
    public let rest: Int
    public var id: String { dayKey }
}

/// Ergebnis der automatischen Aufteilung in die 4 Sammlungs-Stufen.
public struct CurationResult: Sendable {
    public let tiers: [CurationTier: [URL]]
    public let dayBreakdowns: [CurationDayBreakdown]
    public let clustersByURL: [URL: [URL]]
    public let totalAnalyzed: Int
    public let utilityCount: Int
    public let clusterCount: Int
    /// Fotos, die wegen des Zeitraum-Filters in keiner Stufe landen.
    public var excludedByDateCount: Int = 0
    /// Anteil der Motive, deren bestes Bild ein Handyfoto ist (Grundlage des automatischen Handy-Anteils).
    public var automaticPhoneShare: Double = 0
    /// Tatsächlich verwendeter Handy-Anteil (automatisch oder manuell).
    public var appliedPhoneShare: Double = 0
    /// Berücksichtigte Handyfotos insgesamt (im Zeitraum).
    public var phonePhotoCount: Int = 0
    /// Handyfotos je Stufe.
    public var phoneCountsByTier: [CurationTier: Int] = [:]
    /// Berücksichtigte Fotos (analysiert minus Zeitraum-Ausschluss).
    public var totalIncluded: Int { totalAnalyzed - excludedByDateCount }

    public func urls(for tier: CurationTier) -> [URL] {
        tiers[tier] ?? []
    }
}

/// Schneller, binärer lokaler Cache für Bildanalyse-Ergebnisse (`analysis_cache_v2.plist`).
/// Binäre PropertyLists sind bei tausenden FeaturePrint-Vektoren ~10× schneller als JSON+Base64.
public final class PhotoAnalysisCache: @unchecked Sendable {
    private var entries: [String: PhotoAnalysisMetrics]
    private let url: URL
    private let lock = NSLock()
    private var dirty = false

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("analysis_cache_v2.plist")
    }

    public init(url: URL = PhotoAnalysisCache.defaultURL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let decoded = try? PropertyListDecoder().decode([String: PhotoAnalysisMetrics].self, from: data) {
            self.entries = decoded
        } else {
            self.entries = [:]
        }
    }

    public static func cacheKey(for fileURL: URL) -> String {
        let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = vals?.fileSize ?? 0
        let mtime = Int(vals?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return "\(fileURL.standardizedFileURL.path)|\(size)|\(mtime)"
    }

    public func get(for fileURL: URL) -> PhotoAnalysisMetrics? {
        let k = Self.cacheKey(for: fileURL)
        lock.lock()
        defer { lock.unlock() }
        return entries[k]
    }

    public func set(_ metrics: PhotoAnalysisMetrics, for fileURL: URL) {
        let k = Self.cacheKey(for: fileURL)
        lock.lock()
        entries[k] = metrics
        dirty = true
        lock.unlock()
    }

    public func save() {
        lock.lock()
        guard dirty else { lock.unlock(); return }
        let snapshot = entries
        dirty = false
        lock.unlock()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = PropertyListEncoder()
            enc.outputFormat = .binary
            let data = try enc.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            // Cache-Fehler sind unkritisch.
        }
    }
}

/// Lokale Bildanalyse via macOS Vision (Neural Engine) + schneller Schärfe-/Belichtungs-Auswertung.
/// Optimiert für große Urlaubsarchive (3.000–4.000+ Fotos):
/// - Einziger I/O-Durchgang pro Datei (EXIF + 360px-Vorschau aus derselben `CGImageSource`)
/// - `autoreleasepool` pro Bild verhindert Speicheranstieg
/// - Optionale Requests (Gesichter/FeaturePrints nur wenn aktiviert)
/// - Rohdaten-FeaturePrints + binärer Cache + periodisches Zwischenspeichern
public enum PhotoAnalyzer {
    private static let exifDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    /// Liest EXIF-Datum, Kamera und eine schnelle 360px-Vorschau in einem einzigen Dateizugriff.
    /// Liest nur das EXIF-/TIFF-Aufnahmedatum (ohne Vorschau). `nil`, wenn keines vorhanden ist.
    public static func exifDate(of url: URL) -> Date? {
        guard !MediaTypes.isVideo(url),
              let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return nil
        }
        return exifDate(from: props)
    }

    private static func exifDate(from props: [CFString: Any]) -> Date? {
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard let s = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? (exif?[kCGImagePropertyExifDateTimeDigitized] as? String)
            ?? (tiff?[kCGImagePropertyTIFFDateTime] as? String) else {
            return nil
        }
        return exifDateFormatter.date(from: s)
    }

    private static func loadPreviewAndEXIF(url: URL, maxPixel: Int = 360) -> (cg: CGImage?, date: Date?, camera: String?, isEXIF: Bool) {
        if MediaTypes.isVideo(url) {
            return (Thumbnail.make(url, maxPixel: maxPixel), nil, nil, false)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              Thumbnail.isReasonableSize(src) else {
            return (nil, nil, nil, false)
        }

        var date: Date? = nil
        var camera: String? = nil
        var isEXIF = false
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            date = exifDate(from: props)
            isEXIF = date != nil
            if let model = tiff?[kCGImagePropertyTIFFModel] as? String {
                camera = model.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if date == nil {
            date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }

        return (Thumbnail.scaled(src, maxPixel: maxPixel), date, camera, isEXIF)
    }

    /// Analysiert eine einzelne Bilddatei anhand einer schnellen 360px-Vorschau.
    public static func analyze(
        url: URL,
        includeFaces: Bool = true,
        includeFeaturePrint: Bool = true
    ) -> PhotoAnalysisMetrics {
        autoreleasepool {
            let (cg, date, camera, isEXIF) = loadPreviewAndEXIF(url: url, maxPixel: 360)
            guard let cg else {
                return PhotoAnalysisMetrics(
                    aestheticScore: -0.5,
                    isUtility: true,
                    sharpness: 0,
                    exposureQuality: 0,
                    cachedDate: date,
                    cachedCamera: camera,
                    cachedDateIsEXIF: isEXIF,
                    analyzedPixels: 0
                )
            }

            let (sharpness, exposure) = computeSharpnessAndExposure(cg)

            var aestheticScore: Float = 0
            var isUtility = false
            var faceCount = 0
            var faceQuality: Float = 0
            var featureData: Data? = nil

            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            let aestheticsReq = VNCalculateImageAestheticsScoresRequest()
            var requests: [VNRequest] = [aestheticsReq]

            var featureReq: VNGenerateImageFeaturePrintRequest?
            if includeFeaturePrint {
                let req = VNGenerateImageFeaturePrintRequest()
                featureReq = req
                requests.append(req)
            }

            var faceReq: VNDetectFaceCaptureQualityRequest?
            if includeFaces {
                let req = VNDetectFaceCaptureQualityRequest()
                faceReq = req
                requests.append(req)
            }

            do {
                try handler.perform(requests)
                if let obs = aestheticsReq.results?.first {
                    aestheticScore = obs.overallScore
                    isUtility = obs.isUtility
                }
                if let fp = featureReq?.results?.first, fp.elementType == .float {
                    featureData = fp.data
                }
                if let faces = faceReq?.results, !faces.isEmpty {
                    faceCount = faces.count
                    faceQuality = faces.compactMap(\.faceCaptureQuality).max() ?? 0.5
                }
            } catch {
                // Falls ein Vision-Request fehlschlägt, bleiben die Pixel-Metriken erhalten.
            }

            return PhotoAnalysisMetrics(
                aestheticScore: aestheticScore,
                isUtility: isUtility,
                sharpness: sharpness,
                exposureQuality: exposure,
                faceCount: faceCount,
                faceQuality: faceQuality,
                featurePrintData: featureData,
                cachedDate: date,
                cachedCamera: camera,
                cachedDateIsEXIF: isEXIF,
                analyzedPixels: max(cg.width, cg.height)
            )
        }
    }

    /// Analysiert eine Liste von Fotos parallel (mit binärem Cache, Zwischenspeicherung, Fortschritt und Abbruch).
    public static func analyzeBatch(
        urls: [URL],
        includeFaces: Bool = true,
        includeFeaturePrint: Bool = true,
        cache: PhotoAnalysisCache = PhotoAnalysisCache(),
        progress: @escaping @Sendable (Int, Int, Int) -> Void = { _, _, _ in }
    ) async -> [PhotoCurationRecord] {
        let total = urls.count
        guard total > 0 else { return [] }

        // 4 parallele Worker lasten Neural Engine + SSD optimal aus ohne ANE-Contention.
        let maxConcurrent = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 4))
        var results = [PhotoCurationRecord?](repeating: nil, count: total)
        var completed = 0
        var cacheHits = 0
        var newlyAnalyzed = 0

        await withTaskGroup(of: (Int, PhotoCurationRecord, Bool).self) { group in
            var nextIndex = 0

            func enqueue(_ idx: Int) {
                let url = urls[idx].standardizedFileURL
                group.addTask(priority: .userInitiated) {
                    let isRAW = MediaTypes.rawExtensions.contains(url.pathExtension.lowercased())
                    let metrics: PhotoAnalysisMetrics
                    let fromCache: Bool
                    if var cached = cache.get(for: url), isRAW || cached.analyzedPixels != nil {
                        if cached.cachedDateIsEXIF == nil {
                            // Älterer Cache-Eintrag: Herkunft des Datums nachträglich bestimmen (nur EXIF-Header lesen).
                            if let exif = Self.exifDate(of: url) {
                                cached.cachedDate = exif
                                cached.cachedDateIsEXIF = true
                            } else {
                                cached.cachedDateIsEXIF = false
                            }
                            cache.set(cached, for: url)
                        }
                        metrics = cached
                        fromCache = true
                    } else {
                        let computed = Self.analyze(
                            url: url,
                            includeFaces: includeFaces,
                            includeFeaturePrint: includeFeaturePrint
                        )
                        cache.set(computed, for: url)
                        metrics = computed
                        fromCache = false
                    }

                    // Sidecar-Bewertung schnell lesen (nur kleine XMP/COS-Datei, kein RAW-Open)
                    let stub = PhotoInfo(url: url, date: metrics.cachedDate, width: 0, height: 0, orientation: 1)
                    let rating = Library.rating(for: stub)

                    let rec = PhotoCurationRecord(
                        url: url,
                        date: metrics.cachedDate,
                        camera: metrics.cachedCamera,
                        isRAW: isRAW,
                        userStars: rating.stars,
                        metrics: metrics,
                        hasEXIFDate: metrics.cachedDateIsEXIF ?? false
                    )
                    return (idx, rec, fromCache)
                }
            }

            while nextIndex < min(maxConcurrent, total) {
                if Task.isCancelled { break }
                enqueue(nextIndex)
                nextIndex += 1
            }

            for await (idx, rec, fromCache) in group {
                results[idx] = rec
                completed += 1
                if fromCache {
                    cacheHits += 1
                } else {
                    newlyAnalyzed += 1
                    if newlyAnalyzed % 250 == 0 {
                        cache.save()
                    }
                }
                if completed % 8 == 0 || completed == total {
                    progress(completed, total, cacheHits)
                }
                if !Task.isCancelled && nextIndex < total {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
        }

        cache.save()
        return results.compactMap { $0 }
    }

    /// Schnelle Graustufen-Schärfe (Laplacian-Varianz) und Belichtungs-Ausgewogenheit auf 128px-Sample.
    static func computeSharpnessAndExposure(_ cg: CGImage) -> (sharpness: Float, exposure: Float) {
        let w = min(128, max(16, cg.width))
        let h = min(128, max(16, cg.height))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return (0.5, 0.7)
        }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var sumLum: Double = 0
        var clippedDark = 0
        var clippedBright = 0
        for p in pixels {
            sumLum += Double(p)
            if p < 12 { clippedDark += 1 }
            else if p > 245 { clippedBright += 1 }
        }
        let n = Double(pixels.count)
        let meanLum = (sumLum / n) / 255.0
        let clipRatio = Double(clippedDark + clippedBright) / n
        let meanPenalty = abs(meanLum - 0.48) * 1.4
        let exposure = Float(max(0, min(1, 1.0 - clipRatio * 1.5 - max(0, meanPenalty - 0.25))))

        var lapSum: Double = 0
        var lapSqSum: Double = 0
        var count: Double = 0
        if w > 2 && h > 2 {
            for y in 1..<(h - 1) {
                let row = y * w
                let up = (y - 1) * w
                let down = (y + 1) * w
                for x in 1..<(w - 1) {
                    let c = Double(pixels[row + x])
                    let lap = Double(pixels[up + x]) + Double(pixels[down + x])
                        + Double(pixels[row + x - 1]) + Double(pixels[row + x + 1]) - 4.0 * c
                    lapSum += lap
                    lapSqSum += lap * lap
                    count += 1
                }
            }
        }
        let variance = count > 0 ? max(0, (lapSqSum / count) - pow(lapSum / count, 2)) : 0
        let sharpness = Float(max(0, min(1, log10(1.0 + variance) / 3.4)))
        return (sharpness, exposure)
    }
}

/// 5-Phasen-Engine zum Clustern, Bewerten und tagesbalancierten Verteilen in Must Have / Nice / Additional / Rest.
public enum CurationEngine {
    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let dayTitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = AppLanguage.isEnglish ? "EEE, d MMM yyyy" : "EE, dd.MM.yyyy"
        f.locale = AppLanguage.locale
        return f
    }()

    public static func dayKey(for date: Date?) -> String {
        guard let date else { return "0000-00-00" }
        return dayKeyFormatter.string(from: date)
    }

    public static func dayTitle(for key: String) -> String {
        if key == "0000-00-00" { return L("Ohne Datum") }
        guard let d = dayKeyFormatter.date(from: key) else { return key }
        return dayTitleFormatter.string(from: d)
    }

    /// Leitet aus mehreren Ordnernamen automatisch einen sauberen Projekt-Gruppennamen ab
    /// (z. B. `Reise-058_2026-05-15_Madeira` + `Reise-059_2026-05-14_Madeira` → `Madeira`).
    public static func suggestedProjectName(from folders: [URL]) -> String {
        guard !folders.isEmpty else { return L("Fotobuch-Vorauswahl") }

        let generic: Set<String> = ["capture", "selects", "output", "trash", "variants", "videos", "dcim"]
        let meaningfulNames: [String] = folders.map { dir in
            let last = dir.lastPathComponent
            if generic.contains(last.lowercased()) {
                let parent = dir.deletingLastPathComponent().lastPathComponent
                if !parent.isEmpty && parent != "/" { return parent }
            }
            return last
        }

        // Häufigstes sinnvolles Wort / Nachsatz nach dem letzten `_` suchen (z. B. `Madeira`)
        let suffixes: [String] = meaningfulNames.compactMap { name in
            let parts = name.split(separator: "_").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count >= 2, let tail = parts.last, tail.count >= 3 {
                return tail
            }
            return nil
        }
        if !suffixes.isEmpty {
            var counts: [String: Int] = [:]
            for s in suffixes { counts[s, default: 0] += 1 }
            if let best = counts.max(by: { $0.value < $1.value }), best.value >= 2 || folders.count == 1 {
                return best.key
            }
        }
        return meaningfulNames.first ?? L("Fotobuch-Vorauswahl")
    }

    /// Schnelle euklidische Distanz zwischen zwei Float32-FeaturePrints via Accelerate (`vDSP`).
    static func featureDistance(_ a: Data, _ b: Data) -> Float? {
        let countA = a.count / MemoryLayout<Float>.size
        let countB = b.count / MemoryLayout<Float>.size
        guard countA > 0, countA == countB else { return nil }
        var distSq: Float = 0
        a.withUnsafeBytes { bufA in
            b.withUnsafeBytes { bufB in
                guard let ptrA = bufA.bindMemory(to: Float.self).baseAddress,
                      let ptrB = bufB.bindMemory(to: Float.self).baseAddress else { return }
                vDSP_distancesq(ptrA, 1, ptrB, 1, &distSq, vDSP_Length(countA))
            }
        }
        return sqrt(max(0, distSq))
    }

    /// Berechnet die 4 Sammlungs-Stufen rein im Speicher (dauert bei 4.000 Fotos < 30 ms).
    public static func curate(records allRecords: [PhotoCurationRecord], options: CurationOptions) -> CurationResult {
        // Phase 0: Zeitraum-Filter (EXIF-Aufnahmedatum) – ausgeschlossene Fotos landen in keiner Stufe.
        let records = options.limitToDateRange ? allRecords.filter { options.passesDateRange($0) } : allRecords
        let excludedByDate = allRecords.count - records.count
        guard !records.isEmpty else {
            return CurationResult(
                tiers: [.mustHave: [], .nice: [], .additional: [], .rest: []],
                dayBreakdowns: [],
                clustersByURL: [:],
                totalAnalyzed: allRecords.count,
                utilityCount: 0,
                clusterCount: 0,
                excludedByDateCount: excludedByDate
            )
        }

        let sorted = records.sorted { a, b in
            let da = a.date ?? .distantFuture
            let db = b.date ?? .distantFuture
            if da != db { return da < db }
            return a.url.lastPathComponent < b.url.lastPathComponent
        }

        // Phase 1: Ausschuss / Abgelehnte abtrennen
        var forcedRest: [PhotoCurationRecord] = []
        var candidates: [PhotoCurationRecord] = []
        var utilityCount = 0

        for rec in sorted {
            // Sterne-Schema: 1★ und Abgelehnt = Ausschuss → immer Rest.
            let isRejected = options.respectRatings && CurationOptions.isRejectRating(rec.userStars)
            let isUtil = options.utilityToRest && rec.metrics.isUtility && !(options.respectRatings && rec.userStars >= 3)
            if rec.metrics.isUtility { utilityCount += 1 }
            if isRejected || isUtil {
                forcedRest.append(rec)
            } else {
                candidates.append(rec)
            }
        }

        // Phase 2: Motiv-Clustering (Zeitfenster + vDSP FeaturePrint-Distanz)
        struct Cluster {
            var members: [PhotoCurationRecord]
            var representativeFP: Data?
            var lastDate: Date?
            var dayKey: String
        }

        var clusters: [Cluster] = []
        // Letztes Foto einer Fokus-/Belichtungsreihe (2★/4★) und sein Cluster.
        var lastBracket: (cluster: Int, date: Date?, day: String)?
        do {
            for rec in candidates {
                let fp = rec.metrics.featurePrintData
                let dKey = dayKey(for: rec.date)
                var matchedIdx: Int? = nil

                // Reihen (2★/4★ kurz hintereinander) gehören immer zusammen – unabhängig vom Bildinhalt,
                // denn Belichtungsreihen unterscheiden sich in der Helligkeit, Fokusreihen in der Schärfe.
                let isBracket = options.respectRatings && CurationOptions.isBracketRating(rec.userStars)
                if isBracket, let lb = lastBracket, lb.day == dKey,
                   let a = rec.date, let b = lb.date, abs(a.timeIntervalSince(b)) <= options.bracketSeriesWindow {
                    matchedIdx = lb.cluster
                }

                if matchedIdx == nil, options.clusterSimilarMotifs, let fp, !clusters.isEmpty {
                    search: for idx in stride(from: clusters.count - 1, through: max(0, clusters.count - 12), by: -1) {
                        let cl = clusters[idx]
                        guard cl.dayKey == dKey else { continue }
                        if let t1 = rec.date, let t0 = cl.lastDate, abs(t1.timeIntervalSince(t0)) > options.motifTimeWindow {
                            continue
                        }
                        // Mit den letzten Mitgliedern vergleichen (nicht nur dem ersten Bild), damit
                        // sich langsam verändernde Serien (Schwenk, Autofahrt) als ein Motiv erkannt werden.
                        for member in cl.members.suffix(8).reversed() {
                            guard let mfp = member.metrics.featurePrintData,
                                  let dist = featureDistance(mfp, fp) else { continue }
                            let dt: TimeInterval? = {
                                guard let a = rec.date, let b = member.date else { return nil }
                                return abs(a.timeIntervalSince(b))
                            }()
                            if dist <= options.motifThreshold(secondsApart: dt) {
                                matchedIdx = idx
                                break search
                            }
                        }
                    }
                }

                let clusterIdx: Int
                if let idx = matchedIdx {
                    clusters[idx].members.append(rec)
                    if let d = rec.date { clusters[idx].lastDate = d }
                    clusterIdx = idx
                } else {
                    clusters.append(Cluster(members: [rec], representativeFP: fp, lastDate: rec.date, dayKey: dKey))
                    clusterIdx = clusters.count - 1
                }
                lastBracket = isBracket ? (clusterIdx, rec.date, dKey) : nil
            }
        }

        var clustersByURL: [URL: [URL]] = [:]
        for cl in clusters where cl.members.count > 1 {
            let urls = cl.members.map(\.url)
            for u in urls { clustersByURL[u] = urls }
        }

        // Phase 3: Scoring & Ranking innerhalb jedes Motiv-Clusters
        struct ScoredItem {
            let record: PhotoCurationRecord
            let dayKey: String
            let clusterIndex: Int
            let rankInCluster: Int
            let effectiveScore: Double
            let pinnedMustHave: Bool
        }

        var scored: [ScoredItem] = []
        scored.reserveCapacity(candidates.count)

        for (clusterIndex, cl) in clusters.enumerated() {
            // Kamera vor Handy nur beim selben Motiv: Zeigen Kamera und Handy dasselbe, gewinnt meist das RAW.
            let mixedSources = cl.members.contains(where: \.isRAW) && cl.members.contains(where: { !$0.isRAW })
            let rawBonus = (options.preferRAWOverJPEG && mixedSources) ? 0.2 : 0
            let ranked = cl.members
                .map { rec -> (PhotoCurationRecord, Double) in
                    (rec, baseScore(for: rec, options: options) + (rec.isRAW ? rawBonus : 0))
                }
                .sorted { $0.1 > $1.1 }

            for (rank, pair) in ranked.enumerated() {
                let rec = pair.0
                let rawScore = pair.1
                // Nur 5★ sind fest gesetzt – und pro Motiv nur das beste Bild. 4★ zählen über den Score
                // (stark bevorzugt), damit eine durchgehend gut bewertete Serie Must Have nicht flutet.
                let pinned = options.respectRatings && rec.userStars >= 5 && rank == 0
                let clusterPenalty: Double
                if cl.members.count == 1 || pinned {
                    clusterPenalty = 0
                } else {
                    switch rank {
                    case 0: clusterPenalty = 0
                    case 1: clusterPenalty = 0.45
                    case 2: clusterPenalty = 0.85
                    default: clusterPenalty = 1.40 + Double(rank - 3) * 0.15
                    }
                }
                scored.append(ScoredItem(
                    record: rec,
                    dayKey: cl.dayKey,
                    clusterIndex: clusterIndex,
                    rankInCluster: rank,
                    effectiveScore: rawScore - (rec.isRAW ? rawBonus : 0) - clusterPenalty,
                    pinnedMustHave: pinned
                ))
            }
        }

        // Phase 4: Tages-balancierte Verteilung auf Must Have / Nice / Additional / Rest
        var assigned: [URL: CurationTier] = [:]
        for rec in forcedRest {
            assigned[rec.url] = .rest
        }

        let targetMust = max(0, options.mustHaveCount)
        let targetNice = max(0, options.niceCount)
        let targetAdd = max(0, options.additionalCount)

        var mustHaveSelected: [ScoredItem] = []
        var pool: [ScoredItem] = []
        for item in scored {
            if item.pinnedMustHave {
                mustHaveSelected.append(item)
                assigned[item.record.url] = .mustHave
            } else {
                pool.append(item)
            }
        }

        /// Bereits gewählte Fotos je Stufe (für Motiv- und Vielfalts-Regeln).
        var tierMembers: [CurationTier: [ScoredItem]] = [.mustHave: mustHaveSelected]

        /// Fairer Handy-Anteil: Anteil der Motive, deren bestes Bild ein Handyfoto ist
        /// (Motive zählen, nicht Fotos – 20 Handy-Serienbilder sind ein Motiv).
        let primaries = scored.filter { $0.rankInCluster == 0 }
        let automaticPhoneShare: Double = primaries.isEmpty ? 0
            : Double(primaries.filter { $0.record.isPhone }.count) / Double(primaries.count)
        let phoneShare = options.phoneShareOverride.map { max(0, min(1, $0)) } ?? automaticPhoneShare

        /// Höchstzahl Fotos desselben Motivs je Stufe (Must Have / Nice: 1, Additional: 2).
        func maxPerCluster(_ tier: CurationTier) -> Int {
            switch tier {
            case .mustHave, .nice: 1
            case .additional: 2
            case .rest: Int.max
            }
        }

        /// Darf `item` in `tier`, ohne ein fast gleiches Bild zu doppeln?
        func fitsVariety(_ item: ScoredItem, tier: CurationTier, clusterCounts: [Int: Int]) -> Bool {
            if (clusterCounts[item.clusterIndex] ?? 0) >= maxPerCluster(tier) { return false }
            guard options.clusterSimilarMotifs, tier == .mustHave || tier == .nice,
                  let fp = item.record.metrics.featurePrintData,
                  let date = item.record.date else { return true }
            for other in tierMembers[tier] ?? [] where other.dayKey == item.dayKey {
                guard let od = other.record.date,
                      abs(od.timeIntervalSince(date)) <= options.motifDiversityWindow,
                      let ofp = other.record.metrics.featurePrintData,
                      let dist = featureDistance(ofp, fp) else { continue }
                if dist < options.motifDiversityDistance { return false }
            }
            return true
        }

        func pick(count: Int, into tier: CurationTier, preferPrimaryMotifs: Bool) {
            guard count > 0, !pool.isEmpty else { return }

            let eligible: [ScoredItem]
            if preferPrimaryMotifs && options.clusterSimilarMotifs {
                eligible = pool.sorted { a, b in
                    if (a.rankInCluster == 0) != (b.rankInCluster == 0) {
                        return a.rankInCluster == 0
                    }
                    return a.effectiveScore > b.effectiveScore
                }
            } else {
                eligible = pool.sorted { $0.effectiveScore > $1.effectiveScore }
            }

            var chosen = Set<URL>()
            var clusterCounts: [Int: Int] = [:]
            var phoneCount = 0
            for m in tierMembers[tier] ?? [] {
                clusterCounts[m.clusterIndex, default: 0] += 1
                if m.record.isPhone { phoneCount += 1 }
            }
            // Quoten je Quelle für die gesamte Stufe (inkl. bereits fest gesetzter 5★).
            let tierTotal = count + (tierMembers[tier]?.count ?? 0)
            let phoneQuota = Int((Double(tierTotal) * phoneShare).rounded())
            let cameraQuota = tierTotal - phoneQuota
            var cameraCount = (tierMembers[tier]?.count ?? 0) - phoneCount

            func fitsSource(_ item: ScoredItem) -> Bool {
                item.record.isPhone ? phoneCount < phoneQuota : cameraCount < cameraQuota
            }

            func take(_ item: ScoredItem) {
                chosen.insert(item.record.url)
                clusterCounts[item.clusterIndex, default: 0] += 1
                tierMembers[tier, default: []].append(item)
                if item.record.isPhone { phoneCount += 1 } else { cameraCount += 1 }
            }

            if options.balanceByDay {
                let byDay = Dictionary(grouping: eligible, by: \.dayKey)
                let days = byDay.keys.sorted()
                if days.count > 1 {
                    var weights: [String: Double] = [:]
                    var totalWeight: Double = 0
                    for d in days {
                        let list = byDay[d] ?? []
                        let uniqueCount = max(1, list.filter { $0.rankInCluster == 0 }.count)
                        let w = sqrt(Double(uniqueCount))
                        weights[d] = w
                        totalWeight += w
                    }
                    for d in days {
                        let quota = Int((Double(count) * (weights[d] ?? 0) / max(totalWeight, 0.001)).rounded(.down))
                        guard quota > 0, let list = byDay[d] else { continue }
                        var taken = 0
                        for item in list where taken < quota {
                            if fitsSource(item), fitsVariety(item, tier: tier, clusterCounts: clusterCounts) {
                                take(item)
                                taken += 1
                            }
                        }
                    }
                }
            }

            // Auffüllen nach Score – zuerst mit Quellen- und Vielfalts-Regeln, dann ohne Quellen-Quote,
            // nur falls nötig ganz ohne Regeln.
            if chosen.count < count {
                for item in eligible where !chosen.contains(item.record.url) {
                    if fitsSource(item), fitsVariety(item, tier: tier, clusterCounts: clusterCounts) {
                        take(item)
                        if chosen.count >= count { break }
                    }
                }
            }
            if chosen.count < count {
                for item in eligible where !chosen.contains(item.record.url) {
                    if fitsVariety(item, tier: tier, clusterCounts: clusterCounts) {
                        take(item)
                        if chosen.count >= count { break }
                    }
                }
            }
            if chosen.count < count {
                for item in eligible where !chosen.contains(item.record.url) {
                    take(item)
                    if chosen.count >= count { break }
                }
            }

            for u in chosen {
                assigned[u] = tier
            }
            pool.removeAll { chosen.contains($0.record.url) }
        }

        let remainingMust = max(0, targetMust - mustHaveSelected.count)
        pick(count: remainingMust, into: .mustHave, preferPrimaryMotifs: true)
        pick(count: targetNice, into: .nice, preferPrimaryMotifs: false)
        pick(count: targetAdd, into: .additional, preferPrimaryMotifs: false)

        for item in pool {
            assigned[item.record.url] = .rest
        }

        // Phase 5: Chronologisch pro Stufe sortieren & Tages-Statistik erzeugen
        var tiers: [CurationTier: [URL]] = [.mustHave: [], .nice: [], .additional: [], .rest: []]
        var dayStats: [String: (total: Int, must: Int, nice: Int, add: Int, rest: Int)] = [:]

        for rec in sorted {
            let tier = assigned[rec.url] ?? .rest
            tiers[tier, default: []].append(rec.url)

            let dk = dayKey(for: rec.date)
            var st = dayStats[dk] ?? (0, 0, 0, 0, 0)
            st.total += 1
            switch tier {
            case .mustHave: st.must += 1
            case .nice: st.nice += 1
            case .additional: st.add += 1
            case .rest: st.rest += 1
            }
            dayStats[dk] = st
        }

        let breakdowns = dayStats.keys.sorted().map { dk -> CurationDayBreakdown in
            let st = dayStats[dk]!
            return CurationDayBreakdown(
                dayKey: dk,
                title: dayTitle(for: dk),
                total: st.total,
                mustHave: st.must,
                nice: st.nice,
                additional: st.add,
                rest: st.rest
            )
        }

        var phoneCounts: [CurationTier: Int] = [:]
        for rec in sorted where rec.isPhone {
            phoneCounts[assigned[rec.url] ?? .rest, default: 0] += 1
        }

        return CurationResult(
            tiers: tiers,
            dayBreakdowns: breakdowns,
            clustersByURL: clustersByURL,
            totalAnalyzed: allRecords.count,
            utilityCount: utilityCount,
            clusterCount: clusters.count,
            excludedByDateCount: excludedByDate,
            automaticPhoneShare: automaticPhoneShare,
            appliedPhoneShare: phoneShare,
            phonePhotoCount: sorted.filter(\.isPhone).count,
            phoneCountsByTier: phoneCounts
        )
    }

    static func baseScore(for rec: PhotoCurationRecord, options: CurationOptions) -> Double {
        let m = rec.metrics
        let normAesthetic = max(0.0, min(1.0, (Double(m.aestheticScore) + 1.0) / 2.0))
        let normSharpness = max(0.0, min(1.0, Double(m.sharpness)))
        let normExposure = max(0.0, min(1.0, Double(m.exposureQuality)))

        var score = normAesthetic * 0.48 + normSharpness * 0.28 + normExposure * 0.16

        if options.preferFaces && m.faceCount > 0 {
            score += 0.08 + Double(m.faceQuality) * 0.12
        }
        // Kein pauschaler RAW-Bonus mehr: Kamera vor Handy gilt nur innerhalb desselben Motivs (siehe Ranking).
        if options.respectRatings {
            // Sterne-Schema: 5★ ausgezeichnet, 3★ Standard, 4★/2★ Reihen-Fotos (zählen wie Standard,
            // 4★ minimal vor 2★ als Vertreter der Reihe), 1★ Ausschuss (landet vorher schon in Rest).
            // Unbewertet (0) = Standard wie 3★: „nicht gesichtet“ heißt nicht „schlechter“ (z. B. Handyfotos).
            switch rec.userStars {
            case 5: score += 2.0
            case 4, 3, 0: score += 0.45
            case 2: score += 0.40
            default: break
            }
        }
        return score
    }
}
