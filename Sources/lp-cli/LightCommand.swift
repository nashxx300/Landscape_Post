import CoreImage
import Foundation
import LandscapeCore
import Metal
import simd

// `light`: die Bausteine von Station 4 einzeln, als Rezept und über Speichern/Laden.

private struct LightRun {
    let dir: URL
    let dev: Developer
    let base: MTLTexture
    let engine: LightEngine
    let bright: CGPoint
    var radial, lumLocal, sky, vignette, balance, curves, levels, glow, dodge: Adjustment

    init(dir: URL, dev: Developer, base: MTLTexture) {
        self.dir = dir
        self.dev = dev
        self.base = base
        engine = LightEngine(developer: dev)
        engine.setSize(base.width, base.height)
        bright = engine.brightestPoint(base)
        radial = Adjustment(kind: .local)
        radial.mask.centerX = bright.x; radial.mask.centerY = bright.y
        radial.local.exposure = 0.4; radial.local.temperature = 25; radial.local.highlights = -20
        lumLocal = Adjustment(kind: .local)
        lumLocal.mask.shape = .full; lumLocal.mask.lumEnabled = true; lumLocal.local.exposure = 0.7
        sky = Adjustment(kind: .skyGradient)
        sky.opacity = 0.8
        vignette = Adjustment(kind: .vignette)
        balance = Adjustment(kind: .colorBalance)
        curves = Adjustment(kind: .curves)
        curves.curves.points[0] = [[0, 0.03], [0.5, 0.45], [1, 1]]
        curves.curves.points[1] = [[0, 0], [0.25, 0.22], [0.75, 0.78], [1, 1]]
        curves.curves.points[3] = [[0, 0], [0.25, 0.28], [0.75, 0.72], [1, 1]]
        levels = Adjustment(kind: .levels)
        levels.levels.inBlack = 10; levels.levels.gamma = 1.1
        glow = Adjustment(kind: .glow)
        glow.glow.centerX = bright.x; glow.glow.centerY = bright.y
        dodge = Adjustment(kind: .dodgeBurn)
        engine.paintColor(dodge.id, points: (0..<20).map { CGPoint(x: Double(base.width) * (0.2 + 0.03 * Double($0)), y: Double(base.height) * 0.7) },
                          brush: { var b = Brush(); b.radius = 400; b.opacity = 0.3; return b }(), color: SIMD3(1, 1, 1), erase: false)
        dodge.opacity = 1
    }

    func renderCases() throws {
        var cases: [(String, [Adjustment])] = [("0-vorher", []), ("radial", [radial]), ("luminanz", [lumLocal]),
            ("himmel", [sky]), ("vignette", [vignette]), ("farbbalance", [balance]), ("kurven", [curves]),
            ("tonwert", [levels]), ("glow", [glow]), ("dodge", [dodge])]
        cases.append(("rezept", [radial, sky, vignette, glow, balance, curves]))
        for (name, adjs) in cases {
            let t0 = Date()
            let out = try engine.apply(base, adjs)
            let ms = Date().timeIntervalSince(t0) * 1000
            try writePreview(out, maxSide: 1600, to: dir.appendingPathComponent(name + ".png"))
            print(String(format: "%-12@ %6.1f ms", name, ms))
        }
    }

    /// Liefert den künstlichen Fleck und den Strich, der ihn entfernt.
    func testRepair() throws -> (blemish: Adjustment, repair: Adjustment) {
        // Reparatur: künstlichen Fleck (weiße Malebene, Normal) mit einem Strich entfernen.
        var blemish = Adjustment(kind: .dodgeBurn)
        blemish.blend = .normal
        let spot = CGPoint(x: Double(base.width) * 0.62, y: Double(base.height) * 0.3)
        engine.paintColor(blemish.id, points: [spot, CGPoint(x: spot.x + 60, y: spot.y + 30)],
                          brush: { var b = Brush(); b.radius = 40; b.hardness = 0.5; return b }(), color: SIMD3(1.5, 1.4, 1.2), erase: false)
        var repair = Adjustment(kind: .repair)
        let blemished = try engine.apply(base, [blemish])
        var stroke = RepairStroke(points: [[spot.x / Double(base.width), spot.y / Double(base.height)],
                                           [(spot.x + 60) / Double(base.width), (spot.y + 30) / Double(base.height)]], radius: 70)
        stroke.offset = engine.findSource(for: stroke, in: blemished)
        repair.repairs = [stroke]
        print("Reparatur-Quelle:", stroke.offset.map { String(format: "%.3f", $0) })
        let tr = Date()
        let healed = try engine.apply(base, [blemish, repair])
        print(String(format: "Reparatur gerendert: %.1f ms", Date().timeIntervalSince(tr) * 1000))
        try writePreview(blemished, maxSide: 1600, to: dir.appendingPathComponent("fleck.png"))
        try writePreview(healed, maxSide: 1600, to: dir.appendingPathComponent("repariert.png"))
        return (blemish, repair)
    }

    func renderMaskViews() throws {
        let m = try engine.apply(base, [radial], view: .maskOnly(radial.id))
        try writePreview(m, maxSide: 800, to: dir.appendingPathComponent("maske-radial.png"))
        let o = try engine.apply(base, [radial, vignette], editing: vignette.id, showShape: true)
        try writePreview(o, maxSide: 1600, to: dir.appendingPathComponent("form-vignette.png"))
    }

    func timeCachedRecipe() throws {
        // Zwischenspeicher: nur der oberste Baustein wird neu gerechnet.
        let recipe = [radial, sky, vignette, glow, balance, curves]
        _ = try engine.apply(base, recipe, editing: curves.id)
        let t0 = Date()
        for _ in 0..<10 { _ = try engine.apply(base, recipe, editing: curves.id) }
        print(String(format: "Regler am obersten Baustein (Rezept, %d × %d): %.1f ms", base.width, base.height,
                     Date().timeIntervalSince(t0) * 100))
        print("Hellster Punkt:", bright)
    }

    func testSaveAndLoad(blemish: Adjustment, repair: Adjustment) throws {
        // Speichern/Laden: Malebene und gemalte Maske überstehen den Weg ins Paket.
        var masked = Adjustment(kind: .local)
        masked.mask.shape = .brush; masked.local.exposure = 1; masked.hasPaintMask = true
        engine.paintMask(masked, points: [CGPoint(x: 300, y: 300)], brush: { var b = Brush(); b.radius = 200; return b }())
        let list = [dodge, masked, blemish, repair]
        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("lp-light-test.landscape")
        try? FileManager.default.removeItem(at: pkg)
        try createFolder(pkg)
        try engine.save(list, to: pkg)
        let e2 = LightEngine(developer: dev)
        e2.load(list, from: pkg)
        let a1 = ctx.previewImage(try engine.apply(base, list), maxSide: 400)
        let a2 = ctx.previewImage(try e2.apply(base, list), maxSide: 400)
        let maxDiff = maxByteDifference(a1, a2)
        print("Speichern/Laden: max. Abweichung \(maxDiff) (8 Bit, Maske wird 8-bittig gespeichert)")
        try? FileManager.default.removeItem(at: pkg)
    }
}

func lightCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let maxSide = maxArgument(args) ?? 2400
    let dir = url(args[1])
    try createFolder(dir)
    let dev = Developer()
    let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: maxSide)
    let run = LightRun(dir: dir, dev: dev, base: dev.developSync(img, .standard))
    try run.renderCases()
    let patch = try run.testRepair()
    try run.renderMaskViews()
    try run.timeCachedRecipe()
    try run.testSaveAndLoad(blemish: patch.blemish, repair: patch.repair)
}
