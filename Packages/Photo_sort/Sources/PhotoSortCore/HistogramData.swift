import Foundation
import CoreGraphics

/// Histogramm-Daten eines Bildes: 256 Klassen je Kanal, jeweils auf 0…1 (größte Klasse über alle Kanäle) normiert.
public struct HistogramData: Equatable, Sendable {
    public static let binCount = 256

    public var red: [Float]
    public var green: [Float]
    public var blue: [Float]
    public var luma: [Float]
    /// Anteil der Pixel mit Lichter-/Tiefen-Clipping (0…1).
    public var clippedHighlights: Double
    public var clippedShadows: Double

    public init(red: [Float], green: [Float], blue: [Float], luma: [Float],
                clippedHighlights: Double = 0, clippedShadows: Double = 0) {
        self.red = red; self.green = green; self.blue = blue; self.luma = luma
        self.clippedHighlights = clippedHighlights; self.clippedShadows = clippedShadows
    }

    public var hasHighlightClipping: Bool { clippedHighlights > Self.clippingThreshold }
    public var hasShadowClipping: Bool { clippedShadows > Self.clippingThreshold }
    /// Ab diesem Pixelanteil gilt Clipping als relevant.
    public static let clippingThreshold = 0.001

    /// Rechnet Rohzähler (je 256 Klassen) in normierte Daten um.
    public static func make(red: [Int], green: [Int], blue: [Int], luma: [Int], pixels: Int) -> HistogramData {
        let peak = Float(max(1, [red, green, blue, luma].flatMap { $0 }.max() ?? 1))
        func norm(_ a: [Int]) -> [Float] { a.map { Float($0) / peak } }
        let total = Double(max(1, pixels))
        return HistogramData(
            red: norm(red), green: norm(green), blue: norm(blue), luma: norm(luma),
            clippedHighlights: Double(red[255] + green[255] + blue[255]) / (3 * total),
            clippedShadows: Double(red[0] + green[0] + blue[0]) / (3 * total))
    }

    /// Berechnet das Histogramm asynchron (abseits des Hauptthreads). Das Bild wird vorher auf höchstens
    /// `maxDimension` Pixel Kantenlänge verkleinert. `nil`, wenn kein Bitmap-Kontext möglich ist.
    public static func compute(from image: CGImage, maxDimension: Int = 256) async -> HistogramData? {
        await Task.detached(priority: .userInitiated) { computeSync(from: image, maxDimension: maxDimension) }.value
    }

    static func computeSync(from image: CGImage, maxDimension: Int) -> HistogramData? {
        let scale = min(1, Double(maxDimension) / Double(max(image.width, image.height, 1)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var r = [Int](repeating: 0, count: 256), g = r, b = r, l = r
        for i in 0..<(w * h) {
            let pr = Int(pixels[i * 4]), pg = Int(pixels[i * 4 + 1]), pb = Int(pixels[i * 4 + 2])
            r[pr] += 1; g[pg] += 1; b[pb] += 1
            l[(pr * 54 + pg * 183 + pb * 19) >> 8] += 1   // Rec.709, Summe der Gewichte 256
        }
        return make(red: r, green: g, blue: b, luma: l, pixels: w * h)
    }
}
