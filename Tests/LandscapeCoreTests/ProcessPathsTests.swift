import Metal
import PhotoSortCore
import simd
import XCTest
@testable import LandscapeCore

/// HDR, Panorama und Himmelsstapel mit synthetischen Aufnahmen: Sie müssen wie die Einzelentwicklung aussehen
/// (gleiche Tonwerte, keine Nähte), und die Reserve über Weiß muss für Lichter −100 nutzbar bleiben.
final class ProcessPathsTests: XCTestCase {
    private let ctx = MetalContext.shared, dev = Developer()
    private let w = 512, h = 128
    /// Felder mit diesen linearen Werten; die drei letzten liegen über Weiß.
    private let levels: [Float] = [0.02, 0.08, 0.18, 0.4, 0.7, 1.4, 2.4, 3.6]

    private var process: Int { DevelopSettings.currentProcess }

    /// Ausschnitt der Szene ab Spalte `x0`, `gain` = Belichtung, abgeschnitten wie ein Sensor bei 4.
    private func texture(x0: Int = 0, width: Int? = nil, gain: Float = 1) -> MTLTexture {
        let width = width ?? w
        let t = ctx.makeTexture(width, h, .rgba16Float, storage: .shared)
        var b = [SIMD4<Float16>]()
        for y in 0..<h {
            for x in x0..<(x0 + width) {
                // Stufen nach rechts, sanfter Verlauf nach unten.
                let v = levels[min(x * levels.count / w, levels.count - 1)] * (0.9 + 0.2 * Float(y) / Float(h))
                let c = SIMD3<Float>(v, v * 0.95, v * 0.85) * gain
                b.append(SIMD4(Float16(min(c.x, 4)), Float16(min(c.y, 4)), Float16(min(c.z, 4)), 1))
            }
        }
        t.replace(region: MTLRegionMake2D(0, 0, width, h), mipmapLevel: 0, withBytes: b, bytesPerRow: width * 8)
        return t
    }

    private func decoded(_ t: MTLTexture, _ process: Int) -> DecodedImage {
        let cb = ctx.queue.makeCommandBuffer()!
        let d = dev.prepare(t, scale: 1, reserve: true, process: process, veil: false, cb)
        cb.commit(); cb.waitUntilCompleted()
        return d
    }

    private func pixels(_ t: MTLTexture) -> [SIMD3<Float>] {
        let s = ctx.makeTexture(t.width, t.height, .rgba16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let blit = cb.makeBlitCommandEncoder()!
        blit.copy(from: t, to: s)
        blit.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        var b = [SIMD4<Float16>](repeating: .zero, count: t.width * t.height)
        s.getBytes(&b, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return b.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
    }

    private func srgb(_ v: Float) -> Float {
        255 * (v <= 0.0031308 ? 12.92 * max(v, 0) : 1.055 * pow(min(v, 1), 1 / 2.4) - 0.055)
    }

    /// Größte Abweichung in 8-Bit-Stufen.
    private func difference(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>]) -> Float {
        XCTAssertEqual(a.count, b.count)
        return zip(a, b).map { p, q in (0..<3).map { abs(srgb(p[$0]) - srgb(q[$0])) }.max()! }.max() ?? 0
    }

    private func frame(_ name: String, seconds: Double = 0.01, width: Int? = nil) throws -> Frame {
        let d: [String: Any] = ["url": URL(fileURLWithPath: "/synthetisch/\(name).nef").absoluteString, "width": width ?? w,
                                "height": h, "orientation": 1, "isVideo": false, "exposureTime": seconds, "fNumber": 8.0,
                                "iso": 100.0]
        let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
        return Frame(info: info, role: .stack)
    }

    private func engine(_ width: Int) -> CompositeEngine {
        let e = CompositeEngine(workSide: nil, developer: dev)
        e.setSize(width, h)
        return e
    }

    private func project(_ frames: [Frame], _ process: Int, highlights: Double = 0) -> Project {
        var p = Project(name: "Probe", frames: frames)
        p.develop = DevelopSettings()
        p.develop.process = process
        p.develop.highlights = highlights
        return p
    }

    private func single(_ s: DevelopSettings) -> MTLTexture {
        dev.developSync(decoded(texture(), s.process ?? 1), s)
    }

    /// Lichter −100 als Anpassungsebene auf dem fertigen Bild: Die Werte über Weiß müssen wieder auseinanderliegen.
    private func assertReserveUsable(_ t: MTLTexture, _ name: String,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        var a = Adjustment.layer(filled: true, name: "Lichter")
        a.local.highlights = -100
        let e = LightEngine(developer: dev)
        let out = pixels(try e.apply(t, [a].stamped(process: process, reserve: true)))
        let values = [5, 6, 7].map { srgb(out[(h / 2) * t.width + $0 * t.width / levels.count + t.width / 16].y) }
        XCTAssertGreaterThan(values[1] - values[0], 8, "\(name): 2,4 gegen 1,4 ohne Zeichnung \(values)",
                             file: file, line: line)
        XCTAssertGreaterThan(values[2] - values[1], 4, "\(name): 3,6 gegen 2,4 ohne Zeichnung \(values)",
                             file: file, line: line)
    }

    private func hdr(_ process: Int, highlights: Double = 0) throws -> MTLTexture {
        // Drei Belichtungen im Abstand von zwei Blenden; die mittlere ist der Bezug.
        let gains: [Float] = [0.25, 1, 4]
        let frames = try gains.enumerated().map { try frame("hdr\($0.offset)", seconds: 0.01 * Double($0.element)) }
        let p = project(frames, process, highlights: highlights)
        var l = Layer(frameID: frames[1].id)
        l.stack = LayerStack(members: frames.map { StackMember(frameID: $0.id) })
        l.stack?.mode = .hdr
        return try engine(w).stackTexture(l, l.stack!, p, isBase: true) { f in
            decoded(texture(gain: gains[frames.firstIndex { $0.id == f.id }!]), process)
        }
    }

    func testHDRMatchesSingleDevelopment() throws {
        for version in [1, 2, process] {
            // Vor Rechenart 3 zieht der schwarze Rand auch die Analyse für Lichter −100 herunter: dort nur neutral.
            for highlights in version < 3 ? [0.0] : [0.0, -100] {
                let out = try hdr(version, highlights: highlights)
                var s = DevelopSettings()
                s.process = version
                s.highlights = highlights
                // Vor Rechenart 3 bleibt der 2 px breite Rand unbelichtet (Verhalten von 0.5.7).
                let border = version < 3 ? 2 : 0
                func inner(_ all: [SIMD3<Float>]) -> [SIMD3<Float>] {
                    (border..<(h - border)).flatMap { y in all[(y * w + border)..<(y * w + w - border)] }
                }
                // Lichter −100: In den hellsten Stufen zählt eine ausgefressene Aufnahme noch mit wenigen Prozent mit.
                XCTAssertLessThan(difference(inner(pixels(out)), inner(pixels(single(s)))), highlights < 0 ? 3.5 : 2,
                                  "Rechenart \(version), Lichter \(highlights)")
            }
        }
        try assertReserveUsable(try hdr(process), "HDR")
    }

    func testSkyStackMatchesSingleDevelopment() throws {
        for mode in [StackBlend.mean, .clipped] {
            let frames = try (0..<4).map { try frame("himmel\($0)") }
            let p = project(frames, process)
            var l = Layer(frameID: frames[0].id)
            var stack = LayerStack(members: frames.map { StackMember(frameID: $0.id) })
            stack.mode = mode
            stack.skyOnly = true
            l.stack = stack
            let e = engine(w)
            // Alles Himmel: Die Sternsuche gehört nicht in diesen Test.
            e.nightMasks[frames[0].id] = ctx.makeTexture(w, h, .r16Float)
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatch(cb, "fillOne", [e.nightMasks[frames[0].id]!])
            cb.commit(); cb.waitUntilCompleted()
            let out = try e.stackTexture(l, stack, p, isBase: true) { _ in decoded(texture(), process) }
            XCTAssertLessThan(difference(pixels(out), pixels(single(p.develop))), 1.5, "\(mode)")
            try assertReserveUsable(out, "Himmelsstapel \(mode)")
        }
    }

    /// Zwei Aufnahmen mit 384 px Breite, um 128 px gegeneinander versetzt (lange Brennweite: kaum Verzeichnung).
    private func panorama(_ process: Int) throws -> (MTLTexture, offset: Int) {
        let part = 384, shift = w - part, focal = 20.0
        let frames = try [frame("links", width: part), frame("rechts", width: part)]
        let p = project(frames, process)
        func yaw(_ pixels: Int) -> simd_float3x3 {
            let a = Float(atan(Double(pixels) / (focal * Double(part))))
            return simd_float3x3(columns: (SIMD3(cos(a), 0, -sin(a)), SIMD3(0, 1, 0), SIMD3(sin(a), 0, cos(a))))
        }
        var pano = LayerPano(members: [PanoMember(frameID: frames[0].id, rotation: yaw(-shift / 2)),
                                       PanoMember(frameID: frames[1].id, rotation: yaw(shift / 2))], focal: focal)
        pano.updateBounds(aspect: Double(h) / Double(part))
        var l = Layer(frameID: frames[0].id)
        l.pano = pano
        let size = CompositeEngine.panoCanvas(pano, srcWidth: part, maxSide: nil)
        let e = engine(size.0)
        e.setSize(size.0, size.1)
        let out = try e.panoTexture(l, pano, p) { f in
            decoded(texture(x0: f.id == frames[0].id ? 0 : shift, width: part), process)
        }
        return (out, (size.0 - w) / 2)
    }

    func testPanoramaHasNoSeamAndKeepsReserve() throws {
        for version in [1, process] {
            let (out, offset) = try panorama(version)
            XCTAssertLessThanOrEqual(abs(out.width - w), 4, "Breite der Fläche")
            let pano = pixels(out)
            var s = DevelopSettings()
            s.process = version
            let ref = pixels(single(s))
            // Mitte jedes Feldes: Die Stufenkanten liegen durch die Projektion nicht pixelgenau übereinander.
            var worst: Float = 0
            for x in (0..<levels.count).map({ $0 * w / levels.count + w / 16 }) {
                for y in stride(from: 16, to: h - 16, by: 8) {
                    let a = pano[min(y * out.height / h, out.height - 1) * out.width + x + offset]
                    worst = max(worst, difference([a], [ref[y * w + x]]))
                }
            }
            XCTAssertLessThan(worst, 3, "Rechenart \(version)")
            if version == process { try assertReserveUsable(out, "Panorama") }
        }
    }

    /// Schwarzweiß: Jeder Farbton bekommt das Gewicht seiner beiden Farben (Orange = Rot und Gelb).
    func testBlackWhiteUsesMiddleColor() throws {
        let n = 200
        let t = ctx.makeTexture(n, 1, .rgba16Float, storage: .shared)
        let colors = (0..<n).map { i -> SIMD3<Float> in
            let k = 0.2 + 0.8 * Float(i) / Float(n - 1)
            return SIMD3(0.6, 0.3, 0.24) * k
        }
        let linear = colors.map { SIMD4(Float16(pow($0.x, 2.2)), Float16(pow($0.y, 2.2)), Float16(pow($0.z, 2.2)), 1) }
        t.replace(region: MTLRegionMake2D(0, 0, n, 1), mipmapLevel: 0, withBytes: linear, bytesPerRow: n * 8)
        var a = Adjustment(kind: .blackWhite)
        a.mask.shape = .full
        let out = pixels(try LightEngine(developer: dev).apply(t, [a].stamped(process: process, reserve: false)))
        for (c, o) in zip(colors, out) {
            // Standardgewichte: Rot 40 %, Gelb 60 %.
            let grey = c.z + (c.y - c.z) * 0.6 + (c.x - c.y) * 0.4
            XCTAssertEqual(pow(o.y, 1 / 2.2), grey, accuracy: 0.005)
        }
    }

    /// Farbfelder (Gamma-Werte) durch eine Ebene; Ergebnis wieder in Gamma.
    private func layer(_ colors: [SIMD3<Float>], _ a: Adjustment, _ process: Int,
                       width: Int? = nil) throws -> [SIMD3<Float>] {
        let w = width ?? colors.count, h = colors.count / w
        let t = ctx.makeTexture(w, h, .rgba16Float, storage: .shared)
        let linear = colors.map { SIMD4(Float16(pow($0.x, 2.2)), Float16(pow($0.y, 2.2)), Float16(pow($0.z, 2.2)), 1) }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: linear, bytesPerRow: w * 8)
        let out = pixels(try LightEngine(developer: dev).apply(t, [a].stamped(process: process, reserve: false)))
        return out.map { SIMD3(pow(max($0.x, 0), 1 / 2.2), pow(max($0.y, 0), 1 / 2.2), pow(max($0.z, 0), 1 / 2.2)) }
    }

    private func luma(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    private let swatches: [SIMD3<Float>] = [[0.8, 0.7, 0.1], [0.1, 0.2, 0.8], [0.7, 0.2, 0.2], [0.3, 0.6, 0.4]]

    func testDesaturationKeepsBrightness() throws {
        func at(_ saturation: Double, _ process: Int) throws -> [SIMD3<Float>] {
            var a = Adjustment(kind: .hueSat)
            a.mask.shape = .full
            a.hueSat.saturation = saturation
            return try layer(swatches, a, process)
        }
        let full = try at(-100, process), half = try at(-50, process), almost = try at(-1, process)
        for (i, c) in swatches.enumerated() {
            XCTAssertEqual(full[i].x, luma(c), accuracy: 0.01)
            XCTAssertEqual(full[i].y, full[i].z, accuracy: 0.005)
            XCTAssertEqual(half[i].x, (c.x + luma(c)) / 2, accuracy: 0.01)
            XCTAssertEqual(almost[i].z, c.z, accuracy: 0.02)
            // Davor: Grau des hellsten Kanals; positive Werte sind gleich geblieben.
            XCTAssertEqual(try at(-100, 2)[i].x, max(c.x, c.y, c.z), accuracy: 0.01)
            XCTAssertEqual(try at(50, process)[i], try at(50, 2)[i])
        }
    }

    func testShadowColourLeavesBlackBlack() throws {
        let ramp = (0...40).map { SIMD3<Float>(repeating: Float($0) / 100) }
        for red in [-100.0, 100] {
            var a = Adjustment.layer(filled: true, name: "Balance")
            a.colorBalance.shadows = [red, 0, 0]
            let out = try layer(ramp, a, process)
            XCTAssertLessThan(out[0].max(), 0.01, "Schwarz bleibt schwarz")
            XCTAssertGreaterThan(abs(out[30].x - out[30].y), 0.1, "Tiefen werden weiter gefärbt")
            for i in 1..<out.count { XCTAssertGreaterThanOrEqual(luma(out[i]), luma(out[i - 1]) - 0.002) }
            XCTAssertGreaterThan(try layer(ramp, a, 2)[0].max(), 0.04, "Rechenart 2 bleibt, wie sie war")
        }
    }

    func testLayerNoiseReductionIsGradual() throws {
        var seed: UInt64 = 1
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24)
        }
        let grain = (0..<128 * 128).map { _ -> SIMD3<Float> in
            let n = sqrt(-2 * log(max(random(), 1e-6))) * cos(2 * .pi * random())
            return SIMD3(repeating: 0.3 + 0.02 * n)
        }
        func deviation(_ amount: Double, _ process: Int) throws -> Float {
            var a = Adjustment.layer(filled: true, name: "Rauschen")
            a.local.noise = amount
            let v = try layer(grain, a, process, width: 128).map(\.y)
            let mean = v.reduce(0, +) / Float(v.count)
            return sqrt(v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(v.count))
        }
        let before = try deviation(0, process)
        let steps = try [25.0, 50, 100].map { try deviation($0, process) / before }
        XCTAssertLessThan(steps[0], 0.75)
        XCTAssertLessThan(steps[1], steps[0])
        XCTAssertLessThan(steps[2], steps[1])
    }
}
