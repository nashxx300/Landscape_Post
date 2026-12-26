import CoreImage
import Foundation
import LandscapeCore
import LandscapeEditor
import Metal

// Entwickeln, Angleichen, Weißabgleich, Szenenerkennung und Looks.

func previewCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let t0 = Date()
    let t = try texture(url(args[0]), scale: args.count > 2 ? parsed(args[2]) : 1)
    print(String(format: "%d × %d in %.2f s", t.width, t.height, Date().timeIntervalSince(t0)))
    try writePreview(t, maxSide: 1600, to: url(args[1]))
}

func developCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    var s = DevelopSettings()
    var maxSide: Int? = 2400
    var view = DevelopOutput.image
    var i = 2
    while i < args.count {
        let a = args[i]
        switch a {
        case "--max":
            let side: Int = parsed(value(after: i, in: args))
            maxSide = side > 0 ? side : nil
            i += 1
        case "--standard": s = .standard
        case "--mask": view = .sharpenMask
        default:
            let kv = a.split(separator: "=").map(String.init)
            guard kv.count == 2, let v = Double(kv[1]) else { fail("Unbekannt: \(a)") }
            try s.set(kv[0], v)
        }
        i += 1
    }
    let dev = Developer()
    let t0 = Date()
    let img = try dev.decode(url(args[0]), raw: s.rawParams, maxSide: maxSide)
    let t1 = Date()
    let out = dev.developSync(img, s, view: view)
    let t2 = Date()
    // Zweiter Durchlauf misst die reine Reglerzeit (Pipelines kompiliert).
    _ = dev.developSync(img, s, view: view)
    print(String(format: "%d × %d  dekodieren %.2f s  entwickeln %.1f ms (erster %.1f ms)  WB %.0f K / %.0f",
                 out.width, out.height, t1.timeIntervalSince(t0), Date().timeIntervalSince(t2) * 1000,
                 t2.timeIntervalSince(t1) * 1000, img.asShotTemperature ?? 0, img.asShotTint ?? 0))
    try writePreview(out, maxSide: maxSide ?? max(out.width, out.height), to: url(args[1]))
}

func matchCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let s: DevelopSettings = args.contains("--standard") ? .standard : DevelopSettings()
    let dev = Developer()
    let base = try dev.decode(url(args[0]), raw: s.rawParams, maxSide: 1200)
    let other = try dev.decode(url(args[1]), raw: s.rawParams, maxSide: 1200)
    let t0 = Date()
    let a = dev.match(other, to: base, settings: s, baseAdjust: FrameAdjust(), keepHighlights: !args.contains("--same"))
    print(String(format: "Belichtung %+.2f  Tiefen %+.0f  Lichter %+.0f  (%.2f s)", a.exposure, a.shadows,
                 a.highlights, Date().timeIntervalSince(t0)))
}

func wbPreviewCommand(_ args: [String]) throws {
    guard args.count >= 3, let t1 = Double(args[1]), let t2 = Double(args[2]) else { fail(usage) }
    let dev = Developer()
    var s = DevelopSettings.standard
    s.temperature = t1
    let have = try dev.decode(url(args[0]), raw: s.rawParams, maxSide: 2800)
    s.temperature = t2
    var t0 = Date()
    let truth = try dev.decode(url(args[0]), raw: s.rawParams, maxSide: 2800)
    let decodeMs = Date().timeIntervalSince(t0) * 1000
    _ = dev.developSync(dev.rebalanced(have, to: s.rawParams), s)
    t0 = Date()
    let approx = dev.developSync(dev.rebalanced(have, to: s.rawParams), s)
    let previewMs = Date().timeIntervalSince(t0) * 1000
    let exact = dev.developSync(truth, s)
    print(String(format: "%.0f → %.0f K: Vorschau %.1f ms statt %.0f ms dekodieren · PSNR zur genauen Fassung: Vorschau %.1f dB, altes Bild %.1f dB",
                 t1, t2, previewMs, decodeMs, try ctx.psnr(approx, exact), try ctx.psnr(dev.developSync(have, s), exact)))
}

func sceneCommand(_ args: [String]) throws {
    // Szenenerkennung der Schnellbearbeitung: je Bild Szene und erkannte Begriffe.
    // Mit --out <ordner> zusätzlich Vorher/Nachher wie in der Schnellbearbeitung (mit Himmelsebene, wie gespeichert).
    // Nach dem Ordner: preset=0…5 (mitgeliefertes Preset), process=1|2.
    guard !args.isEmpty else { fail(usage) }
    let dev = Developer()
    let outAt = args.firstIndex(of: "--out")
    let out = option("--out", in: args).map(url)
    let preset = BulkPreset.builtIns[min(max(number("preset=", in: args) ?? 0, 0), BulkPreset.builtIns.count - 1)]
    let process = number("process=", in: args) ?? DevelopSettings.currentProcess
    for f in outAt.map({ Array(args[..<$0]) }) ?? args {
        var raw = DevelopSettings().rawParams
        raw.process = process
        let img = try dev.decode(url(f), raw: raw, maxSide: 720)
        let a = AutoDevelopEngine.analyze(img, info: PhotoInfo.read(url(f)))
        func list(_ l: [String: Float]) -> String {
            l.sorted { $0.value > $1.value }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
        }
        print("\(url(f).lastPathComponent)|\(a.scene.rawValue)|\(list(a.labels))|Motiv: " + (a.subject.map { String(format: "%.1f %% ", $0.area * 100) + list($0.labels) } ?? "–"))
        print(String(format: "  p05 %.3f p50 %.3f p95 %.3f Dunst %.2f satP90 %.2f Himmelskontrast %.2f ISO %.0f %.4g s",
                     a.p05, a.p50, a.p95, a.hazeIndex, a.satP90, a.skyContrast, a.iso ?? 0, a.exposureTime ?? 0))
        guard let out else { continue }
        try createFolder(out)
        let name = url(f).deletingPathExtension().lastPathComponent
        var s = AutoDevelopEngine.developSettings(for: a, preset: preset)
        s.process = process
        var layers: [Adjustment] = []
        let look = AutoDevelopEngine.wildlifeLook(for: a, preset: preset)
        AutoDevelopEngine.setWildlife(look, strength: preset.strength, in: &layers)
        let sky = AutoDevelopEngine.skyLayer(for: a, preset: preset)
        if let sky { layers.append(sky) }
        // Wie die Vorschau der Schnellbearbeitung: Himmelsmaske einmal, danach nur noch rendern (mit Bild auslesen).
        func render(_ layers: [Adjustment], sky: MTLTexture?) -> (MTLTexture, CGImage, Double) {
            let t0 = Date()
            let tex = BulkEditor.renderTexture(img, settings: s, layers: layers, mask: a.subject?.mask, sky: sky,
                                               dev: dev)
            let image = ctx.previewImage(tex, maxSide: 720)
            return (tex, image, Date().timeIntervalSince(t0) * 1000)
        }
        let t0 = Date()
        let mask = ctx.autoSkyMask(render([], sky: nil).0)
        let first = Date().timeIntervalSince(t0) * 1000
        let after = render(layers, sky: mask).0
        let again = (0..<5).map { _ in render(layers, sky: mask).2 }.sorted()[2]
        print(String(format: "  Belichtung %+.2f, Look %@, Maske %.0f ms, Vorschau %.0f ms", s.exposure,
                     look?.name ?? "–", first, again))
        print(String(format: "  %@: p50 %.2f p95 %.2f p99 %.2f Himmel %@ | Ko %.0f Li %.0f Ti %.0f We %.0f Sw %.0f Kl %.0f Du %.0f Dy %.0f Sä %.0f WB %.0f", preset.name,
                     a.p50, a.p95, a.p99, sky == nil ? "nein" : "ja", s.contrast, s.highlights, s.shadows, s.whites, s.blacks,
                     s.clarity, s.dehaze, s.vibrance, s.saturation, s.temperature ?? 0))
        try writePreview(dev.developSync(img, { var d = DevelopSettings(); d.process = process; return d }()), maxSide: 720, to: out.appendingPathComponent(name + "-0.png"))
        try writePreview(after, maxSide: 720, to: out.appendingPathComponent(name + "-1.png"))
    }
}

func lookTestCommand(_ args: [String]) throws {
    // Alle Looks auf eine Aufnahme: <bild> <ordner> [--max N] [--only id,id]; „0-vorher“ ist die Standardentwicklung.
    // process=1|2 wählt die Rechenart von Grundentwicklung und Ebenen (Vorgabe: die aktuelle).
    guard args.count >= 2 else { fail(usage) }
    let maxSide = maxArgument(args) ?? 1600
    let only = option("--only", in: args).map { Set($0.split(separator: ",").map(String.init)) }
    let dir = url(args[1])
    try createFolder(dir)
    let dev = Developer()
    let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: maxSide)
    var std = DevelopSettings.standard
    std.process = number("process=", in: args) ?? DevelopSettings.currentProcess
    let base = dev.developSync(img, std)
    // Ebenen wie in der App: mit Rechenart und Lichterreserve der Aufnahme.
    func apply(_ list: [Adjustment], view: LightView? = nil) throws -> MTLTexture {
        let l = list.stamped(process: std.process ?? 1, reserve: img.reserve)
        guard let view else { return try engine.apply(base, l) }
        return try engine.apply(base, l, view: view)
    }
    let engine = LightEngine(developer: dev)
    engine.setSize(base.width, base.height)
    engine.fullScale = 1 / Double(img.scale)
    try writePreview(base, maxSide: maxSide, to: dir.appendingPathComponent("0-vorher.png"))
    if let noise = option("--noise", in: args) {
        let v = noise.split(separator: ",").compactMap { Double($0) }
        guard v.count == 2 else { fail("--noise braucht zwei Zahlen: hell,farbe") }
        var l = Adjustment.layer(filled: true, name: "Rauschen")
        l.local.noise = v[0]; l.local.colorNoise = v[1]
        let t0 = Date()
        let out = try apply([l])
        print(String(format: "Entrauschen: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        try writePreview(out, maxSide: maxSide, to: dir.appendingPathComponent("rauschen-\(Int(v[0]))-\(Int(v[1])).png"))
    }
    if args.contains("--subject") {
        var l = Adjustment.layer(filled: true, name: "Motiv")
        l.mask.subjectEnabled = true
        let out = try apply([l], view: .maskOverlay(l.id))
        try writePreview(out, maxSide: maxSide, to: dir.appendingPathComponent("motiv.png"))
        print("Motiv gefunden:", engine.subjectFound == true)
    }
    for look in Look.builtIns where only?.contains(look.id) ?? true {
        var list: [Adjustment] = []
        list.applyLook(look)
        let out = try apply(list)
        try writePreview(out, maxSide: maxSide, to: dir.appendingPathComponent(look.id + ".png"))
    }
    print("\(base.width) × \(base.height)")
}
