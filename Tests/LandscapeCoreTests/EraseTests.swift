import XCTest
import Metal
@testable import LandscapeCore
@testable import LandscapeEditor

/// Radieren im Bild: Malen und Radieren wie mit der Maus, danach die Wirkung der Ebene in der Bildmitte messen.
@MainActor final class EraseTests: XCTestCase {
    let mid = CGPoint(x: 200, y: 150)

    func editor() throws -> (Document, LayerEditor, CanvasEditor) {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "kein Metal-Gerät")
        let doc = Document()
        doc.project = Project(name: "Test", frames: [])
        doc.light.setSize(400, 300)
        let ed = LayerEditor(doc), cv = CanvasEditor(ed)
        cv.imageSize = { (400, 300) }
        cv.brush.radius = 40; cv.brush.hardness = 0.5
        return (doc, ed, cv)
    }

    func drag(_ cv: CanvasEditor, _ tool: LightTool, at p: CGPoint) {
        cv.tool = tool
        cv.stroke(PointerEvent(.began, CGPoint(x: p.x - 10, y: p.y)))
        cv.stroke(PointerEvent(.moved, p))
        cv.stroke(PointerEvent(.ended, CGPoint(x: p.x + 10, y: p.y)))
    }

    /// Maskenwert (0…1) der gewählten Ebene an einem Punkt.
    func mask(_ doc: Document, _ ed: LayerEditor, _ p: CGPoint) throws -> Float {
        let ctx = MetalContext.shared
        let base = ctx.makeTexture(400, 300)
        ctx.fill(base, white: false)
        let out = try doc.light.apply(base, doc.project![edits: ed.scope], view: .maskOnly(ed.selected!))
        let px = ctx.readSmallPublic(out, maxSide: 400)
        let w = 400
        return px[(Int(p.y) * w + Int(p.x))].x
    }

    func testEraseReducesEveryMaskKind() throws {
        func check(_ name: String, at p: CGPoint, _ make: (LayerEditor, CanvasEditor) -> Void) throws {
            let (doc, ed, cv) = try editor()
            make(ed, cv)
            let before = try mask(doc, ed, p)
            drag(cv, .erase, at: p)
            let after = try mask(doc, ed, p)
            XCTAssertGreaterThan(before, 0.9, name)
            XCTAssertLessThan(after, 0.05, name)
            drag(cv, .brush, at: p)
            XCTAssertGreaterThan(try mask(doc, ed, p), 0.9, name + ": wieder malen")
        }
        try check("gemalt", at: mid) { ed, cv in ed.addLayer(filled: false); self.drag(cv, .brush, at: self.mid) }
        try check("gefüllt", at: mid) { ed, _ in ed.addLayer(filled: true) }
        try check("radial", at: mid) { ed, _ in ed.addLayer(filled: true); self.shape(ed, .radial, invert: false) }
        try check("radial umgekehrt", at: CGPoint(x: 40, y: 40)) { ed, _ in ed.addLayer(filled: true); self.shape(ed, .radial, invert: true) }
        try check("leer umgekehrt", at: mid) { ed, _ in ed.addLayer(filled: false); self.shape(ed, .brush, invert: true) }
        try check("Vignette", at: CGPoint(x: 5, y: 5)) { ed, _ in ed.addSpecial(.vignette) }
    }

    /// Umgekehrte Maske, bemalt: „Umkehren“ bleibt das genaue Gegenteil, und die Angabe übersteht das Speichern.
    func testInvertStaysComplement() throws {
        let (doc, ed, cv) = try editor()
        let p = CGPoint(x: 40, y: 40)
        ed.addLayer(filled: true); shape(ed, .radial, invert: true)
        drag(cv, .erase, at: p)
        XCTAssertGreaterThan(try mask(doc, ed, CGPoint(x: 360, y: 260)), 0.9)
        doc.project![edits: ed.scope][ed.index!].setInverted(false)
        XCTAssertGreaterThan(try mask(doc, ed, p), 0.95)
        XCTAssertLessThan(try mask(doc, ed, CGPoint(x: 360, y: 260)), 0.1)
        let a = ed.current!
        XCTAssertEqual(try JSONDecoder().decode(Adjustment.self, from: JSONEncoder().encode(a)), a)
    }

    /// Alte Projekte (ohne die neue Angabe) sehen unverändert aus: gemalt wurde vor dem Umkehren.
    func testOldPaintedInvertedMaskUnchanged() throws {
        let (doc, ed, _) = try editor()
        ed.addLayer(filled: true); shape(ed, .radial, invert: true)
        doc.project![edits: ed.scope][ed.index!].hasPaintMask = true
        var b = Brush(); b.radius = 40; b.white = false
        doc.light.paintMask(ed.current!, points: [mid], brush: b)
        XCTAssertGreaterThan(try mask(doc, ed, mid), 0.9)
        XCTAssertGreaterThan(try mask(doc, ed, CGPoint(x: 40, y: 40)), 0.9)
    }

    func shape(_ ed: LayerEditor, _ s: MaskShape, invert: Bool) {
        let i = ed.index!
        ed.doc.project![edits: ed.scope][i].mask.shape = s
        ed.doc.project![edits: ed.scope][i].mask.radiusX = 0.2
        ed.doc.project![edits: ed.scope][i].mask.radiusY = 0.2
        ed.doc.project![edits: ed.scope][i].mask.invert = invert
    }
}
