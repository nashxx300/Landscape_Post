import Metal
import simd
import XCTest
@testable import LandscapeCore

/// Kombinieren: Kurve „diese und alle darunter“, Tonbereich, Blend If der Ebene; Weiß und Schwarz je Aufnahme;
/// Verschieben des Zuschnitts. Alle Bilder sind erzeugt, keine Dateien.
final class CombineCurveTests: XCTestCase {
    private let ctx = MetalContext.shared, side = 64
    private typealias Pixels = [SIMD4<Float>]

    // MARK: Hilfen

    private func frame(_ name: String) throws -> Frame {
        let d: [String: Any] = ["url": "file:///\(name).nef", "width": 64, "height": 64, "orientation": 1, "isVideo": false]
        let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
        return Frame(info: info, role: .focus)
    }

    private func texture(_ value: (Int, Int) -> Float) -> MTLTexture {
        let t = ctx.makeTexture(side, side, .rgba16Float, storage: .shared)
        var px: [Float16] = []
        for y in 0..<side { for x in 0..<side { let v = Float16(value(x, y)); px += [v, v, v, 1] } }
        t.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: px, bytesPerRow: side * 8)
        return t
    }

    private func mask(_ inside: (Int, Int) -> Bool) -> MTLTexture {
        let t = ctx.makeTexture(side, side, .r16Float, storage: .shared)
        var px: [Float16] = []
        for y in 0..<side { for x in 0..<side { px.append(inside(x, y) ? 1 : 0) } }
        t.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: px, bytesPerRow: side * 2)
        return t
    }

    /// Stapel mit fertig ausgerichteten Bildern, an der Entwicklung vorbei.
    private struct Stack {
        var engine: CompositeEngine
        var p: Project
        var textures: [MTLTexture]
    }

    /// Basis: Verlauf von dunkel (links) nach hell; Ebene 1: links sichtbar; Ebene 2: oben sichtbar.
    private func stack() throws -> Stack {
        let frames = try ["a", "b", "c"].map(frame)
        var p = Project(name: "Test", frames: frames)
        p.layers = frames.map { Layer(frameID: $0.id) }
        p.layers[1].hasMask = true; p.layers[2].hasMask = true
        let engine = CompositeEngine(workSide: nil)
        engine.setSize(side, side)
        engine.setMask(p.layers[1].id, mask { x, _ in x < 32 })
        engine.setMask(p.layers[2].id, mask { _, y in y < 32 })
        return Stack(engine: engine, p: p, textures: [gradient(), texture { _, _ in 0.2 }, texture { _, _ in 0.5 }])
    }

    private func gradient() -> MTLTexture { texture { x, _ in Float(x) / Float(self.side) * 0.8 + 0.02 } }

    private func read(_ t: MTLTexture) -> Pixels { ctx.readSmall(t, maxSide: side).data }

    /// Der volle Weg: alle Ebenen nacheinander.
    private func render(_ s: Stack) -> Pixels {
        let aligned = Dictionary(uniqueKeysWithValues: zip(s.p.layers.map(\.id), s.textures))
        return read(s.engine.renderLayers(s.p, upTo: s.p.layers.count, aligned: aligned))
    }

    /// Der Weg beim Bearbeiten der Ebene `k`.
    private func cached(_ s: Stack, _ k: Int) throws -> Pixels { read(try s.engine.renderCached(s.p, s.textures, k)) }

    private func at(_ px: Pixels, _ x: Int, _ y: Int) -> Float { px[y * side + x].x }

    private var brighten: Curves {
        var c = Curves()
        c.points[0] = [[0, 0], [0.5, 0.7], [1, 1]]
        return c
    }

    // MARK: Datei

    func testOldProjectLoadsAndNewFieldsSurviveSaving() throws {
        var p = try stack().p
        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("kurve-\(UUID().uuidString).landscape")
        defer { try? FileManager.default.removeItem(at: pkg) }
        // Alte Datei: ohne die neuen Schlüssel.
        try p.save(to: pkg)
        let url = pkg.appendingPathComponent(Project.manifestName)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var frames = try XCTUnwrap(json["frames"] as? [[String: Any]])
        for i in frames.indices { frames[i]["adjust"] = ["exposure": 0.5, "highlights": -10, "shadows": 20] }
        json["frames"] = frames
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let old = try Project.load(from: pkg)
        XCTAssertNil(old.layers[1].curveBelow); XCTAssertNil(old.layers[1].curveRange); XCTAssertNil(old.layers[1].blendIf)
        XCTAssertEqual(old.frames[0].adjust.shadows, 20)
        XCTAssertEqual(old.frames[0].adjust.whites, 0); XCTAssertEqual(old.frames[0].adjust.blacks, 0)

        p.layers[1].curves = brighten; p.layers[1].curveBelow = true; p.layers[1].curveRange = [0, 0, 60, 90]
        var b = BlendIf(); b.underlying = [0, 0, 80, 120]
        p.layers[2].blendIf = b
        p.frames[1].adjust.whites = 12; p.frames[1].adjust.blacks = -7
        try p.save(to: pkg)
        let q = try Project.load(from: pkg)
        XCTAssertEqual(q.layers, p.layers)
        XCTAssertEqual(q.frames.map(\.adjust), p.frames.map(\.adjust))
    }

    func testForeignValuesAreLimited() throws {
        var p = try stack().p
        p.layers[1].curveRange = [1, 2]
        p.layers[2].curveRange = [-50, 0, 100, 900]
        var b = BlendIf(); b.thisLayer = [5]
        p.layers[2].blendIf = b
        p.frames[0].adjust.whites = 1e9; p.frames[0].adjust.blacks = -1e9
        try p.sanitize()
        XCTAssertEqual(p.layers[1].curveRange, BlendIf.open)
        XCTAssertEqual(p.layers[2].curveRange, [0, 0, 100, 255])
        XCTAssertEqual(p.layers[2].blendIf?.thisLayer, BlendIf.open)
        XCTAssertEqual(p.frames[0].adjust.whites, 200); XCTAssertEqual(p.frames[0].adjust.blacks, -200)
    }

    // MARK: Kurve

    func testCurveBelowChangesThisAndLowerLayersOnly() throws {
        var s = try stack()
        let plain = render(s)
        s.p.layers[1].curves = brighten
        let own = render(s)
        XCTAssertGreaterThan(at(own, 10, 48), at(plain, 10, 48) + 0.05, "Ebene 1 selbst")
        XCTAssertEqual(at(own, 48, 48), at(plain, 48, 48), "nur diese Ebene: Basis bleibt")

        s.p.layers[1].curveBelow = true
        let below = render(s)
        XCTAssertEqual(at(below, 10, 48), at(own, 10, 48), accuracy: 0.002, "Ebene 1 wie zuvor")
        XCTAssertGreaterThan(at(below, 48, 48), at(plain, 48, 48) + 0.05, "Basis")
        XCTAssertEqual(at(below, 48, 10), at(plain, 48, 10), "Ebene darüber bleibt")

        s.p.layers[1].visible = false
        var off = s; off.p.layers[1].curves = nil
        XCTAssertEqual(render(s), render(off), "ausgeblendet = Kurve aus")
    }

    func testToneRangeLimitsCurveToDarkTones() throws {
        for below in [true, false] {
            var s = try stack()
            // Ebene 1 zeigt für „nur diese Ebene“ denselben Verlauf wie die Basis.
            s.textures[1] = gradient()
            s.engine.setMask(s.p.layers[1].id, mask { _, _ in true })
            let plain = render(s)
            s.p.layers[1].curves = brighten
            s.p.layers[1].curveBelow = below ? true : nil
            s.p.layers[1].curveRange = [0, 0, 90, 120]
            let out = render(s)
            XCTAssertGreaterThan(at(out, 4, 48), at(plain, 4, 48) + 0.01, "dunkel")
            XCTAssertEqual(at(out, 56, 48), at(plain, 56, 48), accuracy: 0.001, "hell bleibt")
        }
    }

    /// „Ebene allein“ und „Differenz“ zeigen die Ebene ohne die Kurve für alles darunter.
    func testSingleLayerViewsLeaveOutCurveBelow() throws {
        var s = try stack()
        let cb = ctx.queue.makeCommandBuffer()!
        s.p.layers[1].curves = brighten
        XCTAssertFalse(s.engine.curvedTexture(cb, s.textures[1], s.p.layers[1]) === s.textures[1])
        s.p.layers[1].curveBelow = true
        XCTAssertTrue(s.engine.curvedTexture(cb, s.textures[1], s.p.layers[1]) === s.textures[1])
        cb.commit(); cb.waitUntilCompleted()
    }

    // MARK: Blend If

    func testBlendIfMultipliesWithMask() throws {
        var s = try stack()
        s.p.layers[2].visible = false
        let plain = render(s)
        s.p.layers[1].visible = false
        let base = render(s)
        s.p.layers[1].visible = true
        var b = BlendIf(); b.underlying = [0, 0, 100, 100]   // nur wo die Basis dunkel ist
        s.p.layers[1].blendIf = b
        let out = render(s)
        XCTAssertEqual(at(out, 2, 48), at(plain, 2, 48), accuracy: 0.001, "dunkel und in der Maske")
        XCTAssertEqual(at(out, 28, 48), at(base, 28, 48), accuracy: 0.001, "in der Maske, aber zu hell")
        XCTAssertEqual(at(out, 48, 48), at(base, 48, 48), accuracy: 0.001, "außerhalb der Maske")
        // „Diese Ebene“: ihr Ton liegt außerhalb → unsichtbar.
        var own = BlendIf(); own.thisLayer = [200, 200, 255, 255]
        s.p.layers[1].blendIf = own
        XCTAssertEqual(render(s), base)
    }

    func testBlendIfWithMultiBand() throws {
        var s = try stack()
        s.p.layers[2].visible = false
        s.p.layers[1].blend = .multiBand
        s.engine.setMask(s.p.layers[1].id, mask { _, _ in true })
        let plain = render(s)
        var b = BlendIf(); b.underlying = [0, 0, 100, 100]
        s.p.layers[1].blendIf = b
        let out = render(s)
        XCTAssertNotEqual(out, plain)
        s.p.layers[1].visible = false
        let base = render(s)
        XCTAssertLessThan(abs(at(out, 60, 32) - at(base, 60, 32)), abs(at(plain, 60, 32) - at(base, 60, 32)) / 2,
                          "helle Seite bleibt weitgehend die Basis")
    }

    // MARK: Unverändert ohne Einstellungen, Zwischenspeicher

    func testDefaultsAreBitIdentical() throws {
        var s = try stack()
        let plain = render(s)
        s.p.layers[1].curveBelow = true
        s.p.layers[1].curveRange = [0, 0, 50, 50]
        s.p.layers[2].blendIf = BlendIf()
        XCTAssertEqual(render(s), plain)
        s.p.layers[1].curveBelow = nil; s.p.layers[1].curves = brighten; s.p.layers[1].curveRange = nil
        let curved = render(s)
        s.p.layers[1].curveRange = BlendIf.open
        XCTAssertEqual(render(s), curved)
    }

    func testLayerCacheMatchesFullRender() throws {
        var s = try stack()
        s.p.layers[1].curves = brighten; s.p.layers[1].curveBelow = true; s.p.layers[1].curveRange = [0, 0, 150, 200]
        var b = BlendIf(); b.underlying = [0, 0, 120, 160]
        s.p.layers[2].blendIf = b
        for k in 1...2 {
            for _ in 0..<2 { XCTAssertEqual(try cached(s, k), render(s), "bearbeitet: Ebene \(k)") }
        }
        // Kurve darunter oberhalb der bearbeiteten Ebene: nicht zusammenfassen.
        s.p.layers[2].blendIf = nil
        s.p.layers[2].curves = brighten; s.p.layers[2].curveBelow = true
        XCTAssertEqual(try cached(s, 1), render(s))
    }

    // MARK: Weiß und Schwarz je Aufnahme

    func testFrameWhitesAndBlacksChangeImageAndCacheKey() throws {
        let dev = Developer()
        let px = (0..<64 * 64).map { SIMD4<Float>(SIMD3(repeating: Float($0 % 64) / 70), 1) }
        let t = ctx.makeTexture(64, 64, .rgba32Float, storage: .shared)
        t.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: px, bytesPerRow: 64 * 16)
        let cb = ctx.queue.makeCommandBuffer()!
        var settings = DevelopSettings()
        settings.process = DevelopSettings.currentProcess
        let img = dev.prepare(t, scale: 1, reserve: true, process: DevelopSettings.currentProcess, cb)
        cb.commit(); cb.waitUntilCompleted()
        func develop(_ a: FrameAdjust) -> Pixels { ctx.readSmall(dev.developSync(img, settings, a), maxSide: 64).data }
        let plain = develop(FrameAdjust())
        var p = try stack().p
        let e = CompositeEngine(workSide: nil)
        let key = e.alignKey(p.layers[0], p)
        // Gleicher Stand, gleicher Schlüssel – auch wenn dazwischen Speicher belegt wird.
        var keep: [[String: Int]] = []
        for i in 0..<100 {
            keep.append(Dictionary(uniqueKeysWithValues: (0..<(3 + i % 7 * 9)).map { ("k\($0)", $0) }))
            XCTAssertEqual(e.alignKey(p.layers[0], p), key)
        }
        for kp in [\FrameAdjust.whites, \FrameAdjust.blacks] {
            var a = FrameAdjust()
            a[keyPath: kp] = 40
            XCTAssertFalse(a.isZero)
            XCTAssertNotEqual(develop(a), plain)
            p.frames[0].adjust = a
            XCTAssertNotEqual(e.alignKey(p.layers[0], p), key)
        }
        // Serie + Aufnahme nie über ±100.
        settings.whites = 80; settings.blacks = -80
        var a = FrameAdjust(); a.whites = 80; a.blacks = -80
        let g = Developer.gpuParams(settings, a, scale: 1, view: .image)
        XCTAssertEqual(g.whites, 1); XCTAssertEqual(g.blacks, -1)
    }

    // MARK: Zuschnitt verschieben

    func testCropMovesAndSlidesAlongTheEdge() {
        let inside: (CropRect) -> Bool = { $0.liesInside(width: 600, height: 400) }
        let c = CropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let m = c.moved(dx: 6, dy: -4, width: 600, height: 400, isValid: inside)
        XCTAssertEqual(m.x, 0.26, accuracy: 1e-12); XCTAssertEqual(m.y, 0.24, accuracy: 1e-12)
        // Rechts am Rand: waagerecht bis zum Rand, senkrecht voll weiter.
        let edge = c.moved(dx: 600, dy: 40, width: 600, height: 400, isValid: inside)
        XCTAssertEqual(edge.x, 0.5, accuracy: 1e-3); XCTAssertEqual(edge.y, 0.35, accuracy: 1e-12)
        XCTAssertTrue(inside(edge))
    }

    func testRotatedCropMovesInDisplayDirectionAndStaysInside() {
        let inside: (CropRect) -> Bool = { $0.liesInside(width: 600, height: 400) }
        var c = CropRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        c.angle = 10
        let size = (600.0, 400.0)
        // Mitte in der gedrehten Anzeige, wie die Bildansicht sie zeigt.
        func shown(_ r: CropRect) -> (Double, Double) {
            let t = r.rotation * .pi / 180, dx = r.centerX * size.0 - 300, dy = r.centerY * size.1 - 200
            return (300 + cos(t) * dx - sin(t) * dy, 200 + sin(t) * dx + cos(t) * dy)
        }
        let m = c.moved(dx: 0, dy: -7, width: 600, height: 400, isValid: inside)
        XCTAssertEqual(shown(m).0, shown(c).0, accuracy: 1e-9)
        XCTAssertEqual(shown(m).1, shown(c).1 - 7, accuracy: 1e-9)
        var far = c
        for _ in 0..<50 { far = far.moved(dx: -20, dy: 0, width: 600, height: 400, isValid: inside) }
        XCTAssertTrue(inside(far))
        XCTAssertLessThan(shown(far).0, shown(c).0 - 50)
    }
}
