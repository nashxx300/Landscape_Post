import CoreImage
import Foundation
import LandscapeCore
import Metal

// Varianten anlegen, aufbauen, exportieren und bearbeiten.

func projectCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let one = args.contains("--one")
    let infos = Library.scan(args.dropFirst().filter { $0 != "--one" }.map(url))
    var o = SeriesDetector.Options()
    o.maxGap = .infinity
    // --one: alle Bilder in eine Serie (auch fremde Kamera/ohne EXIF), Rollen danach mit `roles`.
    guard let series = one ? (infos.isEmpty ? nil : Series(photos: infos, kind: .focus, roles: infos.map { _ in .base }))
                            : SeriesDetector.detect(infos, options: o).first else { fail("Keine Bilder") }
    let pkg = url(args[0])
    var p = Project(series: series, name: pkg.deletingPathExtension().lastPathComponent)
    if let msg = PanoramaCheck.fixRoles(&p) { print(msg) }
    try p.save(to: pkg)
    for f in p.frames { print("\(f.info.fileName)  \(f.role.title)") }
}

func compositeCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    var work: Int? = 4096
    if let side = option("--work", in: args) { work = parsed(side) }
    var p = try Project.load(from: pkg)
    if args.contains("--milkyway") { p.develop = .milkyWay }
    let engine = CompositeEngine(workSide: work)
    let t0 = Date()
    p = try engine.build(p) { print("  " + $0) }
    try p.save(to: pkg)
    try engine.saveMasks(p, to: pkg)
    let t1 = Date()
    let out = try engine.render(p)
    print(String(format: "Rendern %.0f ms (Aufbau %.1f s)", Date().timeIntervalSince(t1) * 1000, t1.timeIntervalSince(t0)))
    try writePreview(out, maxSide: 2400, to: url(args[1]))
    for l in p.layers {
        let f = p.frame(l.frameID)!
        print("  Ebene \(f.info.fileName) \(f.role.title) maske=\(l.hasMask)")
        if l.hasMask {
            let mv = try engine.render(p, view: .maskOnly(l.id))
            try writePreview(mv, maxSide: 800,
                to: url(args[1]).deletingPathExtension().appendingPathExtension("mask-\(f.info.fileName).png"))
        }
    }
    // Neu laden: Masken müssen aus dem Paket kommen
    let q = try Project.load(from: pkg)
    let e2 = CompositeEngine(workSide: work)
    e2.loadMasks(q, from: pkg)
    print("Masken geladen: \(e2.masks.count) von \(q.layers.filter(\.hasMask).count)")
}

func layersCommand(_ args: [String]) throws {
    // Jede Ebene einzeln: Quelle, Maske und Ergebnis bis einschließlich dieser Ebene (Fehlersuche).
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    let dir = url(args[1])
    try createFolder(dir)
    let p = try Project.load(from: pkg)
    let engine = CompositeEngine(workSide: 3000)
    engine.loadMasks(p, from: pkg)
    for (k, l) in p.layers.enumerated() {
        let name = String(format: "%02d", k)
        try writePreview(try engine.render(p, view: .source(l.id)), maxSide: 1200,
                                  to: dir.appendingPathComponent(name + "-quelle.png"))
        if l.hasMask {
            try writePreview(try engine.render(p, view: .maskOnly(l.id)), maxSide: 1200,
                                      to: dir.appendingPathComponent(name + "-maske.png"))
        }
        var q = p
        q.layers = Array(p.layers.prefix(k + 1))
        try writePreview(try engine.render(q), maxSide: 1200,
                                  to: dir.appendingPathComponent(name + "-bis.png"))
        print("\(name)  \(p.frame(l.frameID)?.info.fileName ?? "?")  Maske \(l.hasMask)")
    }
}

func exportCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    let out = url(args[1])
    let p = try Project.load(from: pkg)
    guard !p.layers.isEmpty else { fail("Variante hat keine Ebenen – zuerst lp-cli composite") }
    var aspect = AspectRatio.original
    if let a = option("--aspect", in: args).flatMap(AspectRatio.init) { aspect = a }
    var o = ExportOptions()
    o.format = ExportFormat.from(extension: out.pathExtension) ?? .tiff16
    if let sh = option("--sharpen", in: args).flatMap(OutputSharpening.init) { o.sharpening = sh }
    if let side = option("--long", in: args) { o.longSide = parsed(side) }
    let work = CompositeEngine()
    work.loadMasks(p, from: pkg)
    _ = try work.render(p)
    let crop = p.crop ?? work.autoCrop(p, aspect: aspect)
    print(String(format: "Zuschnitt x %.3f y %.3f w %.3f h %.3f", crop.x, crop.y, crop.width, crop.height))
    let protection = ExportTarget(originals: p.frames.map(\.url))
    try protection.check(out)
    let t0 = Date()
    let full = CompositeEngine(workSide: nil)
    full.setCutouts(work.cutouts)
    var tex = try full.renderFull(p, masks: work.masks) { print("  " + $0) }
    if !p.lightStack.isEmpty {
        let light = LightEngine()
        light.load(p.adjustments, from: pkg)
        tex = try light.apply(tex, p.lightStack)
        print("  \(p.adjustments.count) Bausteine angewendet")
    }
    let t1 = Date()
    try ctx.export(tex, crop: crop, options: o, to: out)
    print(String(format: "%d × %d gerendert in %.1f s, geschrieben in %.1f s → %@", tex.width, tex.height,
                 t1.timeIntervalSince(t0), Date().timeIntervalSince(t1), out.path))
}

func addAdjustCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    var p = try Project.load(from: pkg)
    for k in args.dropFirst() {
        // „group“ legt die zuletzt hinzugefügte Ebene in eine neue Gruppe mit radialer Maske.
        if k == "group", let last = p.adjustments.last {
            if let g = p.adjustments.group(last.id, name: "Gruppe"), let gi = p.adjustments.firstIndex(where: { $0.id == g.id }) {
                p.adjustments[gi].mask.shape = .radial
            }
            continue
        }
        guard let kind = AdjustmentKind(rawValue: k) else { fail("Unbekannte Art \(k)") }
        var a = Adjustment(kind: kind)
        if kind == .local { a.local.exposure = 0.5; a.local.temperature = 20 }
        p.adjustments.append(a)
    }
    try p.save(to: pkg)
    print(p.adjustments.map(\.name).joined(separator: ", "))
}

func rolesCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    var p = try Project.load(from: pkg)
    let roles = args.dropFirst().map { Role(rawValue: $0) }
    guard roles.count == p.frames.count, roles.allSatisfy({ $0 != nil }) else { fail("\(p.frames.count) gültige Rollen angeben") }
    for i in p.frames.indices { p.frames[i].role = roles[i]! }
    p.layers = []
    try p.save(to: pkg)
    for f in p.frames { print("\(f.info.fileName)  \(f.role.title)") }
}

func cropTestCommand(_ args: [String]) throws {
    guard let dir = args.first.map(url) else { fail(usage) }
    try createFolder(dir)
    let W = 2000, H = 1400
    let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.setFillColor(gray: 0, alpha: 1); cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
    // Linie im Bild (y nach unten) von links nach rechts um 5° abfallend = im Uhrzeigersinn gekippt.
    let a = 5.0 * .pi / 180
    let p0 = CGPoint(x: 300.0, y: 600.0), p1 = CGPoint(x: 1700.0, y: 600.0 + 1400 * tan(a))
    cg.setStrokeColor(gray: 1, alpha: 1); cg.setLineWidth(8)
    cg.move(to: CGPoint(x: p0.x, y: Double(H) - p0.y)); cg.addLine(to: CGPoint(x: p1.x, y: Double(H) - p1.y)); cg.strokePath()
    let ci = CIImage(cgImage: cg.makeImage()!)
    let tex = ctx.makeTexture(W, H)
    let cb = ctx.queue.makeCommandBuffer()!
    try ctx.render(ci, into: tex, cb)
    cb.commit(); cb.waitUntilCompleted()
    // Horizont-Werkzeug: Winkel aus der gezogenen Linie
    let angle = -atan2(p1.y - p0.y, p1.x - p0.x) * 180 / .pi
    var c = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    c.angle = angle
    var o = ExportOptions(); o.format = .png16
    let out = dir.appendingPathComponent("gerade.png")
    try ctx.export(tex, crop: c, options: o, to: out)
    // Zeile der Linie links und rechts im Ergebnis messen
    let res = CIImage(contentsOf: out)!
    let rcg = CIContext().createCGImage(res, from: res.extent)!
    let w = rcg.width, h = rcg.height
    let data = rcg.dataProvider!.data! as Data
    let bpr = rcg.bytesPerRow, bpp = rcg.bitsPerPixel / 8
    func row(_ x: Int) -> Double {
        var s = 0.0, n = 0.0
        for y in 0..<h { let v = Double(data[y * bpr + x * bpp]); if v > 128 { s += Double(y); n += 1 } }
        return n > 0 ? s / n : -1
    }
    let l = row(w / 5), r = row(4 * w / 5)
    print(String(format: "Winkel %.2f°: Linie links bei y %.1f, rechts bei y %.1f (Unterschied %.1f px bei %d px Breite)", angle, l, r, r - l, w))
    // Vorschau mit Rahmen
    let prev = ctx.copy(tex)
    CompositeEngine().drawCrop(prev, c)
    try writePreview(prev, maxSide: 1000, to: dir.appendingPathComponent("vorschau.png"))
}
