import CoreImage
import Foundation
import LandscapeCore
import simd
import Vision

// Serien erkennen, ausrichten, stapeln und vergleichen.

func alignTestCommand(_ args: [String]) throws {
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
}

func stackCommand(_ args: [String]) throws {
    guard args.count >= 3, let mode = ["focus": StackMode.focus, "mean": .mean][args[0]] else { fail(usage) }
    let out = url(args[1])
    var opts = StackOptions()
    opts.mode = mode
    var files: [URL] = []
    var i = 2
    while i < args.count {
        switch args[i] {
        case "--scale": opts.scale = parsed(value(after: i, in: args)); i += 2
        case "--ref": opts.referenceIndex = parsed(value(after: i, in: args)); i += 2
        case "--power": opts.sharpnessPower = parsed(value(after: i, in: args)); i += 2
        case "--no-align": opts.align = false; i += 1
        default: files.append(url(args[i])); i += 1
        }
    }
    files.sort { $0.lastPathComponent < $1.lastPathComponent }
    let protection = ExportTarget(originals: files)
    let preview = out.deletingPathExtension().appendingPathExtension("png")
    try protection.check(out)
    try protection.check(preview)
    let r = try StackPipeline().run(urls: files, options: opts) { print($0) }
    try ctx.exportTIFF(r.image, to: out)
    try writePreview(r.image, maxSide: 1600, to: preview)
    print("Geschrieben: \(out.path)")
}

func synthFocusCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let n = args.count > 2 ? parsed(args[2]) : 4
    let src = try ImageLoader.loadCIImage(url(args[0]))
    let e = src.extent
    let dir = url(args[1])
    try createFolder(dir)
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
}

func compareCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let a = try texture(url(args[0])), b = try texture(url(args[1]))
    print(String(format: "PSNR %.2f dB", try ctx.psnr(a, b)))
}

func scanCommand(_ args: [String]) throws {
    guard let dir = args.first.map(url) else { fail(usage) }
    let t0 = Date()
    let infos = Library.scan(Library.imageFiles(in: dir))
    print(String(format: "%d Dateien gelesen in %.2f s", infos.count, Date().timeIntervalSince(t0)))
    var features: [URL: VNFeaturePrintObservation] = [:]
    var thumbs: [URL: CGImage] = [:]
    if !args.contains("--no-features") {
        let t1 = Date()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: infos.count) { i in
            guard let th = Thumbnail.make(infos[i].url, maxPixel: 360),
                  let f = SeriesDetector.featurePrint(th) else { return }
            lock.lock(); features[infos[i].url] = f; thumbs[infos[i].url] = th; lock.unlock()
        }
        print(String(format: "Merkmale in %.2f s", Date().timeIntervalSince(t1)))
    }
    var prev: PhotoInfo?
    for s in SeriesGrouping.detect(infos, features: features, thumbnails: thumbs) {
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
}

func panoCheckCommand(_ args: [String]) throws {
    // Verschiebung benachbarter Aufnahmen (Anteil der Bildbreite): ab 0,15 verschiedene Ausschnitte.
    let imgs = args.map(url).compactMap { PanoramaCheck.thumbnail($0) }
    for (k, d) in PanoramaCheck.neighbourShifts(imgs).enumerated() {
        print("\(k)→\(k + 1): " + (d.map { String(format: "%.3f", $0) } ?? "nicht ausrichtbar"))
    }
    print(PanoramaCheck.looksLikePanorama(imgs) ? "Panorama" : "gleicher Ausschnitt")
}
