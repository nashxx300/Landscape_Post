import CoreGraphics
import XCTest
@testable import LandscapeCore
@testable import LandscapeEditor

/// Die Vorschau der Schnellbearbeitung zeigt, was danach als Variante gespeichert wird.
@MainActor
final class BulkPreviewTests: XCTestCase {
    private var folder: URL!
    private var photo: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        photo = folder.appendingPathComponent("abend.png")
        try MetalContext.writePNG(picture(), to: photo)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// Heller Verlaufshimmel mit Wolkenbändern über dunklem, strukturiertem Boden.
    private func picture() -> CGImage {
        let w = 720, h = 480
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let t = Double(y) / Double(h)
                let cloud = 25 * max(0, sin(Double(x) / 37) * sin(Double(y) / 11))
                let ground = 20 + Double((x / 6 + y / 6) % 3) * 9
                let c: [Double] = t < 0.6
                    ? [90 + 220 * t + cloud, 140 + 120 * t + cloud, 215 + 20 * t + cloud]
                    : [ground + 8, ground + 4, ground]
                for k in 0..<3 { px[(y * w + x) * 4 + k] = UInt8(min(255, c[k])) }
            }
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
                       provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    }

    private func bytes(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        out.withUnsafeMutableBytes { b in
            let ctx = CGContext(data: b.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return out
    }

    /// Mittlere Abweichung in Tonwerten.
    private func difference(_ a: CGImage, _ b: CGImage) -> Double {
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        let x = bytes(a), y = bytes(b)
        return Double(zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.width * a.height * 3)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(), "Zeit abgelaufen")
    }

    /// Speichert wie `AppModel.saveBulkVariant` eine neue Variante und rendert das geladene Paket wie die App.
    private func saved(_ editor: BulkEditor, sky: Bool = true) throws -> CGImage {
        let item = editor.items[0]
        var p = Project(series: Series(photos: [item.photo], kind: .single, roles: [.base]))
        p.workflow = .single
        p.ensureSingleLayer()
        let process = p.quickEditProcess
        p.develop = editor.settings(for: item)
        p.develop.process = process
        if sky, let layer = editor.skyLayer(for: item) {
            p.adjustments.removeAll { $0.name == AutoDevelopEngine.skyLayerName }
            p.adjustments.append(layer)
        }
        editor.applyWildlife(for: item, to: &p.adjustments)
        let package = folder.appendingPathComponent("\(UUID().uuidString).landscape")
        try p.save(to: package)
        let loaded = try Project.load(from: package)

        let engine = CompositeEngine(workSide: 720)
        let base = try engine.render(loaded)
        let light = LightEngine()
        light.setSize(base.width, base.height)
        light.fullScale = engine.fullScale
        let out = try light.apply(base, loaded.stamped(loaded.adjustments))
        return MetalContext.shared.previewImage(out, maxSide: 720)
    }

    private func check(preset: UUID, sky: Bool) async throws {
        let editor = BulkEditor()
        editor.selectPreset(preset)
        editor.start(photos: [try XCTUnwrap(PhotoInfo.read(photo))])
        try await wait { !editor.isAnalyzing }
        let url = editor.items[0].id

        let analyzed = try XCTUnwrap(editor.previews[url])
        editor.setSceneOverride(url, .landscape)
        try await wait { editor.previews[url] !== analyzed }
        XCTAssertEqual(editor.skyLayer(for: editor.items[0]) != nil, sky)
        let preview = try XCTUnwrap(editor.previews[url])
        XCTAssertLessThan(difference(preview, try saved(editor)), 0.8)
        if sky {
            // Die Ebene ist in der Vorschau wirklich zu sehen, und ohne Haken verschwindet sie wieder.
            XCTAssertGreaterThan(difference(preview, try saved(editor, sky: false)), 2)
            editor.activePreset.optimizeSky = false
            try await wait { editor.previews[url] !== preview }
            XCTAssertLessThan(difference(try XCTUnwrap(editor.previews[url]), try saved(editor)), 0.8)
        }
        editor.cancel()
    }

    func testPreviewShowsSkyLayer() async throws {
        try await check(preset: BulkPreset.vividID, sky: true)
    }

    func testPreviewWithoutSkyLayer() async throws {
        try await check(preset: BulkPreset.autoSmartID, sky: false)
    }
}
