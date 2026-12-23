import CoreImage
import Foundation
import LandscapeCore
import LandscapeEditor
import simd
import Vision

// Kommandozeile zum Testen der Pipeline ohne Oberfläche.

let usage = """
lp-cli preview <bild> <out.png> [maßstab]       Entwickeln und verkleinert als PNG speichern
lp-cli align-test <referenz> <bild>             Vision-Konventionen gegeneinander prüfen
lp-cli stack focus|mean <out.tif> [--scale s] [--ref i] [--power p] <bilder…>
lp-cli synth-focus <bild> <ordner> [n]          Synthetische Fokusreihe erzeugen (Test)
lp-cli compare <a> <b>                          PSNR zwischen zwei Bildern (mittlere 90 %)
lp-cli scan <ordner> [--no-features]            Serien und Rollen erkennen
lp-cli develop <bild> <out.png> [--max px] [--standard] [--mask] [regler=wert …]
                                                Entwickeln, z. B. shadows=40 highlights=-60 hsl.lum.5=-35
lp-cli match <basis> <bild> [--standard]           Angleichen testen
lp-cli wb-preview <bild> <kelvin> <kelvin>         Weißabgleich-Vorschau gegen neues Dekodieren messen
lp-cli project <out.landscape> <bilder…>        Projekt aus Aufnahmen anlegen (Rollen automatisch)
lp-cli composite <projekt.landscape> <out.png> [--work px]  Ebenen aufbauen, Masken sichern, rendern
lp-cli pano-check <bilder…>                             Panorama am Bildinhalt erkennen (Verschiebung der Nachbarn)
lp-cli layers <projekt.landscape> <ordner/>             jede Ebene einzeln: Quelle, Maske, Ergebnis bis dahin
lp-cli export <projekt.landscape> <out.tif|jpg|heic|png> [--aspect original|r3x2|…] [--long px] [--sharpen screen|print]
                                                Volle Auflösung, automatischer Zuschnitt
lp-cli light <bild> <ordner> [--max px]          Bausteine von Station 4 einzeln und als Rezept testen
lp-cli editor-test <variante.landscape>          LandscapeEditor testen (Ebenen-Befehle, Rückgängig, Speichern)
lp-cli clipboard-test <bild1> <bild2>            Anpassungen kopieren und anwenden (offen und als Paket)
lp-cli workspace-test                           Werkzeug-Katalog und Arbeitsbereich (Layout-Datei) prüfen
lp-cli layers-ps <bild> <ordner>                 Ebenen testen: Füllmethoden, Gruppen, neue Ebenen
lp-cli add-adjust <projekt.landscape> <art…>    Bausteine anhängen (local, colorBalance, curves, levels, glow, vignette, skyGradient …)
lp-cli roles <projekt.landscape> <rolle…>         Rollen setzen (base, focus, exposure, water, wave, sunstar, stars, stack, unused)
lp-cli seascape <projekt.landscape> <ordner>     Phase 3 testen: Stapelmodi, Differenz, Feinausrichten, Momentpinsel, Sonnenstern
lp-cli refine <bild> <ordner>                   Phase 3b testen: lokale Verformung, Ebenenkurve, Maske verfeinern, Aufhellen/Abdunkeln, Stempel
lp-cli local-align <projekt.landscape> [ordner] Jede Ebene lokal ausrichten, Abweichung vorher/nachher
lp-cli frames-test <projekt.landscape> <bild>   Aufnahmen weglassen/wieder verwenden/hinzufügen, gemalte Masken bleiben
lp-cli points-test <projekt.landscape>          Passpunkte: verstellte Ebene über 1/2/4 Klicks und „Automatik von hier“ zurückholen
lp-cli align-report <projekt.landscape> [ordner] Ausrichtung je Ebene bewerten; mit Ordner: Vergleichsbilder (Überblenden, Kanten, Differenz)
lp-cli look-test <bild> <ordner> [--max N] [--only id,id] [--subject] [--noise hell,farbe]  Mitgelieferte Looks auf eine Aufnahme rechnen (--subject: auch die Motivmaske)
lp-cli scene <bild…> [--out <ordner>]            Szenenerkennung der Schnellbearbeitung mit erkannten Begriffen
lp-cli budget                                   Arbeitsauflösung je RAM-Größe und Aufnahmezahl
lp-cli paint-bench <projekt.landscape>          Renderzeit je Pinselstrich bei vielen Ebenen
lp-cli crop-test <ordner>                       Gedrehten Zuschnitt prüfen (schiefe Linie wird waagrecht)
lp-cli sky <bild…> <ordner>                     Himmelsmaske berechnen und als PNG speichern
lp-cli model-install [depth|segment]            KI-Modell laden und übersetzen (Application Support/…/Modelle)
lp-cli segment <bild> <ordner> [box:x0,y0,x1,y1] <x,y[,-]>…
                                                Objekt auswählen (SAM): Rahmen/Punkte normiert 0…1, „-“ = gehört nicht dazu
lp-cli depth <bild…> <ordner>                   KI-Tiefenkarte berechnen, grob und verfeinert als PNG speichern
lp-cli sky-blend <projekt.landscape> <ordner>   Oberste Ebene mit Himmelsmaske einsetzen, Station-4-Himmel abdunkeln
lp-cli stars <bild> <ordner>                    Baustein „Sterne entrauschen“ testen
lp-cli astro <projekt> <ordner> [--milkyway [--ev N]]  Lichtverschmutzung und Sterne verkleinern testen
lp-cli night <bild…> <ordner>                   Milchstraße: Sterne, Nacht-Himmelsmaske, Sternausrichtung auf die mittlere Aufnahme
lp-cli selftest <bild>                          XMP-Sterne und Projektformat prüfen (in temporärer Kopie)
lp-cli session-new <ordner> <name> [importquelle]  Session anlegen und optional importieren
lp-cli session-test <bilder…>                   Sessions prüfen: anlegen, importieren, Selects, Papierkorb, Alben, Projekte
lp-cli c1-read <ordner>                          Fremd-Sessions nur lesen: Sessions darunter, Sterne/Etiketten, Alben
lp-cli ingest <quelle> <zielordner> [optionen]   Import in neue Session planen (--run kopiert wirklich, --log protokoll.json)
         --session T --name T --event E --city C --keywords K --min-stars N --stars -1,0,3 --seqn 0030 --iseq 050
lp-cli ingest-test <bilder…>                    Import prüfen: Variablen, Zähler, Filter, XMP
"""

let ctx = MetalContext.shared
var args = Array(CommandLine.arguments.dropFirst())
// Tests: Modelle in einem eigenen Ordner, Prüfsumme absichtlich verfälschen (nur lp-cli, nie die App).
if let d = ProcessInfo.processInfo.environment["LP_MODEL_DIR"] { ModelStore.directoryOverride = URL(fileURLWithPath: d, isDirectory: true) }
ModelStore.corruptChecksumForTest = ProcessInfo.processInfo.environment["LP_MODEL_CORRUPT"] != nil
func url(_ s: String) -> URL { URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

func texture(_ u: URL, scale: Float = 1) throws -> MTLTexture {
    let ci = try ImageLoader.loadCIImage(u, scale: scale)
    let t = ctx.makeTexture(Int(ci.extent.width), Int(ci.extent.height))
    let cb = ctx.queue.makeCommandBuffer()!
    try ctx.render(ci, into: t, cb)
    cb.commit(); cb.waitUntilCompleted()
    return t
}

do {
    guard let cmd = args.first else { fail(usage) }
    args.removeFirst()
    switch cmd {
    case "preview":
        guard args.count >= 2 else { fail(usage) }
        let t0 = Date()
        let t = try texture(url(args[0]), scale: args.count > 2 ? Float(args[2])! : 1)
        print(String(format: "%d × %d in %.2f s", t.width, t.height, Date().timeIntervalSince(t0)))
        try MetalContext.writePNG(ctx.previewImage(t, maxSide: 1600), to: url(args[1]))

    case "align-test":
        guard args.count >= 2 else { fail(usage) }
        let a = ctx.previewImage(try texture(url(args[0])), maxSide: 1600)
        let b = ctx.previewImage(try texture(url(args[1])), maxSide: 1600)
        let t0 = Date()
        let v = try Aligner.visionWarp(reference: a, floating: b)
        print(String(format: "Vision: %.3f s", Date().timeIntervalSince(t0)))
        print("Rohmatrix:", v)
        let none = Aligner.meanAbsDiff(reference: a, floating: b, matrix: matrix_identity_float3x3)
        print(String(format: "ohne Ausrichten: %.3f", none))
        for c in Aligner.Convention.all {
            let m = Aligner.fullResMatrix(v, convention: c, small: (a.width, a.height), full: (a.width, a.height))
            print(String(format: "%@: %.3f", c.description, Aligner.meanAbsDiff(reference: a, floating: b, matrix: m)))
        }

    case "stack":
        guard args.count >= 3, let mode = ["focus": StackMode.focus, "mean": .mean][args[0]] else { fail(usage) }
        let out = url(args[1])
        var opts = StackOptions()
        opts.mode = mode
        var files: [URL] = []
        var i = 2
        while i < args.count {
            switch args[i] {
            case "--scale": opts.scale = Float(args[i + 1])!; i += 2
            case "--ref": opts.referenceIndex = Int(args[i + 1])!; i += 2
            case "--power": opts.sharpnessPower = Float(args[i + 1])!; i += 2
            case "--no-align": opts.align = false; i += 1
            default: files.append(url(args[i])); i += 1
            }
        }
        files.sort { $0.lastPathComponent < $1.lastPathComponent }
        let r = try StackPipeline().run(urls: files, options: opts) { print($0) }
        try ctx.exportTIFF(r.image, to: out)
        try MetalContext.writePNG(ctx.previewImage(r.image, maxSide: 1600),
                                  to: out.deletingPathExtension().appendingPathExtension("png"))
        print("Geschrieben: \(out.path)")

    case "synth-focus":
        guard args.count >= 2 else { fail(usage) }
        let n = args.count > 2 ? Int(args[2])! : 4
        let src = try ImageLoader.loadCIImage(url(args[0]))
        let e = src.extent
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let blurred = src.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: e)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        for k in 0..<n {
            let band = CGRect(x: 0, y: e.height * CGFloat(k) / CGFloat(n), width: e.width, height: e.height / CGFloat(n))
            let mask = CIImage(color: .white).cropped(to: band)
                .composited(over: CIImage(color: .black).cropped(to: e))
                .applyingGaussianBlur(sigma: 15).cropped(to: e)
            var img = src.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: blurred, kCIInputMaskImageKey: mask])
            // Focus Breathing + leichtes Verwackeln simulieren
            let s = 1 + 0.004 * CGFloat(k)
            let t = CGAffineTransform(translationX: e.midX + 3 * CGFloat(k), y: e.midY - 2 * CGFloat(k))
                .scaledBy(x: s, y: s).translatedBy(x: -e.midX, y: -e.midY)
            img = img.clampedToExtent().transformed(by: t).cropped(to: e)
            try ctx.ciContext.writeTIFFRepresentation(of: img, to: dir.appendingPathComponent("synth_\(k).tif"),
                                                      format: .RGBA16, colorSpace: srgb)
        }
        try ctx.ciContext.writeTIFFRepresentation(of: src, to: dir.appendingPathComponent("original.tif"),
                                                  format: .RGBA16, colorSpace: srgb)
        print("\(n) Bilder in \(dir.path)")

    case "compare":
        guard args.count >= 2 else { fail(usage) }
        let a = try texture(url(args[0])), b = try texture(url(args[1]))
        print(String(format: "PSNR %.2f dB", try ctx.psnr(a, b)))

    case "scan":
        guard let dir = args.first.map(url) else { fail(usage) }
        let t0 = Date()
        let infos = Library.scan(Library.imageFiles(in: dir))
        print(String(format: "%d Dateien gelesen in %.2f s", infos.count, Date().timeIntervalSince(t0)))
        var features: [URL: VNFeaturePrintObservation] = [:]
        if !args.contains("--no-features") {
            let t1 = Date()
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: infos.count) { i in
                guard let th = Thumbnail.make(infos[i].url, maxPixel: 360),
                      let f = SeriesDetector.featurePrint(th) else { return }
                lock.lock(); features[infos[i].url] = f; lock.unlock()
            }
            print(String(format: "Merkmale in %.2f s", Date().timeIntervalSince(t1)))
        }
        var prev: PhotoInfo?
        for s in SeriesDetector.detect(infos, features: features) {
            print("\n== \(s.title) (\(s.photos.count))")
            for (p, r) in zip(s.photos, s.roles) {
                var d = ""
                if let a = prev, let fa = features[a.url], let fb = features[p.url] {
                    var x: Float = 0
                    try? fa.computeDistance(&x, to: fb)
                    d = String(format: "  Δmerkmal %.2f", x)
                }
                let ev = p.exposureValue.map { String(format: "EV %.1f", $0) } ?? ""
                print("  \(p.fileName)  \(p.exposureText)  \(ev)  → \(r.title)  ★\(Library.rating(for: p).stars)\(d)")
                prev = p
            }
        }

    case "develop":
        guard args.count >= 2 else { fail(usage) }
        var s = DevelopSettings()
        var maxSide: Int? = 2400
        var view = DevelopOutput.image
        var i = 2
        while i < args.count {
            let a = args[i]
            switch a {
            case "--max": maxSide = Int(args[i + 1])! > 0 ? Int(args[i + 1])! : nil; i += 1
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
        try MetalContext.writePNG(ctx.previewImage(out, maxSide: maxSide ?? max(out.width, out.height)), to: url(args[1]))

    case "match":
        guard args.count >= 2 else { fail(usage) }
        let s: DevelopSettings = args.contains("--standard") ? .standard : DevelopSettings()
        let dev = Developer()
        let base = try dev.decode(url(args[0]), raw: s.rawParams, maxSide: 1200)
        let other = try dev.decode(url(args[1]), raw: s.rawParams, maxSide: 1200)
        let t0 = Date()
        let a = dev.match(other, to: base, settings: s, baseAdjust: FrameAdjust(), keepHighlights: !args.contains("--same"))
        print(String(format: "Belichtung %+.2f  Tiefen %+.0f  Lichter %+.0f  (%.2f s)", a.exposure, a.shadows,
                     a.highlights, Date().timeIntervalSince(t0)))

    case "wb-preview":
        guard args.count >= 3, let t1 = Double(args[1]), let t2 = Double(args[2]) else { fail(usage) }
        let dev = Developer(), ctx = MetalContext.shared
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

    case "project":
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

    case "composite":
        guard args.count >= 2 else { fail(usage) }
        let pkg = url(args[0])
        var work: Int? = 4096
        if let i = args.firstIndex(of: "--work") { work = Int(args[i + 1]) }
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
        try MetalContext.writePNG(ctx.previewImage(out, maxSide: 2400), to: url(args[1]))
        for l in p.layers {
            let f = p.frame(l.frameID)!
            print("  Ebene \(f.info.fileName) \(f.role.title) maske=\(l.hasMask)")
            if l.hasMask {
                let mv = try engine.render(p, view: .maskOnly(l.id))
                try MetalContext.writePNG(ctx.previewImage(mv, maxSide: 800),
                    to: url(args[1]).deletingPathExtension().appendingPathExtension("mask-\(f.info.fileName).png"))
            }
        }
        // Neu laden: Masken müssen aus dem Paket kommen
        let q = try Project.load(from: pkg)
        let e2 = CompositeEngine(workSide: work)
        e2.loadMasks(q, from: pkg)
        print("Masken geladen: \(e2.masks.count) von \(q.layers.filter(\.hasMask).count)")

    case "layers":
        // Jede Ebene einzeln: Quelle, Maske und Ergebnis bis einschließlich dieser Ebene (Fehlersuche).
        guard args.count >= 2 else { fail(usage) }
        let pkg = url(args[0])
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 3000)
        engine.loadMasks(p, from: pkg)
        for (k, l) in p.layers.enumerated() {
            let name = String(format: "%02d", k)
            try MetalContext.writePNG(ctx.previewImage(try engine.render(p, view: .source(l.id)), maxSide: 1200),
                                      to: dir.appendingPathComponent(name + "-quelle.png"))
            if l.hasMask {
                try MetalContext.writePNG(ctx.previewImage(try engine.render(p, view: .maskOnly(l.id)), maxSide: 1200),
                                          to: dir.appendingPathComponent(name + "-maske.png"))
            }
            var q = p
            q.layers = Array(p.layers.prefix(k + 1))
            try MetalContext.writePNG(ctx.previewImage(try engine.render(q), maxSide: 1200),
                                      to: dir.appendingPathComponent(name + "-bis.png"))
            print("\(name)  \(p.frame(l.frameID)?.info.fileName ?? "?")  Maske \(l.hasMask)")
        }

    case "pano-check":
        // Verschiebung benachbarter Aufnahmen (Anteil der Bildbreite): ab 0,15 verschiedene Ausschnitte.
        let imgs = args.map(url).compactMap { PanoramaCheck.thumbnail($0) }
        for (k, d) in PanoramaCheck.neighbourShifts(imgs).enumerated() {
            print("\(k)→\(k + 1): " + (d.map { String(format: "%.3f", $0) } ?? "nicht ausrichtbar"))
        }
        print(PanoramaCheck.looksLikePanorama(imgs) ? "Panorama" : "gleicher Ausschnitt")

    case "export":
        guard args.count >= 2 else { fail(usage) }
        let pkg = url(args[0])
        let out = url(args[1])
        let p = try Project.load(from: pkg)
        guard !p.layers.isEmpty else { fail("Variante hat keine Ebenen – zuerst lp-cli composite") }
        var aspect = AspectRatio.original
        if let i = args.firstIndex(of: "--aspect"), let a = AspectRatio(rawValue: args[i + 1]) { aspect = a }
        var o = ExportOptions()
        o.format = ExportFormat.from(extension: out.pathExtension) ?? .tiff16
        if let i = args.firstIndex(of: "--sharpen"), let sh = OutputSharpening(rawValue: args[i + 1]) { o.sharpening = sh }
        if let i = args.firstIndex(of: "--long") { o.longSide = Int(args[i + 1]) }
        let work = CompositeEngine()
        work.loadMasks(p, from: pkg)
        _ = try work.render(p)
        let crop = p.crop ?? work.autoCrop(p, aspect: aspect)
        print(String(format: "Zuschnitt x %.3f y %.3f w %.3f h %.3f", crop.x, crop.y, crop.width, crop.height))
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

    case "light":
        guard args.count >= 2 else { fail(usage) }
        let maxSide = args.firstIndex(of: "--max").map { Int(args[$0 + 1])! } ?? 2400
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: maxSide)
        let base = dev.developSync(img, .standard)
        let engine = LightEngine(developer: dev)
        engine.setSize(base.width, base.height)
        let bright = engine.brightestPoint(base)
        var radial = Adjustment(kind: .local)
        radial.mask.centerX = bright.x; radial.mask.centerY = bright.y
        radial.local.exposure = 0.4; radial.local.temperature = 25; radial.local.highlights = -20
        var lumLocal = Adjustment(kind: .local)
        lumLocal.mask.shape = .full; lumLocal.mask.lumEnabled = true; lumLocal.local.exposure = 0.7
        var sky = Adjustment(kind: .skyGradient)
        sky.opacity = 0.8
        let vignette = Adjustment(kind: .vignette)
        let balance = Adjustment(kind: .colorBalance)
        var curves = Adjustment(kind: .curves)
        curves.curves.points[0] = [[0, 0.03], [0.5, 0.45], [1, 1]]
        curves.curves.points[1] = [[0, 0], [0.25, 0.22], [0.75, 0.78], [1, 1]]
        curves.curves.points[3] = [[0, 0], [0.25, 0.28], [0.75, 0.72], [1, 1]]
        var levels = Adjustment(kind: .levels)
        levels.levels.inBlack = 10; levels.levels.gamma = 1.1
        var glow = Adjustment(kind: .glow)
        glow.glow.centerX = bright.x; glow.glow.centerY = bright.y
        var dodge = Adjustment(kind: .dodgeBurn)
        engine.paintColor(dodge.id, points: (0..<20).map { CGPoint(x: Double(base.width) * (0.2 + 0.03 * Double($0)), y: Double(base.height) * 0.7) },
                          brush: { var b = Brush(); b.radius = 400; b.opacity = 0.3; return b }(), color: SIMD3(1, 1, 1), erase: false)
        dodge.opacity = 1
        var cases: [(String, [Adjustment])] = [("0-vorher", []), ("radial", [radial]), ("luminanz", [lumLocal]),
            ("himmel", [sky]), ("vignette", [vignette]), ("farbbalance", [balance]), ("kurven", [curves]),
            ("tonwert", [levels]), ("glow", [glow]), ("dodge", [dodge])]
        cases.append(("rezept", [radial, sky, vignette, glow, balance, curves]))
        for (name, adjs) in cases {
            let t0 = Date()
            let out = try engine.apply(base, adjs)
            let ms = Date().timeIntervalSince(t0) * 1000
            try MetalContext.writePNG(ctx.previewImage(out, maxSide: 1600), to: dir.appendingPathComponent(name + ".png"))
            print(String(format: "%-12@ %6.1f ms", name, ms))
        }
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
        try MetalContext.writePNG(ctx.previewImage(blemished, maxSide: 1600), to: dir.appendingPathComponent("fleck.png"))
        try MetalContext.writePNG(ctx.previewImage(healed, maxSide: 1600), to: dir.appendingPathComponent("repariert.png"))
        let m = try engine.apply(base, [radial], view: .maskOnly(radial.id))
        try MetalContext.writePNG(ctx.previewImage(m, maxSide: 800), to: dir.appendingPathComponent("maske-radial.png"))
        let o = try engine.apply(base, [radial, vignette], editing: vignette.id, showShape: true)
        try MetalContext.writePNG(ctx.previewImage(o, maxSide: 1600), to: dir.appendingPathComponent("form-vignette.png"))
        // Zwischenspeicher: nur der oberste Baustein wird neu gerechnet.
        let recipe = [radial, sky, vignette, glow, balance, curves]
        _ = try engine.apply(base, recipe, editing: curves.id)
        let t0 = Date()
        for _ in 0..<10 { _ = try engine.apply(base, recipe, editing: curves.id) }
        print(String(format: "Regler am obersten Baustein (Rezept, %d × %d): %.1f ms", base.width, base.height,
                     Date().timeIntervalSince(t0) * 100))
        print("Hellster Punkt:", bright)
        // Speichern/Laden: Malebene und gemalte Maske überstehen den Weg ins Paket.
        var masked = Adjustment(kind: .local)
        masked.mask.shape = .brush; masked.local.exposure = 1; masked.hasPaintMask = true
        engine.paintMask(masked, points: [CGPoint(x: 300, y: 300)], brush: { var b = Brush(); b.radius = 200; return b }())
        let list = [dodge, masked, blemish, repair]
        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("lp-light-test.landscape")
        try? FileManager.default.removeItem(at: pkg)
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        try engine.save(list, to: pkg)
        let e2 = LightEngine(developer: dev)
        e2.load(list, from: pkg)
        let a1 = ctx.previewImage(try engine.apply(base, list), maxSide: 400)
        let a2 = ctx.previewImage(try e2.apply(base, list), maxSide: 400)
        let d1 = a1.dataProvider!.data! as Data, d2 = a2.dataProvider!.data! as Data
        let maxDiff = zip(d1, d2).map { abs(Int($0) - Int($1)) }.max() ?? -1
        print("Speichern/Laden: max. Abweichung \(maxDiff) (8 Bit, Maske wird 8-bittig gespeichert)")
        try? FileManager.default.removeItem(at: pkg)

    case "scene":
        // Szenenerkennung der Schnellbearbeitung: je Bild Szene und erkannte Begriffe.
        // Mit --out <ordner> zusätzlich Vorher/Nachher wie in der Schnellbearbeitung.
        guard !args.isEmpty else { fail(usage) }
        let dev = Developer()
        let outAt = args.firstIndex(of: "--out")
        let out = outAt.map { url(args[$0 + 1]) }
        for f in outAt.map({ Array(args[..<$0]) }) ?? args {
            let img = try dev.decode(url(f), raw: DevelopSettings().rawParams, maxSide: 720)
            let a = AutoDevelopEngine.analyze(img, info: PhotoInfo.read(url(f)))
            func list(_ l: [String: Float]) -> String {
                l.sorted { $0.value > $1.value }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
            }
            print("\(url(f).lastPathComponent)|\(a.scene.rawValue)|\(list(a.labels))|Motiv: " + (a.subject.map { String(format: "%.1f %% ", $0.area * 100) + list($0.labels) } ?? "–"))
            guard let out else { continue }
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let name = url(f).deletingPathExtension().lastPathComponent
            let preset = BulkPreset.builtIns[0]
            let s = AutoDevelopEngine.developSettings(for: a, preset: preset)
            var layers: [Adjustment] = []
            let look = AutoDevelopEngine.wildlifeLook(for: a, preset: preset)
            AutoDevelopEngine.setWildlife(look, strength: preset.strength, in: &layers)
            let t0 = Date()
            let after = BulkEditor.renderTexture(img, settings: s, layers: layers, mask: a.subject?.mask, dev: dev)
            print(String(format: "  Belichtung %+.2f, Look %@, %.0f ms", s.exposure, look?.name ?? "–", Date().timeIntervalSince(t0) * 1000))
            try MetalContext.writePNG(ctx.previewImage(dev.developSync(img, DevelopSettings()), maxSide: 720), to: out.appendingPathComponent(name + "-0.png"))
            try MetalContext.writePNG(ctx.previewImage(after, maxSide: 720), to: out.appendingPathComponent(name + "-1.png"))
        }

    case "look-test":
        // Alle Looks auf eine Aufnahme: <bild> <ordner> [--max N] [--only id,id]; „0-vorher“ ist die Standardentwicklung.
        guard args.count >= 2 else { fail(usage) }
        let maxSide = args.firstIndex(of: "--max").map { Int(args[$0 + 1])! } ?? 1600
        let only = args.firstIndex(of: "--only").map { Set(args[$0 + 1].split(separator: ",").map(String.init)) }
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: maxSide)
        let base = dev.developSync(img, .standard)
        let engine = LightEngine(developer: dev)
        engine.setSize(base.width, base.height)
        engine.fullScale = 1 / Double(img.scale)
        try MetalContext.writePNG(ctx.previewImage(base, maxSide: maxSide), to: dir.appendingPathComponent("0-vorher.png"))
        if let i = args.firstIndex(of: "--noise") {
            let v = args[i + 1].split(separator: ",").compactMap { Double($0) }
            var l = Adjustment.layer(filled: true, name: "Rauschen")
            l.local.noise = v[0]; l.local.colorNoise = v[1]
            let t0 = Date()
            let out = try engine.apply(base, [l])
            print(String(format: "Entrauschen: %.0f ms", Date().timeIntervalSince(t0) * 1000))
            try MetalContext.writePNG(ctx.previewImage(out, maxSide: maxSide), to: dir.appendingPathComponent("rauschen-\(Int(v[0]))-\(Int(v[1])).png"))
        }
        if args.contains("--subject") {
            var l = Adjustment.layer(filled: true, name: "Motiv")
            l.mask.subjectEnabled = true
            let out = try engine.apply(base, [l], view: .maskOverlay(l.id))
            try MetalContext.writePNG(ctx.previewImage(out, maxSide: maxSide), to: dir.appendingPathComponent("motiv.png"))
            print("Motiv gefunden:", engine.subjectFound == true)
        }
        for look in Look.builtIns where only?.contains(look.id) ?? true {
            var list: [Adjustment] = []
            list.applyLook(look)
            let out = try engine.apply(base, list)
            try MetalContext.writePNG(ctx.previewImage(out, maxSide: maxSide), to: dir.appendingPathComponent(look.id + ".png"))
        }
        print("\(base.width) × \(base.height)")

    case "layers-ps":
        // Ebenen: alle Füllmethoden, neue Einstellungsebenen, Gruppen, Blend If je Kanal, Dichte.
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        let img = try dev.decode(url(args[0]), raw: DevelopSettings.standard.rawParams, maxSide: 1600)
        let base = dev.developSync(img, .standard)
        let engine = LightEngine(developer: dev)
        engine.setSize(base.width, base.height)
        func png(_ t: MTLTexture, _ name: String) throws {
            try MetalContext.writePNG(ctx.previewImage(t, maxSide: 800), to: dir.appendingPathComponent(name + ".png"))
        }
        func bytes(_ t: MTLTexture) -> [UInt8] { [UInt8](ctx.previewImage(t, maxSide: 400).dataProvider!.data! as Data) }
        func diff(_ a: MTLTexture, _ b: MTLTexture) -> Int { zip(bytes(a), bytes(b)).map { abs(Int($0) - Int($1)) }.max() ?? -1 }
        func mean(_ t: MTLTexture) -> Double { let b = bytes(t); return Double(b.reduce(0) { $0 + Int($1) }) / Double(b.count) }
        print(String(format: "Basis %d × %d, Mittel %.1f", base.width, base.height, mean(base)))
        // Füllmethoden mit einer warmen Farbfläche
        for mode in LayerBlend.allCases {
            var f = Adjustment(kind: .solidColor)
            f.blend = mode; f.opacity = 1
            let out = try engine.apply(base, [f])
            try png(out, "blend-" + mode.rawValue)
            print(String(format: "  %-28@ Mittel %.1f", mode.title as NSString, mean(out)))
        }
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
        // Blend If je Kanal und Dichte
        var bi = Adjustment(kind: .local); bi.mask.shape = .full; bi.local.exposure = -1.5
        bi.blendIf.underRGB[2] = [0, 0, 120, 200]   // nur wo wenig Blau ist
        try png(try engine.apply(base, [bi]), "blendif-blau")
        var dn = Adjustment(kind: .local); dn.mask.shape = .radial; dn.local.exposure = 1; dn.mask.density = 50
        try png(try engine.apply(base, [dn], view: .maskOnly(dn.id)), "dichte-50")
        print("  Blend If Blau und Dichte: Bilder geschrieben")
        // Laden alter Projekte: fehlende Felder bekommen Vorgaben
        let old = #"{"kind":"local","name":"Alt","blendIf":{"thisLayer":[0,0,255,255],"underlying":[0,30,255,255]},"mask":{"shape":"radial"}}"#
        let a = try JSONDecoder().decode(Adjustment.self, from: Data(old.utf8))
        print("  altes Format:", a.name, a.blendIf.underRGB[0], a.mask.density, a.parent as Any)

    case "workspace-test":
        // Werkzeug-Katalog und Arbeitsbereich: Standard vollständig, Datei hin und zurück, Aufräumen beim Laden.
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print((ok ? "  ok   " : "  FEHL ") + what); if !ok { failures += 1 } }
        let std = WorkspaceLayout.standard
        let placed = Set(std.stations.values.flatMap { $0.docks.values.flatMap { $0.tabs.flatMap(\.tools) } })
        check(placed == Set(ToolID.allCases).subtracting([.crop]),
              "Standard enthält jedes Werkzeug außer Zuschnitt, der in der Werkzeugleiste steht (\(placed.count) von \(ToolID.allCases.count))")
        check(std.validated() == std, "Standard passt zu den Stationen des Katalogs")
        let devRight = std[.develop][.right]?.tools ?? []
        check(devRight.first == .layers && devRight.last == .frameAdjust && devRight.count == 13, "Entwickeln rechts: Ebenen oben, Aufnahme unten")
        check(std[.light][.left] == nil && std[.light][.right]?.tools == Array(devRight.dropLast()), "Licht & Farbe: gleiche Werkzeuge ohne Aufnahme")
        let data = try std.encoded()
        check(try WorkspaceLayout.decode(data) == std, "Datei hin und zurück (\(data.count) Bytes)")
        let json = #"{"name":"Test","stations":{"light":{"docks":{"right":{"width":{"min":1,"ideal":2,"max":3},"tabs":[{"title":"A","icon":"x","tools":["exposure","zukunft","filmstrip","exposure","curve"]},{"title":"leer","icon":"y","tools":["exportFile"]}]}}}}}"#
        let w = try WorkspaceLayout.decode(Data(json.utf8))
        check(w[.light][.right]?.tabs.map(\.tools) == [[.exposure, .curve]], "Aufräumen: unbekannt, falsche Station, doppelt und leerer Reiter fallen weg")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lp-workspace-test/Workspace.json")
        try? FileManager.default.removeItem(at: tmp)
        check(WorkspaceLayout.load(from: tmp) == std, "ohne Datei: Standard")
        try w.save(to: tmp)
        check(WorkspaceLayout.load(from: tmp) == w, "gespeichert und geladen")
        try Data("kaputt".utf8).write(to: tmp)
        check(WorkspaceLayout.load(from: tmp) == std, "unlesbare Datei: Standard")
        let bg = ToolContext(onLayer: false, specialLayer: false), layer = ToolContext(onLayer: true, specialLayer: false),
            special = ToolContext(onLayer: true, specialLayer: true)
        func states(_ t: ToolID) -> [ToolState] { [bg, layer, special].map { t.definition.state($0) } }
        check(states(.exposure) == [.enabled, .enabled, .disabled], "Belichtung: gesperrt auf Spezialebene")
        check(states(.sharpen) == [.enabled, .enabled, .disabled] && states(.optics) == states(.sharpen), "Schärfen und Rauschen: auch auf Ebenen")
        check(states(.frameAdjust) == [.enabled, .hidden, .hidden], "Aufnahme: nur auf dem Hintergrund sichtbar")
        check(states(.specialLayer) == [.hidden, .hidden, .enabled], "Spezialebene: nur bei Spezialebene sichtbar")
        check(ToolContext(onLayer: false, specialLayer: true) == bg, "Hintergrund ist nie Spezialebene")
        let single = ToolContext(onLayer: false, specialLayer: false, series: false)
        check(ToolID.filmstrip.definition.state(single) == .hidden && ToolID.filmstrip.definition.state(bg) == .enabled,
              "Serie: beim Einzelbild ausgeblendet")
        check(ToolID.photoInfo.definition.state(single) == .enabled, "Aufnahmedaten: auch beim Einzelbild")
        // Anordnen (Schritt 7): Ausblenden, Einblenden, Verschieben, Reiter, Arbeitsbereiche.
        var l = std[.light]
        let edit = l[.right]!.tools
        l.hide(.curve)
        check(!l.contains(.curve) && l[.right]!.tools.count == edit.count - 1, "Kurve ausgeblendet")
        l.show(.curve, like: std[.light])
        check(l == std[.light], "Kurve wieder an alter Stelle (nach Farbbalance)")
        l.move(from: ToolPlace(.right, tab: 0, index: 4), to: .right, tab: 0, at: 0)
        check(l[.right]!.tools.prefix(2) == [.exposure, .layers], "Belichtung nach oben gezogen")
        l.move(from: ToolPlace(.right, tab: 0, index: 0), to: .right, tab: 0, at: 5)
        check(l == std[.light], "und zurück (Index zählt vor dem Herausnehmen)")
        l.move(from: ToolPlace(.right, tab: 0, index: 0), to: .left, tab: 0, at: 0)
        check(l[.left]?.tools == [.layers] && l[.left]?.tabs[0].title == "Ebenen & Masken" && l[.right]!.tools.first == .specialLayer,
              "Ebenen nach links: neue Spalte mit Reiter")
        l.move(from: ToolPlace(.left, tab: 0, index: 0), to: .right, tab: 0, at: 0)
        check(l[.left] == nil && l == std[.light], "Ebenen zurück: leere Spalte verschwindet")
        l.move(from: ToolPlace(.right, tab: 0, index: 11), to: .right, tab: 1, at: 0)
        check(l[.right]!.tabs.map(\.title) == ["Bearbeiten", "Optik und Rauschen"] && l[.right]!.selected == 1,
              "Optik in neuen Reiter, der gezeigt wird")
        l.insert(.layers, dock: .right, tab: 1, at: 0)
        check(l[.right]!.tools == [.layers, .optics] && l.places(of: .layers).count == 2, "Ebenen auch im zweiten Reiter")
        l.moveTab(1, in: .right, to: 0)
        check(l[.right]!.tabs[0].title == "Optik und Rauschen" && l[.right]!.selected == 0, "Reiter verschoben, Auswahl folgt")
        l.renameTab(0, in: .right, to: "  Details ")
        check(l[.right]!.tabs[0].title == "Details", "Reiter umbenannt")
        l.move(from: ToolPlace(.right, tab: 0, index: 1), to: .right, tab: 1, at: 12)
        check(l[.right]!.tabs.count == 2 && l[.right]!.tools.last == .optics, "Optik zurück; Reiter bleibt (Ebenen noch drin)")
        l.removeTab(0, in: .right)
        check(l[.right]!.tabs.count == 1 && l[.right]!.selected == 0 && l.places(of: .layers).count == 1 && l[.right]!.tools == edit,
              "Reiter geschlossen")
        l.setWidth(1000, of: .right)
        check(l[.right]!.width.ideal == 420, "Breite begrenzt")
        // Eigene Reiter: bleiben leer stehen, werden gesichert und lassen sich füllen und ordnen.
        var own = std[.light]
        own.addTab("Vögel", icon: "bird", in: .right)
        check(own[.right]!.tabs.count == 2 && own[.right]!.current == 1 && own[.right]!.tools.isEmpty, "Neuer Reiter: leer und gezeigt")
        var ownSpace = std
        ownSpace.stations[.light] = own
        check(try WorkspaceLayout.decode(ownSpace.encoded()) == ownSpace, "Neuer leerer Reiter übersteht Sichern und Laden")
        own.setTool(.exposure, on: true, tab: 1, in: .right)
        own.setTool(.sharpen, on: true, tab: 1, in: .right)
        own.setTool(.sharpen, on: true, tab: 1, in: .right)
        check(own[.right]!.tools == [.exposure, .sharpen] && own[.right]!.tabs[0].tools == edit, "Werkzeuge im eigenen Reiter, der andere bleibt")
        own.insert(.exposure, dock: .right, tab: 1, at: 2)
        check(own[.right]!.tools == [.sharpen, .exposure], "im Reiter geordnet")
        own.setTool(.exposure, on: false, tab: 1, in: .right)
        own.setTool(.sharpen, on: false, tab: 1, in: .right)
        check(own[.right]!.tabs.count == 2 && own[.right]!.tools.isEmpty && own.contains(.exposure), "Reiter geleert: bleibt stehen")
        own.removeTab(1, in: .right)
        check(own[.right]!.tabs == std[.light][.right]!.tabs, "eigener Reiter geschlossen")
        var fresh = StationLayout([:])
        fresh.addTab("  ", in: .left)
        check(fresh[.left]?.tabs.map(\.title) == ["Neuer Reiter"], "Neuer Reiter legt die fehlende Spalte an")
        var ws = WorkspaceLayout.standard
        var lt = ws[.light]
        lt.hide(.levels)
        lt.move(from: ToolPlace(.right, tab: 0, index: 0), to: .left, tab: 0, at: 0)
        ws.stations[.light] = lt
        ws.applyToAllStations(from: .light)
        check(ws[.develop][.left]?.tools == [.filmstrip, .photoInfo, .layers] && !ws[.develop].contains(.levels)
              && ws[.develop][.right]!.tools.last == .frameAdjust && ws[.combine] == std[.combine],
              "Auf alle Stationen: Entwickeln behält Serie und Aufnahme, Kombinieren bleibt")
        var tb = WorkspaceLayout.standard
        tb.stations[.light]?.toggleToolbarItem(.radial, station: .light)
        let lightBar = tb[.light].toolbar
        tb.applyToAllStations(from: .develop)
        check(lightBar != nil && tb[.light].toolbar == lightBar, "Auf alle Stationen: angepasste Werkzeugleiste bleibt")
        check(WorkspaceLayout.canApplyToOthers(from: .develop) && WorkspaceLayout.canApplyToOthers(from: .light)
              && !WorkspaceLayout.canApplyToOthers(from: .combine) && !WorkspaceLayout.canApplyToOthers(from: .export),
              "Auf alle Stationen: nur aus Entwickeln und Licht & Farbe")
        check(WorkspaceLayout.builtIn.allSatisfy { $0.validated() == $0 }, "mitgelieferte Arbeitsbereiche passen zum Katalog")
        check(WorkspaceLayout.builtIn.allSatisfy { b in Set(b[.light].docks.values.flatMap { $0.tabs.flatMap(\.tools) })
            == Set(edit) }, "jeder mitgelieferte zeigt in Licht & Farbe alle Werkzeuge")
        var lib = WorkspaceLibrary()
        check(lib.all.map(\.name) == ["Standard", "Laptop", "Großer Bildschirm"] && !lib.isModified, "Bibliothek: drei mitgelieferte")
        lib.current.stations[.light]?.hide(.optics)
        check(lib.isModified, "geändert")
        lib.current.stations[.light]?.select(tab: 0, in: .right)
        lib.save(as: "Mein")
        check(lib.current.name == "Mein" && lib.saved.count == 1 && !lib.isModified, "gesichert als „Mein“")
        lib.choose("Laptop")
        check(lib.current == .laptop, "Laptop gewählt")
        lib.current.stations[.light]?.select(tab: 2, in: .right)
        check(!lib.isModified, "Reiterwahl ist keine Änderung")
        lib.current.stations[.light]?.hide(.sharpen)
        lib.revert()
        check(lib.current == .laptop, "zurückgesetzt")
        lib.choose("Mein")
        lib.rename("Mein", to: "Abends")
        check(lib.current.name == "Abends" && lib.isSaved("Abends") && !lib[.light].contains(.optics), "umbenannt")
        lib.delete("Abends")
        check(lib.saved.isEmpty && lib.current.name == "Standard", "gelöscht")
        lib.save(as: "Standard")
        check(lib.all.count == 3 && lib.isSaved("Standard"), "eigener „Standard“ verdeckt den mitgelieferten")
        let old = try WorkspaceLibrary.decode(data)
        check(old.current == std && old.saved.isEmpty, "ältere Datei (ein Arbeitsbereich) wird gelesen")
        let libData = try lib.encoded()
        check(try WorkspaceLibrary.decode(libData) == lib, "Bibliothek hin und zurück")
        try lib.save(to: tmp)
        check(WorkspaceLibrary.load(from: tmp) == lib, "Bibliothek gespeichert und geladen")
        // Werkzeugleiste: Standard je Station, ein-/ausblenden, verschieben, Datei, Änderung am Arbeitsbereich.
        var tl = std[.develop]
        check(tl.toolbar == nil && tl.toolbarItems(.develop).contains(.fullResolution)
              && !std[.light].toolbarItems(.light).contains(.fullResolution), "Werkzeugleiste: Standard je Station")
        tl.toggleToolbarItem(.repair, station: .develop)
        check(!tl.toolbarItems(.develop).contains(.repair) && tl.toolbar != nil, "Reparieren ausgeblendet")
        tl.toggleToolbarItem(.repair, station: .develop)
        check(tl.toolbar == nil, "wieder eingeblendet an alter Stelle = Standard")
        tl.moveToolbarItem(.crop, by: -10, station: .develop)
        check(tl.toolbarItems(.develop).first == .crop, "Zuschnitt ganz nach links")
        tl.moveToolbarItem(.crop, by: 10, station: .develop)
        check(tl.toolbar == nil, "und zurück")
        tl.setToolbar([.crop, .undo, .crop, .fullResolution], station: .light)
        check(tl.toolbar == [.crop, .undo], "nur Passendes, nichts doppelt")
        let tj = #"{"name":"T","stations":{"light":{"docks":{},"toolbar":["crop","zukunft","fullResolution","undo"]}}}"#
        check(try WorkspaceLayout.decode(Data(tj.utf8))[.light].toolbar == [.crop, .undo], "Datei: unbekannt und unpassend fallen weg")
        // Kombinieren und Export: eigene Einträge; Zusätzliche sind wählbar, stehen aber nicht im Standard.
        check(std[.combine].toolbarItems(.combine) == [.hand, .brush, .moveLayer, .maskColor, .momentBrush, .brushSettings,
                                                       .align, .undo, .redo, .build], "Kombinieren: Leiste wie bisher")
        check(std[.export].toolbarItems(.export) == [.crop, .clipping], "Export: Leiste wie bisher")
        var tc = std[.combine]
        tc.toggleToolbarItem(.difference, station: .combine)
        check(tc.toolbarItems(.combine).firstIndex(of: .difference) == 7, "Differenz steht zwischen Ausrichten und Rückgängig")
        tc.toggleToolbarItem(.difference, station: .combine)
        check(tc.toolbar == nil, "wieder ausgeblendet = Standard")
        tc.setToolbar([.build, .crop, .hand], station: .combine)
        check(tc.toolbar == [.build, .hand], "Zuschnitt passt nicht in Kombinieren")
        var te = std[.export]
        te.toggleToolbarItem(.undo, station: .export)
        check(te.toolbar == [.crop, .clipping, .undo], "Export: Rückgängig dazu")
        var twl = std; twl.stations[.combine] = tc; twl.stations[.export] = te
        check(try WorkspaceLayout.decode(JSONEncoder().encode(twl)) == twl, "Leisten hin und zurück")
        var tlib = WorkspaceLibrary()
        tlib.current.stations[.light]?.toggleToolbarItem(.before, station: .light)
        check(tlib.isModified, "geänderte Werkzeugleiste ändert den Arbeitsbereich")
        // Einheitlich: Werkzeuge rechts in allen Stationen, gespiegelt links.
        check(StationID.allCases.filter { $0 != .library }.allSatisfy { !std[$0].toolsOnLeft && std[$0][.right] != nil },
              "Standard: Werkzeuge in allen Stationen rechts")
        let mir = std.mirrored()
        check(mir[.develop].toolsOnLeft && mir[.combine].toolsOnLeft && mir[.export].toolsOnLeft
              && mir[.develop][.right]?.tools == [.filmstrip, .photoInfo] && mir.mirrored() == std,
              "gespiegelt: Werkzeuge links, Serie rechts, zweimal = Standard")
        check(WorkspaceLayout.laptop[.combine] == std[.combine] && WorkspaceLayout.largeScreen[.export] == std[.export],
              "Kombinieren und Export gleich in allen mitgelieferten Arbeitsbereichen")
        // Zuschnitt ohne Engine (Einzelbild): Rand, Drehen, Einpassen.
        var c = CropRect(x: 0, y: 0, width: 1, height: 1)
        check(c.liesInside(width: 6000, height: 4000), "ganzes Bild liegt im Bild")
        c.angle = 3
        check(!c.liesInside(width: 6000, height: 4000), "gedreht nicht mehr")
        let f = c.fitted(width: 6000, height: 4000, grow: true)
        check(f.liesInside(width: 6000, height: 4000) && f.width > 0.85 && f.width < 0.95 && abs(f.centerX - 0.5) < 1e-9,
              String(format: "eingepasst um die Mitte (%.3f)", f.width))
        let sq = CropRect.centered(aspect: 1, baseAspect: 1.5)
        check(abs(sq.width * 6000 - sq.height * 4000) < 1e-6 && sq.height == 1, "1 : 1 mittig")
        print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
        if failures > 0 { exit(1) }

    case "editor-test":
        // LandscapeEditor ohne Oberfläche: Variante öffnen, Ebenen-Befehle, Rückgängig, Speichern.
        guard args.count >= 1 else { fail(usage) }
        let src = url(args[0])
        let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("lp-editor-test.landscape")
        try? FileManager.default.removeItem(at: pkg)
        try FileManager.default.copyItem(at: src, to: pkg)
        try MainActor.assumeIsolated {
            let doc = Document()
            var errors: [String] = []
            doc.report = { errors.append($0) }
            doc.open(try Project.load(from: pkg), at: pkg)
            doc.light.setSize(400, 300)   // sonst setzt das erst das Rendern
            let ed = LayerEditor(doc)
            var selections = 0
            ed.onSelect = { _ in selections += 1 }
            @MainActor func names() -> String { ed.layers.displayOrder.map { String(repeating: "·", count: ed.layers.depth(of: $0.id)) + $0.name }.joined(separator: ", ") }
            func check(_ ok: Bool, _ what: String) { print((ok ? "  ok   " : "  FEHL ") + what); if !ok { failures += 1 } }
            var failures = 0
            // Maskenanzeige: M hält, die Automatik nicht.
            var mv = MaskVisibility()
            mv.toggle(); mv.controlUsed()
            check(mv.display == .overlay && mv.shown == .image, "M: Maske tritt beim Bedienen der Regler zurück")
            mv.controlReleased()
            check(mv.shown == .overlay, "M: und kommt nach dem Loslassen wieder")
            mv.controlUsed(); mv.edited()
            check(mv.shown == .overlay, "Maske: beim Ändern der Maske sofort wieder da")
            mv.controlUsed(); mv.toggle(); mv.controlReleased()
            check(mv.shown == .image, "M: ausgeschaltet kommt sie nicht wieder")
            mv.toggle()
            mv.selected(layer: false)
            check(mv.display == .image, "M: Hintergrund ohne Maske")
            mv.selected(layer: true)
            check(mv.display == .overlay, "M: nächste Ebene, Maske wieder da")
            mv.toggle()
            check(mv.display == .image && mv.held == nil, "M: nochmal = aus")
            mv.edited()
            check(mv.display == .overlay, "Maske: Malen blendet sie ein")
            mv.controlUsed()
            check(mv.display == .image, "Maske: Regler blendet sie wieder aus")
            mv.toggleBlackWhite(); mv.edited(); mv.controlUsed()
            mv.controlReleased()
            check(mv.shown == .mask, "⌥M: schwarz-weiß kommt wieder")
            mv.toggle()
            check(mv.display == .image, "M: schaltet auch schwarz-weiß aus")
            mv.setAuto(.off, layer: true); mv.edited()
            check(mv.display == .image, "Maske: bei „Nie“ zeigt Malen nichts")
            mv.toggle(); mv.setAuto(.whileMasking, layer: true); mv.controlUsed()
            check(mv.display == .overlay, "M: von Hand eingeschaltet überlebt die Umstellung")
            check(CommandID.matching("m", []) == [.toggleMask] && CommandID.matching("m", .option) == [.toggleMaskBlackWhite], "Tasten M und ⌥M")
            let n0 = ed.layers.count
            print("Start:", names())
            ed.addLayer(filled: true)
            let first = ed.selected
            check(ed.layers.count == n0 + 1 && ed.current?.name.hasPrefix("Ebene") == true, "Ebene hinzugefügt und gewählt")
            ed.addSpecial(.gradientMap)
            ed.groupSelected()
            let g = ed.selected!
            check(ed.current?.kind == .group, "Gruppe angelegt und gewählt")
            ed.addLayer(filled: true)
            check(ed.layers.parentOf(ed.current!) == g, "neue Ebene landet in der gewählten Gruppe")
            print("Mit Gruppe:", names())
            ed.selected = g
            ed.duplicate(invert: false)
            check(ed.layers.count == n0 + 7, "Gruppe samt Inhalt dupliziert (\(ed.layers.count) Ebenen)")
            ed.delete()
            check(ed.layers.count == n0 + 4, "Kopie samt Inhalt gelöscht")
            ed.selected = first
            ed.move(by: 1)
            ed.selected = g
            ed.ungroupSelected()
            check(!ed.layers.contains { $0.id == g } && ed.layers.count == n0 + 3, "Gruppe aufgelöst")
            print("Aufgelöst:", names())
            // Rückgängig bis zum Anfang und wieder vor
            var steps = 0
            while doc.canUndo { doc.undo(); steps += 1 }
            check(ed.layers.count == n0, "\(steps) × Rückgängig → Ausgangszustand")
            for _ in 0..<steps { doc.redo() }
            check(ed.layers.count == n0 + 3 && !doc.canRedo, "\(steps) × Wiederholen → Endzustand")
            // Gemalte Maske mit Rückgängig
            ed.selected = first
            ed.fillPaintMask(white: false)
            check(doc.light.paintMasks[first!] != nil && doc.lightRevision == 1, "gemalte Maske angelegt")
            // Speichern und neu laden
            check(doc.isDirty, "ungesichert nach Änderungen")
            check(doc.saveNow() && !doc.isDirty, "gespeichert")
            let reloaded = try Project.load(from: pkg)
            check(reloaded.adjustments == doc.project!.adjustments, "neu geladen = gespeichert")
            let doc2 = Document()
            doc2.open(reloaded, at: pkg)
            check(doc2.light.paintMasks[first!] != nil, "gemalte Maske mitgespeichert")
            // Schließen und wieder öffnen: Verlauf bleibt
            doc.close()
            check(!doc.isOpen && !doc.canUndo, "geschlossen")
            doc.open(reloaded, at: pkg)
            check(doc.canUndo, "Verlauf nach Wiederöffnen noch da")
            // Parameter-Katalog: jeder Regler auf jedem Ziel setzen, lesen, begrenzen, zurücksetzen
            var all: [ParamID] = [.temperature, .tint] + ParamID.exposureGroup + ParamID.presenceGroup + ParamID.levelsGroup
                + ParamID.sharpenGroup + [.vignette, .noiseReduction, .colorNoise]
            for r in 0..<3 { all += ParamID.balanceGroup(r); all += ParamID.hslGroup(r) }
            let layerID = ed.layers.first { $0.kind == .local }!.id
            let frameID = doc.project!.frames[0].id
            var bad: [String] = []
            for t in [ParamTarget.background, .layer(layerID), .frame(frameID)] {
                let ids = t == .frame(frameID) ? ParamID.frameGroup : all.filter { t == .background ? $0.onBackground : $0.onLayers }
                for p in ids {
                    let d = p.descriptor(on: t)
                    let mid = d.range.lowerBound + (d.range.upperBound - d.range.lowerBound) * 0.37
                    ed.set(p, mid, on: t)
                    if abs((ed.value(p, on: t) ?? .nan) - mid) > 1e-9 { bad.append("\(d.title) setzen \(t)") }
                    ed.set(p, d.range.upperBound + 1000, on: t)
                    if ed.value(p, on: t) != d.range.upperBound { bad.append("\(d.title) begrenzen \(t)") }
                    ed.clear(p, on: t)
                    let back = ed.value(p, on: t)
                    let optional = t == .background && [ParamID.temperature, .tint, .noiseReduction].contains(p)
                    if optional ? back != nil : back != d.defaultValue { bad.append("\(d.title) zurücksetzen \(t)") }
                }
            }
            check(bad.isEmpty, "\(all.count) Regler auf Hintergrund, Ebene und Aufnahme \(bad)")
            check(ed.value(.vignette, on: .layer(layerID)) == nil && ed.value(.sharpenAmount, on: .layer(layerID)) == 0,
                  "Vignette nur auf dem Hintergrund, Schärfen auch auf Ebenen")
            doc.checkpoint()
            ed.selected = layerID
            ed.set(.exposure, 1.5)
            check(doc.project!.adjustments.first { $0.id == layerID }!.local.exposure == 1.5, "Regler wirkt auf die gewählte Ebene")
            ed.selected = nil
            ed.set(.exposure, -0.5)
            check(doc.project!.develop.exposure == -0.5, "ohne Auswahl auf die Entwicklung")
            ed.set(.balance(range: 2, channel: 0), 20)
            check(doc.project!.backgroundLook.colorBalance.highlights[0] == 20, "Farbbalance ohne Auswahl auf den Hintergrund-Look")
            ed.reset(ParamID.exposureGroup)
            doc.undo()
            check(doc.project!.develop.exposure == -0.5, "Zurücksetzen der Gruppe ist ein Rückgängig-Schritt")
            // Befehlskatalog
            check(CommandID.matching("g", .command) == [.groupLayer] && CommandID.matching("G", [.command, .shift]) == [.ungroupLayer],
                  "⌘G / ⇧⌘G")
            check(CommandID.matching("q", []) == [.toolRepair, .toggleSource], "Q: Reparieren bzw. Aufnahme allein")
            check(CommandID.matching("t", []) == [.toolRadial] && CommandID.matching("f", []) == [.toolRadial], "T und F = Radial")
            let keys = CommandID.allCases.flatMap { c in c.shortcuts.map { ($0, c) } }
            let clash = Dictionary(grouping: keys, by: \.0).filter { $0.value.count > 1 }.map { $0.key.display + ": " + $0.value.map(\.1.rawValue).joined(separator: "/") }
            check(clash.sorted() == ["Q: toolRepair/toggleSource"], "keine weiteren doppelten Kürzel \(clash)")
            check(CommandID.groupLayer.tooltip == "In neue Gruppe (⌘G)", "Tooltip mit Kürzel")
            ed.selected = nil
            check(!ed.canPerform(.groupLayer) && !ed.canPerform(.deleteLayer) && ed.canPerform(.newGroup), "ohne Auswahl: nur Neues")
            ed.selected = layerID
            let before = ed.layers.count
            check(ed.perform(.groupLayer) && ed.current?.kind == .group, "Befehl gruppiert")
            check(ed.canPerform(.ungroupLayer) && ed.title(.ungroupLayer) == "Gruppe auflösen", "Gruppe auflösbar")
            check(ed.title(.deleteLayer) == "Gruppe mit Inhalt löschen", "Löschen-Titel einer Gruppe")
            ed.perform(.undo)
            check(ed.layers.count == before, "Befehl Rückgängig")
            check(!ed.perform(.toolBrush), "Werkzeugbefehle gehören der Oberfläche")
            // Interaktionen im Bild (CanvasEditor) mit simulierten Zeigerereignissen, Bild 400 × 300
            let cv = CanvasEditor(ed)
            doc.light.setSize(400, 300)   // das Dokument wurde neu geöffnet: frische Engine
            var renders = 0, maskShown = 0
            cv.imageSize = { (400, 300) }
            cv.requestRender = { renders += 1 }
            cv.onMaskEdited = { maskShown += 1 }
            let grey = MetalContext.shared.makeTexture(8, 8)
            cv.belowImage = { grey }
            @MainActor func drag(_ from: CGPoint, _ to: CGPoint, _ mods: KeyShortcut.Modifiers = []) {
                cv.stroke(PointerEvent(.began, from, modifiers: mods))
                cv.stroke(PointerEvent(.moved, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), modifiers: mods))
                cv.stroke(PointerEvent(.ended, to, modifiers: mods))
            }
            ed.selected = nil
            let count0 = ed.layers.count
            cv.tool = .radial
            drag(CGPoint(x: 200, y: 150), CGPoint(x: 300, y: 200))
            let r = ed.current!.mask
            check(ed.layers.count == count0 + 1 && r.shape == .radial && abs(r.centerX - 0.5) < 1e-9
                  && abs(r.radiusX - 0.25) < 1e-9 && abs(r.radiusY - 0.125) < 1e-9, "Radial auf dem Hintergrund aufgezogen = neue Ebene")
            check(renders >= 2 && maskShown >= 1 && cv.live == nil, "live gerendert, Maske gezeigt, danach gespeichert")
            cv.grabbed = .rotate
            drag(CGPoint(x: 200, y: 100), CGPoint(x: 260, y: 150), .shift)   // von oben nach rechts ≈ +90°
            check(ed.current!.mask.angle == 90, "Drehen am Anfasser mit ⇧ rastet auf \(ed.current!.mask.angle)°")
            let f0 = ed.current!.mask.feather
            cv.grabbed = .feather
            drag(CGPoint(x: 200, y: 140), CGPoint(x: 200, y: 110))
            check(ed.current!.mask.feather < f0, "Übergang nach außen gezogen: weiche Kante \(f0) → \(ed.current!.mask.feather)")
            ed.selected = nil
            cv.stroke(PointerEvent(.began, CGPoint(x: 50, y: 50))); cv.stroke(PointerEvent(.ended, CGPoint(x: 51, y: 50)))
            check(ed.layers.count == count0 + 1 && ed.selected == nil, "Klick ohne Ziehen legt keine Ebene an")
            cv.tool = .brush
            let rev = doc.lightRevision
            drag(CGPoint(x: 100, y: 100), CGPoint(x: 150, y: 120))
            check(ed.current?.hasPaintMask == true && doc.lightRevision > rev, "Pinsel auf dem Hintergrund malt in neue Ebene")
            cv.addSpecial(.repair)
            check(cv.tool == .repair && ed.current?.kind == .repair, "Reparaturebene wählt das Reparatur-Werkzeug")
            cv.stroke(PointerEvent(.began, CGPoint(x: 80, y: 60), modifiers: .option))
            cv.stroke(PointerEvent(.ended, CGPoint(x: 80, y: 60), modifiers: .option))
            check(cv.sourcePoint == CGPoint(x: 0.2, y: 0.2), "⌥-Klick setzt die Reparaturquelle")
            drag(CGPoint(x: 300, y: 200), CGPoint(x: 320, y: 210))
            check(ed.current?.repairs.count == 1, "Reparaturstrich gespeichert")
            ed.selected = layerID
            cv.tool = .pipette
            cv.stroke(PointerEvent(.began, CGPoint(x: 3, y: 3))); cv.stroke(PointerEvent(.ended, CGPoint(x: 3, y: 3)))
            check(ed.current?.mask.hueEnabled == false && !cv.message.isEmpty, "Pipette auf Grau: Hinweis statt Farbbereich")
            let blue = MetalContext.shared.makeTexture(8, 8, .rgba16Float, storage: .shared)
            let px = [SIMD4<Float16>](repeating: [0.1, 0.2, 0.8, 1], count: 64)
            px.withUnsafeBytes { blue.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 64) }
            cv.belowImage = { blue }
            cv.stroke(PointerEvent(.began, CGPoint(x: 3, y: 3))); cv.stroke(PointerEvent(.ended, CGPoint(x: 3, y: 3)))
            check(ed.current?.mask.hueEnabled == true && abs((ed.current?.mask.hue ?? 0) - 230) < 15, "Pipette setzt den Farbbereich")
            cv.belowImage = { grey }
            check(cv.perform(.swapColor) && cv.tool == .erase, "X tauscht Malen/Radieren")
            // Rendern im Hintergrund: Anforderungen alle 2 ms bündeln, währenddessen im Hauptthread malen.
            let light = doc.light, below = MetalContext.shared.makeTexture(400, 300)
            var finished = 0, rendered = 0
            let sched = RenderScheduler("Test") {
                let adjs = doc.project!.lightStack
                return {
                    let out = try? light.apply(below, adjs)
                    return { finished += 1; if out != nil { rendered += 1 } }
                }
            }
            ed.selected = first
            cv.tool = .brush
            cv.stroke(PointerEvent(.began, CGPoint(x: 10, y: 10)))
            let t0 = Date()
            var k = 0
            while Date().timeIntervalSince(t0) < 0.5 {
                sched.request()
                k += 1
                cv.stroke(PointerEvent(.moved, CGPoint(x: 10 + Double(k % 300), y: 10 + Double(k % 200))))
                RunLoop.main.run(until: Date() + 0.002)
            }
            cv.stroke(PointerEvent(.ended, CGPoint(x: 10, y: 10)))
            sched.waitUntilIdle()
            while finished < sched.runs, Date().timeIntervalSince(t0) < 5 { RunLoop.main.run(until: Date() + 0.01) }
            check(sched.runs > 0 && sched.runs < sched.requests && finished == sched.runs && rendered == finished,
                  "Hintergrund-Rendern: \(sched.requests) Anforderungen → \(sched.runs) Durchläufe, alle abgeschlossen")
            check(errors.isEmpty, "keine Fehlermeldungen \(errors)")
            check(selections > 0, "Auswahl-Hook lief \(selections) ×")
            print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
            try? FileManager.default.removeItem(at: pkg)
            if failures > 0 { exit(1) }
        }

    case "clipboard-test":
        // Anpassungen von Bild 1 auf Bild 2 übertragen: einmal in die offene Variante, einmal ins gespeicherte Paket.
        guard args.count >= 2, let i1 = PhotoInfo.read(url(args[0])), let i2 = PhotoInfo.read(url(args[1])) else { fail(usage) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-clipboard-test")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func single(_ i: PhotoInfo) -> Project {
            var p = Project(series: Series(photos: [i], kind: .single, roles: [.base]))
            p.workflow = .single
            p.ensureSingleLayer()
            return p
        }
        try MainActor.assumeIsolated {
            var failures = 0
            func check(_ ok: Bool, _ what: String) { print((ok ? "  ok   " : "  FEHL ") + what); if !ok { failures += 1 } }
            // Quelle: Weißabgleich, Belichtung, Kurve, Zuschnitt, gemalte Ebene in einer Gruppe, Reparatur.
            let srcURL = dir.appendingPathComponent("Quelle.landscape")
            var src = single(i1)
            try src.save(to: srcURL)
            let sdoc = Document()
            sdoc.open(src, at: srcURL)
            sdoc.light.setSize(300, 200)
            sdoc.project!.develop.temperature = 6200
            sdoc.project!.develop.exposure = 0.7
            sdoc.project!.backgroundLook.curves.points[0] = [[0, 0], [0.5, 0.6], [1, 1]]
            sdoc.project!.crop = { var c = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8); c.angle = 2; return c }()
            let ed = LayerEditor(sdoc)
            ed.scope = sdoc.project!.mainScope
            ed.addLayer(filled: false)
            let painted = ed.selected!
            sdoc.project![edits: ed.scope][ed.layers.firstIndex { $0.id == painted }!].hasPaintMask = true
            ed.fillPaintMask(white: true)
            ed.groupSelected()
            ed.selected = nil
            ed.addSpecial(.repair)
            src = sdoc.project!
            let clip0 = AdjustmentClipboard(project: src, light: sdoc.light)
            check(clip0.changed == [.whiteBalance, .exposure, .curve, .crop], "geändert erkannt: \(clip0.changed.map(\.rawValue).sorted())")
            check(clip0.parts == [.whiteBalance, .exposure, .curve], "Auto-Auswahl ohne Zuschnitt")
            check(clip0.topLevelLayers.count == 2 && clip0.layerIDs.count == 1, "Auto-Auswahl: Gruppe ja, Reparatur nein")
            var clip = clip0
            clip.parts.insert(.crop)

            // Ziel 1: offen (mit Rückgängig)
            let dstURL = dir.appendingPathComponent("Ziel.landscape")
            var dst = single(i2)
            dst.develop.dehaze = 33
            try dst.save(to: dstURL)
            let ddoc = Document()
            ddoc.open(dst, at: dstURL)
            ddoc.light.setSize(300, 200)
            ddoc.apply(clip)
            let p = ddoc.project!
            let added = p[edits: p.mainScope]
            check(p.develop.temperature == 6200 && p.develop.exposure == 0.7, "Weißabgleich und Belichtung übertragen")
            check(p.develop.dehaze == 33, "Präsenz des Ziels bleibt (nicht angehakt)")
            check(p.backgroundLook.curves == src.backgroundLook.curves && p.crop == src.crop, "Kurve und Zuschnitt übertragen")
            check(added.count == 2 && added.contains { $0.kind == .group } && !added.contains { $0.kind == .repair },
                  "Gruppe samt Ebene übertragen, Reparatur nicht (\(added.map(\.name)))")
            let g = added.first { $0.kind == .group }!
            let child = added.first { $0.kind != .group }!
            check(child.parent == g.id && child.id != painted, "neue IDs, Gruppe richtig verknüpft")
            check(ddoc.light.snapshot(child.id).mask != nil, "gemalte Maske mitgenommen")
            ddoc.undo()
            check(ddoc.project! == dst, "⌘Z nimmt alles zurück")
            ddoc.redo()
            check(ddoc.saveNow(), "gespeichert")
            check(FileManager.default.fileExists(atPath: dstURL.appendingPathComponent("light/\(child.id.uuidString).mask").path),
                  "Maskendatei im Paket")

            // Ziel 2: nur als Paket (nicht geöffnet)
            let pkgURL = dir.appendingPathComponent("Paket.landscape")
            try single(i2).save(to: pkgURL)
            try clip.apply(toPackage: pkgURL)
            let q = try Project.load(from: pkgURL)
            let qa = q[edits: q.mainScope]
            check(q.develop.exposure == 0.7 && qa.count == 2, "Paket: Einstellungen und Ebenen geschrieben")
            if let c = qa.first(where: { $0.kind != .group }) {
                check(FileManager.default.fileExists(atPath: pkgURL.appendingPathComponent("light/\(c.id.uuidString).mask").path),
                      "Paket: Maskendatei geschrieben")
            }
            // Zweimal anwenden: Ebenen kommen erneut dazu, eigene Maskentexturen.
            ddoc.apply(clip)
            let twice = ddoc.project![edits: ddoc.project!.mainScope].filter { $0.kind != .group }
            check(twice.count == 2 && ddoc.light.snapshot(twice[0].id).mask !== ddoc.light.snapshot(twice[1].id).mask,
                  "zweites Anwenden: eigene Masken")
            print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
            try? FileManager.default.removeItem(at: dir)
            if failures > 0 { exit(1) }
        }

    case "add-adjust":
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

    case "roles":
        guard args.count >= 2 else { fail(usage) }
        let pkg = url(args[0])
        var p = try Project.load(from: pkg)
        let roles = args.dropFirst().map { Role(rawValue: $0) }
        guard roles.count == p.frames.count, roles.allSatisfy({ $0 != nil }) else { fail("\(p.frames.count) gültige Rollen angeben") }
        for i in p.frames.indices { p.frames[i].role = roles[i]! }
        p.layers = []
        try p.save(to: pkg)
        for f in p.frames { print("\(f.info.fileName)  \(f.role.title)") }

    case "seascape":
        guard args.count >= 2 else { fail(usage) }
        let pkg = url(args[0])
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func png(_ t: MTLTexture, _ name: String, _ side: Int = 1600) throws {
            try MetalContext.writePNG(ctx.previewImage(t, maxSide: side), to: dir.appendingPathComponent(name + ".png"))
        }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 3000)
        var t0 = Date()
        p = try engine.build(p) { print("  " + $0) }
        print(String(format: "Aufbau %.1f s, %d × %d", Date().timeIntervalSince(t0), engine.width, engine.height))
        for l in p.layers {
            let f = p.frame(l.frameID)!
            let what = l.stack.map { "Stapel \($0.members.count) × \($0.mode.title)" } ?? f.role.title
            print("  Ebene \(f.info.fileName): \(what), Maske \(l.hasMask)")
        }
        try png(try engine.render(p), "01-aufbau")
        for l in p.layers where l.hasMask {
            try png(try engine.render(p, view: .maskOnly(l.id)), "maske-" + p.frame(l.frameID)!.info.fileName, 600)
        }
        // Stapelmodi
        if let si = p.layers.firstIndex(where: { $0.stack != nil }) {
            for mode in StackBlend.allCases {
                var q = p
                q.layers[si].stack!.mode = mode
                t0 = Date()
                let out = try engine.render(q, view: .source(q.layers[si].id))
                print(String(format: "  Stapel %@: %.0f ms", mode.title, Date().timeIntervalSince(t0) * 1000))
                try png(out, "stapel-" + mode.rawValue)
            }
            var q = p
            q.layers[si].stack!.members[1].included = false
            t0 = Date()
            _ = try engine.render(q, view: .source(q.layers[si].id))
            print(String(format: "  Stapel ohne 2. Aufnahme: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        }
        // Momentpinsel: Ebene 1 unten rechts einmalen, darüberliegende freimalen
        if p.layers.count >= 3 {
            let id = p.layers[1].id
            var b = Brush(); b.radius = engine.fullBaseWidth * 0.12
            let pts = (0..<10).map { CGPoint(x: Double(engine.width) * (0.55 + 0.03 * Double($0)), y: Double(engine.height) * 0.8) }
            let changed = engine.paintMoment(p, layer: id, points: pts, brush: b, clearAbove: true)
            for c in changed { if let i = p.layers.firstIndex(where: { $0.id == c }) { p.layers[i].hasMask = true } }
            print("  Momentpinsel: \(changed.count) Masken geändert")
            try png(try engine.render(p, view: .source(id)), "moment-quelle")
            try png(try engine.render(p), "moment-ergebnis")
        }
        // Feinausrichten: oberste Ebene künstlich verschieben, dann automatisch zurück
        if p.layers.count >= 2 {
            let i = p.layers.count - 1
            let id = p.layers[i].id
            let before = p.layers[i].nudge
            let r0 = try engine.refineAlignment(p, layer: id)
            print(String(format: "  Feinausrichten (unverändert): %+.2f %+.2f px, Korrelation %.3f", r0.nudge[0] - before[0], r0.nudge[1] - before[1], r0.score))
            p.layers[i].nudge = [before[0] + 7.3, before[1] - 4.6]
            try png(try engine.render(p, view: .difference(id)), "differenz-verschoben")
            t0 = Date()
            let r = try engine.refineAlignment(p, layer: id)
            print(String(format: "  Feinausrichten nach +7,3/−4,6 px: neu %+.2f %+.2f (Ziel %+.2f %+.2f), Korrelation %.3f, %.0f ms",
                         r.nudge[0], r.nudge[1], r0.nudge[0], r0.nudge[1], r.score, Date().timeIntervalSince(t0) * 1000))
            p.layers[i].nudge = r.nudge
            try png(try engine.render(p, view: .difference(id)), "differenz-ausgerichtet")
        }
        // Sonnenstern: oberste Ebene als Sonnenstern einsetzen
        if let l = p.layers.last, p.layers.count >= 2 {
            let pt = try engine.insertSunstar(p, layer: l.id)
            if let i = p.layers.firstIndex(where: { $0.id == l.id }) { p.layers[i].hasMask = true }
            print(String(format: "  Sonnenstern bei %.0f / %.0f", pt.x, pt.y))
            try png(try engine.render(p, view: .maskOverlay(l.id)), "sonnenstern-maske")
        }
        // Tiefenmaske (Station 4) auf dem Ergebnis
        let comp = try engine.render(p)
        let light = LightEngine()
        light.fullScale = engine.fullScale
        let depth = Adjustment(kind: .depthMask)
        t0 = Date()
        try png(try light.apply(comp, [depth]), "tiefenmaske")
        print(String(format: "  Tiefenmaske: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        try png(try light.apply(comp, [depth], view: .maskOnly(depth.id)), "tiefenmaske-maske", 800)
        try png(comp, "tiefenmaske-vorher")
        try p.save(to: pkg)
        try engine.saveMasks(p, to: pkg)
        // Export in voller Auflösung (Stapel werden voll gerechnet)
        t0 = Date()
        let full = CompositeEngine(workSide: nil)
        let tex = try full.renderFull(p, masks: engine.masks) { print("  " + $0) }
        let crop = engine.autoCrop(p, aspect: .r3x2)
        try ctx.export(tex, crop: crop, options: { var o = ExportOptions(); o.format = .jpeg; o.longSide = 3000; return o }(),
                       to: dir.appendingPathComponent("export.jpg"))
        print(String(format: "  Export %d × %d in %.1f s, Zuschnitt %.3f %.3f %.3f %.3f", tex.width, tex.height,
                     Date().timeIntervalSince(t0), crop.x, crop.y, crop.width, crop.height))

    case "refine":
        guard args.count >= 2 else { fail(usage) }
        let src = url(args[0])
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func png(_ t: MTLTexture, _ name: String, _ side: Int = 1600) throws {
            try MetalContext.writePNG(ctx.previewImage(t, maxSide: side), to: dir.appendingPathComponent(name + ".png"))
        }
        func meanLuma(_ t: MTLTexture) -> Double {
            let img = ctx.previewImage(t, maxSide: 256)
            let d = img.dataProvider!.data! as Data
            var s = 0.0
            for i in stride(from: 0, to: d.count, by: 4) { s += 0.2126 * Double(d[i]) + 0.7152 * Double(d[i + 1]) + 0.0722 * Double(d[i + 2]) }
            return s / Double(d.count / 4) / 255
        }
        // 1. Verbeulte Kopie: lokale Verformung, die eine Homographie nicht ausgleichen kann.
        let ci = try ImageLoader.loadCIImage(src)
        let e = ci.extent
        let bump = ci.applyingFilter("CIBumpDistortion", parameters: [
            "inputCenter": CIVector(x: e.width * 0.3, y: e.height * 0.35), "inputRadius": e.width * 0.22, "inputScale": 0.12])
            .cropped(to: e)
        let distorted = dir.appendingPathComponent("verbeult.tif")
        try ctx.ciContext.writeTIFFRepresentation(of: bump, to: distorted, format: .RGBA16, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let infos = Library.scan([src, distorted])
        var p = Project(series: Series(photos: infos, kind: .focus, roles: [.base, .wave]), name: "refine")
        let engine = CompositeEngine(workSide: 3000)
        p = try engine.build(p)
        let id = p.layers[1].id
        engine.fillMask(id, white: true)
        p.layers[1].hasMask = true
        let e0 = try engine.alignmentError(p, layer: id)
        try png(try engine.render(p, view: .difference(id)), "1-differenz-vorher")
        var t0 = Date()
        for n in [24, 40, 56] {
            var q = p
            let t = Date()
            q.layers[1].localWarp = try engine.localAlign(p, layer: id, gridCols: n)
            print(String(format: "  Gitter %d: Abweichung %.4f, %.0f ms", n, try engine.alignmentError(q, layer: id), Date().timeIntervalSince(t) * 1000))
        }
        let warp = try engine.localAlign(p, layer: id)
        let ms = Date().timeIntervalSince(t0) * 1000
        p.layers[1].localWarp = warp
        let e1 = try engine.alignmentError(p, layer: id)
        try png(try engine.render(p, view: .difference(id)), "1-differenz-nachher")
        print(String(format: "Lokal ausrichten: %d × %d Gitter, max. %.1f px, %.0f ms; Abweichung %.4f → %.4f",
                     warp.cols, warp.rows, warp.maxShift(width: engine.fullBaseWidth, height: engine.fullBaseWidth * Double(engine.height) / Double(engine.width)), ms, e0, e1))
        // Gegenprobe: unverformte Kopie braucht keine Verformung
        var same = Project(series: Series(photos: Library.scan([src, src]), kind: .focus, roles: [.base, .wave]), name: "gleich")
        let e2 = CompositeEngine(workSide: 3000)
        same = try e2.build(same)
        e2.fillMask(same.layers[1].id, white: true)
        same.layers[1].hasMask = true
        let w0 = try e2.localAlign(same, layer: same.layers[1].id)
        print(String(format: "  Gegenprobe identisches Bild: max. %.2f px", w0.maxShift(width: e2.fullBaseWidth, height: e2.fullBaseWidth * Double(e2.height) / Double(e2.width))))
        // 2. Kurve nur für diese Ebene
        let l0 = meanLuma(try engine.render(p))
        var c = Curves(); c.points[0] = [[0, 0], [0.5, 0.35], [1, 1]]
        p.layers[1].curves = c
        let l1 = meanLuma(try engine.render(p))
        try png(try engine.render(p), "2-kurve")
        print(String(format: "Ebenenkurve: mittlere Helligkeit %.3f → %.3f", l0, l1))
        p.layers[1].curves = nil
        // 3. Maske verfeinern: Kreis malen, verkleinern + weiche Kante + Dichte
        engine.fillMask(id, white: false)
        var b = Brush(); b.radius = engine.fullBaseWidth * 0.15; b.hardness = 1
        engine.paint(id, points: [CGPoint(x: Double(engine.width) / 2, y: Double(engine.height) / 2)], brush: b)
        let m0 = meanLuma(try engine.render(p, view: .maskOnly(id)))
        var ma = MaskAdjust(); ma.choke = 60; ma.feather = 40
        p.layers[1].maskAdjust = ma
        let m1 = meanLuma(try engine.render(p, view: .maskOnly(id)))
        ma.choke = -60
        p.layers[1].maskAdjust = ma
        let m2 = meanLuma(try engine.render(p, view: .maskOnly(id)))
        ma = MaskAdjust(); ma.density = 50
        p.layers[1].maskAdjust = ma
        let m3 = meanLuma(try engine.render(p, view: .maskOnly(id)))
        try png(try engine.render(p, view: .maskOnly(id)), "3-maske-dichte50", 600)
        print(String(format: "Maske (Anteil weiß, Gamma): %.3f, verkleinert %.3f, erweitert %.3f, Dichte 50 %% %.3f", m0, m1, m2, m3))
        p.layers[1].maskAdjust = nil
        // 4. Aufhellen / Abdunkeln: Ebene stark aufgehellt (Kurve) bzw. abgedunkelt
        engine.fillMask(id, white: true)
        for (name, mode, pts) in [("Aufhellen", BlendMode.lighten, [[0.0, 0.0], [0.5, 0.2], [1.0, 1.0]]),
                                  ("Abdunkeln", BlendMode.darken, [[0.0, 0.0], [0.5, 0.2], [1.0, 1.0]])] {
            var q = p
            q.layers[1].blend = mode
            var cc = Curves(); cc.points[0] = pts
            q.layers[1].curves = cc
            print(String(format: "  %@ mit dunklerer Ebene: Helligkeit %.3f (Basis %.3f)", name, meanLuma(try engine.render(q)), l0))
        }
        // 5. Stempel Abdunkeln gegen hellen Saum
        let base = try e2.render(same)
        let light = LightEngine()
        light.fullScale = engine.fullScale
        light.setSize(base.width, base.height)
        var halo = Adjustment(kind: .dodgeBurn)
        halo.blend = .normal
        let y = Double(base.height) * 0.15
        let line = (0..<40).map { CGPoint(x: Double(base.width) * (0.2 + 0.01 * Double($0)), y: y) }
        light.paintColor(halo.id, points: line, brush: { var b = Brush(); b.radius = 6 * engine.fullScale; b.hardness = 0.5; return b }(),
                         color: SIMD3(2, 2, 2), erase: false)
        let withHalo = try light.apply(base, [halo])
        try png(withHalo, "5-saum")
        for mode in RepairMode.allCases {
            var r = Adjustment(kind: .repair)
            var st = RepairStroke(points: line.map { [$0.x / Double(base.width), $0.y / Double(base.height)] }, radius: 40 * engine.fullScale)
            st.offset = [0, -0.04]   // Quelle von Hand: Himmel darüber
            st.mode = mode
            r.repairs = [st]
            let out = try light.apply(base, [halo, r])
            try png(out, "5-stempel-" + mode.rawValue)
            print(String(format: "  %@: Helligkeit %.4f (ohne Saum %.4f, mit %.4f)", mode.title, meanLuma(out), meanLuma(base), meanLuma(withHalo)))
        }

    case "local-align":
        guard let pkg = args.first.map(url) else { fail(usage) }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 3000)
        p = try engine.build(p)
        for i in p.layers.indices.dropFirst() {
            let id = p.layers[i].id
            let e0 = try engine.alignmentError(p, layer: id)
            let t0 = Date()
            var q = p
            q.layers[i].localWarp = try engine.localAlign(p, layer: id)
            let e1 = try engine.alignmentError(q, layer: id)
            if args.count > 1 {
                let d = url(args[1])
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                for (tag, pp) in [("vorher", p), ("nachher", q)] {
                    try MetalContext.writePNG(ctx.previewImage(try engine.render(pp, view: .difference(id)), maxSide: 1400),
                                              to: d.appendingPathComponent("\(i)-\(tag).png"))
                }
            }
            print(String(format: "%@: Abweichung %.4f → %.4f, max. %.1f px, %.0f ms", p.frame(p.layers[i].frameID)!.info.fileName,
                         e0, e1, q.layers[i].localWarp!.maxShift(width: engine.fullBaseWidth, height: engine.fullBaseWidth * Double(engine.height) / Double(engine.width)), Date().timeIntervalSince(t0) * 1000))
        }

    case "frames-test":
        guard args.count >= 2 else { fail(usage) }
        var p = try Project.load(from: url(args[0]))
        let engine = CompositeEngine(workSide: 2000)
        p = try engine.build(p)
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print((ok ? "  ok   " : "  FEHL ") + what); if !ok { failures += 1 } }
        // Oberste Nicht-Fokus-Ebene „bemalen“ (schwarz), eine Fokus-Aufnahme weglassen.
        guard let painted = p.layers.dropFirst().last(where: { p.frame($0.frameID)?.role.isFocusMember == false }),
              let drop = p.frames.first(where: { $0.role == .focus }) else { fail("Braucht Fokus- und Belichtungsebenen") }
        engine.fillMask(painted.id, white: false)
        if let i = p.layers.firstIndex(where: { $0.id == painted.id }) { p.layers[i].hasMask = true; p.layers[i].opacity = 0.7 }
        let n0 = p.layers.count, oldRole = drop.role
        p.setUsed(drop.id, false)
        p = try engine.build(p, keepPainted: true) { print("  " + $0) }
        check(p.layers.count == n0 - 1, "weggelassen: \(n0) → \(p.layers.count) Ebenen")
        let again = p.layers.first { $0.frameID == painted.frameID }
        let cov = again.flatMap { engine.maskSummary($0)?.coverage } ?? 1
        check(cov < 0.01, String(format: "gemalte Maske übernommen (sichtbar %.1f %%)", cov * 100))
        check(again?.opacity == 0.7, "Deckkraft übernommen")
        p.setUsed(drop.id, true)
        check(p.frames.first { $0.id == drop.id }?.role == oldRole, "wieder verwendet mit Rolle \(oldRole.title)")
        let added = p.addFrames(Library.scan([url(args[1])]))
        check(added == 1, "hinzugefügt: \(added), Rolle \(p.frames.last!.role.title)")
        check(p.addFrames(Library.scan([url(args[1])])) == 0, "doppelt hinzufügen wird übersprungen")
        p = try engine.build(p, keepPainted: true) { print("  " + $0) }
        check(p.layers.count == n0 + 1, "nach Hinzufügen \(p.layers.count) Ebenen")
        print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
        if failures > 0 { exit(1) }

    case "points-test":
        guard let pkg = args.first.map(url) else { fail(usage) }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 3000)
        if p.layers.isEmpty { p = try engine.build(p) }
        _ = try engine.render(p)
        let W = engine.fullBaseWidth, H = W * Double(engine.height) / Double(engine.width)
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print((ok ? "  ok   " : "  FEHL ") + what); if !ok { failures += 1 } }
        let id = p.layers[1].id
        // Stellen mit Struktur wie beim Klicken: Waldkante links/rechts, Vordergrund links/rechts.
        let picks = [(0.15, 0.42), (0.85, 0.40), (0.85, 0.85), (0.15, 0.85)].map { SIMD2($0.0 * W, $0.1 * H) }
        check(picks.count == 4, "vier Prüfstellen gefunden")
        var wrong = ManualAlign()
        wrong.dx = 40; wrong.dy = -25; wrong.rotation = 0.3; wrong.scale = 1.005
        let M = wrong.matrix(width: W, height: H)
        p.layers[1].manual = wrong
        print(String(format: "  verstellt: %@", try engine.alignResidual(p, layer: id).summary))
        for n in [1, 2, 4] {
            var q = p
            var man = wrong
            for (k, b) in picks.prefix(n).enumerated() {
                let noisy = ManualAlign.apply(M, b) + SIMD2(Double(k % 2 == 0 ? 6 : -5), Double(k < 2 ? 4 : -6))
                let snapped = try engine.snapPoint(q, layer: id, base: b, guess: noisy) ?? noisy
                print(String(format: "    Punkt %d: Klick %+.1f/%+.1f px daneben → eingerastet %+.2f/%+.2f px", k + 1,
                             noisy.x - ManualAlign.apply(M, b).x, noisy.y - ManualAlign.apply(M, b).y,
                             snapped.x - ManualAlign.apply(M, b).x, snapped.y - ManualAlign.apply(M, b).y))
                let pre = ManualAlign.apply(M.inverse, snapped)
                man.points.append([b.x, b.y, pre.x, pre.y])
            }
            if let solved = man.solvedFromPoints(width: W, height: H) { q.layers[1].manual = solved }
            let r = try engine.alignResidual(q, layer: id)
            let m = q.layers[1].manual!
            print(String(format: "  %d Punkt(e): dx %+.1f dy %+.1f Drehung %+.3f° Maßstab %.4f → %@", n, m.dx, m.dy, m.rotation, m.scale, r.summary))
            // 1 Punkt kann nur verschieben (Drehung und Maßstab bleiben); 2 Punkte ohne Perspektive.
            check(r.p90 <= (n == 1 ? 30 : 4), "\(n) Punkt(e) holen die Ebene zurück")
        }
        // Grober Klick: in der Ebene an derselben Stelle wie in der Basis (die Ebene ist ≈ 50 px verstellt).
        for b in picks {
            let want = ManualAlign.apply(M, b)
            let got = try engine.snapPoint(p, layer: id, base: b, guess: b)
            let err = got.map { simd_distance($0, want) } ?? .infinity
            check(err < 1.5, String(format: "grober Klick %.0f px daneben rastet ein (Fehler %.2f px)", simd_distance(b, want), err))
        }
        // Automatik von hier
        var q = p
        if let c = engine.residualCorrection(try engine.alignResidual(q, layer: id), width: W, height: H) {
            q.layers[1].manual = ManualAlign.from(c * M, width: W, height: H)
        }
        let ra = try engine.alignResidual(q, layer: id)
        print("  Automatik von hier: " + ra.summary)
        check(ra.p90 <= 2.5, "Automatik von hier holt die Ebene zurück")
        print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
        if failures > 0 { exit(1) }

    case "align-report":
        guard let pkg = args.first.map(url) else { fail(usage) }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 3000)
        if p.layers.isEmpty { p = try engine.build(p) } else { engine.loadMasks(p, from: pkg) }
        let dir = args.count > 1 ? url(args[1]) : nil
        if let dir { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        for (k, l) in p.layers.enumerated().dropFirst() {
            let t0 = Date()
            let r = try engine.alignResidual(p, layer: l.id)
            let name = p.frame(l.frameID)?.info.fileName ?? "?"
            print(String(format: "%02d %@  %@  [%@]  messbar %.0f %%  Faktor %.2f  %.0f ms", k, name, r.summary, "\(r.rating)",
                         r.measuredFraction * 100, engine.exposureGain(p, layer: k), Date().timeIntervalSince(t0) * 1000))
            guard let dir else { continue }
            for (tag, c) in [("ueberblenden", AlignCompare.blend(0.5)), ("kanten", .edges), ("differenz", .difference), ("ebene", .layer)] {
                try MetalContext.writePNG(ctx.previewImage(try engine.render(p, view: .align(l.id, c)), maxSide: 1600),
                                          to: dir.appendingPathComponent(String(format: "%02d-%@.png", k, tag)))
            }
            let tinted = try engine.render(p, view: .align(l.id, .blend(0.5)))
            engine.tintResidual(tinted, r)
            try MetalContext.writePNG(ctx.previewImage(tinted, maxSide: 1600), to: dir.appendingPathComponent(String(format: "%02d-restfehler.png", k)))
        }
        if let dir {
            try MetalContext.writePNG(ctx.previewImage(try engine.render(p, view: .align(p.layers[0].id, .base)), maxSide: 1600),
                                      to: dir.appendingPathComponent("00-basis.png"))
        }

    case "budget":
        print("RAM jetzt: \(MemoryBudget.physical >> 30) GB → Budget \(MemoryBudget.bytes >> 30) GB")
        for gb in [8.0, 16, 24, 36, 64] {
            setenv("LP_MEMORY_GB", String(gb), 1)
            let sides = [1, 5, 10, 20, 40].map { "\($0): \(MemoryBudget.workSide(frames: $0))" }
            print(String(format: "%3.0f GB  ", gb) + sides.joined(separator: "  "))
        }

    case "drag-bench":
        guard let pkg = args.first.map(url) else { fail(usage) }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: MemoryBudget.workSide(for: p))
        p = try engine.build(p)
        let base = try engine.render(p)
        let light = LightEngine()
        light.fullScale = engine.fullScale
        var a = Adjustment.layer(filled: true, name: "Bench")
        a.mask.shape = .radial; a.local.exposure = 0.5; a.local.clarity = 20; a.local.shadows = 20
        var b = Adjustment.layer(filled: true, name: "Unten"); b.local.contrast = 10
        print("Composite \(base.width) × \(base.height)")
        for side in [0, 2048, 1400] {
            let src = side == 0 ? base : ctx.downscaled(base, maxSide: side)
            var times: [Double] = []
            for n in 0..<20 {
                a.mask.radiusX = 0.1 + 0.01 * Double(n)
                let t0 = Date()
                _ = try light.apply(src, [b, a], editing: a.id, showShape: true)
                times.append(Date().timeIntervalSince(t0) * 1000)
            }
            let s = times.dropFirst().sorted()
            print(String(format: "%5d px: Median %.1f ms", src.width, s[s.count / 2]))
        }
    case "paint-bench":
        guard let pkg = args.first.map(url) else { fail(usage) }
        var p = try Project.load(from: pkg)
        let engine = CompositeEngine(workSide: 4096)
        p = try engine.build(p)
        _ = try engine.render(p)
        print("\(p.layers.count) Ebenen, \(engine.width) × \(engine.height)")
        var b = Brush(); b.radius = engine.fullBaseWidth * 0.05
        for k in [1, p.layers.count / 2, p.layers.count - 1] {
            let id = p.layers[k].id
            var times: [Double] = []
            var last: MTLTexture?
            for n in 0..<12 {
                engine.paint(id, points: [CGPoint(x: Double(engine.width) * (0.2 + 0.05 * Double(n)), y: Double(engine.height) * 0.6)], brush: b)
                let t0 = Date()
                last = try engine.render(p, editing: id)
                times.append(Date().timeIntervalSince(t0) * 1000)
            }
            // Gegenprobe: Ergebnis mit Zwischenspeicher = vollständig neu gerechnet
            engine.useLayerCache = false
            let tf = Date()
            let full = try engine.render(p)
            let fullMs = Date().timeIntervalSince(tf) * 1000
            engine.useLayerCache = true
            let a = ctx.previewImage(last!, maxSide: 512), c = ctx.previewImage(full, maxSide: 512)
            let da = a.dataProvider!.data! as Data, dc = c.dataProvider!.data! as Data
            let maxDiff = zip(da, dc).map { abs(Int($0) - Int($1)) }.max() ?? -1
            let sorted = times.dropFirst().sorted()
            print(String(format: "Malen auf Ebene %2d: Median %.1f ms (erster Strich %.1f ms, ohne Zwischenspeicher %.1f ms), Abweichung %d",
                         k, sorted[sorted.count / 2], times[0], fullMs, maxDiff))
        }

    case "crop-test":
        guard let dir = args.first.map(url) else { fail(usage) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
        try MetalContext.writePNG(ctx.previewImage(prev, maxSide: 1000), to: dir.appendingPathComponent("vorschau.png"))

    case "sky":
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args.last!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        for a in args.dropLast() {
            let u = url(a)
            let img = try dev.decode(u, raw: DevelopSettings().rawParams, maxSide: 3000)
            let t = dev.developSync(img, DevelopSettings())
            let t0 = Date()
            let night = ctx.isNightSky(t)
            if night { let g = ctx.nightSkyMask(t).grid; print(String(format: "Kontrast %.1f, Bodenspalten %.0f %%", g.contrast, g.groundColumns * 100), terminator: " – ") }
            let m = ProcessInfo.processInfo.environment["LP_DAY"] != nil ? ctx.skyMask(t) : ctx.autoSkyMask(t)
            let ms = Date().timeIntervalSince(t0) * 1000
            print(night ? "Nacht (Sterne)" : "Tag", terminator: " – ")
            // Maske als Rot-Overlay über dem Bild
            let view = ctx.copy(t)
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatchPublic(cb, "maskView", [view, m]) { $0.set(Int32(0), 0) }
            cb.commit(); cb.waitUntilCompleted()
            let name = u.deletingPathExtension().lastPathComponent
            try MetalContext.writePNG(ctx.previewImage(view, maxSide: 1200), to: dir.appendingPathComponent(name + "-himmel.png"))
            print(String(format: "%@: %.0f ms", name, ms))
        }

    case "model-install":
        let m: AIModel = args.first == "segment" ? .segment : .depth
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var err: Error?
        Task {
            do { try await ModelStore.shared.install(m) { print(String(format: "Download %.0f %%", $0 * 100)) } } catch { err = error }
            sem.signal()
        }
        sem.wait()
        if let e = err { fail("\(e)") }
        print("\(m.title) installiert: \(ModelStore.directory.path)")

    case "segment":
        guard args.count >= 3 else { fail(usage) }
        let u = url(args[0]), dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let box = args.dropFirst(2).first { $0.hasPrefix("box:") }.map { a -> SelectBox in
            let f = a.dropFirst(4).split(separator: ",").map { Double($0)! }
            return SelectBox(x0: f[0], y0: f[1], x1: f[2], y1: f[3])
        }
        let pts = args.dropFirst(2).filter { !$0.hasPrefix("box:") }.map { a -> SelectPoint in
            let f = a.split(separator: ",")
            return SelectPoint(x: Double(f[0])!, y: Double(f[1])!, positive: f.count < 3)
        }
        let dev = Developer()
        let img = try dev.decode(u, raw: DevelopSettings().rawParams, maxSide: 4096)
        let t = dev.developSync(img, DevelopSettings())
        let seg = Segmenter.shared
        var t0 = Date()
        guard let e = try seg.embedding(t) else { fail("Modell nicht installiert: lp-cli model-install segment") }
        print(String(format: "Bildkodierung (mit Laden): %.0f ms", Date().timeIntervalSince(t0) * 1000))
        t0 = Date(); _ = try seg.embedding(t)
        print(String(format: "Bildkodierung aus Cache: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        let name = u.deletingPathExtension().lastPathComponent
        for k in (box == nil ? 1 : 0)...pts.count {
            t0 = Date()
            let low = try seg.lowMask(e, points: Array(pts.prefix(k)), box: box)!
            let t1 = Date()
            let m = try seg.mask(t, points: Array(pts.prefix(k)), box: box, width: t.width, height: t.height)!
            print(String(format: "%d Punkt(e): Maske %.0f ms, mit Kante %.0f ms, Bewertung %.2f", k,
                         t1.timeIntervalSince(t0) * 1000, Date().timeIntervalSince(t1) * 1000, low.score))
            let view = ctx.copy(t)
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatchPublic(cb, "maskView", [view, m]) { $0.set(Int32(0), 0) }
            cb.commit(); cb.waitUntilCompleted()
            try MetalContext.writePNG(ctx.previewImage(view, maxSide: 1600), to: dir.appendingPathComponent("\(name)-objekt-\(k).png"))
            if k == pts.count {
                let v = ctx.makeTexture(m.width, m.height)
                let cb = ctx.queue.makeCommandBuffer()!
                ctx.dispatchPublic(cb, "maskView", [v, m]) { $0.set(Int32(1), 0) }
                cb.commit(); cb.waitUntilCompleted()
                try MetalContext.writePNG(ctx.previewImage(v, maxSide: 4096), to: dir.appendingPathComponent("\(name)-objekt-maske.png"))
                // Wie im Werkzeug: leere Ebene, gemalte Maske = Auswahl, Belichtung −1.
                var adj = Adjustment.layer(filled: false, name: "Objekt")
                adj.hasPaintMask = true
                adj.local.exposure = -1
                let engine = LightEngine(developer: dev)
                engine.setSize(t.width, t.height)
                engine.setPaintMask(adj, m)
                let res = try engine.apply(t, [adj])
                try MetalContext.writePNG(ctx.previewImage(res, maxSide: 1600), to: dir.appendingPathComponent("\(name)-objekt-ebene.png"))
            }
        }

    case "depth":
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args.last!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        for a in args.dropLast() {
            let u = url(a)
            let img = try dev.decode(u, raw: DevelopSettings().rawParams, maxSide: 4096)
            let t = dev.developSync(img, DevelopSettings())
            let t0 = Date()
            guard let low = try ctx.depthLow(t) else { fail("Modell nicht installiert: lp-cli model-install") }
            let t1 = Date()
            guard let m = try ctx.depthMap(t) else { fail("Modell nicht installiert") }
            let t2 = Date()
            let name = u.deletingPathExtension().lastPathComponent
            // Grob (Modellauflösung) und verfeinert als Graustufen, dazu Nah-Maske als Rot-Overlay.
            let lowTex = ctx.makeTexture(low.w, low.h, .r32Float, storage: .shared)
            low.data.withUnsafeBytes { lowTex.replace(region: MTLRegionMake2D(0, 0, low.w, low.h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: low.w * 4) }
            for (tex, suffix) in [(lowTex, "-tiefe-grob"), (m, "-tiefe")] {
                let v = ctx.makeTexture(tex.width, tex.height)
                let cb = ctx.queue.makeCommandBuffer()!
                ctx.dispatchPublic(cb, "maskView", [v, tex]) { $0.set(Int32(1), 0) }
                cb.commit(); cb.waitUntilCompleted()
                try MetalContext.writePNG(ctx.previewImage(v, maxSide: 4096), to: dir.appendingPathComponent(name + suffix + ".png"))
            }
            let view = ctx.copy(t)
            let cb = ctx.queue.makeCommandBuffer()!
            ctx.dispatchPublic(cb, "maskView", [view, m]) { $0.set(Int32(0), 0) }
            cb.commit(); cb.waitUntilCompleted()
            try MetalContext.writePNG(ctx.previewImage(view, maxSide: 1600), to: dir.appendingPathComponent(name + "-tiefe-overlay.png"))
            // Durch die LightEngine: Ebene „Nur Hintergrund (KI-Tiefe)“, Belichtung +1, als Maske schwarz-weiß.
            var adj = Adjustment(kind: .local)
            adj.local.exposure = 1
            adj.mask.useAIDepth(near: false)
            adj.mask.shape = .full
            let engine = LightEngine(developer: dev)
            let res = try engine.apply(t, [adj])
            try MetalContext.writePNG(ctx.previewImage(res, maxSide: 1600), to: dir.appendingPathComponent(name + "-hintergrund-hell.png"))
            let mk = try engine.apply(t, [adj], view: .maskOnly(adj.id))
            try MetalContext.writePNG(ctx.previewImage(mk, maxSide: 1600), to: dir.appendingPathComponent(name + "-hintergrund-maske.png"))
            print(String(format: "%@: Modell %.0f ms, mit Kante %.0f ms (%d×%d)", name, t1.timeIntervalSince(t0) * 1000,
                         t2.timeIntervalSince(t1) * 1000, m.width, m.height))
        }

    case "sky-blend":
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var p = try Project.load(from: url(args[0]))
        let engine = CompositeEngine(workSide: 3000)
        p = try engine.build(p)
        let top = p.layers.count - 1
        var t0 = Date()
        try engine.applySkyMask(p, layer: p.layers[top].id, foreground: false)
        p.layers[top].hasMask = true
        print(String(format: "Himmelsmaske: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        let comp = try engine.render(p)
        try MetalContext.writePNG(ctx.previewImage(comp, maxSide: 1400), to: dir.appendingPathComponent("1-himmel-eingesetzt.png"))
        try MetalContext.writePNG(ctx.previewImage(try engine.render(p, view: .maskOnly(p.layers[top].id)), maxSide: 900),
                                  to: dir.appendingPathComponent("1-maske.png"))
        let light = LightEngine()
        light.fullScale = engine.fullScale
        var a = Adjustment(kind: .local)
        a.mask.shape = .full; a.mask.skyEnabled = true; a.local.exposure = -1
        t0 = Date()
        try MetalContext.writePNG(ctx.previewImage(try light.apply(comp, [a]), maxSide: 1400), to: dir.appendingPathComponent("2-himmel-dunkler.png"))
        print(String(format: "Station 4 mit Himmel (erstes Mal): %.0f ms", Date().timeIntervalSince(t0) * 1000))
        t0 = Date()
        _ = try light.apply(comp, [a])
        print(String(format: "Station 4 mit Himmel (zwischengespeichert): %.0f ms", Date().timeIntervalSince(t0) * 1000))

    case "night":
        // Milchstraße: Sterne finden, Himmelsmaske aus Sterndichte, alle Aufnahmen auf die mittlere ausrichten.
        guard args.count >= 3 else { fail(usage) }
        let dir = url(args.last!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dev = Developer()
        var texs: [MTLTexture] = []
        for a in args.dropLast() {
            let img = try dev.decode(url(a), raw: DevelopSettings().rawParams, maxSide: 4096)
            texs.append(dev.developSync(img, DevelopSettings()))
        }
        let r = texs.count / 2
        var t0 = Date()
        let night = ctx.nightSkyMask(texs[r])
        print(String(format: "Himmelsmaske %.0f ms, %d Sterne, Raster %d × %d", Date().timeIntervalSince(t0) * 1000, night.stars.count, night.grid.gw, night.grid.gh))
        let view = ctx.copy(texs[r])
        let cb = ctx.queue.makeCommandBuffer()!
        ctx.dispatchPublic(cb, "maskView", [view, night.mask]) { $0.set(Int32(0), 0) }
        cb.commit(); cb.waitUntilCompleted()
        try MetalContext.writePNG(ctx.previewImage(view, maxSide: 4096), to: dir.appendingPathComponent("himmel.png"))
        try MetalContext.writePNG(ctx.previewImage(night.mask, maxSide: 4096), to: dir.appendingPathComponent("himmel-maske.png"))
        let refStars = night.stars.filter { night.grid.isSureSky($0.x, $0.y) }
        if ProcessInfo.processInfo.environment["LP_DEBUG"] != nil {
            let g = night.grid
            var c = [Int](repeating: 0, count: g.gw * g.gh)
            for s in StarDetector.detect(night.luma, k: 5, isolated: true) { c[min(g.gh - 1, Int(s.y) / g.cell) * g.gw + min(g.gw - 1, Int(s.x) / g.cell)] += 1 }
            print("Horizont", stride(from: 0, to: g.gw, by: 3).map { String(Int(g.horizon[$0]) / g.cell) }.joined(separator: " "))
            for y in 0..<g.gh { print(String(format: "%3d ", y) + stride(from: 0, to: g.gw, by: 3).map { String(format: "%3d", c[y * g.gw + $0]) }.joined()) }
        }
        print("Referenz \(r): \(refStars.count) Sterne im sicheren Himmel")
        var guess = matrix_identity_float3x3
        let order = Array((r + 1)..<texs.count) + Array((0..<r).reversed())
        for k in order {
            if k == r - 1 { guess = matrix_identity_float3x3 }
            t0 = Date()
            let lum = ctx.lumaPlane(texs[k])
            let st = StarDetector.detect(lum, k: 6) { night.grid.isSureSky($0, $1) }
            let res = try StarAligner.align(ref: refStars, flt: st, size: (lum.w, lum.h), initial: guess)
            guess = res.matrix
            let m = res.matrix
            print(String(format: "Aufnahme %d: %d Sterne, %d Paare, Rest %.2f px, Versatz Mitte %.1f/%.1f px, %.0f ms", k, st.count, res.matches, res.rms,
                         (m * SIMD3(Float(lum.w) / 2, Float(lum.h) / 2, 1)).x - Float(lum.w) / 2, (m * SIMD3(Float(lum.w) / 2, Float(lum.h) / 2, 1)).y - Float(lum.h) / 2,
                         Date().timeIntervalSince(t0) * 1000))
        }

    case "astro":
        // Milchstraße-Bausteine in Station 4: Lichtverschmutzung, Sterne verkleinern (vorher/nachher).
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var p = try Project.load(from: url(args[0]))
        if args.contains("--milkyway") { p.develop = .milkyWay; if let i = args.firstIndex(of: "--ev") { p.develop.exposure = Double(args[i + 1])! } }
        let engine = CompositeEngine(workSide: 4096)
        engine.loadMasks(p, from: url(args[0]))
        let comp = try engine.render(p)
        let light = LightEngine()
        light.fullScale = engine.fullScale
        light.skyMaskOverride = engine.compositeSkyMask(p)
        print("Himmelsmaske aus Kombinieren:", light.skyMaskOverride != nil)
        let bg = Adjustment(kind: .skyBackground), sr = Adjustment(kind: .starReduce)
        func png(_ t: MTLTexture, _ n: String) throws { try MetalContext.writePNG(ctx.previewImage(t, maxSide: 4096), to: dir.appendingPathComponent(n + ".png")) }
        try png(comp, "0-vorher")
        for (name, adjs) in [("1-lichtverschmutzung", [bg]), ("2-sterne-kleiner", [sr]), ("3-beides", [bg, sr])] {
            _ = try light.apply(comp, adjs)
            let t0 = Date()
            let out = try light.apply(comp, adjs)
            print(String(format: "%@: %.0f ms", name, Date().timeIntervalSince(t0) * 1000))
            try png(out, name)
        }
        if ProcessInfo.processInfo.environment["LP_DEBUG"] != nil {
            let k = light.debugFit(comp, bg)
            print("Fit:", k)
            for (name, t) in [("vorher", comp), ("nachher", try light.apply(comp, [bg]))] {
                let s = ctx.readSmallPublic(t, maxSide: 512)
                let w = t.width >= t.height ? 512 : 512 * t.width / t.height, h = s.count / w
                print(name)
                for gy in 0..<8 {
                    var row = ""
                    for gx in 0..<12 {
                        var v: [Float] = []
                        for y in (gy * h / 8)..<((gy + 1) * h / 8) { for x in (gx * w / 12)..<((gx + 1) * w / 12) { let c = s[y * w + x]; v.append(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z) } }
                        v.sort()
                        row += String(format: "%6.4f ", v[v.count * 3 / 10])
                    }
                    print(row)
                }
            }
        }

    case "stars":
        guard args.count >= 2 else { fail(usage) }
        let dir = url(args[1])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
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
        try MetalContext.writePNG(ctx.previewImage(try light.apply(base, [a], view: .maskOnly(a.id)), maxSide: 600),
                                  to: dir.appendingPathComponent("maske.png"))
        try MetalContext.writePNG(ctx.previewImage(ctx.skyMask(base), maxSide: 600), to: dir.appendingPathComponent("himmel-direkt.png"))
        try MetalContext.writePNG(ctx.previewImage(ctx.skyMask(base), maxSide: 4000), to: dir.appendingPathComponent("himmel-voll.png"))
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

    case "selftest":
        guard let src = args.first.map(url) else { fail(usage) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-selftest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("raw").appendingPathComponent(src.lastPathComponent)
        try FileManager.default.createDirectory(at: img.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: src, to: img)
        guard let info = PhotoInfo.read(img) else { fail("PhotoInfo nicht lesbar") }
        // Sidecar mit fremdem Inhalt, der erhalten bleiben muss.
        try """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/"
          xmp:Label="Rot"><dc:creator><rdf:Seq><rdf:li>Test</rdf:li></rdf:Seq></dc:creator></rdf:Description>
        </rdf:RDF></x:xmpmeta>
        """.write(to: Library.sidecarURL(for: img), atomically: true, encoding: .utf8)
        var r = Library.rating(for: info)
        print("vorher:", r)
        r.stars = 4
        r.label = "Grün"
        try Library.setRating(r, for: img)
        let back = Library.rating(for: info)
        print("nachher:", back)
        let xmp = try String(contentsOf: Library.sidecarURL(for: img), encoding: .utf8)
        print("dc:creator erhalten:", xmp.contains("Test"))
        guard back == r, xmp.contains("Test") else { fail("XMP FEHLER") }

        var p = Project(series: Series(photos: [info], kind: .single, roles: [.base]))
        p.frames[0].adjust.exposure = 0.7
        let pkg = dir.appendingPathComponent("proj").appendingPathComponent("Test.landscape")
        try p.save(to: pkg)
        // Projekt- und RAW-Ordner gemeinsam verschieben: die RAW muss über den relativen Pfad gefunden werden.
        let moved = dir.appendingPathComponent("verschoben")
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        for d in ["raw", "proj"] {
            try FileManager.default.moveItem(at: dir.appendingPathComponent(d), to: moved.appendingPathComponent(d))
        }
        let q = try Project.load(from: moved.appendingPathComponent("proj/Test.landscape"))
        print("Variante geladen:", q.frames[0].url.path, "Belichtung", q.frames[0].adjust.exposure)
        guard FileManager.default.fileExists(atPath: q.frames[0].url.path), q.frames[0].adjust.exposure == 0.7,
              q.develop == p.develop else { fail("PROJEKT FEHLER") }
        print("ok")

    case "session-new":
        guard args.count >= 2 else { fail(usage) }
        var s = try Session.create(name: args[1], in: url(args[0]))
        print("Session:", s.manifestURL.path)
        if args.count >= 3 {
            let plan = SessionImport.plan(source: url(args[2]), session: s, options: SessionImport.Options())
            let done = try plan.run()
            if let f = plan.folders.last { try s.setFolder(.capture, f) }
            print("\(done.count) importiert nach", plan.folders.map { s.store($0) })
        }

    case "ingest":
        guard args.count >= 2 else { fail(usage) }
        var o = SessionImport.Options()
        var sessionName = "{datesortdash}_{event}", run = false
        o.name = "{event}_{datesortdash}_{seqn}"
        var i = 2
        while i < args.count {
            let v = i + 1 < args.count ? args[i + 1] : ""
            switch args[i] {
            case "--session": sessionName = v
            case "--name": o.name = v
            case "--event": o.metadata[.event] = v
            case "--city": o.metadata[.city] = v
            case "--keywords": o.metadata[.keywords] = v
            case "--min-stars": o.minStars = Int(v) ?? 0
            case "--stars": o.stars = Set(v.split(separator: ",").compactMap { Int($0) })
            case "--seqn": o.seqn = v
            case "--iseq": o.iseq = v
            case "--run": run = true; i -= 1
            case "--log": o.importLog = ImportLog(url: url(v)); o.skipExisting = true
            default: fail("unbekannt: \(args[i])")
            }
            i += 2
        }
        let plan = SessionImport.plan(source: url(args[0]), newSessionIn: url(args[1]), sessionName: sessionName, options: o)
        for r in plan.newSessionRoots { print("Neue Session:", r.lastPathComponent) }
        for r in plan.joinedSessionRoots { print("In bestehende Session:", r.lastPathComponent) }
        print("\(plan.toCopy) Aufnahmen, \(plan.filtered) weggelassen, \(plan.bytes / 1_000_000) MB")
        for it in plan.items.prefix(5) + (plan.items.count > 5 ? [plan.items.last!] : []) {
            print("  \(it.source.lastPathComponent) (\(it.rating ?? 0)★) → Capture/\(it.target.lastPathComponent)")
        }
        print("Nächste Nr.: \(plan.nextSeqn), nächste Importnummer: \(plan.nextISeq)")
        if run { print("\(try plan.run().count) kopiert") }

    case "ingest-test":
        let srcs = args.map(url).filter { ImageLoader.rawExtensions.contains($0.pathExtension.lowercased()) }
        guard srcs.count >= 3 else { fail("mindestens 3 RAWs") }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("lp-ingest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { fail("IMPORT FEHLER: \(what)") } }

        // Variablen.
        var v = NameTemplate.Values(date: ISO8601DateFormatter().date(from: "2026-10-03T06:45:15Z")!)
        v.iseq = "050"; v.seqn = "0030"; v.original = "_DSC0948"
        v.metadata = [.event: "Gruenfink", .city: "Muster/stadt"]
        let tz = TimeZone.current.secondsFromGMT() >= 0 ? "2026-10-03" : "2026-10-03"
        check(NameTemplate.render("Foto-{iseq}_{datesortdash}_{event}", v) == "Foto-050_\(tz)_Gruenfink", "Ordnername")
        check(NameTemplate.render("Foto_{Event}_{DATESORTDASH}_{seqn}", v) == "Foto_Gruenfink_\(tz)_0030", "Groß-/Kleinschreibung egal")
        check(NameTemplate.render("{importnr} {datum} {stadt} {bildnr}", v) == "050 \(tz) Ober-waltersdorf 0948", "deutsche Namen, / im Feld, Bildnummer")
        v.metadata = [:]
        check(NameTemplate.render("Foto-{iseq}_{datesortdash}_{event}", v) == "Foto-050_\(tz)", "leeres Event am Ende fällt samt Trenner weg")
        check(NameTemplate.render("Foto_{event}_{datesortdash}_{seqn}", v) == "Foto_\(tz)_0030", "leeres Event in der Mitte")
        check(NameTemplate.render("{event} {datum}", v) == tz, "leeres Event am Anfang")
        check(NameTemplate.emptyTokens("Foto_{event}_{seqn}", v) == ["{event}"], "leere Felder erkannt")
        check(NameTemplate.render("{datesort}_{unbekannt}", v) == "20261003_{unbekannt}", "unbekannte Platzhalter bleiben stehen")
        check(IngestSequence.advance("0030", by: 3) == "0033" && IngestSequence.advance("9999", by: 1) == "10000"
              && IngestSequence.advance("050", by: 1) == "051" && IngestSequence.advance("PM-0030", by: 2) == "PM-0032", "Zähler")
        check(NameTemplate.transliterate("Grünfink Größe") == "Gruenfink Groesse", "Umlaute ersetzen")

        // Karte: 3★, 1★, unbewertet, 5★, dazu ein JPEG zum ersten RAW.
        let card = dir.appendingPathComponent("Karte/DCIM/100NZ_8")
        try fm.createDirectory(at: card, withIntermediateDirectories: true)
        var cardFiles: [URL] = []
        for (k, s) in srcs.prefix(4).enumerated() {
            let t = card.appendingPathComponent(s.lastPathComponent)
            try fm.copyItem(at: s, to: t)
            cardFiles.append(t)
            let stars = [3, 1, 0, 5][k]
            if stars > 0 { try Library.setRating(Rating(stars: stars), for: t) }
            else { try Library.setRating(Rating(stars: 0), for: t) }
        }
        // Echtes JPEG mit derselben Aufnahmezeit wie die RAW (RAW+JPEG der Kamera).
        let jpg = cardFiles[0].deletingPathExtension().appendingPathExtension("JPG")
        if let src = CGImageSourceCreateWithURL(cardFiles[0] as CFURL, nil), let th = Thumbnail.make(cardFiles[0], maxPixel: 800),
           let dst = CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
            var keep: [CFString: Any] = [:]
            for k in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary] { keep[k] = props[k] }
            CGImageDestinationAddImage(dst, th, keep as CFDictionary)
            CGImageDestinationFinalize(dst)
        }
        let expected = srcs.count >= 4 ? 3 : 2
        let ziel = dir.appendingPathComponent("Sessions"), sich = dir.appendingPathComponent("SSD")
        try fm.createDirectory(at: ziel, withIntermediateDirectories: true)
        try fm.createDirectory(at: sich, withIntermediateDirectories: true)

        var o = SessionImport.Options()
        o.minStars = 2
        o.name = "Foto_{event}_{datesortdash}_{seqn}"
        o.seqn = "0030"; o.iseq = "050"
        o.metadata = [.event: "Grünfink", .city: "Musterstadt", .keywords: "Voegel, Morgen"]
        o.transliterate = true
        o.backup = sich
        let plan = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                      sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o)
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let first = plan.items.first else { fail("Plan leer") }
        let day = NameTemplate.render("{datum}", NameTemplate.Values(date: PhotoInfo.read(cardFiles[0])?.date ?? Date()))
        print("  Session:", plan.newSessionRoot!.lastPathComponent, "·", plan.items.map(\.target.lastPathComponent))
        check(plan.items.count == expected && plan.filtered == cardFiles.count + 1 - expected, "Filter ≥ 2★: \(plan.items.count) Dateien, \(plan.filtered) weggelassen")
        check(plan.newSessionRoot!.lastPathComponent.hasPrefix("Foto-050_") && plan.newSessionRoot!.lastPathComponent.hasSuffix("_Gruenfink"),
              "Session-Name aus Vorlage, Umlaute ersetzt")
        func same(_ a: URL, _ b: URL) -> Bool { a.resolvingSymlinksInPath() == b.resolvingSymlinksInPath() }
        let raw0 = plan.items.first { same($0.source, cardFiles[0]) }!, jpg0 = plan.items.first { same($0.source, jpg) }!
        check(raw0.target.deletingPathExtension().lastPathComponent == jpg0.target.deletingPathExtension().lastPathComponent,
              "RAW und JPEG bekommen dieselbe Nummer")
        check(plan.nextSeqn == IngestSequence.advance("0030", by: expected - 1) && plan.nextISeq == "051", "Zähler danach \(plan.nextSeqn) / \(plan.nextISeq)")
        check(first.target.deletingLastPathComponent().lastPathComponent == "Capture", "direkt in Capture/")
        // Event nur für den Namen (Metadaten nicht ins XMP schreiben).
        var o2 = o
        o2.nameMetadata = o.metadata
        o2.metadata = [:]
        let plan2 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o2)
        check(plan2.newSessionRoot!.lastPathComponent.hasSuffix("_Gruenfink")
              && plan2.items.first!.target.lastPathComponent.hasPrefix("Foto_Gruenfink_"), "IPTC nur im Namen (XMP aus)")
        check(MetaField.used(in: "Foto_{Event}_{stadt}_{seqn}") == [.event, .city], "IPTC-Felder im Namen erkannt")
        _ = day

        let done = try plan.run()
        check(done.count == expected, "\(done.count) kopiert")
        let s = try Session.open(plan.newSessionRoot!)
        check(s.allImages().count == expected, "Session öffnet und findet \(expected) Aufnahmen")
        let side = Library.sidecarURL(for: raw0.target)
        if ProcessInfo.processInfo.environment["LP_XMP"] != nil { print(try String(contentsOf: side, encoding: .utf8)) }
        check(XMPSidecar.value(.event, in: side) == ["Grünfink"], "XMP Event (Feld behält Umlaute)")
        check(XMPSidecar.value(.city, in: side) == ["Musterstadt"], "XMP Stadt")
        check(XMPSidecar.value(.keywords, in: side) == ["Voegel", "Morgen"], "XMP Stichwörter \(XMPSidecar.value(.keywords, in: side))")
        check(Library.rating(at: raw0.target).stars == 3, "Sterne mitgenommen")
        let meta = XMPSidecar.read(side)!
        check(XMPSidecar.strings(meta, "xmpMM:PreservedFileName") == [cardFiles[0].lastPathComponent], "Originalname im XMP")
        let five = plan.items.first { $0.rating == 5 }
        if let five { check(Library.rating(at: five.target).stars == 5, "5★ mitgenommen") }
        let bk = sich.appendingPathComponent(plan.newSessionRoot!.lastPathComponent)
        check((try? Session.open(bk)) != nil && fm.fileExists(atPath: bk.appendingPathComponent("Capture/" + raw0.target.lastPathComponent).path),
              "Sicherung als zweite Session")
        let et = Process()
        et.executableURL = URL(fileURLWithPath: "/usr/local/bin/exiftool")
        et.arguments = ["-s", "-Event", "-City", "-Subject", "-Rating", "-PreservedFileName", side.path]
        if fm.fileExists(atPath: et.executableURL!.path) { try et.run(); et.waitUntilExit() }

        // Sterne beim Sichten der Karte: in der App gespeichert, Karte unverändert, Import nimmt sie.
        setenv("LP_CARD_ANY", "1", 1)
        let cardRoot = CardRatings.cardRoot(of: card)
        check(cardRoot?.lastPathComponent == "Karte" && CardRatings.cardRoot(of: dir) == nil, "Karte erkannt (DCIM)")
        let cdir = dir.appendingPathComponent("Kartenbewertungen")
        var cr = CardRatings(id: CardRatings.cardID(cardRoot!), directory: cdir)
        let infos = Library.scan(cardFiles)
        let before = try fm.contentsOfDirectory(atPath: card.path).sorted()
        cr.set(1, for: infos.first { same($0.url, cardFiles[0]) }!)       // war 3★ → jetzt nicht importieren
        cr.set(4, for: infos.first { same($0.url, cardFiles[2]) }!)       // war unbewertet → 4★
        try cr.save()
        check(try fm.contentsOfDirectory(atPath: card.path).sorted() == before, "Karte unverändert")
        let cr2 = CardRatings(id: CardRatings.cardID(cardRoot!), directory: cdir)
        check(cr2.entries.count == 2, "Sterne wieder geladen")
        var oc = o
        oc.backup = nil
        oc.ratingLookup = cr2.lookup
        let cplan = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Karte-{iseq}", options: oc)
        let picked = Set(cplan.items.map { $0.source.resolvingSymlinksInPath().lastPathComponent })
        check(!picked.contains(cardFiles[0].lastPathComponent) && !picked.contains(jpg.lastPathComponent)
              && picked.contains(cardFiles[2].lastPathComponent),
              "Import folgt den Sternen der Karte: \(picked.sorted())")
        check(cplan.items.first { same($0.source, cardFiles[2]) }?.rating == 4, "4★ kommt ins XMP")
        var os = oc
        os.minStars = 0
        os.only = [cardFiles[1]]
        check(SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: os).items.count == 1,
              "nur Auswahl")
        // Sterne einzeln ankreuzen: nur 1★ (sonst nie importiert) und nur 4★.
        var oset = oc
        oset.stars = [1]
        let one = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: oset)
        check(one.items.map { $0.source.resolvingSymlinksInPath().lastPathComponent }.contains(cardFiles[0].lastPathComponent)
              && !one.items.contains { same($0.source, cardFiles[2]) }, "Filter nur 1★")
        oset.stars = [4]
        check(SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: oset)
              .items.allSatisfy { $0.rating == 4 }, "Filter nur 4★")
        // Ordner wie eine Karte sichten: eigene Bewertungsdatei, nur wenn schon gesichtet.
        check(CardRatings.forSource(dir) == nil, "ungesichteter Ordner ohne Bewertungen")

        // Import-Protokoll: zweiter Import derselben Karte überspringt alles, ohne Nummern zu verbrauchen.
        let logURL = dir.appendingPathComponent("Importe.json")
        var ol = o
        ol.backup = nil
        ol.importLog = ImportLog(url: logURL)
        let lp1 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-1", options: ol)
        _ = try lp1.run()
        ol.importLog = ImportLog(url: logURL)
        check(ol.importLog!.entries.count == lp1.toCopy, "Protokoll: \(lp1.toCopy) Einträge")
        let lp2 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-2", options: ol)
        check(lp2.toCopy == 0 && lp2.alreadyImported == lp1.toCopy && lp2.nextSeqn == o.seqn,
              "zweiter Import: alles schon importiert, keine Nummer verbraucht")
        try fm.removeItem(at: lp1.items[0].target)
        let lp3 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-3", options: ol)
        check(lp3.toCopy == 1, "gelöschte Kopie wird wieder importiert")
        // Zeitzonenwechsel (z. B. Bretagne UTC+0 -> MEZ UTC+1 = 3600 s): bleibt als importiert erkannt.
        var tzLog = ImportLog(url: dir.appendingPathComponent("Importe-TZ.json"))
        let tzTarget = lp1.items[1].target
        tzLog.add(key: "DSC_4914.DNG|1794396557|25339563", target: tzTarget)
        check(tzLog.target(forKey: "DSC_4914.DNG|1794392957|25339563") == tzTarget,
              "Zeitzonen-Versatz (+1h) wird als schon importiert erkannt")
        check(tzLog.target(forKey: "DSC_4914.DNG|1794392958|25339563") == nil,
              "nicht-zeitzonenartiger Versatz wird nicht verwechselt")

        // Vorgaben: Zähler bleiben, Rest kommt aus der Vorgabe.
        let pdir = dir.appendingPathComponent("Vorgaben")
        var ps = IngestSettings(); ps.sessionName = "X-{event}"; ps.seqn = "0001"
        var pm = MetadataTemplate(); pm[.event] = "Island"; pm.enabled = [.event]
        try IngestPreset(settings: ps, metadata: pm).save(as: "Reise", in: pdir)
        var cs = IngestSettings(); cs.seqn = "0123"
        var cm = MetadataTemplate(); cm.recents[.city] = ["Paris"]
        IngestPreset.load("Reise", in: pdir)!.apply(to: &cs, &cm)
        check(IngestPreset.names(in: pdir) == ["Reise"] && cs.sessionName == "X-{event}" && cs.seqn == "0123"
              && cm[.event] == "Island" && cm.recents[.city] == ["Paris"], "Vorgabe laden behält Zähler und Verlauf")

        // Export: IPTC in JPEG und TIFF, ohne neu zu kodieren.
        for ext in ["jpg", "tif", "heic", "png"] {
            let out = dir.appendingPathComponent("export." + ext)
            let th = Thumbnail.make(cardFiles[0], maxPixel: 600)!
            let d = CGImageDestinationCreateWithURL(out as CFURL, ["jpg": "public.jpeg", "tif": "public.tiff", "heic": "public.heic", "png": "public.png"][ext]! as CFString, 1, nil)!
            CGImageDestinationAddImage(d, th, nil); CGImageDestinationFinalize(d)
            let before = try Data(contentsOf: out).count
            try XMPSidecar.embed([.event: "Grünfink", .keywords: "Voegel, Morgen", .city: "Musterstadt"],
                                 created: Date(timeIntervalSince1970: 1_791_000_000), into: out)
            let src = CGImageSourceCreateWithURL(out as CFURL, nil)!
            let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil)!
            check(XMPSidecar.strings(m, "Iptc4xmpExt:Event") == ["Grünfink"] && XMPSidecar.strings(m, "dc:subject") == ["Voegel", "Morgen"]
                  && XMPSidecar.strings(m, "photoshop:City") == ["Musterstadt"] && CGImageSourceGetCount(src) == 1,
                  "Export \(ext): IPTC eingebettet (\(before) → \(try Data(contentsOf: out).count) Bytes)")
        }

        // Aufnahmeinfo und RAW in voller Größe.
        let info = PhotoInfo.read(srcs[0])!
        print("  Info:", info.program ?? "-", info.focusMode ?? "-", info.whiteBalance ?? "-")
        check(info.program != nil && info.focusMode != nil && info.whiteBalance != nil, "Programm, Fokus, Weißabgleich")
        let t0 = Date()
        let full = Thumbnail.fullResolution(srcs[0])!, jpgFull = Thumbnail.make(srcs[0], maxPixel: 20000)!
        print(String(format: "  RAW %d×%d in %.2f s, eingebettetes JPEG %d×%d", full.width, full.height, Date().timeIntervalSince(t0), jpgFull.width, jpgFull.height))
        check(abs(full.width - jpgFull.width) < 64 && abs(full.height - jpgFull.height) < 64, "RAW und JPEG gleich groß und gleich ausgerichtet")

        // Zweiter Import an dasselbe Ziel: eigener Ordner mit _2.
        let again = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o)
        check(again.newSessionRoot!.lastPathComponent == plan.newSessionRoot!.lastPathComponent + "_2", "vorhandener Ordner → _2")
        print("ok")

    case "c1-read":
        guard let first = args.first else { fail(usage) }
        let base = URL(fileURLWithPath: first)
        let t0 = Date()
        let found = ForeignSession.findSessions(under: base)
        print("\(found.count) Fremd-Sessions (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s)")
        for f in found.prefix(found.count == 1 ? 1 : 200) {
            let c = try? ForeignSession.collections(db: f.database, root: f.root)
            print("  \(f.name): \(c?.imageCount ?? -1) Bilder, Alben \(c?.albums.map { "\($0.name) (\($0.files.count))" } ?? []), "
                  + "intelligent \(c?.smartAlbums.map(\.name) ?? []), nicht abbildbar \(c?.skipped ?? [])\(f.adopted ? " · übernommen" : "")")
        }
        // Eine Session im Detail: Sterne/Etikett aus fremder Session gegen XMP.
        guard found.count == 1, let f = found.first else { break }
        let t1 = Date()
        let files = Session.imagesRecursive(in: f.root.appendingPathComponent("Capture"))
            + Library.imageFiles(in: f.root.appendingPathComponent("Selects"))
        let infos = Library.scan(files)
        var stars = [Int: Int](), labels = [String: Int](), fromC1 = 0, differ = 0
        for i in infos {
            let r = Library.rating(for: i)
            stars[r.stars, default: 0] += 1
            labels[r.label ?? "–", default: 0] += 1
            if let cos = ForeignSession.settingsURL(for: i.url), let c = ForeignSession.rating(settings: cos) {
                fromC1 += 1
                if c != r { differ += 1 }
            }
        }
        print("\(infos.count) Bilder gelesen in \(String(format: "%.1f", Date().timeIntervalSince(t1))) s, \(fromC1) mit Fremd-Einstellungen, \(differ) davon mit neuerem XMP")
        print("  Sterne: \(stars.sorted { $0.key < $1.key }.map { "\($0.key)★ \($0.value)" }.joined(separator: ", "))")
        print("  Etiketten: \(labels.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        if let c = try? ForeignSession.collections(db: f.database, root: f.root) {
            for a in c.albums {
                let missing = a.files.filter { !FileManager.default.fileExists(atPath: $0.path) }
                print("  Album \(a.name): \(a.files.count) Bilder, \(missing.count) nicht gefunden\(missing.first.map { " (z. B. \($0.path))" } ?? "")")
            }
        }

    case "session-test":
        let srcs = args.map(url)
        guard srcs.count >= 3 else { fail("mindestens 3 Bilder") }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("lp-session-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func check(_ ok: Bool, _ what: String) { print(ok ? "✓" : "✗", what); if !ok { fail("SESSION FEHLER: \(what)") } }
        // Karte mit zwei DCIM-Ordnern, gleicher Dateiname in beiden (Zählerüberlauf).
        let card = dir.appendingPathComponent("Karte/DCIM")
        for (i, s) in srcs.enumerated() {
            let sub = card.appendingPathComponent(i == srcs.count - 1 ? "101NZ_8" : "100NZ_8")
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            let name = i == srcs.count - 1 ? srcs[0].lastPathComponent : s.lastPathComponent
            try fm.copyItem(at: s, to: sub.appendingPathComponent(name))
        }
        try Library.setRating(Rating(stars: 5, label: "Grün"), for: card.appendingPathComponent("100NZ_8/" + srcs[0].lastPathComponent))

        var s = try Session.create(name: "Test: Dolomiten", in: dir)
        check(s.name == "Test- Dolomiten", "Name gesäubert (\(s.name))")
        for r in SessionFolderRole.allCases { check(fm.fileExists(atPath: s.url(r).path), "Ordner \(r.defaultName)") }
        check(s.manifest.smartAlbums.count == 4, "Vorlage Standard: 4 intelligente Alben")

        var o = SessionImport.Options()
        o.folder = "{datum}"
        o.backup = dir.appendingPathComponent("Backup")
        let plan = SessionImport.plan(source: card.deletingLastPathComponent(), session: s, options: o)
        let names = Set(plan.items.map(\.target.path))
        check(plan.items.count == srcs.count && names.count == srcs.count, "Import-Plan ohne Namenskonflikt")
        let imported = try plan.run()
        check(imported.count == srcs.count, "\(imported.count) importiert")
        if let f = plan.folders.first, o.setAsCapture { try s.setFolder(.capture, f) }
        print("  Capture-Ordner:", s.manifest.folders[.capture]!)
        check(s.url(.capture).deletingLastPathComponent().path == s.baseURL(.capture).path, "Capture-Unterordner")
        check(fm.fileExists(atPath: o.backup!.appendingPathComponent(plan.items[0].target.deletingLastPathComponent().lastPathComponent).path),
              "Sicherungskopie")
        let again = SessionImport.plan(source: card.deletingLastPathComponent(), session: s, options: o)
        check(again.toCopy == 0, "zweiter Import überspringt alles")

        // Drag & Drop aus dem Finder: einzelne Datei + Ordner, in einen Capture-Unterordner.
        let drop = dir.appendingPathComponent("Finder")
        try fm.createDirectory(at: drop.appendingPathComponent("Tag2"), withIntermediateDirectories: true)
        try fm.copyItem(at: srcs[0], to: drop.appendingPathComponent("A_" + srcs[0].lastPathComponent))
        try fm.copyItem(at: srcs[1], to: drop.appendingPathComponent("Tag2/B_" + srcs[1].lastPathComponent))
        try "x".write(to: drop.appendingPathComponent("Tag2/notiz.txt"), atomically: true, encoding: .utf8)
        var od = SessionImport.Options(); od.folder = ""
        let sub = s.url(.capture)
        let dplan = SessionImport.plan(dropped: [drop.appendingPathComponent("A_" + srcs[0].lastPathComponent),
                                                 drop.appendingPathComponent("Tag2"), imported[0]],
                                       session: s, options: od, into: sub)
        check(dplan.items.count == 2 && dplan.items.allSatisfy { $0.target.deletingLastPathComponent() == sub },
              "Ablage: 2 Fotos in den gezeigten Ordner, Textdatei und Session-Datei ausgelassen")
        let dropped = try dplan.run()
        try dropped.forEach { try fm.removeItem(at: $0) }

        let all = s.allImages()
        check(all.count == srcs.count, "Session findet \(all.count) Bilder")
        let rated = imported.first { Library.rating(at: $0).stars == 5 }
        check(rated != nil, "XMP-Sidecar mitkopiert")

        // Album, dann nach Selects: Album zeigt auf neuen Ort.
        let album = try s.addAlbum("Instagram", files: [rated!])
        let proj = Project(series: Series(photos: [PhotoInfo.read(rated!)!, PhotoInfo.read(imported[1])!], kind: .focus, roles: [.base, .focus]))
        let pkg = s.newProjectURL(name: proj.name)
        try proj.save(to: pkg)
        let moved = try s.moveToSelects([rated!])
        let sel = moved[rated!.standardizedFileURL]!
        check(fm.fileExists(atPath: sel.path) && Library.rating(at: sel).stars == 5, "nach Selects samt Sidecar")
        check(s.albumFiles(album.id) == [sel], "Album folgt der Datei")
        let picks = s.manifest.smartAlbums.first { $0.name == "Picks 4+" }!
        check(s.smartAlbumFiles(picks.id).map(\.lastPathComponent) == [sel.lastPathComponent], "intelligentes Album Picks 4+")

        // Papierkorb und Wiederherstellen.
        let t = try s.moveToTrash([imported[1]])
        let inTrash = t[imported[1].standardizedFileURL]!
        check(s.trashImages().count == 1 && !s.allImages().contains(inTrash), "im Papierkorb, nicht mehr in der Session")
        var reloaded = try Project.load(from: pkg)
        let n = s.relink(&reloaded)
        check(n == 2 && reloaded.frames.allSatisfy { fm.fileExists(atPath: $0.url.path) }, "Variante findet verschobene RAWs (\(n))")
        let back = try s.restore([inTrash])
        check(back.values.first?.deletingLastPathComponent().path == imported[1].deletingLastPathComponent().path, "an Herkunft zurück")
        check(s.manifest.trashOrigins.isEmpty, "Herkunft vergessen")

        // Ausgabe-Benennung.
        s.manifest.naming.outputFolder = "{format}"
        let out1 = s.outputURL(project: "Zinnen", format: "JPEG", ext: "jpg")
        try fm.createDirectory(at: out1.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: out1)
        let out2 = s.outputURL(project: "Zinnen", format: "JPEG", ext: "jpg")
        check(out1.lastPathComponent == "Zinnen.jpg" && out2.lastPathComponent == "Zinnen_2.jpg"
              && out1.deletingLastPathComponent().lastPathComponent == "JPEG", "Ausgabe Output/JPEG/Zinnen(_2).jpg")

        // Export-Rezepte: Unterordner pro Durchgang, darunter der Ordner des Rezepts.
        s.manifest.naming.outputFolder = "Auftrag {variante}"
        let web = ExportRecipe.defaults.first { $0.name == "Web" }!
        let out3 = s.outputURL(project: "Zinnen", format: web.format.title, ext: web.format.fileExtension,
                               recipe: web.name, recipeFolder: web.folder)
        check(s.store(out3) == "Output/Auftrag Zinnen/Web/Zinnen.jpg", "Rezept-Ordner \(s.store(out3))")
        let out4 = s.outputURL(project: "Zinnen", format: "TIFF", ext: "tif", recipe: "Druck A3", recipeFolder: "{rezept}")
        check(s.store(out4) == "Output/Auftrag Zinnen/Druck A3/Zinnen.tif", "Platzhalter {rezept}")
        check(s.outputSubfolders().contains("JPEG"), "vorhandene Unterordner von Output")
        var book = ExportRecipeBook()
        book.recipes[2].enabled = true
        book.add()
        book.revealAfterExport = true
        let bookURL = dir.appendingPathComponent("Export-Rezepte.json")
        try book.save(to: bookURL)
        let book2 = ExportRecipeBook.load(from: bookURL)
        check(book2 == book && book2.recipes.count == 5 && book2.enabled.map(\.name) == ["TIFF 16 Bit", "Web"]
              && book2.recipes[book2.selectedIndex].name == "TIFF 16 Bit Kopie", "Rezepte sichern und laden")
        s.manifest.naming.outputFolder = ""

        // Wieder öffnen (Ordner und Datei), verschoben.
        try s.save()
        let movedRoot = dir.appendingPathComponent("Archiv")
        try fm.createDirectory(at: movedRoot, withIntermediateDirectories: true)
        try fm.moveItem(at: s.root, to: movedRoot.appendingPathComponent(s.root.lastPathComponent))
        let s2 = try Session.open(movedRoot.appendingPathComponent(s.root.lastPathComponent))
        var m2 = s2.manifest
        m2.created = s.manifest.created   // ISO 8601 ohne Sekundenbruchteile
        check(m2 == s.manifest && s2.albumFiles(album.id).count == 1, "Session verschoben und wieder geöffnet")
        let tpl = s2.makeTemplate(name: "Tour")
        check(tpl.folderNames["capture"] == "Capture" && tpl.albumNames == ["Instagram"], "Vorlage aus Session")

        // Fremd-Session übernehmen.
        let c1 = dir.appendingPathComponent("C1 Job")
        for f in ["Capture", "Selects", "Output", "Trash"] {
            try fm.createDirectory(at: c1.appendingPathComponent(f), withIntermediateDirectories: true)
        }
        try Data().write(to: c1.appendingPathComponent("C1 Job.cosessiondb"))
        let cap = c1.appendingPathComponent("Capture/" + srcs[2].lastPathComponent)
        try fm.copyItem(at: srcs[2], to: cap)
        let cos = c1.appendingPathComponent("Capture/CaptureOne/Settings153/" + srcs[2].lastPathComponent + ".cos")
        try fm.createDirectory(at: cos.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: cos)
        var s3 = try Session.open(c1)
        check(fm.fileExists(atPath: c1.appendingPathComponent("C1 Job.lpsession").path) && s3.allImages().count == 1,
              "Fremd-Session übernommen")
        try s3.moveToSelects([cap])
        check(fm.fileExists(atPath: c1.appendingPathComponent("Selects/CaptureOne/Settings153/" + srcs[2].lastPathComponent + ".cos").path),
              "Fremd-Einstellungen wandern mit")
        let emptied = try s3.emptyTrash()
        check(emptied == 0, "leerer Papierkorb")
        print("ok")

    default:
        fail(usage)
    }
} catch {
    fail("Fehler: \(error)")
}
