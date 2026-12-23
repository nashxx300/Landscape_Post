import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Aufnahmedaten einer Datei, gelesen per ImageIO (ohne das Bild zu entwickeln).
public struct PhotoInfo: Codable, Hashable, Sendable {
    public var url: URL
    public var date: Date?
    public var width: Int
    public var height: Int
    public var orientation: Int
    public var camera: String?
    public var lens: String?
    public var focalLength: Double?
    public var exposureTime: Double?
    public var fNumber: Double?
    public var iso: Double?
    public var exposureBias: Double?
    /// In der Datei eingebettete Bewertung (0–5, IPTC oder XMP); Sidecar-Dateien haben Vorrang (siehe `Library`).
    public var embeddedRating: Int?
    /// Brennweite umgerechnet auf Kleinbild (für das Panorama: Bildwinkel); fehlt bei vielen Kameras.
    public var focalLength35: Double? = nil
    /// Belichtungsprogramm (M, A, S, P), Fokusmodus (AF-C …) und Weißabgleich, für die Info beim Sichten.
    public var program: String? = nil
    public var focusMode: String? = nil
    public var whiteBalance: String? = nil
    /// Messmethode (EXIF MeteringMode: 2 mittenbetont, 3 Spot, 5 Matrix …), Blitz ausgelöst, GPS vorhanden.
    public var meteringMode: Int? = nil
    public var flashFired: Bool? = nil
    public var hasGPS: Bool? = nil
    /// Videodatei (.mov, .mp4, .m4v).
    public var isVideo: Bool = false
    /// Laufzeit des Videos in Sekunden.
    public var duration: TimeInterval? = nil

    public var fileName: String { url.lastPathComponent }

    public var durationText: String? {
        guard let d = duration, d > 0 else { return nil }
        guard let sec = Int(exactly: d.rounded()) else { return nil }
        let m = sec / 60
        let s = sec % 60
        return String(format: "%d:%02d", m, s)
    }

    /// Belichtungswert der Aufnahme relativ zu ISO 100: kleiner = mehr Licht eingefangen = helleres Bild.
    /// Vergleichbar innerhalb einer Serie, um Belichtungsreihen zu erkennen.
    public var exposureValue: Double? {
        guard let t = exposureTime, let n = fNumber, t > 0, n > 0 else { return nil }
        return log2(n * n / t) - log2((iso ?? 100) / 100)
    }

    public var exposureText: String {
        if isVideo {
            var parts: [String] = []
            if let dt = durationText { parts.append(dt) }
            if width >= 3840 { parts.append("4K UHD") }
            else if width >= 1920 { parts.append("Full HD") }
            else if width > 0 { parts.append("\(width)×\(height)") }
            if let c = camera { parts.append(c) }
            return parts.isEmpty ? L("Video") : parts.joined(separator: " · ")
        }
        var parts: [String] = []
        if let t = Self.exposureTimeText(exposureTime) { parts.append(t) }
        if let n = fNumber { parts.append(String(format: "f/%g", n)) }
        if let i = iso.flatMap({ Int(exactly: $0.rounded()) }) { parts.append("ISO \(i)") }
        if let f = focalLength { parts.append(String(format: "%g mm", f)) }
        return parts.joined(separator: " · ")
    }

    /// „1/250 s“ oder „2 s“. Die Zahl stammt aus der Datei: 0, unendlich und Unsinn ergeben `nil`.
    public static func exposureTimeText(_ t: Double?) -> String? {
        guard let t, t > 0, t.isFinite else { return nil }
        if t >= 1 { return String(format: "%g s", t) }
        return Int(exactly: (1 / t).rounded()).map { "1/\($0) s" }
    }

    public static func read(_ url: URL) -> PhotoInfo? {
        if MediaTypes.isVideo(url) {
            return readVideo(url)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = p[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        let iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]

        func num(_ d: [CFString: Any], _ k: CFString) -> Double? {
            let v = (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? [NSNumber])?.first?.doubleValue
            return v.flatMap { $0.isFinite ? $0 : nil }
        }
        var date: Date?
        if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String ?? tiff[kCGImagePropertyTIFFDateTime] as? String {
            date = exifDateFormatter.date(from: s)
            // Hundertstel aus SubsecTimeOriginal, damit Serienbilder derselben Sekunde sortierbar bleiben.
            if let sub = exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, sub.allSatisfy(\.isASCII), sub.allSatisfy(\.isNumber),
               let v = Double("0." + sub) {
                date = date?.addingTimeInterval(v)
            }
        }
        let orientation = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        var w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        var h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        // Angaben aus dem Dateikopf; begrenzt, damit Breite mal Höhe nie überläuft.
        w = min(max(w, 0), Int(Int32.max)); h = min(max(h, 0), Int(Int32.max))
        if orientation >= 5 { swap(&w, &h) }
        let make = tiff[kCGImagePropertyTIFFMake] as? String
        let model = tiff[kCGImagePropertyTIFFModel] as? String
        var info = PhotoInfo(
            url: url, date: date, width: w, height: h, orientation: orientation,
            camera: model ?? make,
            lens: (exif[kCGImagePropertyExifLensModel] ?? aux[kCGImagePropertyExifAuxLensModel]) as? String,
            focalLength: num(exif, kCGImagePropertyExifFocalLength),
            exposureTime: num(exif, kCGImagePropertyExifExposureTime),
            fNumber: num(exif, kCGImagePropertyExifFNumber),
            iso: num(exif, kCGImagePropertyExifISOSpeedRatings),
            exposureBias: num(exif, kCGImagePropertyExifExposureBiasValue),
            embeddedRating: (iptc[kCGImagePropertyIPTCStarRating] as? NSNumber)?.intValue)
        // Bewertung in der Kamera: Die Z8 schreibt sie ins eingebettete XMP, nicht nach IPTC.
        if info.embeddedRating == nil, let meta = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
           let s = CGImageMetadataCopyStringValueWithPath(meta, nil, "xmp:Rating" as CFString) as String? {
            info.embeddedRating = Int(s)
        }
        info.focalLength35 = num(exif, kCGImagePropertyExifFocalLenIn35mmFilm)
        let programs = [1: L("Manuell (M)"), 2: L("Programm (P)"), 3: L("Zeitautomatik (A)"), 4: L("Blendenautomatik (S)"),
                        5: L("Kreativ"), 6: L("Action"), 7: L("Porträt"), 8: L("Landschaft")]
        info.program = num(exif, kCGImagePropertyExifExposureProgram).flatMap { Int(exactly: $0) }.flatMap { programs[$0] }
        // Manche Kameras schreiben Fokusmodus und Weißabgleich in die Herstellerdaten.
        let nikon = p[kCGImagePropertyMakerNikonDictionary] as? [CFString: Any] ?? [:]
        func text(_ v: Any?) -> String? {
            (v as? String)?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        info.focusMode = text(nikon[kCGImagePropertyMakerNikonFocusMode])
        info.whiteBalance = text(nikon[kCGImagePropertyMakerNikonWhiteBalanceMode])
            ?? num(exif, kCGImagePropertyExifWhiteBalance).map { $0 == 0 ? L("Auto") : L("Manuell") }
        info.meteringMode = num(exif, kCGImagePropertyExifMeteringMode).flatMap { Int(exactly: $0) }
        info.flashFired = num(exif, kCGImagePropertyExifFlash).flatMap { Int(exactly: $0) }.map { $0 & 1 == 1 }
        info.hasGPS = p[kCGImagePropertyGPSDictionary] != nil
        return info
    }

    private static func readVideo(_ url: URL) -> PhotoInfo? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        var dur: TimeInterval? = nil
        let d = CMTimeGetSeconds(asset.duration)
        if d.isFinite && d > 0 { dur = d }

        var w = 1920, h = 1080
        if let track = asset.tracks(withMediaType: .video).first {
            let size = track.naturalSize.applying(track.preferredTransform)
            w = Int(exactly: abs(size.width).rounded()).map { min($0, Int(Int32.max)) } ?? w
            h = Int(exactly: abs(size.height).rounded()).map { min($0, Int(Int32.max)) } ?? h
        }

        var date: Date? = nil
        let formats = [AVMetadataFormat.quickTimeMetadata, .isoUserData]
        for fmt in formats {
            for item in asset.metadata(forFormat: fmt) {
                if item.commonKey == .commonKeyCreationDate, let str = item.stringValue {
                    date = ISO8601DateFormatter().date(from: str) ?? exifDateFormatter.date(from: str)
                    if date != nil { break }
                }
            }
            if date != nil { break }
        }
        if date == nil {
            date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }

        return PhotoInfo(
            url: url, date: date, width: w, height: h, orientation: 1,
            camera: nil, lens: nil, focalLength: nil, exposureTime: nil,
            fNumber: nil, iso: nil, exposureBias: nil, embeddedRating: nil,
            focalLength35: nil, program: nil, focusMode: nil, whiteBalance: nil,
            meteringMode: nil, flashFired: nil, hasGPS: nil,
            isVideo: true, duration: dur
        )
    }

    /// Brennweite in Pixeln der langen Bildseite (Kleinbild-Annahme, wenn die Umrechnung fehlt).
    public var focalPixelsLongSide: Double? {
        let long = Double(max(width, height))
        if let f35 = focalLength35, f35 > 0 { return f35 / 36 * long }
        if let f = focalLength, f > 0 { return f / 36 * long }
        return nil
    }

    static let exifDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()
}

public enum Thumbnail {
    /// Größte Bildfläche, die entpackt wird (1 Gigapixel; keine Kamera kommt in die Nähe).
    public static let maxPixels = 1_000_000_000

    /// Prüft die Abmessungen im Dateikopf vor dem Entpacken. Ohne lesbaren Kopf entscheidet der Decoder.
    static func isReasonableSize(_ src: CGImageSource) -> Bool {
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return true }
        return w > 0 && h > 0 && w <= maxPixels / h
    }

    /// Schnelle Vorschau: bei RAW das eingebettete JPEG, bei Videos das erste Frame, sonst verkleinert. Ausrichtung angewendet.
    public static func make(_ url: URL, maxPixel: Int) -> CGImage? {
        if MediaTypes.isVideo(url) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            let time = CMTime(seconds: 0.5, preferredTimescale: 600)
            return (try? gen.copyCGImage(at: time, actualTime: nil))
                ?? (try? gen.copyCGImage(at: .zero, actualTime: nil))
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              isReasonableSize(src)
        else { return nil }
        return scaled(src, maxPixel: maxPixel)
    }

    /// Verkleinerte Fassung. Das eingebettete Vorschaubild ist schnell, bei vielen JPEGs, TIFFs und DNGs aber nur 160 px
    /// groß; dann wird das Bild selbst verkleinert.
    static func scaled(_ src: CGImageSource, maxPixel: Int) -> CGImage? {
        var opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let embedded = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        if let embedded, isLargeEnough(embedded, for: src, maxPixel: maxPixel) { return embedded }
        opts[kCGImageSourceCreateThumbnailFromImageIfAbsent] = nil
        opts[kCGImageSourceCreateThumbnailFromImageAlways] = true
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) ?? embedded
    }

    /// Reicht die eingebettete Vorschau für `maxPixel`? Bei RAW genügt die halbe Größe, denn dort wäre das
    /// Entwickeln der Aufnahme deutlich langsamer.
    public static func isLargeEnough(_ preview: CGImage, for src: CGImageSource, maxPixel: Int) -> Bool {
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return true }
        let wanted = Double(min(maxPixel, max(w, h)))
        let isRAW = (CGImageSourceGetType(src) as String?).flatMap { UTType($0) }?.conforms(to: .rawImage) ?? false
        return Double(max(preview.width, preview.height)) >= wanted * (isRAW ? 0.5 : 0.95)
    }

    /// Dekodiert das Bild in voller Auflösung (mit korrekter EXIF-Ausrichtung) für die 100-%-Schärfekontrolle.
    public static func fullResolution(_ url: URL) -> CGImage? {
        if MediaTypes.isVideo(url) {
            return make(url, maxPixel: 3840)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              isReasonableSize(src)
        else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 16384,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension PhotoInfo {
    /// Felder, die erst später dazukamen, dürfen fehlen: Sonst ließen sich ältere Varianten nicht mehr öffnen.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            url: try c.decode(URL.self, forKey: .url),
            date: try c.decodeIfPresent(Date.self, forKey: .date),
            width: try c.decode(Int.self, forKey: .width),
            height: try c.decode(Int.self, forKey: .height),
            orientation: try c.decode(Int.self, forKey: .orientation),
            camera: try c.decodeIfPresent(String.self, forKey: .camera),
            lens: try c.decodeIfPresent(String.self, forKey: .lens),
            focalLength: try c.decodeIfPresent(Double.self, forKey: .focalLength),
            exposureTime: try c.decodeIfPresent(Double.self, forKey: .exposureTime),
            fNumber: try c.decodeIfPresent(Double.self, forKey: .fNumber),
            iso: try c.decodeIfPresent(Double.self, forKey: .iso),
            exposureBias: try c.decodeIfPresent(Double.self, forKey: .exposureBias),
            embeddedRating: try c.decodeIfPresent(Int.self, forKey: .embeddedRating),
            focalLength35: try c.decodeIfPresent(Double.self, forKey: .focalLength35),
            program: try c.decodeIfPresent(String.self, forKey: .program),
            focusMode: try c.decodeIfPresent(String.self, forKey: .focusMode),
            whiteBalance: try c.decodeIfPresent(String.self, forKey: .whiteBalance),
            meteringMode: try c.decodeIfPresent(Int.self, forKey: .meteringMode),
            flashFired: try c.decodeIfPresent(Bool.self, forKey: .flashFired),
            hasGPS: try c.decodeIfPresent(Bool.self, forKey: .hasGPS),
            isVideo: try c.decodeIfPresent(Bool.self, forKey: .isVideo) ?? false,
            duration: try c.decodeIfPresent(TimeInterval.self, forKey: .duration))
    }
}
