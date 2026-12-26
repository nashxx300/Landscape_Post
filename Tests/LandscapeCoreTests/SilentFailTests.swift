import XCTest
import Metal
@testable import LandscapeCore
@testable import LandscapeEditor

/// Bedienungen, die früher still nichts oder das Falsche taten. Testbild: oben blauer Himmel, unten dunkles Orange.
@MainActor final class SilentFailTests: XCTestCase {
    /// Die Oberfläche zeigt `localizedDescription`: Dort muss die Erklärung stehen, nicht der allgemeine Systemtext.
    func testErrorsExplainThemselves() {
        let errors: [LPError] = [.noMetal, .rawUnsupported(URL(fileURLWithPath: "/a/B.NEF")), .message("Klartext")]
        for e in errors { XCTAssertEqual((e as Error).localizedDescription, e.description) }
    }

    // Ohne KI-Modell: Sonst lädt „Objekt auswählen“ es im Hintergrund, und der Testlauf kann mitten darin enden.
    override func setUp() async throws { ModelStore.directoryOverride = URL(fileURLWithPath: "/nicht/da") }
    override func tearDown() async throws { ModelStore.directoryOverride = nil }

    let W = 400, H = 300
    let sky = CGPoint(x: 200, y: 60), ground = CGPoint(x: 200, y: 240), corner = CGPoint(x: 30, y: 270)

    func half(_ top: SIMD4<Float>, _ bottom: SIMD4<Float>) -> MTLTexture {
        let ctx = MetalContext.shared
        let t = ctx.makeTexture(W, H, .rgba16Float, storage: .shared)
        let px = (0..<H).flatMap { y in [SIMD4<Float16>](repeating: SIMD4<Float16>(y < H / 2 ? top : bottom), count: W) }
        px.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: W * 8) }
        return ctx.copy(t)
    }

    func editor() throws -> (Document, LayerEditor, CanvasEditor, MTLTexture) {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "kein Metal-Gerät")
        let doc = Document()
        doc.project = Project(name: "Test", frames: [])
        doc.light.setSize(W, H)
        doc.light.skyMaskOverride = half(SIMD4(1, 1, 1, 1), SIMD4(0, 0, 0, 1))
        let base = half(SIMD4(0.25, 0.45, 0.9, 1), SIMD4(0.12, 0.05, 0.01, 1))
        let ed = LayerEditor(doc), cv = CanvasEditor(ed)
        cv.imageSize = { [W, H] in (W, H) }
        cv.belowImage = { base }
        cv.brush.radius = 40; cv.brush.hardness = 0.5
        return (doc, ed, cv, base)
    }

    func drag(_ cv: CanvasEditor, _ tool: LightTool, at p: CGPoint) {
        cv.tool = tool
        cv.stroke(PointerEvent(.began, CGPoint(x: p.x - 10, y: p.y)))
        cv.stroke(PointerEvent(.moved, p))
        cv.stroke(PointerEvent(.ended, CGPoint(x: p.x + 10, y: p.y)))
    }

    func value(_ t: MTLTexture, _ p: CGPoint) -> SIMD4<Float> {
        MetalContext.shared.readSmallPublic(t, maxSide: W)[Int(p.y) * W + Int(p.x)]
    }

    func mask(_ doc: Document, _ ed: LayerEditor, _ base: MTLTexture, _ p: CGPoint) throws -> Float {
        let v = value(try doc.light.apply(base, ed.layers, view: .maskOnly(ed.selected!)), p).x
        return pow(max(v, 0), 1 / 2.2)
    }

    func change(_ ed: LayerEditor, _ f: (inout Adjustment) -> Void) { f(&ed.doc.project![edits: ed.scope][ed.index!]) }

    /// So schaltet das Menü „Umkehren“.
    func toggleInvert(_ ed: LayerEditor) { change(ed) { $0.setInverted(!$0.mask.isInverted) } }

    var kinds: [(String, (LayerEditor, CanvasEditor) -> Void)] { [
        ("gefüllt", { _, _ in }),
        ("radial", { ed, _ in self.change(ed) { $0.mask.shape = .radial } }),
        ("Verlauf", { ed, _ in self.change(ed) { $0.mask.shape = .linear } }),
        ("nur gemalt", { ed, cv in self.change(ed) { $0.mask.shape = .brush }; self.drag(cv, .brush, at: self.sky) }),
        ("Himmel", { ed, _ in self.change(ed) { $0.mask.skyEnabled = true } }),
        ("ohne Himmel", { ed, _ in self.change(ed) { $0.mask.skyEnabled = true; $0.mask.skyInvert = true } }),
        ("Luminanz", { ed, _ in self.change(ed) { $0.mask.lumEnabled = true } }),
        ("Tiefen", { ed, _ in self.change(ed) { $0.mask.depthEnabled = true } }),
        ("Farbbereich", { ed, _ in self.change(ed) { $0.mask.hueEnabled = true; $0.mask.hue = 220 } }),
        ("Himmel im Radial", { ed, _ in self.change(ed) { $0.mask.shape = .radial; $0.mask.skyEnabled = true } }),
        ("Himmel, angemalt", { ed, cv in self.change(ed) { $0.mask.skyEnabled = true }; self.drag(cv, .erase, at: self.sky) }),
    ] }

    func testInvertIsTheOpposite() throws {
        for (name, make) in kinds {
            let (doc, ed, cv, base) = try editor()
            ed.addLayer(filled: true); make(ed, cv)
            let before = try [sky, ground, corner].map { try mask(doc, ed, base, $0) }
            toggleInvert(ed)
            let after = try [sky, ground, corner].map { try mask(doc, ed, base, $0) }
            for (a, b) in zip(before, after) { XCTAssertEqual(a + b, 1, accuracy: 0.02, name + " umgekehrt") }
            toggleInvert(ed)
            for (p, b) in zip([sky, ground, corner], before) {
                XCTAssertEqual(try mask(doc, ed, base, p), b, accuracy: 0.01, name + " zweimal umgekehrt")
            }
        }
    }

    func testEraseAfterInverting() throws {
        for (name, make) in kinds where !["gefüllt", "Himmel, angemalt"].contains(name) {
            for p in [sky, ground, corner] {
                let (doc, ed, cv, base) = try editor()
                ed.addLayer(filled: true); make(ed, cv)
                toggleInvert(ed)
                guard try mask(doc, ed, base, p) > 0.5 else { continue }
                drag(cv, .erase, at: p)
                XCTAssertLessThan(try mask(doc, ed, base, p), 0.05, "\(name) umgekehrt, radieren bei \(p)")
                drag(cv, .brush, at: p)
                XCTAssertGreaterThan(try mask(doc, ed, base, p), 0.5, "\(name) umgekehrt, wieder malen bei \(p)")
            }
        }
    }

    /// „Gemalte Maske entfernen“ und danach neu malen: Die alten Striche dürfen nicht wiederkommen.
    func testRemovedPaintStaysRemoved() throws {
        let (doc, ed, cv, base) = try editor()
        ed.addLayer(filled: true)
        drag(cv, .erase, at: sky)
        XCTAssertLessThan(try mask(doc, ed, base, sky), 0.05)
        change(ed) { $0.removePaintMask() }
        XCTAssertGreaterThan(try mask(doc, ed, base, sky), 0.95)
        drag(cv, .erase, at: ground)
        XCTAssertLessThan(try mask(doc, ed, base, ground), 0.05)
        XCTAssertGreaterThan(try mask(doc, ed, base, sky), 0.95, "alter Strich ist wieder da")
        // Rückgängig nimmt nur den neuen Strich zurück, wiederholt ist er wieder da.
        doc.undo()
        XCTAssertGreaterThan(try mask(doc, ed, base, ground), 0.95)
        XCTAssertGreaterThan(try mask(doc, ed, base, sky), 0.95, "Rückgängig holt den alten Strich zurück")
        doc.redo()
        XCTAssertLessThan(try mask(doc, ed, base, ground), 0.05)
    }

    /// Nach dem Umkehren neu auf Himmel gestellt: Die Ebene wirkt im Himmel, nicht nirgends.
    func testSkyOnEmptyInvertedLayer() throws {
        let (doc, ed, cv, base) = try editor()
        ed.addLayer(filled: true); toggleInvert(ed)
        XCTAssertLessThan(try mask(doc, ed, base, sky), 0.01)
        change(ed) { let old = $0.mask; $0.mask.skyEnabled = true; $0.dropEmptyInvert(before: old) }
        XCTAssertGreaterThan(try mask(doc, ed, base, sky), 0.95)
        XCTAssertLessThan(try mask(doc, ed, base, ground), 0.05)
        // Leere (umgekehrte) Ebene lässt sich bemalen.
        ed.addLayer(filled: true); toggleInvert(ed)
        drag(cv, .brush, at: ground)
        XCTAssertGreaterThan(try mask(doc, ed, base, ground), 0.95)
        XCTAssertLessThan(try mask(doc, ed, base, sky), 0.01)
    }

    /// Mit einer älteren Version umgekehrte Himmelsebene (leer): Ausschalten bringt den Himmel zurück.
    func testOldInvertedSkyLayerCanBeSwitchedBack() throws {
        let (doc, ed, _, base) = try editor()
        ed.addLayer(filled: true)
        change(ed) { $0.mask.skyEnabled = true; $0.mask.invert = true }
        toggleInvert(ed)
        XCTAssertGreaterThan(try mask(doc, ed, base, sky), 0.95)
        XCTAssertLessThan(try mask(doc, ed, base, ground), 0.05)
    }

    /// Neue Angaben überstehen das Speichern; Duplizieren und Umkehren ist das Gegenteil.
    func testInvertedCopyAndCoding() throws {
        for (name, make) in kinds {
            let (doc, ed, cv, base) = try editor()
            ed.addLayer(filled: true); make(ed, cv)
            let before = try [sky, ground, corner].map { try mask(doc, ed, base, $0) }
            ed.duplicate(invert: true)
            for (p, b) in zip([sky, ground, corner], before) {
                XCTAssertEqual(try mask(doc, ed, base, p) + b, 1, accuracy: 0.02, name + " dupliziert und umgekehrt")
            }
            XCTAssertEqual(try JSONDecoder().decode(Adjustment.self, from: JSONEncoder().encode(ed.current!)), ed.current!)
        }
    }

    /// Wo ein Werkzeug nichts bewirkt, sagt es die App vorher – und nur dort.
    func testToolHints() throws {
        let (_, ed, cv, _) = try editor()
        func hint(_ t: LightTool) -> String? { cv.tool = t; return cv.toolHint }
        XCTAssertNotNil(hint(.erase), "Hintergrund")
        XCTAssertNil(hint(.brush), "Malen legt eine Ebene an")
        ed.addLayer(filled: false)
        for t in LightTool.allCases { XCTAssertNil(hint(t), "leere Ebene, \(t)") }
        ed.addLayer(filled: true)
        XCTAssertNotNil(hint(.brush), "volle Fläche bemalen")
        XCTAssertNil(hint(.erase))
        drag(cv, .erase, at: sky)
        XCTAssertNil(hint(.brush), "Wegradiertes zurückholen")
        change(ed) { $0.visible = false }
        XCTAssertNotNil(hint(.erase), "ausgeschaltet")
        change(ed) { $0.visible = true }
        ed.groupSelected()
        let g = ed.index!
        ed.selected = ed.layers.first { $0.parent == ed.layers[g].id }!.id
        XCTAssertNil(hint(.erase))
        ed.doc.project![edits: ed.scope][g].visible = false
        XCTAssertNotNil(hint(.erase), "Gruppe ausgeschaltet")
        ed.doc.project![edits: ed.scope][g].visible = true
        ed.addSpecial(.repair)
        XCTAssertNotNil(hint(.erase)); XCTAssertNotNil(hint(.brush)); XCTAssertNil(hint(.repair))
        ed.addSpecial(.glow)
        XCTAssertNotNil(hint(.linear)); XCTAssertNil(hint(.radial))
        cv.pipetteMode = .whiteBalance
        XCTAssertNotNil(hint(.pipette))
    }

    /// Ein Klick, den die App mit Hinweis ablehnt, ändert nichts.
    func testRefusedStrokesChangeNothing() throws {
        let (doc, ed, cv, _) = try editor()
        ed.addSpecial(.glow)
        for (t, mode) in [(LightTool.linear, PipetteMode.hue), (.pipette, .whiteBalance), (.pipette, .curve)] {
            let p = doc.project!
            cv.pipetteMode = mode
            drag(cv, t, at: ground)
            XCTAssertEqual(doc.project!, p, "\(t) \(mode)")
            XCTAssertFalse(cv.message.isEmpty, "\(t) \(mode)")
        }
    }

    /// Nach der Weißabgleich-Pipette muss die Maske beim Malen wieder von selbst erscheinen.
    func testMaskAppearsAfterWhiteBalancePipette() throws {
        let (_, ed, cv, _) = try editor()
        var shown = 0
        cv.onMaskEdited = { shown += 1 }
        cv.pipetteMode = .whiteBalance
        ed.addLayer(filled: true)
        drag(cv, .erase, at: sky)
        XCTAssertGreaterThan(shown, 0)
    }

    /// Kleiner Pinsel bei verkleinerter Vorschau: weniger als ein halber Pixel, muss trotzdem wirken.
    func testSmallestBrushLeavesATrace() throws {
        let (doc, ed, cv, base) = try editor()
        doc.light.fullScale = 24
        cv.brush.radius = 5; cv.brush.hardness = 1
        ed.addLayer(filled: true)
        drag(cv, .erase, at: sky)
        let t = try doc.light.apply(base, ed.layers, view: .maskOnly(ed.selected!))
        let low = MetalContext.shared.readSmallPublic(t, maxSide: W).map(\.x).min()!
        XCTAssertLessThan(low, 0.9, "Strich ohne Wirkung")
    }

    /// Farbbereich-Pipette auf Grau: kein Farbton messbar, die Ebene darf nicht still auf Rot springen.
    func testHuePipetteOnGrey() throws {
        let (_, ed, cv, _) = try editor()
        let grey = half(SIMD4(0.3, 0.3, 0.3, 1), SIMD4(0.3, 0.3, 0.3, 1))
        cv.belowImage = { grey }
        ed.addLayer(filled: true)
        cv.tool = .pipette
        cv.stroke(PointerEvent(.began, sky)); cv.stroke(PointerEvent(.ended, sky))
        XCTAssertFalse(ed.current!.mask.hueEnabled)
        XCTAssertFalse(cv.message.isEmpty)
    }

    /// Jede Art von Ebene: Sie wirkt, Radieren nimmt die Wirkung weg, ausgeschaltet oder mit 0 % ändert sie nichts.
    func testEveryLayerKindCanBeErased() throws {
        for kind in AdjustmentKind.allCases where ![.group, .repair, .dodgeBurn].contains(kind) {
            let (doc, ed, cv, base) = try editor()
            if kind == .local { ed.addLayer(filled: true) } else { ed.addSpecial(kind) }
            change(ed) {
                $0.mask = AdjustMask(); $0.opacity = 1; $0.blend = .normal
                if kind == .local { $0.local.exposure = 1 }
                if kind == .colorBalance { $0.colorBalance.midtones = [60, 0, -60] }
                if kind == .curves { $0.curves.points[0] = [[0, 0], [0.4, 0.7], [1, 1]] }
                if kind == .levels { $0.levels.gamma = 2 }
                if kind == .hueSat { $0.hueSat.lightness = 40 }
                if kind == .glow { $0.glow.centerX = 0.5; $0.glow.centerY = 0.8; $0.glow.size = 0.5 }
            }
            func effect(_ p: CGPoint) throws -> Float {
                let d = value(try doc.light.apply(base, ed.layers), p) - value(base, p)
                return max(abs(d.x), abs(d.y), abs(d.z))
            }
            let works = try effect(ground)
            change(ed) { $0.visible = false }
            XCTAssertLessThan(try effect(ground), 1e-3, "\(kind) ausgeschaltet")
            change(ed) { $0.visible = true; $0.opacity = 0 }
            XCTAssertLessThan(try effect(ground), 1e-3, "\(kind) mit 0 %")
            change(ed) { $0.opacity = 1 }
            // Sterne und Hintergrund brauchen einen Nachthimmel; hier zählt nur, dass Radieren nichts übrig lässt.
            if ![.stars, .starReduce, .skyBackground].contains(kind) { XCTAssertGreaterThan(works, 1e-3, "\(kind) wirkt nicht") }
            drag(cv, .erase, at: ground)
            XCTAssertLessThan(try effect(ground), 1e-3, "\(kind) nach dem Radieren")
        }
    }

    /// Pinselgröße auf deutschen Tastaturen: „[“ ist ⌥5, „]“ ist ⌥6. Andere Tasten mit ⌥ bleiben, wie sie sind.
    func testBracketKeysOnGermanKeyboards() {
        XCTAssertEqual(CommandID.matching("5", typed: "[", .option), [.brushSmaller])
        XCTAssertEqual(CommandID.matching("6", typed: "]", .option), [.brushLarger])
        XCTAssertEqual(CommandID.matching("[", typed: "[", []), [.brushSmaller])
        XCTAssertEqual(CommandID.matching("6", typed: "6", [], in: .light), [.statusRejected])
        XCTAssertEqual(CommandID.matching("m", typed: "µ", .option), [.toggleMaskBlackWhite])
        XCTAssertEqual(CommandID.matching("5", typed: "∞", .option), [])
    }
}
