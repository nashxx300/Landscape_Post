import XCTest
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LandscapeCore

/// GPU-Rauchtest: alle Kernels übersetzen und eine winzige Entwicklung rechnen. Ohne Metal-Gerät übersprungen.
final class MetalSmokeTests: XCTestCase {
    func context() throws -> MetalContext {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "kein Metal-Gerät")
        return MetalContext.shared
    }

    func testLibraryCompilesAndAllKernelsMakePipelines() throws {
        let ctx = try context()
        let names = ctx.library.functionNames
        XCTAssertGreaterThan(names.count, 50, "Die Bibliothek enthält auffallend wenige Kernels")
        XCTAssertTrue(names.contains("develop"))
        var failed: [String] = [], kernels = 0
        for n in names {
            guard let fn = ctx.library.makeFunction(name: n) else { failed.append(n); continue }
            // Vertex-/Fragment-Funktionen (Anzeige) brauchen eine Render-Pipeline, nicht diese.
            guard fn.functionType == .kernel else { continue }
            kernels += 1
            do { _ = try ctx.device.makeComputePipelineState(function: fn) } catch { failed.append("\(n): \(error)") }
        }
        XCTAssertGreaterThan(kernels, 50)
        XCTAssertTrue(failed.isEmpty, "Kernels ohne Pipeline: \(failed)")
    }

    /// Einfarbiges 64×48-Bild als PNG (sRGB, 8 Bit).
    func writeGray(_ v: UInt8) throws -> URL {
        let w = 64, h = 48
        var px = [UInt8](repeating: v, count: w * h * 4)
        for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let img = px.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lp-gray-\(UUID().uuidString).png")
        let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return url
    }

    func meanLuma(_ ctx: MetalContext, _ t: MTLTexture) -> Float {
        let px = ctx.readSmallPublic(t, maxSide: 64)
        XCTAssertFalse(px.isEmpty)
        var s: Float = 0
        for p in px {
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite, "NaN/Inf im Ergebnis")
            s += (p.x + p.y + p.z) / 3
        }
        return s / Float(px.count)
    }

    func testDevelopRendersAndExposureIsMonotonic() throws {
        let ctx = try context()
        let url = try writeGray(100)
        defer { try? FileManager.default.removeItem(at: url) }
        let dev = Developer(context: ctx)
        let img = try dev.decode(url, raw: DevelopSettings().rawParams)
        XCTAssertEqual(img.width, 64)
        XCTAssertEqual(img.height, 48)
        var s = DevelopSettings()
        s.exposure = -1
        let dark = meanLuma(ctx, dev.developSync(img, s))
        s.exposure = 0
        let mid = meanLuma(ctx, dev.developSync(img, s))
        s.exposure = 1
        let bright = meanLuma(ctx, dev.developSync(img, s))
        XCTAssertGreaterThan(mid, 0)
        XCTAssertLessThan(dark, mid)
        XCTAssertLessThan(mid, bright)
    }

    func testDevelopWithStandardPresetStaysFinite() throws {
        let ctx = try context()
        let url = try writeGray(180)
        defer { try? FileManager.default.removeItem(at: url) }
        let dev = Developer(context: ctx)
        let img = try dev.decode(url, raw: DevelopSettings.milkyWay.rawParams)
        let m = meanLuma(ctx, dev.developSync(img, .standard))
        XCTAssertTrue(m > 0 && m < 10)
    }

    func testDecodeMissingFileThrows() throws {
        let ctx = try context()
        let bad = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).png")
        XCTAssertThrowsError(try Developer(context: ctx).decode(bad, raw: RawParams()))
    }
}
