import CoreImage
import Foundation
import LandscapeCore
import Metal

// Himmelsmaske, Himmel einsetzen und Sterne entrauschen.

func skyCommand(_ args: [String]) throws {
    let process = number("process=", in: args) ?? DevelopSettings.currentProcess
    let files = args.filter { !$0.hasPrefix("process=") }
    guard files.count >= 2 else { fail(usage) }
    let dir = url(files.last!)
    try createFolder(dir)
    let dev = Developer()
    var settings = DevelopSettings()
    settings.process = process
    for a in files.dropLast() {
        let u = url(a)
        let img = try dev.decode(u, raw: settings.rawParams, maxSide: 3000)
        let t = dev.developSync(img, settings)
        let night = ctx.isNightSky(t)
        if night { let g = ctx.nightSkyMask(t).grid; print(String(format: "Kontrast %.1f, Bodenspalten %.0f %%", g.contrast, g.groundColumns * 100), terminator: " – ") }
        let t0 = Date()
        let m = ProcessInfo.processInfo.environment["LP_DAY"] != nil ? ctx.skyMask(t) : ctx.autoSkyMask(t, process: process)
        let ms = Date().timeIntervalSince(t0) * 1000
        print(night ? "Nacht (Sterne)" : "Tag", terminator: " – ")
        // Maske als Rot-Overlay über dem Bild
        let view = ctx.copy(t)
        drawMask(m, into: view, mode: 0)
        let name = u.deletingPathExtension().lastPathComponent
        try writePreview(view, maxSide: 1200, to: dir.appendingPathComponent(name + "-himmel.png"))
        print(String(format: "%@: %.0f ms", name, ms))
    }
}

func skyBlendCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let dir = url(args[1])
    try createFolder(dir)
    var p = try Project.load(from: url(args[0]))
    let engine = CompositeEngine(workSide: 3000)
    p = try engine.build(p)
    let top = p.layers.count - 1
    var t0 = Date()
    try engine.applySkyMask(p, layer: p.layers[top].id, foreground: false)
    p.layers[top].hasMask = true
    print(String(format: "Himmelsmaske: %.0f ms", Date().timeIntervalSince(t0) * 1000))
    let comp = try engine.render(p)
    try writePreview(comp, maxSide: 1400, to: dir.appendingPathComponent("1-himmel-eingesetzt.png"))
    try writePreview(try engine.render(p, view: .maskOnly(p.layers[top].id)), maxSide: 900,
                              to: dir.appendingPathComponent("1-maske.png"))
    let light = LightEngine()
    light.fullScale = engine.fullScale
    var a = Adjustment(kind: .local)
    a.mask.shape = .full; a.mask.skyEnabled = true; a.local.exposure = -1
    t0 = Date()
    try writePreview(try light.apply(comp, [a]), maxSide: 1400, to: dir.appendingPathComponent("2-himmel-dunkler.png"))
    print(String(format: "Station 4 mit Himmel (erstes Mal): %.0f ms", Date().timeIntervalSince(t0) * 1000))
    t0 = Date()
    _ = try light.apply(comp, [a])
    print(String(format: "Station 4 mit Himmel (zwischengespeichert): %.0f ms", Date().timeIntervalSince(t0) * 1000))
}

func starsCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let dir = url(args[1])
    try createFolder(dir)
    let dev = Developer()
    let img = try dev.decode(url(args[0]), raw: DevelopSettings().rawParams, maxSide: 3000)
    let base = dev.developSync(img, DevelopSettings())
    let light = LightEngine(developer: dev)
    light.fullScale = Double(img.width) / Double(img.scale) / Double(base.width)
    let a = Adjustment(kind: .stars)
    _ = try light.apply(base, [a])
    let t0 = Date()
    let out = try light.apply(base, [a])
    print(String(format: "Sterne entrauschen: %.0f ms (%d × %d)", Date().timeIntervalSince(t0) * 1000, base.width, base.height))
    var o = ExportOptions(); o.format = .png16
    try ctx.export(base, crop: nil, options: o, to: dir.appendingPathComponent("vorher.png"))
    try ctx.export(out, crop: nil, options: o, to: dir.appendingPathComponent("nachher.png"))
    try writePreview(try light.apply(base, [a], view: .maskOnly(a.id)), maxSide: 600,
                              to: dir.appendingPathComponent("maske.png"))
    try writePreview(ctx.skyMask(base), maxSide: 600, to: dir.appendingPathComponent("himmel-direkt.png"))
    try writePreview(ctx.skyMask(base), maxSide: 4000, to: dir.appendingPathComponent("himmel-voll.png"))
    // Fels (unten Mitte) und Himmel (oben links) vorher/nachher vergleichen
    func px(_ t: MTLTexture, _ x: Double, _ y: Double) -> SIMD3<Float> { light.pixel(t, CGPoint(x: x * Double(t.width), y: y * Double(t.height))) }
    var loc = Adjustment(kind: .local); loc.mask.shape = .full; loc.mask.skyEnabled = true; loc.local.exposure = 2
    let lo = try light.apply(base, [loc])
    let ra = ctx.readSmallPublic(base, maxSide: 4000), rb = ctx.readSmallPublic(out, maxSide: 4000)
    var changedLow = 0, changedHigh = 0
    for i in 0..<ra.count where abs(ra[i].x - rb[i].x) > 0.002 { if i > ra.count / 2 { changedLow += 1 } else { changedHigh += 1 } }
    print("geändert: obere Hälfte \(changedHigh), untere Hälfte \(changedLow) von \(ra.count / 2)")
    for (name, t) in [("vorher", base), ("Sterne", out), ("+2 Blenden Himmel", lo)] {
        print(name, "Fels", px(t, 0.5, 0.8), "Himmel", px(t, 0.1, 0.05))
    }
}
