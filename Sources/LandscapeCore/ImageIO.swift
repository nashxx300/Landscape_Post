import CoreImage
import ImageIO
import Metal
import UniformTypeIdentifiers

public enum ImageLoader {
    public static var rawExtensions: Set<String> { MediaTypes.rawExtensions }
    public static var supportedExtensions: Set<String> { MediaTypes.supportedExtensions }
    public static var videoExtensions: Set<String> { MediaTypes.videoExtensions }
    public static var allMediaExtensions: Set<String> { MediaTypes.allMediaExtensions }

    public static func isVideo(_ url: URL) -> Bool {
        MediaTypes.isVideo(url)
    }

    /// RAW-Filter für eine Datei. Wirft eine verständliche Meldung, wenn macOS die Kamera nicht kennt oder das Bild
    /// nur scheinbar öffnet: Bei DNGs ab etwa 20.000 Pixeln Breite kommt ohne Fehler ein winziges, falsches Bild.
    static func rawFilter(_ url: URL) throws -> CIRAWFilter {
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw LPError.cannotLoad(url) }
        guard let f = CIRAWFilter(imageURL: url), f.nativeSize.width > 0, f.nativeSize.height > 0 else {
            throw LPError.rawUnsupported(url)
        }
        if let s = CGImageSourceCreateWithURL(url as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
           let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
           isPlaceholder(native: f.nativeSize, width: w, height: h) {
            throw LPError.rawTooLarge(url, width: w, height: h)
        }
        return f
    }

    /// Liefert der RAW-Filter weniger als ein Zehntel der Pixel, die in der Datei stehen, ist es nicht das Bild.
    static func isPlaceholder(native: CGSize, width: Int, height: Int) -> Bool {
        native.width * native.height * 10 < Double(width) * Double(height)
    }

    /// Größte Bildfläche, die geladen wird (1 Gigapixel). Kleine Dateien können sonst entpackt den ganzen Speicher füllen.
    static let maxPixels = 1_000_000_000

    /// Prüft die Abmessungen im Dateikopf, ohne das Bild zu entpacken. Ohne lesbaren Kopf entscheidet der Decoder.
    static func checkSize(_ url: URL) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return }
        guard w > 0, h > 0, w <= maxPixels / h else {
            throw LPError.message(tr("\(url.lastPathComponent) ist zu groß: \(w) × \(h) Pixel"))
        }
    }

    /// Lädt eine Datei als CIImage (Ursprung 0,0). RAW über CIRAWFilter, sonst über ImageIO.
    public static func loadCIImage(_ url: URL, scale: Float = 1) throws -> CIImage {
        var image: CIImage
        if rawExtensions.contains(url.pathExtension.lowercased()) {
            let raw = try rawFilter(url)
            raw.scaleFactor = scale
            guard let out = raw.outputImage else { throw LPError.cannotLoad(url) }
            image = out
        } else {
            guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
                throw LPError.cannotLoad(url)
            }
            image = scale < 1 ? img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale]) : img
        }
        let e = image.extent
        image = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        return image.cropped(to: CGRect(x: 0, y: 0, width: e.width.rounded(.down), height: e.height.rounded(.down)))
    }
}

extension MetalContext {
    /// Rendert ein CIImage in eine Textur mit Ursprung oben links (lineares sRGB).
    public func render(_ image: CIImage, into tex: MTLTexture, _ cb: MTLCommandBuffer) throws {
        let dest = CIRenderDestination(mtlTexture: tex, commandBuffer: cb)
        dest.colorSpace = Self.linearSpace
        dest.isFlipped = true
        try ciContext.startTask(toRender: image, to: dest)
    }

    /// Verkleinert eine Textur per Pyramide, bis die lange Seite ≤ maxSide ist.
    func downscale(_ tex: MTLTexture, maxSide: Int, _ cb: MTLCommandBuffer) -> MTLTexture {
        var cur = tex
        while max(cur.width, cur.height) > maxSide {
            let next = makeTexture((cur.width + 1) / 2, (cur.height + 1) / 2, .rgba16Float)
            dispatch(cb, "pyrDown", [cur, next])
            cur = next
        }
        return cur
    }

    /// Verkleinerte Kopie (Pyramide, lange Seite ≤ maxSide), synchron; kleinere Texturen kommen unverändert zurück.
    public func downscaled(_ tex: MTLTexture, maxSide: Int) -> MTLTexture {
        guard max(tex.width, tex.height) > maxSide else { return tex }
        let cb = queue.makeCommandBuffer()!
        let out = downscale(tex, maxSide: maxSide, cb)
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    /// 8-Bit-Kopie (Gamma 2.2), lesbar von der CPU.
    func display8(_ tex: MTLTexture, _ cb: MTLCommandBuffer) -> MTLTexture {
        let out = makeTexture(tex.width, tex.height, .rgba8Unorm, storage: .shared)
        dispatch(cb, "toDisplay8", [tex, out])
        return out
    }

    /// Nach Abschluss des Command Buffers: 8-Bit-Textur → CGImage.
    func cgImage(fromShared8 tex: MTLTexture) -> CGImage {
        let bpr = tex.width * 4
        var data = Data(count: bpr * tex.height)
        data.withUnsafeMutableBytes { p in
            tex.getBytes(p.baseAddress!, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, tex.width, tex.height), mipmapLevel: 0)
        }
        return CGImage(width: tex.width, height: tex.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// Verkleinerte 8-Bit-Vorschau einer Textur (synchron).
    public func previewImage(_ tex: MTLTexture, maxSide: Int = 2048) -> CGImage {
        let cb = queue.makeCommandBuffer()!
        let small = display8(downscale(tex, maxSide: maxSide, cb), cb)
        cb.commit(); cb.waitUntilCompleted()
        return cgImage(fromShared8: small)
    }

    /// CIImage einer Textur mit Ursprung oben links.
    public func ciImage(of tex: MTLTexture) -> CIImage {
        let img = CIImage(mtlTexture: tex, options: [.colorSpace: Self.linearSpace])!
        return img.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(tex.height)))
    }

    /// 16-Bit-TIFF in Display P3.
    public func exportTIFF(_ tex: MTLTexture, to url: URL) throws {
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        try ciContext.writeTIFFRepresentation(of: ciImage(of: tex), to: url, format: .RGBA16, colorSpace: p3)
    }

    /// PSNR in dB auf 8-Bit-Gammawerten, nur die mittleren 90 % (Ränder sind nach dem Ausrichten unsicher).
    public func psnr(_ a: MTLTexture, _ b: MTLTexture) throws -> Double {
        guard a.width == b.width, a.height == b.height else { throw LPError.message(tr("Größen verschieden")) }
        let cb = queue.makeCommandBuffer()!
        let a8 = display8(a, cb), b8 = display8(b, cb)
        cb.commit(); cb.waitUntilCompleted()
        let w = a.width, h = a.height, bpr = w * 4
        var pa = [UInt8](repeating: 0, count: bpr * h), pb = pa
        a8.getBytes(&pa, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        b8.getBytes(&pb, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var se = 0.0, n = 0
        for y in (h / 20)..<(h - h / 20) {
            for x in (w / 20)..<(w - w / 20) {
                for c in 0..<3 {
                    let d = Double(pa[y * bpr + x * 4 + c]) - Double(pb[y * bpr + x * 4 + c])
                    se += d * d
                }
                n += 3
            }
        }
        return 10 * log10(255 * 255 / max(se / Double(n), 1e-9))
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw LPError.message(tr("Kann \(url.path) nicht schreiben"))
        }
        CGImageDestinationAddImage(d, image, nil)
        guard CGImageDestinationFinalize(d) else { throw LPError.message(tr("Kann \(url.path) nicht schreiben")) }
    }
}

extension Thumbnail {
    /// Volle Auflösung aus dem RAW (CIRAWFilter, Standardentwicklung) für die 100-%-Ansicht beim Sichten;
    /// andere Dateien in voller Größe. sRGB, 8 Bit.
    public static func developedFullResolution(_ url: URL) -> CGImage? {
        guard let img = try? ImageLoader.loadCIImage(url) else { return nil }
        return MetalContext.shared.ciContext.createCGImage(img, from: img.extent, format: .RGBA8,
                                                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}
