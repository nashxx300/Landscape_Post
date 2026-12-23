import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Seitenverhältnis für schnellen Fotobuch-Beschnitt.
public enum AspectCrop: String, Codable, CaseIterable, Sendable {
    case original = "Original"
    case ratio3x2 = "3:2"
    case ratio4x3 = "4:3"
    case ratio16x9 = "16:9"
    case square = "1:1"

    /// Verhältnis (Breite / Höhe für Querformat; Hochformat wird automatisch gespiegelt).
    public var ratio: CGFloat? {
        switch self {
        case .original: nil
        case .ratio3x2: 3.0 / 2.0
        case .ratio4x3: 4.0 / 3.0
        case .ratio16x9: 16.0 / 9.0
        case .square: 1.0
        }
    }
}

/// Non-destruktive Basis-Anpassungen für die schnelle Fotobuch-Entwicklung in `Photo_sort`.
public struct QuickDevelopSettings: Codable, Equatable, Sendable {
    public var autoEnhance: Bool = false
    /// Belichtung in EV (-2.0 … +2.0).
    public var exposure: Double = 0
    /// Lichter (-1.0 … +1.0; negativ = Lichter abdunkeln).
    public var highlights: Double = 0
    /// Tiefen (-1.0 … +1.0; positiv = Tiefen aufhellen).
    public var shadows: Double = 0
    /// Kontrast (-0.5 … +0.5).
    public var contrast: Double = 0
    /// Dynamik / Vibrance (-1.0 … +1.0).
    public var vibrance: Double = 0
    /// Farbtemperatur-Verschiebung (-1.0 kühler … +1.0 wärmer).
    public var warmth: Double = 0
    /// Tönung (-1.0 grün … +1.0 magenta).
    public var tint: Double = 0
    /// Gerade richten in Grad (-15 … +15).
    public var straightenDegrees: Double = 0
    /// Zentrierter Beschnitt auf Seitenverhältnis.
    public var aspectCrop: AspectCrop = .original

    public init() {}

    public var isIdentity: Bool {
        !autoEnhance
            && abs(exposure) < 0.001
            && abs(highlights) < 0.001
            && abs(shadows) < 0.001
            && abs(contrast) < 0.001
            && abs(vibrance) < 0.001
            && abs(warmth) < 0.001
            && abs(tint) < 0.001
            && abs(straightenDegrees) < 0.01
            && aspectCrop == .original
    }
}

/// Persistenter Speicher für non-destruktive Schnell-Entwicklungen (`quick_develop.json`).
public struct QuickDevelopStore: Codable, Equatable, Sendable {
    public var adjustments: [String: QuickDevelopSettings]

    public init(adjustments: [String: QuickDevelopSettings] = [:]) {
        self.adjustments = adjustments
    }

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("quick_develop.json")
    }

    public static func load(from url: URL = defaultURL) -> QuickDevelopStore {
        StoreFile.load(QuickDevelopStore.self, from: url) ?? QuickDevelopStore()
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try StoreFile.write(enc.encode(self), to: url)
        NotificationCenter.default.post(name: .photoSortDevelopChanged, object: nil)
    }

    public func settings(for url: URL) -> QuickDevelopSettings {
        adjustments[url.standardizedFileURL.path] ?? QuickDevelopSettings()
    }

    public func hasAdjustments(for url: URL) -> Bool {
        if let s = adjustments[url.standardizedFileURL.path] {
            return !s.isIdentity
        }
        return false
    }

    public mutating func set(_ settings: QuickDevelopSettings, for url: URL) {
        let p = url.standardizedFileURL.path
        if settings.isIdentity {
            adjustments.removeValue(forKey: p)
        } else {
            adjustments[p] = settings
        }
    }

    public mutating func remapFiles(_ mapping: [URL: URL]) {
        guard !mapping.isEmpty else { return }
        for (old, new) in mapping {
            let oldP = old.standardizedFileURL.path
            if let val = adjustments.removeValue(forKey: oldP) {
                adjustments[new.standardizedFileURL.path] = val
            }
        }
    }

    public mutating func remapFolder(from oldURL: URL, to newURL: URL) {
        let oldPrefix = oldURL.standardizedFileURL.path + "/"
        let newPrefix = newURL.standardizedFileURL.path + "/"
        var updated: [String: QuickDevelopSettings] = [:]
        for (p, val) in adjustments {
            if p.hasPrefix(oldPrefix) {
                updated[newPrefix + String(p.dropFirst(oldPrefix.count))] = val
            } else {
                updated[p] = val
            }
        }
        adjustments = updated
    }
}

public extension Notification.Name {
    static let photoSortDevelopChanged = Notification.Name("photoSortDevelopChanged")
}

/// CoreImage-Rendering für Schnell-Entwicklung (Vorschau in der Lupe & voller sRGB-Export fürs Fotobuch).
public enum QuickDevelopRenderer {
    private static let context: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIContext(options: [
            .outputColorSpace: srgb,
            .useSoftwareRenderer: false
        ])
    }()

    /// Wendet alle Einstellungen non-destruktiv auf ein `CIImage` an.
    public static func apply(_ settings: QuickDevelopSettings, to input: CIImage) -> CIImage {
        var img = input

        if settings.autoEnhance {
            let autoFilters = img.autoAdjustmentFilters(options: [.redEye: false])
            for filter in autoFilters {
                filter.setValue(img, forKey: kCIInputImageKey)
                if let out = filter.outputImage {
                    img = out
                }
            }
        }

        if abs(settings.exposure) >= 0.001 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = img
            f.ev = Float(settings.exposure)
            if let out = f.outputImage { img = out }
        }

        if settings.highlights < -0.001 {
            img = recoverHeadroom(img, amount: -settings.highlights)
        }

        if abs(settings.highlights) >= 0.001 || abs(settings.shadows) >= 0.001 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img
            // CoreImage highlightAmount: 1.0 = neutral, 0.0 = stark abgedunkelt.
            // Unser Regler: -1.0 = stark abgedunkelt, 0 = neutral, +1.0 = leicht heller.
            // Höchstens 80 %: ganz am Anschlag entsteht um helle Flächen (Sonne) ein Ring.
            f.highlightAmount = Float(max(0.2, min(1.0, 1.0 + settings.highlights * 0.8)))
            f.shadowAmount = Float(max(-1.0, min(1.0, settings.shadows)))
            // Örtlich statt global: Wolken behalten ihre Zeichnung, statt flach grau zu werden.
            f.radius = Float(localRadius(img.extent))
            if let out = f.outputImage { img = out }
        }

        if abs(settings.contrast) >= 0.001 {
            let f = CIFilter.colorControls()
            f.inputImage = img
            f.contrast = Float(max(0.5, min(1.8, 1.0 + settings.contrast * 0.7)))
            if let out = f.outputImage { img = out }
        }

        if abs(settings.vibrance) >= 0.001 {
            let f = CIFilter.vibrance()
            f.inputImage = img
            f.amount = Float(settings.vibrance)
            if let out = f.outputImage { img = out }
        }

        if abs(settings.warmth) >= 0.001 || abs(settings.tint) >= 0.001 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = img
            f.neutral = CIVector(x: 6500, y: 0)
            let targetTemp = 6500.0 + settings.warmth * 2200.0
            let targetTint = settings.tint * 60.0
            f.targetNeutral = CIVector(x: targetTemp, y: targetTint)
            if let out = f.outputImage { img = out }
        }

        if abs(settings.straightenDegrees) >= 0.01 {
            img = straightenAndInscribe(img, degrees: settings.straightenDegrees)
        }

        if let targetRatio = settings.aspectCrop.ratio {
            img = centerCrop(img, aspectRatio: targetRatio)
        }

        return img
    }

    /// Radius der örtlichen Lichter/Tiefen-Korrektur: 1 % der langen Kante, damit Vorschau und Export gleich aussehen.
    static func localRadius(_ extent: CGRect) -> Double {
        guard extent.width.isFinite, extent.height.isFinite else { return 0 }
        return max(2, min(100, max(extent.width, extent.height) * 0.01))
    }

    /// Holt Lichter über Weiß zurück (RAW-Daten, HDR-Fotos vom Handy): `amount` 0…1 des vorhandenen Spielraums wird
    /// weich in den normalen Bereich gelegt. Ohne Spielraum (JPEG, 8-Bit-Vorschau) bleibt das Bild unverändert.
    static func recoverHeadroom(_ img: CIImage, amount: Double) -> CIImage {
        let headroom = Double(img.contentHeadroom)
        guard headroom > 1.01, amount > 0 else { return img }
        let f = CIFilter.toneMapHeadroom()
        f.inputImage = img
        f.sourceHeadroom = Float(1 + (headroom - 1) * min(1, amount))
        f.targetHeadroom = 1
        return f.outputImage ?? img
    }

    /// Bild der Datei mit allen Tonwerten, auf `maxLongEdge` verkleinert: RAW über `CIRAWFilter` mit Spielraum über
    /// Weiß, HEIC/JPEG samt HDR-Zusatz (Handy). Grundlage der Lupen-Vorschau, damit der Lichter-Regler etwas findet.
    public static func sourceImage(url: URL, maxLongEdge: Int) -> CIImage? {
        if let cached = sourceCache.object(forKey: "\(maxLongEdge)|\(url.path)" as NSString) { return cached.image }
        var image: CIImage?
        if MediaTypes.rawExtensions.contains(url.pathExtension.lowercased()), let raw = CIRAWFilter(imageURL: url) {
            let long = max(raw.nativeSize.width, raw.nativeSize.height)
            if maxLongEdge > 0, long > 0 { raw.scaleFactor = Float(min(1, Double(maxLongEdge) / long)) }
            raw.extendedDynamicRangeAmount = 1
            image = raw.outputImage.map { $0.settingContentHeadroom(Float(measuredHeadroom($0))) }
        } else {
            image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: true])
                ?? CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
            if let i = image, maxLongEdge > 0 {
                let long = max(i.extent.width, i.extent.height)
                if long > CGFloat(maxLongEdge) {
                    let headroom = i.contentHeadroom
                    let f = CIFilter.lanczosScaleTransform()
                    f.inputImage = i
                    f.scale = Float(CGFloat(maxLongEdge) / long)
                    f.aspectRatio = 1
                    image = f.outputImage?.settingContentHeadroom(headroom)
                }
            }
        }
        guard let image else { return nil }
        sourceCache.setObject(SourceBox(image), forKey: "\(maxLongEdge)|\(url.path)" as NSString)
        return image
    }

    /// Hellster Wert im Bild (linear, 1 = Weiß); RAW-Daten melden ihren Spielraum nicht selbst.
    static func measuredHeadroom(_ img: CIImage) -> Double {
        let f = CIFilter.areaMaximum()
        f.inputImage = img
        f.extent = img.extent
        guard let out = f.outputImage else { return 1 }
        var px = [Float](repeating: 0, count: 4)
        linearContext.render(out, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                             format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let m = Double(max(px[0], px[1], px[2]))
        return m.isFinite ? max(1, min(16, m)) : 1
    }

    private static let linearContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])

    private final class SourceBox: @unchecked Sendable {
        let image: CIImage
        init(_ image: CIImage) { self.image = image }
    }

    nonisolated(unsafe) private static let sourceCache: NSCache<NSString, SourceBox> = {
        let c = NSCache<NSString, SourceBox>()
        c.countLimit = 6
        return c
    }()

    /// Lupen-Vorschau aus der Originaldatei (volle Tonwerte); `nil`, wenn die Datei nicht lesbar ist.
    public static func renderPreview(url: URL, maxLongEdge: Int, settings: QuickDevelopSettings) -> CGImage? {
        guard let src = sourceImage(url: url, maxLongEdge: maxLongEdge) else { return nil }
        let out = apply(settings, to: src)
        let rect = out.extent.integral
        guard rect.width > 0, rect.height > 0, rect.width < 20000, rect.height < 20000 else { return nil }
        return context.createCGImage(out, from: rect)
    }

    /// Schnelle Live-Vorschau für die Lupe (wendet Anpassungen auf ein skaliertes `CGImage` an).
    public static func renderPreview(from baseCGImage: CGImage, settings: QuickDevelopSettings) -> CGImage? {
        if settings.isIdentity { return baseCGImage }
        let ci = CIImage(cgImage: baseCGImage)
        let out = apply(settings, to: ci)
        let rect = out.extent.integral
        guard rect.width > 0, rect.height > 0 else { return baseCGImage }
        return context.createCGImage(out, from: rect)
    }

    /// Volle Entwicklung (inkl. `CIRAWFilter` für RAWs) für den Fotobuch-JPEG-Export.
    public static func renderForExport(url: URL, settings: QuickDevelopSettings, maxLongEdge: Int) -> CGImage? {
        var ci: CIImage?
        let isRAW = MediaTypes.rawExtensions.contains(url.pathExtension.lowercased())

        if isRAW, let rawFilter = CIRAWFilter(imageURL: url) {
            if settings.highlights < -0.001 { rawFilter.extendedDynamicRangeAmount = 1 }
            ci = rawFilter.outputImage
        }
        if ci == nil, settings.highlights < -0.001 {
            ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: true])
        }
        if ci == nil {
            ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true])
        }
        guard var image = ci else { return nil }

        if !settings.isIdentity {
            image = apply(settings, to: image)
        }

        // Auf maximale lange Kante skalieren, falls gewünscht
        if maxLongEdge > 0 {
            let extent = image.extent
            let longSide = max(extent.width, extent.height)
            if longSide > CGFloat(maxLongEdge) {
                let scale = CGFloat(maxLongEdge) / longSide
                let lanczos = CIFilter.lanczosScaleTransform()
                lanczos.inputImage = image
                lanczos.scale = Float(scale)
                lanczos.aspectRatio = 1.0
                if let scaled = lanczos.outputImage {
                    image = scaled
                }
            }
        }

        let rect = image.extent.integral
        guard rect.width > 0, rect.height > 0 else { return nil }
        return context.createCGImage(image, from: rect)
    }

    /// Dreht das Bild um `degrees` und schneidet das größte einbeschriebene Rechteck ohne schwarze Ecken aus.
    private static func straightenAndInscribe(_ img: CIImage, degrees: Double) -> CIImage {
        let orig = img.extent
        guard orig.width > 10, orig.height > 10 else { return img }
        let radians = CGFloat(degrees * .pi / 180.0)
        let cx = orig.midX
        let cy = orig.midY

        let transform = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: radians)
            .translatedBy(x: -cx, y: -cy)
        let rotated = img.transformed(by: transform)

        let a = abs(radians)
        let w = orig.width
        let h = orig.height
        let sinA = sin(a)
        let cosA = cos(a)
        // Konservative, eckenfreie Skalierung des einbeschriebenen Rechtecks
        let scale = min(
            w / (w * cosA + h * sinA),
            h / (h * cosA + w * sinA)
        )
        let cropW = w * scale
        let cropH = h * scale
        let cropRect = CGRect(
            x: rotated.extent.midX - cropW / 2,
            y: rotated.extent.midY - cropH / 2,
            width: cropW,
            height: cropH
        ).integral
        return rotated.cropped(to: cropRect)
    }

    private static func centerCrop(_ img: CIImage, aspectRatio: CGFloat) -> CIImage {
        let ext = img.extent
        guard ext.width > 2, ext.height > 2 else { return img }
        let isPortrait = ext.height > ext.width
        let desired = (aspectRatio == 1.0) ? 1.0 : (isPortrait ? (1.0 / aspectRatio) : aspectRatio)
        let current = ext.width / ext.height
        var newW = ext.width
        var newH = ext.height
        if current > desired {
            newW = ext.height * desired
        } else {
            newH = ext.width / desired
        }
        let rect = CGRect(
            x: ext.midX - newW / 2,
            y: ext.midY - newH / 2,
            width: newW,
            height: newH
        ).integral
        return img.cropped(to: rect)
    }
}

/// Optionen für den Fotobuch-JPEG-Export.
public struct PhotobookExportOptions: Sendable {
    public var destinationFolder: URL
    /// Maximale lange Kante in Pixeln (z. B. 3600 px für Doppelseiten bei 300 DPI; 0 = Originalgröße).
    public var maxLongEdge: Int = 3600
    /// JPEG-Qualität (0.6 … 1.0).
    public var jpegQuality: Double = 0.92
    /// Chronologische Präfix-Nummerierung (`001_...`, `002_...`) für Fotobuch-Software.
    public var chronologicalNumbering: Bool = true
    /// Fertige JPEG/TIFF-Exporte aus einem zugehörigen Session-`Output/`-Ordner (z. B. aus Landscape Post) vorziehen.
    public var preferExternalOutput: Bool = true
    /// Gespeicherte Schnell-Entwicklungen aus `Photo_sort` beim Export anwenden.
    public var applyQuickDevelop: Bool = true

    public init(destinationFolder: URL) {
        self.destinationFolder = destinationFolder
    }
}

/// Ergebnis eines Fotobuch-Exports.
public struct PhotobookExportResult: Sendable {
    public let exported: [URL]
    public let usedExternalCount: Int
    public let errors: [String]
    public let cancelled: Bool
}

/// Batch-Exporter für Fotobuch-JPEGs (sRGB, optionale Nummerierung, Schnell-Entwicklung & Landscape-Post-Output-Erkennung).
public enum PhotobookExporter {
    /// Anteil der nötigen langen Kante, ab dem eine fertige Datei das Original ersetzt. Ein Viertel Spielraum lässt
    /// übliche Zuschnitte zu; eine Web-Datei mit 2048 Pixeln bleibt bei 3600 (57 %) und bei Originalgröße draußen.
    static let externalSizeTolerance = 0.75

    /// Sucht zu einer Originaldatei nach einer bereits fertig entwickelten Datei im Session-`Output/`-Ordner.
    ///
    /// Eine Datei mit genau gleichem Namen direkt in `Output` gilt immer. Sonst zählen auch Unterordner und Namenszusätze
    /// (`Output/Web/NAME 1.jpg`, zugeordnet wie in `FinishedPhotoScanner`), und zwar die größte Fassung. Damit eine kleine
    /// Web-Datei nicht das große Original ersetzt, muss ihre lange Kante mindestens 75 % der nötigen haben: `maxLongEdge`
    /// (0 = Originalgröße), höchstens aber die des Originals.
    public static func findExternalOutput(for sourceURL: URL, maxLongEdge: Int = 0) -> URL? {
        findExternalOutput(for: sourceURL, maxLongEdge: maxLongEdge, index: .shared)
    }

    private static func findExternalOutput(for sourceURL: URL, maxLongEdge: Int, index: FinishedFileIndex) -> URL? {
        let fm = FileManager.default
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let parent = sourceURL.deletingLastPathComponent()
        // Typische Session-Struktur: <Session>/Capture/... oder <Session>/Selects/... → <Session>/Output/
        let candidateOutputDirs = [
            parent.deletingLastPathComponent().appendingPathComponent("Output", isDirectory: true),
            parent.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Output", isDirectory: true)
        ]
        let exts = ["jpg", "jpeg", "tif", "tiff", "png"]
        for dir in candidateOutputDirs where fm.fileExists(atPath: dir.path) {
            for ext in exts {
                let candidate = dir.appendingPathComponent("\(stem).\(ext)")
                if fm.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return index.finished(for: sourceURL, maxLongEdge: maxLongEdge)
    }

    /// Exportiert alle angegebenen Fotos als sRGB-JPEGs in den Zielordner.
    public static func export(
        urls: [URL],
        developStore: QuickDevelopStore,
        options: PhotobookExportOptions,
        progress: @escaping @Sendable (Int, Int, String) -> Void = { _, _, _ in }
    ) async -> PhotobookExportResult {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: options.destinationFolder, withIntermediateDirectories: true)
        } catch {
            return PhotobookExportResult(exported: [], usedExternalCount: 0, errors: [error.localizedDescription], cancelled: false)
        }

        // Videos beim Fotobuch-Export überspringen
        let imageURLs = urls.filter { !MediaTypes.isVideo($0) && fm.fileExists(atPath: $0.path) }

        // Bei chronologischer Nummerierung nach Aufnahmedatum sortieren
        let ordered: [URL]
        if options.chronologicalNumbering {
            ordered = imageURLs.map { u -> (URL, Date) in
                let d = PhotoInfo.read(u)?.date
                    ?? (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                    ?? .distantFuture
                return (u, d)
            }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 < b.1 }
                return a.0.lastPathComponent < b.0.lastPathComponent
            }
            .map(\.0)
        } else {
            ordered = imageURLs
        }

        let total = ordered.count
        let digits = max(3, String(total).count)
        var exported: [URL] = []
        var usedExternal = 0
        var errors: [String] = []
        // Ein Verzeichnis-Stand für den ganzen Export; frühere Ausgaben im Zielordner sind keine fertigen Dateien.
        let index = FinishedFileIndex(ignoring: options.destinationFolder)

        for (idx, originalURL) in ordered.enumerated() {
            if Task.isCancelled {
                return PhotobookExportResult(exported: exported, usedExternalCount: usedExternal, errors: errors, cancelled: true)
            }

            let externalURL = options.preferExternalOutput
                ? findExternalOutput(for: originalURL, maxLongEdge: options.maxLongEdge, index: index) : nil
            let renderSource = externalURL ?? originalURL
            if externalURL != nil { usedExternal += 1 }

            let settings = (options.applyQuickDevelop && externalURL == nil)
                ? developStore.settings(for: originalURL)
                : QuickDevelopSettings()

            let stem = originalURL.deletingPathExtension().lastPathComponent
            let fileName: String
            if options.chronologicalNumbering {
                let num = String(format: "%0\(digits)d", idx + 1)
                fileName = "\(num)_\(stem).jpg"
            } else {
                fileName = "\(stem).jpg"
            }
            var dest = options.destinationFolder.appendingPathComponent(fileName)
            dest = Session.unique(dest)

            progress(idx, total, originalURL.lastPathComponent)

            guard let cgImage = QuickDevelopRenderer.renderForExport(
                url: renderSource,
                settings: settings,
                maxLongEdge: options.maxLongEdge
            ) else {
                errors.append(L("\(originalURL.lastPathComponent): Konnte nicht gerendert werden"))
                continue
            }

            if writeJPEG(cgImage: cgImage, to: dest, quality: options.jpegQuality) {
                exported.append(dest)
            } else {
                errors.append(L("\(originalURL.lastPathComponent): JPEG konnte nicht geschrieben werden"))
            }

            progress(idx + 1, total, originalURL.lastPathComponent)
        }

        return PhotobookExportResult(exported: exported, usedExternalCount: usedExternal, errors: errors, cancelled: false)
    }

    /// Kennzeichen eigener Ausgaben (EXIF-Kommentar; das Feld „Software“ schreibt ImageIO nicht mit). Sie sind keine bearbeiteten Fotos: Das Fotobuch gibt auch
    /// unbearbeitete Aufnahmen aus.
    static let exportMark = "Photo_sort Export"

    static func isOwnExport(_ url: URL) -> Bool {
        guard ["jpg", "jpeg"].contains(url.pathExtension.lowercased()),
              let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return false }
        return exif[kCGImagePropertyExifUserComment] as? String == exportMark
    }

    static func writeJPEG(cgImage: CGImage, to url: URL, quality: Double) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return false
        }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.5, min(1.0, quality)),
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: exportMark]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }
}
