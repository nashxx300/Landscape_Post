import CoreGraphics
import ImageIO
import Metal
import UniformTypeIdentifiers
import XCTest
@testable import LandscapeCore

/// Verformen von Hand (`MeshWarp`) und die zweistufige automatische lokale Ausrichtung.
final class MeshWarpTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let W = 2048, H = 1366

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-mesh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: Erzeugte Bilder

    /// Strukturreiches Testmuster an beliebiger Stelle (Anteile der Bildgröße): Wertrauschen in vier Größen.
    private func pattern(_ u: Double, _ v: Double) -> Double {
        func hash(_ i: Int, _ j: Int, _ s: Int) -> Double {
            var h = UInt64(bitPattern: Int64(i &* 374_761_393 &+ j &* 668_265_263 &+ s &* 362_437))
            h = (h ^ (h >> 13)) &* 1_274_126_177
            return Double((h ^ (h >> 16)) & 0xFFFF) / 65_535
        }
        var sum = 0.0
        for (s, (cells, weight)) in [(12.0, 0.3), (40.0, 0.3), (130.0, 0.25), (400.0, 0.15)].enumerated() {
            let x = u * cells, y = v * cells * Double(H) / Double(W)
            let i = Int(x.rounded(.down)), j = Int(y.rounded(.down))
            let fx = x - Double(i), fy = y - Double(j)
            let a = hash(i, j, s) * (1 - fx) + hash(i + 1, j, s) * fx
            let b = hash(i, j + 1, s) * (1 - fx) + hash(i + 1, j + 1, s) * fx
            sum += weight * (a * (1 - fy) + b * fy)
        }
        return 0.1 + 0.8 * sum
    }

    /// PNG des Musters; mit `bent` ist der Inhalt so verformt, wie das Gitter ihn verschieben würde.
    private func image(_ name: String, bent: MeshWarp? = nil) throws -> URL {
        var bytes = [UInt8](repeating: 0, count: W * H)
        let field = bent?.field(over: nil)
        bytes.withUnsafeMutableBufferPointer { buf in
            nonisolated(unsafe) let buf = buf
            DispatchQueue.concurrentPerform(iterations: H) { y in
                for x in 0..<W {
                    var p = SIMD2((Double(x) + 0.5) / Double(W), (Double(y) + 0.5) / Double(H))
                    if let field { p += field.sample(p) }
                    buf[y * W + x] = UInt8(min(max(pattern(p.x, p.y) * 255, 0), 255))
                }
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let img = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: W,
                          space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGBitmapInfo(rawValue: 0),
                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let url = dir.appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// Zwei Aufnahmen übereinander, die obere ganz sichtbar und ohne Lagekorrektur (nur die Verformung zählt).
    private func stack(_ a: URL, _ b: URL, side: Int = 2048) throws -> (CompositeEngine, Project) {
        let photos = Library.scan([a, b]).sorted { x, _ in x.url.lastPathComponent == a.lastPathComponent }
        var p = Project(series: Series(photos: photos, kind: .focus, roles: [.base, .wave]), name: "gitter")
        let engine = CompositeEngine(workSide: side)
        p = try engine.build(p)
        p.layers[1].matrix = Layer.identity
        engine.fillMask(p.layers[1].id, white: true)
        p.layers[1].hasMask = true
        return (engine, p)
    }

    /// Weiche Verformung mit größtem Versatz `percent` % der Breite.
    private func wave(_ percent: Double) -> MeshWarp {
        var m = MeshWarp(cols: 5, rows: 4)
        for n in m.dx.indices {
            m.dx[n] = Float(percent / 100 * sin(Double(n) * 0.9 + 0.5))
            m.dy[n] = Float(percent / 100 * cos(Double(n) * 0.7) * Double(W) / Double(H) * 0.6)
        }
        return m
    }

    private func pixels(_ t: MTLTexture, side: Int = 4096) -> (w: Int, h: Int, v: [Float]) {
        let s = MetalContext.shared.readSmall(t, maxSide: side)
        return (s.w, s.h, s.data.map(\.x))
    }

    // MARK: Gitter

    func testNodesAreHitExactly() {
        let m = wave(3)
        for k in m.dx.indices {
            let o = m.offset(at: m.rest(node: k))
            XCTAssertEqual(o.x, Double(m.dx[k]), accuracy: 1e-6)
            XCTAssertEqual(o.y, Double(m.dy[k]), accuracy: 1e-6)
            let back = m.source(of: m.position(node: k))
            XCTAssertEqual(back.x, m.rest(node: k).x, accuracy: 1e-4)
            XCTAssertEqual(back.y, m.rest(node: k).y, accuracy: 1e-4)
        }
    }

    /// Ziehen zwischen den Knoten: Der Inhalt an der gegriffenen Stelle wandert genau mit der Maus.
    func testDragBetweenNodesFollowsTheMouse() {
        for p in [SIMD2(0.37, 0.52), SIMD2(0.02, 0.98), SIMD2(0.875, 0.1)] {
            var m = wave(1)
            let before = m.offset(at: p)
            m.drag(at: p, by: SIMD2(0.02, -0.01))
            let d = m.offset(at: p) - before
            XCTAssertEqual(d.x, 0.02, accuracy: 1e-5)
            XCTAssertEqual(d.y, -0.01, accuracy: 1e-5)
        }
    }

    /// Knoten nach rechts → der Inhalt wandert im Bild nach rechts, nach unten → nach unten.
    func testContentMovesWithTheNode() throws {
        let a = try image("a.png")
        let (engine, p) = try stack(a, image("b.png"), side: 1024)
        var l = p.layers[1]
        let flat = pixels(engine.warp(try engine.alignedTexture(p.layers[0], p), l))
        var m = MeshWarp(cols: 3, rows: 3)
        m.move(node: 4, by: SIMD2(0.02, 0.03))
        l.meshWarp = m
        let bent = pixels(engine.warp(try engine.alignedTexture(p.layers[0], p), l))
        let dx = Int((0.02 * Double(flat.w)).rounded()), dy = Int((0.03 * Double(flat.h)).rounded())
        func difference(_ ox: Int, _ oy: Int) -> Float {
            var s: Float = 0
            for y in -20..<20 {
                for x in -20..<20 {
                    let cx = flat.w / 2 + x, cy = flat.h / 2 + y
                    s += abs(bent.v[cy * flat.w + cx] - flat.v[(cy - oy) * flat.w + cx - ox])
                }
            }
            return s / 1600
        }
        XCTAssertLessThan(difference(dx, dy), 0.35 * difference(0, 0))
        XCTAssertLessThan(difference(dx, dy), 0.35 * difference(-dx, -dy))
    }

    func testEmptyGridChangesNothing() throws {
        let a = try image("a.png")
        let (engine, p) = try stack(a, image("b.png"), side: 1024)
        var l = p.layers[1]
        l.localWarp = LocalWarp(cols: 2, rows: 2, dx: [0.01, 0, 0, 0.01], dy: [0, 0.01, 0, 0])
        var m = l
        m.meshWarp = MeshWarp(cols: 6, rows: 4)
        XCTAssertEqual(m.effectiveWarp, l.localWarp)
        XCTAssertEqual(engine.alignKey(m, p), engine.alignKey(l, p))
        let src = try engine.alignedTexture(p.layers[0], p)
        XCTAssertEqual(pixels(engine.warp(src, m)).v, pixels(engine.warp(src, l)).v)
        XCTAssertNil(p.layers[0].effectiveWarp)
    }

    func testResampledKeepsTheShape() {
        let coarse = MeshWarp(cols: 6, rows: 4)
        XCTAssertEqual(coarse.resampled(cols: 6, rows: 4), coarse)
        var m = coarse
        for n in m.dx.indices {
            let r = m.rest(node: n)
            m.dx[n] = Float(0.02 * sin(r.x * 3)); m.dy[n] = Float(0.015 * r.y * r.x)
        }
        XCTAssertEqual(m.resampled(cols: 6, rows: 4), m)
        for other in [m.resampled(cols: 9, rows: 6), m.resampled(cols: 9, rows: 6).resampled(cols: 6, rows: 4)] {
            for k in 0..<400 {
                let at = SIMD2(Double(k % 20) / 19, Double(k / 20) / 19)
                let d = other.offset(at: at) - m.offset(at: at)
                XCTAssertLessThan(abs(d.x), 0.002)
                XCTAssertLessThan(abs(d.y), 0.002)
            }
        }
    }

    func testDensityFollowsTheAspectRatio() {
        XCTAssertTrue(MeshDensity.medium.grid(aspect: 1.5) == (9, 6))
        XCTAssertTrue(MeshDensity.medium.grid(aspect: 2.0 / 3) == (6, 9))
        XCTAssertEqual(MeshDensity.nearest(MeshWarp(cols: 13, rows: 9)), .fine)
    }

    // MARK: Speichern

    func testOldFilesLoadAndGridRoundTrips() throws {
        var l = Layer(frameID: UUID())
        let old = try JSONEncoder().encode(l)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("meshWarp"))
        XCTAssertNil(try JSONDecoder().decode(Layer.self, from: old).meshWarp)
        l.meshWarp = wave(1)
        XCTAssertEqual(try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(l)), l)
    }

    func testHostileGridsAreDropped() throws {
        let broken: [(inout MeshWarp) -> Void] = [
            { $0.cols = .max; $0.rows = .max }, { $0.cols = -1 }, { $0.cols = 1_000_000; $0.rows = 0 },
            { $0.dx = [0] }, { $0.dy = [] }, { $0.dx[0] = 100 },
        ]
        for (k, f) in broken.enumerated() {
            var m = MeshWarp(cols: 4, rows: 3)
            f(&m)
            XCTAssertFalse(m.isValid, "Fall \(k)")
            var l = Layer(frameID: UUID())
            l.meshWarp = m
            XCTAssertNil(l.effectiveWarp, "Fall \(k)")
            l.sanitize()
            XCTAssertNil(l.meshWarp, "Fall \(k)")
        }
    }

    // MARK: Aufbau, Zuschnitt, Export

    func testRebuildKeepsTheGrid() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"), side: 1024)
        p.layers[1].meshWarp = wave(0.5)
        XCTAssertNil(p.layers[1].manual, "Automatik")
        let again = try engine.build(p)
        XCTAssertEqual(again.layers[1].meshWarp, p.layers[1].meshWarp)
    }

    /// Von Hand nach innen gezogener Rand: Der Zuschnitt spart ihn aus.
    func testAutoCropAvoidsPulledEdges() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"), side: 1024)
        let full = engine.autoCrop(p, aspect: .original)
        var m = MeshWarp(cols: 3, rows: 3)
        m.move(node: 3, by: SIMD2(0.05, 0))     // Mitte des linken Rands nach innen
        p.layers[1].meshWarp = m
        let crop = engine.autoCrop(p, aspect: .original)
        XCTAssertGreaterThan(crop.x, full.x + 0.03)
        // Im Zuschnitt deckt die verformte Ebene alles ab.
        let t = MetalContext.shared.readSmall(try engine.alignedTexture(p.layers[1], p), maxSide: 1024)
        for y in Int(crop.y * Double(t.h) + 1)..<Int((crop.y + crop.height) * Double(t.h) - 1) {
            XCTAssertGreaterThan(t.data[y * t.w + Int(crop.x * Double(t.w) + 1)].w, 0.5)
        }
        let dimmed = engine.dimUncovered(try engine.render(p), p)
        XCTAssertLessThan(dimmed.1, 1)
    }

    /// Volle Auflösung und Arbeitsgröße verformen gleich.
    func testFullSizeMatchesWorkSize() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"), side: 1024)
        p.layers[1].meshWarp = wave(1)
        let work = pixels(try engine.render(p))
        let full = CompositeEngine(workSide: nil)
        let big = pixels(try full.renderFull(p, masks: engine.masks), side: 1024)
        XCTAssertEqual(work.w, big.w)
        var flat = p
        flat.layers[1].meshWarp = nil
        let plain = pixels(try engine.render(flat))
        func difference(_ x: [Float], _ y: [Float]) -> Float {
            var s: Float = 0, n: Float = 0
            for row in 30..<(work.h - 30) { for col in 30..<(work.w - 30) { s += abs(x[row * work.w + col] - y[row * work.w + col]); n += 1 } }
            return s / n
        }
        XCTAssertLessThan(difference(work.v, big.v), 0.3 * difference(work.v, plain.v))
    }

    // MARK: Automatik

    /// Mittlerer Fehler des Felds gegen die bekannte Verformung, in Prozent der Breite (ohne Randzellen).
    private func error(_ w: LocalWarp, _ truth: MeshWarp) -> Double {
        var e: [Double] = []
        for g in 0..<(w.cols * w.rows) {
            let at = SIMD2((Double(g % w.cols) + 0.5) / Double(w.cols), (Double(g / w.cols) + 0.5) / Double(w.rows))
            guard at.x > 0.08, at.x < 0.92, at.y > 0.1, at.y < 0.9 else { continue }
            let v = truth.offset(at: at)
            e.append(hypot(Double(w.dx[g]) - v.x, (Double(w.dy[g]) - v.y) * Double(H) / Double(W)) * 100)
        }
        return e.sorted()[e.count * 9 / 10]
    }

    func testLocalAlignFindsLargeShifts() throws {
        let truth = wave(1.5)
        let a = try image("a.png")
        let (engine, p) = try stack(a, image("b.png", bent: truth))
        let w = try engine.localAlign(p, layer: p.layers[1].id)
        XCTAssertLessThan(error(w, truth), 0.25, "90 % der Zellen")
    }

    func testLocalAlignLeavesIdenticalImagesAlone() throws {
        let a = try image("a.png")
        let (engine, p) = try stack(a, image("b.png"))
        let w = try engine.localAlign(p, layer: p.layers[1].id)
        XCTAssertEqual(w.maxShift(width: Double(W), height: Double(H)), 0, accuracy: 0.005)
    }

    /// Mit Gitter misst die Automatik nur den Rest: Zusammen passt es wieder.
    func testLocalAlignMeasuresWhatTheGridLeaves() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"))
        let hand = wave(0.8)
        p.layers[1].meshWarp = hand
        let w = try engine.localAlign(p, layer: p.layers[1].id)
        p.layers[1].localWarp = w
        XCTAssertEqual(p.layers[1].meshWarp, hand, "Gitter bleibt")
        let total = try XCTUnwrap(p.layers[1].effectiveWarp)
        // Die Bilder waren deckungsgleich: Gitter und Automatik heben sich auf.
        var zero = MeshWarp(cols: 2, rows: 2)
        zero.dx[0] = 0
        XCTAssertLessThan(error(total, zero), 0.2)
    }

    /// Liegt ein Bildteil weiter daneben, als die Messung suchen kann, darf die Bewertung nicht „grün, 0 px“ lauten.
    func testLostRegionIsNotRatedGood() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"))
        let same = try engine.alignResidual(p, layer: p.layers[1].id)
        XCTAssertEqual(same.rating, .good)
        XCTAssertFalse(same.partlyLost)

        var m = MeshWarp(cols: 5, rows: 4)
        for n in [6, 7, 11, 12] { m.dx[n] = 0.12; m.dy[n] = 0.09 }
        p.layers[1].meshWarp = m
        let lost = try engine.alignResidual(p, layer: p.layers[1].id)
        XCTAssertNotEqual(lost.rating, .good, lost.summary)
    }

    /// Gitter, Kurve für alle darunter und Blend If zusammen: Nach einer Änderung am Gitter zeigt der benutzte
    /// Zwischenspeicher dasselbe wie eine frische Berechnung.
    func testGridWithGroupCurveAndBlendIfStaysCurrent() throws {
        let a = try image("a.png")
        var (engine, p) = try stack(a, image("b.png"))
        var curves = Curves()
        curves.points[0] = [[0, 0], [0.5, 0.7], [1, 1]]
        p.layers[1].curves = curves
        p.layers[1].curveBelow = true
        p.layers[1].curveRange = [0, 20, 180, 230]
        var b = BlendIf()
        b.thisLayer = [0, 10, 200, 255]
        p.layers[1].blendIf = b
        let before = pixels(try engine.render(p))
        p.layers[1].meshWarp = wave(2)
        let used = pixels(try engine.render(p))
        let other = CompositeEngine(workSide: 2048)
        _ = try other.build(p)
        other.fillMask(p.layers[1].id, white: true)
        let fresh = pixels(try other.render(p))
        func difference(_ x: [Float], _ y: [Float]) -> Float { zip(x, y).map { abs($0 - $1) }.max() ?? 0 }
        XCTAssertEqual(used.v.count, fresh.v.count)
        XCTAssertLessThan(difference(used.v, fresh.v), 0.002)
        XCTAssertGreaterThan(difference(used.v, before.v), 0.02)
    }
}
