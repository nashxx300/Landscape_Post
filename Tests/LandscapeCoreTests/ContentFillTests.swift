import XCTest
import Metal
@testable import LandscapeCore
@testable import LandscapeEditor

/// „Entfernen (Inhalt)“: füllt mit echten Stücken der Umgebung. Testbild: körnige Wiese, darauf ein roter Fleck.
@MainActor final class ContentFillTests: XCTestCase {
    // Ohne KI-Modell: Sonst lädt „Objekt auswählen“ es im Hintergrund, und der Testlauf kann mitten darin enden.
    override func setUp() async throws { ModelStore.directoryOverride = URL(fileURLWithPath: "/nicht/da") }
    override func tearDown() async throws { ModelStore.directoryOverride = nil }

    let W = 480, H = 320
    let spot = CGPoint(x: 240, y: 170)

    /// Wiese aus Halmen (feste Zufallszahlen), auf Wunsch mit rotem Fleck; `scale` = Bild in anderer Auflösung.
    func meadow(spot withSpot: Bool = true, scale: Int = 1) -> MTLTexture {
        let ctx = MetalContext.shared
        var seed: UInt64 = 42
        func next() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        let grain = (0..<(W / 2) * (H / 4)).map { _ in next() }
        var px = [SIMD4<Float16>](repeating: .zero, count: W * H * scale * scale)
        for y in 0..<H * scale { for x in 0..<W * scale {
            let u = x / scale, v = y / scale, g = grain[(v / 4) * (W / 2) + u / 2]
            let red = withSpot && hypot(Double(u) - spot.x, Double(v) - spot.y) < 28
            px[y * W * scale + x] = red ? [0.8, 0.05, 0.05, 1] : [Float16(0.08 + 0.12 * g), Float16(0.15 + 0.2 * g), 0.04, 1]
        } }
        let t = ctx.makeTexture(W * scale, H * scale, .rgba16Float, storage: .shared)
        px.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, W * scale, H * scale), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: W * scale * 8) }
        return ctx.copy(t)
    }

    func stroke() -> RepairStroke {
        var s = RepairStroke(points: stride(from: -14.0, through: 14, by: 4).map { [(spot.x + $0) / Double(W), spot.y / Double(H)] }, radius: 34)
        s.mode = .inpaint
        return s
    }

    /// Mittelwert und Streuung von Rot und Grün in der ausgebesserten Mitte.
    func stats(_ t: MTLTexture) -> (red: Float, green: Float, spread: Float) {
        let px = MetalContext.shared.readSmallPublic(t, maxSide: t.width), k = t.width / W
        var r: [Float] = [], g: [Float] = []
        for y in (Int(spot.y) - 20) * k..<(Int(spot.y) + 20) * k { for x in (Int(spot.x) - 24) * k..<(Int(spot.x) + 24) * k {
            r.append(px[y * t.width + x].x); g.append(px[y * t.width + x].y)
        } }
        let mr = r.reduce(0, +) / Float(r.count), mg = g.reduce(0, +) / Float(g.count)
        return (mr, mg, (g.map { ($0 - mg) * ($0 - mg) }.reduce(0, +) / Float(g.count)).squareRoot())
    }

    func engine() throws -> LightEngine {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "kein Metal-Gerät")
        let l = LightEngine(); l.setSize(W, H)
        return l
    }

    /// Maskenansicht einer Reparatur: das ausgebesserte Bild, rot nur an den Strichen, sonst unverändert.
    func testMaskViewShowsTheRepairedImage() throws {
        let light = try engine(), base = meadow()
        var a = Adjustment(kind: .repair), s = stroke()
        s.fill = light.contentFill(for: s, in: base)
        a.repairs = [s]
        let ctx = MetalContext.shared
        func px(_ v: LightView) throws -> [SIMD4<Float>] { ctx.readSmallPublic(try light.apply(base, [a], view: v), maxSide: W) }
        let inside = Int(spot.y) * W + Int(spot.x), outside = 40 * W + 60
        let result = try px(.result), overlay = try px(.maskOverlay(a.id)), mask = try px(.maskOnly(a.id))
        let want = result[inside] * 0.5 + SIMD4(0.8, 0.02, 0.02, 1) * 0.5
        for c in 0..<3 {
            XCTAssertEqual(overlay[inside][c], want[c], accuracy: 0.01, "Strich: ausgebessertes Bild, halb rot")
            XCTAssertEqual(overlay[outside][c], result[outside][c], accuracy: 0.002, "neben dem Strich kein Rot")
        }
        XCTAssertGreaterThan(mask[inside].x, 0.95)
        XCTAssertLessThan(mask[outside].x, 0.01)
    }

    /// Eine von selbst eingeblendete Maske verschwindet, sobald eine Reparatur-Ebene gewählt ist; mit M bleibt sie.
    func testRepairLayerHidesAutomaticMask() {
        for auto in MaskAutoDisplay.allCases {
            var v = MaskVisibility(auto: auto)
            v.selected(layer: true); v.edited()
            v.selected(layer: true, repair: true)
            XCTAssertEqual(v.shown, .image, "\(auto)")
            v.toggle()
            v.selected(layer: true, repair: true)
            XCTAssertEqual(v.shown, .overlay, "\(auto): von Hand eingeschaltet")
        }
    }

    func testFillsWithRealTexture() throws {
        let light = try engine(), base = meadow(), clean = stats(meadow(spot: false))
        var s = stroke()
        s.fill = light.contentFill(for: s, in: base)
        XCTAssertNotNil(s.fill)
        XCTAssertFalse(s.needsFill)
        var a = Adjustment(kind: .repair); a.repairs = [s]
        let out = try light.apply(base, [a]), now = stats(out)
        XCTAssertEqual(now.red, clean.red, accuracy: 0.02, "vom roten Fleck bleibt nichts")
        XCTAssertEqual(now.green, clean.green, accuracy: 0.03)
        XCTAssertGreaterThan(now.spread, clean.spread * 0.75, "körnig wie die Wiese, nicht verwischt")
        // Außerhalb des Strichs bleibt das Bild, wie es war.
        let b = MetalContext.shared.readSmallPublic(base, maxSide: W), o = MetalContext.shared.readSmallPublic(out, maxSide: W)
        for p in [(40, 40), (240, 60), (420, 280), (120, 170)] { XCTAssertEqual(b[p.1 * W + p.0].y, o[p.1 * W + p.0].y, accuracy: 0.002) }
        // Ohne Plan (Projekt bis 0.5.1): wie bisher, also verwischt, und es wird nichts nachgerechnet.
        s.fill = nil
        XCTAssertFalse(s.needsFill)
        a.repairs = [s]
        XCTAssertLessThan(stats(try light.apply(base, [a])).spread, clean.spread * 0.75)
    }

    /// Der gespeicherte Plan gilt auch für den Export in voller Größe.
    func testSamePlanInFullSize() throws {
        let light = try engine(), clean = stats(meadow(spot: false))
        var s = stroke()
        s.fill = light.contentFill(for: s, in: meadow())
        let big = LightEngine(); big.setSize(W * 2, H * 2); big.fullScale = 0.5
        var a = Adjustment(kind: .repair); a.repairs = [s]
        let now = stats(try big.apply(meadow(scale: 2), [a]))
        XCTAssertEqual(now.red, clean.red, accuracy: 0.02)
        XCTAssertGreaterThan(now.spread, clean.spread * 0.75)
    }

    func editor() throws -> (Document, LayerEditor, CanvasEditor) {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "kein Metal-Gerät")
        let doc = Document()
        doc.project = Project(name: "Test", frames: [])
        doc.light.setSize(W, H)
        let base = meadow(), ed = LayerEditor(doc), cv = CanvasEditor(ed)
        cv.imageSize = { [W, H] in (W, H) }
        cv.belowImage = { base }
        return (doc, ed, cv)
    }

    func paint(_ cv: CanvasEditor, at p: CGPoint) {
        cv.stroke(PointerEvent(.began, CGPoint(x: p.x - 10, y: p.y)))
        cv.stroke(PointerEvent(.moved, p))
        cv.stroke(PointerEvent(.ended, CGPoint(x: p.x + 10, y: p.y)))
    }

    func testStrokeGetsItsPlan() async throws {
        let (doc, ed, cv) = try editor()
        cv.tool = .repair; cv.brush.radius = 34
        paint(cv, at: spot)
        XCTAssertEqual(ed.current?.repairs.last?.fill?.isPending, true)
        XCTAssertFalse(cv.message.isEmpty)
        await cv.waitForFills()
        let first = try XCTUnwrap(ed.current?.repairs.last)
        XCTAssertFalse(first.needsFill); XCTAssertEqual(first.fill?.isPending, false)
        // Zweiter Strich, gleich darauf rückgängig: Der fertige erste bleibt, der zweite taucht nicht wieder auf.
        paint(cv, at: CGPoint(x: 90, y: 80))
        doc.undo()
        await cv.waitForFills()
        XCTAssertEqual(ed.current?.repairs, [first])
        // Anderer Versuch: neuer Plan; ein Schritt zurück bringt den alten.
        doc.checkpoint()
        doc.project![edits: ed.scope][ed.index!].repairs[0].tryVariant(1)
        cv.refreshFills()
        await cv.waitForFills()
        let second = try XCTUnwrap(ed.current?.repairs.last)
        XCTAssertFalse(second.needsFill); XCTAssertNotEqual(second.fill, first.fill)
        doc.undo()
        XCTAssertEqual(ed.current?.repairs, [first])
        // Speichern und Laden ändert den Plan nicht.
        XCTAssertEqual(try JSONDecoder().decode(RepairStroke.self, from: JSONEncoder().encode(first)), first)
    }

    /// Reparieren hat eine eigene Pinselgröße. Früher schrumpfte sie beim ersten Strich still auf 160 px.
    func testRepairKeepsItsBrushSize() throws {
        let (_, ed, cv) = try editor()
        cv.tool = .brush; cv.brush.radius = 300
        cv.tool = .repair; cv.brush.radius = 120
        paint(cv, at: spot)
        XCTAssertEqual(ed.current?.repairs.last?.radius, 120)
        cv.tool = .brush
        XCTAssertEqual(cv.brush.radius, 300)
        cv.tool = .repair
        XCTAssertEqual(cv.brush.radius, 120)
    }

    func testBrokenPlansAreRefused() throws {
        let good = RepairFill(box: [0.1, 0.1, 0.4, 0.4], width: 4, height: 4, offsets: [Int16](repeating: 3, count: 32), key: "x")
        XCTAssertEqual(good.offsets(), [Int16](repeating: 3, count: 32))
        // Gepackt sind 64 MB Nullen winzig: Entpackt werden darf nur, was zur Rastergröße passt.
        let bomb = try (Data(count: 64 << 20) as NSData).compressed(using: .lzfse) as Data
        func broken(_ f: (inout RepairFill) -> Void) -> RepairFill { var g = good; f(&g); return g }
        for (name, bad) in [("Bombe", broken { $0.data = bomb }), ("zu kurz", broken { $0.width = 9 }), ("riesig", broken { $0.width = 1 << 40; $0.height = 1 << 40 }),
                            ("negativ", broken { $0.height = -4 }), ("Müll", broken { $0.data = Data([1, 2, 3]) }), ("leer", broken { $0.data = Data() }),
                            ("ohne Lage", broken { $0.box = [] }), ("NaN", broken { $0.box = [.nan, 0, 1, 1] }), ("verdreht", broken { $0.box = [0.4, 0.4, 0.1, 0.1] })] {
            XCTAssertNil(bad.offsets(), name)
            // Zeichnen darf damit nicht abstürzen.
            var s = stroke(); s.fill = bad
            _ = s.sanitize()
            var a = Adjustment(kind: .repair); a.repairs = [s]
            _ = try engine().apply(meadow(), [a])
        }
    }

    /// Verfälschte Projektdatei: ein Maskenstrich ohne Punkte, dessen Maske kein Bild ist. Die Quellsuche stürzte daran ab.
    func testSourceSearchSurvivesAnUnreadableMask() throws {
        var s = RepairStroke(points: [], radius: 20, maskData: Data([1, 2, 3]))
        s.offset = [0.1, 0.05]
        XCTAssertEqual(try engine().findSource(for: s, in: meadow()), [0.1, 0.05])
    }
}
