import CoreImage
import Foundation
import LandscapeCore
import Metal

// `layers-ps`: alle Füllmethoden, neue Einstellungsebenen, Gruppen, Blend If je Kanal, Dichte.

private struct LayerModesRun {
    let engine: LightEngine
    let base: MTLTexture
    let png: PreviewFolder

    private func small(_ t: MTLTexture) -> CGImage { ctx.previewImage(t, maxSide: 400) }
    private func diff(_ a: MTLTexture, _ b: MTLTexture) -> Int { maxByteDifference(small(a), small(b)) }
    func mean(_ t: MTLTexture) -> Double {
        let b = [UInt8](small(t).dataProvider!.data! as Data)
        return Double(b.reduce(0) { $0 + Int($1) }) / Double(b.count)
    }

    func testBlendModes() throws {
        // Füllmethoden mit einer warmen Farbfläche
        for mode in LayerBlend.allCases {
            var f = Adjustment(kind: .solidColor)
            f.blend = mode; f.opacity = 1
            let out = try engine.apply(base, [f])
            try png(out, "blend-" + mode.rawValue)
            print(String(format: "  %-28@ Mittel %.1f", mode.title as NSString, mean(out)))
        }
    }

    func testNewAdjustments() throws {
        // Neue Einstellungsebenen
        var hs = Adjustment(kind: .hueSat); hs.hueSat.hue = 40; hs.hueSat.saturation = 30
        var hc = Adjustment(kind: .hueSat); hc.hueSat.colorize = true; hc.hueSat.hue = 30; hc.hueSat.saturation = 25
        let bw = Adjustment(kind: .blackWhite)
        var ir = Adjustment(kind: .blackWhite); ir.blackWhite.weights = BlackWhite.presets[4].1
        let gm = Adjustment(kind: .gradientMap)
        for (a, n) in [(hs, "farbton"), (hc, "faerben"), (bw, "schwarzweiss"), (ir, "infrarot"), (gm, "verlauf")] {
            let out = try engine.apply(base, [a])
            try png(out, "neu-" + n)
            print(String(format: "  %-28@ Mittel %.1f", n as NSString, mean(out)))
        }
    }

    func testGroups() throws {
        // Gruppen
        var expo = Adjustment(kind: .local); expo.mask.shape = .full; expo.local.exposure = 0.8
        var tone = Adjustment(kind: .gradientMap)
        var list = [expo, tone]
        let solo = try engine.apply(base, list)
        let g = list.group(expo.id, name: "Gruppe")!
        list.moveIntoGroup(tone.id, group: g.id)
        var gi = list.firstIndex { $0.id == g.id }!
        print("  Baum:", list.tree.map { n -> String in
            if case .group(let a, let k) = n { return a.name + "[" + k.map(\.adjustment.name).joined(separator: ", ") + "]" }
            return n.adjustment.name })
        print("  Gruppe ohne Maske = Ebenen allein: max. Abweichung", diff(try engine.apply(base, list), solo))
        list[gi].opacity = 0
        print("  Gruppe Deckkraft 0 = Basis: max. Abweichung", diff(try engine.apply(base, list), base))
        list[gi].opacity = 1
        list[gi].mask.shape = .radial; list[gi].mask.radiusX = 0.25; list[gi].mask.radiusY = 0.2
        try png(try engine.apply(base, list), "gruppe-radial")
        try png(try engine.apply(base, list, view: .maskOverlay(g.id)), "gruppe-maske")
        try png(try engine.apply(base, list, view: .maskOnly(tone.id)), "gruppe-ebene-maske")
        let below = try engine.apply(base, list, view: .below(tone.id))
        let afterExpo = try engine.apply(base, [expo])
        print("  Bild vor der Ebene in der Gruppe = Basis + Belichtung: max. Abweichung", diff(below, afterExpo))
        // Unsichtbare Gruppe, verschachtelte Gruppe, Zwischenspeicher beim Bearbeiten
        list[gi].visible = false
        print("  Gruppe aus = Basis: max. Abweichung", diff(try engine.apply(base, list), base))
        list[gi].visible = true
        let inner = list.group(tone.id, name: "Innen")!
        gi = list.firstIndex { $0.id == g.id }!
        print("  verschachtelt:", list.displayOrder.map { String(repeating: "  ", count: list.depth(of: $0.id)) + $0.name })
        let t0 = Date()
        _ = try engine.apply(base, list, editing: tone.id)
        tone = list.first { $0.id == tone.id }!
        let t1 = Date()
        _ = try engine.apply(base, list, editing: tone.id)
        print(String(format: "  Rendern %.0f ms, mit Zwischenspeicher %.0f ms", t1.timeIntervalSince(t0) * 1000, Date().timeIntervalSince(t1) * 1000))
        list.ungroup(inner.id)
        print("  nach Auflösen:", list.displayOrder.map { String(repeating: "  ", count: list.depth(of: $0.id)) + $0.name })
        let map = list.duplicateWithContents(g.id, invert: false)
        print("  dupliziert:", list.count, "Ebenen,", map.count, "neue IDs")
        list.removeWithContents(map[g.id]!)
        print("  Kopie gelöscht:", list.count, "Ebenen")
    }

    func testBlendIfAndDensity() throws {
        // Blend If je Kanal und Dichte
        var bi = Adjustment(kind: .local); bi.mask.shape = .full; bi.local.exposure = -1.5
        bi.blendIf.underRGB[2] = [0, 0, 120, 200]   // nur wo wenig Blau ist
        try png(try engine.apply(base, [bi]), "blendif-blau")
        var dn = Adjustment(kind: .local); dn.mask.shape = .radial; dn.local.exposure = 1; dn.mask.density = 50
        try png(try engine.apply(base, [dn], view: .maskOnly(dn.id)), "dichte-50")
        print("  Blend If Blau und Dichte: Bilder geschrieben")
    }

    func testOldFormat() throws {
        // Laden alter Projekte: fehlende Felder bekommen Vorgaben
        let old = #"{"kind":"local","name":"Alt","blendIf":{"thisLayer":[0,0,255,255],"underlying":[0,30,255,255]},"mask":{"shape":"radial"}}"#
        let a = try JSONDecoder().decode(Adjustment.self, from: Data(old.utf8))
        print("  altes Format:", a.name, a.blendIf.underRGB[0], a.mask.density, a.parent as Any)
    }
}

func layersPsCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let dir = url(args[1])
    try createFolder(dir)
    let dev = Developer()
    let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: 1600)
    let base = dev.developSync(img, .standard)
    let engine = LightEngine(developer: dev)
    engine.setSize(base.width, base.height)
    let run = LayerModesRun(engine: engine, base: base, png: PreviewFolder(dir: dir, maxSide: 800))
    print(String(format: "Basis %d × %d, Mittel %.1f", base.width, base.height, run.mean(base)))
    try run.testBlendModes()
    try run.testNewAdjustments()
    try run.testGroups()
    try run.testBlendIfAndDensity()
    try run.testOldFormat()
}
