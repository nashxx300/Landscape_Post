import CoreImage
import Foundation
import ImageIO
import PhotoSortCore

/// Ergebnis eines Stapel-Exports.
public struct BatchExportResult: Sendable {
    public var written: [URL]
    public var failed: [(url: URL, message: String)]
    public var cancelled: Bool

    public init(written: [URL] = [], failed: [(url: URL, message: String)] = [], cancelled: Bool = false) {
        self.written = written
        self.failed = failed
        self.cancelled = cancelled
    }
}

/// Gemeinsamer Bild-Exporter für Photo_sort und Landscape Post.
/// Kann sowohl ein fertiges `CIImage` (z. B. aus Metal/Landscape Post) als auch eine Foto-Datei
/// (RAW/JPEG/HEIF inkl. optionaler `QuickDevelopSettings`) skalieren, nachschärfen, schreiben und mit IPTC versehen.
public enum ImageExporter {
    private static let sharedContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Skaliert, schärft und schreibt ein `CIImage` im gewünschten Format & Farbraum und bettet IPTC-Metadaten ein.
    public static func export(_ input: CIImage, context: CIContext? = nil, options o: ExportOptions, to url: URL) throws {
        let ctx = context ?? sharedContext
        var img = input
        if let long = o.longSide {
            let maxDim = max(img.extent.width, img.extent.height)
            if maxDim > 0 {
                let s = Double(long) / Double(maxDim)
                if s < 1 {
                    img = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": s, "inputAspectRatio": 1])
                    img = img.cropped(to: img.extent.integral)
                }
            }
        }
        if o.sharpening != .none {
            let (sharp, radius) = o.sharpening == .screen ? (0.45, 0.8) : (0.7, 1.8)
            let e = img.extent
            img = img.applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": sharp * o.sharpenAmount,
                "inputRadius": radius,
            ]).cropped(to: e)
        }

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): o.jpegQuality]
        switch o.format {
        case .tiff16:
            try ctx.writeTIFFRepresentation(of: img, to: url, format: .RGBA16, colorSpace: o.colorSpace.cgSpace)
        case .jpeg:
            try ctx.writeJPEGRepresentation(of: img, to: url, colorSpace: o.colorSpace.cgSpace, options: quality)
        case .heic:
            try ctx.writeHEIFRepresentation(of: img, to: url, format: .RGBA8, colorSpace: o.colorSpace.cgSpace, options: quality)
        case .png16:
            try ctx.writePNGRepresentation(of: img, to: url, format: .RGBA16, colorSpace: o.colorSpace.cgSpace)
        }
        try? XMPSidecar.embed(o.metadata, created: o.created, into: url)
    }

    /// Lädt ein Foto (RAW/JPEG/HEIF/TIFF) mit korrekter EXIF-Ausrichtung als `CIImage` und wendet optional
    /// `QuickDevelopSettings` an.
    public static func loadCIImage(from url: URL, develop: QuickDevelopSettings? = nil) throws -> CIImage {
        let base: CIImage
        if let rawFilter = CIRAWFilter(imageURL: url), let rawOut = rawFilter.outputImage {
            base = rawOut
        } else if let direct = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) {
            base = direct
        } else {
            throw PhotoSortError.cannotLoad(url)
        }
        if let dev = develop, !dev.isIdentity {
            return QuickDevelopRenderer.apply(dev, to: base)
        }
        return base
    }

    /// Exportiert eine Foto-Datei in alle angegebenen Rezepte; das Bild wird dabei nur einmal dekodiert.
    public static func export(
        photoURL: URL,
        develop: QuickDevelopSettings? = nil,
        recipes: [ExportRecipe],
        destinationFolder: URL,
        sessionMetadata: [MetaField: String] = [:]
    ) throws -> [URL] {
        let ci = try loadCIImage(from: photoURL, develop: develop)
        let (meta, created) = readMetadata(for: photoURL, fallback: sessionMetadata)
        let baseName = photoURL.deletingPathExtension().lastPathComponent
        var written: [URL] = []

        for recipe in recipes {
            var dir = destinationFolder
            let sub = recipe.folder.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sub.isEmpty {
                dir = dir.appendingPathComponent(NameTemplate.safe(sub), isDirectory: true)
            }
            let target = Session.unique(dir.appendingPathComponent("\(NameTemplate.safe(baseName)).\(recipe.format.fileExtension)"))
            var opts = recipe.options
            opts.metadata = meta
            opts.created = created
            try export(ci, options: opts, to: target)
            written.append(target)
        }
        return written
    }

    /// Stapel-Export mehrerer Fotos mit Fortschritts- und Abbruch-Unterstützung.
    public static func batchExport(
        photos: [URL],
        recipes: [ExportRecipe],
        destinationFolder: URL,
        developFor: (URL) -> QuickDevelopSettings? = { _ in nil },
        sessionMetadata: [MetaField: String] = [:],
        isCancelled: () -> Bool = { false },
        onProgress: (Int, Int, String) -> Void = { _, _, _ in }
    ) -> BatchExportResult {
        var result = BatchExportResult()
        let total = photos.count
        for (idx, url) in photos.enumerated() {
            if isCancelled() {
                result.cancelled = true
                break
            }
            onProgress(idx, total, url.lastPathComponent)
            do {
                let urls = try export(
                    photoURL: url,
                    develop: developFor(url),
                    recipes: recipes,
                    destinationFolder: destinationFolder,
                    sessionMetadata: sessionMetadata
                )
                result.written.append(contentsOf: urls)
            } catch {
                result.failed.append((url, error.localizedDescription))
            }
        }
        onProgress(result.cancelled ? result.written.count : total, total, "")
        return result
    }

    private static func readMetadata(for url: URL, fallback: [MetaField: String]) -> ([MetaField: String], Date?) {
        var meta = fallback
        let side = Library.sidecarURL(for: url)
        for f in MetaField.allCases {
            let v = XMPSidecar.value(f, in: side)
            if !v.isEmpty { meta[f] = v.joined(separator: ", ") }
        }
        return (meta, PhotoInfo.read(url)?.date)
    }
}
