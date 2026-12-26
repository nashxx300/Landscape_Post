import CoreImage
import Foundation
import LandscapeCore
import LandscapeEditor
import Metal
import simd

// `refine`: lokale Verformung, Ebenenkurve, Maske verfeinern, Aufhellen/Abdunkeln und Stempel.

func refineCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let src = url(args[0])
    let dir = url(args[1])
    try createFolder(dir)
    // `--staerken 0.06,0.12,0.3`: nur „Lokal ausrichten“ für mehrere Beulenstärken messen (je ein Paket, das sich
    // mit `local-align` auch von einer älteren Fassung messen lässt).
    if let strengths = option("--staerken", in: args) {
        try measureBumpStrengths(strengths, src: src, dir: dir)
        return
    }
    // `--wellen 0.5,1,2`: bekannte, weiche Verformung (größter Versatz in % der Breite) – misst den Fehler gegen
    // die Wahrheit.
    if let waves = option("--wellen", in: args) {
        try measureWaves(waves, src: src, dir: dir)
        return
    }
    var run = try RefineRun(src: src, dir: dir)
    try run.alignLocally()
    let same = try run.crossCheckIdentical(src)
    let plainLuma = try run.testLayerCurve()
    try run.testMaskRefinement()
    try run.testLightenDarken(plainLuma: plainLuma)
    try run.testHaloStamp(on: same)
}

/// Basis und eine verformte Fassung als Variante.
private func waveProject(_ src: URL, _ other: URL, name: String) -> Project {
    Project(series: Series(photos: Library.scan([src, other]), kind: .focus, roles: [.base, .wave]), name: name)
}

/// Verbeulte Kopie schreiben: eine lokale Verformung, die eine Homographie nicht ausgleichen kann.
private func writeBumped(_ ci: CIImage, strength: Double, to file: URL) throws {
    let e = ci.extent
    let bump = ci.applyingFilter("CIBumpDistortion", parameters: [
        "inputCenter": CIVector(x: e.width * 0.3, y: e.height * 0.35), "inputRadius": e.width * 0.22, "inputScale": strength])
        .cropped(to: e)
    try ctx.ciContext.writeTIFFRepresentation(of: bump, to: file, format: .RGBA16, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}

private func measureBumpStrengths(_ list: String, src: URL, dir: URL) throws {
    let ci = try ImageLoader.loadCIImage(src)
    for strength in list.split(separator: ",").compactMap({ Double($0) }) {
        let distorted = dir.appendingPathComponent("verbeult-\(strength).tif")
        try writeBumped(ci, strength: strength, to: distorted)
        var p = waveProject(src, distorted, name: "staerke")
        let engine = CompositeEngine(workSide: 3000)
        p = try engine.build(p)
        try p.save(to: dir.appendingPathComponent("staerke-\(strength).landscape"))
        let id = p.layers[1].id
        engine.fillMask(id, white: true)
        p.layers[1].hasMask = true
        let e0 = try engine.alignmentError(p, layer: id), r0 = try engine.alignResidual(p, layer: id)
        let t = Date()
        let w = try engine.localAlign(p, layer: id)
        let ms = Date().timeIntervalSince(t) * 1000
        var q = p
        q.layers[1].localWarp = w
        let e1 = try engine.alignmentError(q, layer: id), r1 = try engine.alignResidual(q, layer: id)
        let px = w.maxShift(width: engine.fullBaseWidth, height: engine.fullBaseHeight)
        print(String(format: "Stärke %.2f: max. %.1f px (%.2f %% der Breite), %.0f ms; Abweichung %.4f → %.4f; Restversatz 90 %% %.1f → %.1f px",
                     strength, px, px / engine.fullBaseWidth * 100, ms, e0, e1, r0.p90, r1.p90))
    }
}

private func measureWaves(_ list: String, src: URL, dir: URL) throws {
    var plain = waveProject(src, src, name: "welle")
    let make = CompositeEngine(workSide: 3000)
    plain = try make.build(plain)
    let aspect = Double(make.height) / Double(make.width)
    for percent in list.split(separator: ",").compactMap({ Double($0) }) {
        var truth = MeshWarp(cols: 6, rows: 4)
        for n in truth.dx.indices {
            truth.dx[n] = Float(percent / 100 * sin(Double(n) * 0.9 + 0.5) * 0.8)
            truth.dy[n] = Float(percent / 100 * cos(Double(n) * 0.7) * 0.6 / aspect)
        }
        var bent = plain
        bent.layers[1].meshWarp = truth
        let distorted = dir.appendingPathComponent("welle-\(percent).png")
        try writePreview(try make.render(bent, view: .source(bent.layers[1].id)), maxSide: 3000, to: distorted)
        var p = waveProject(src, distorted, name: "welle")
        let engine = CompositeEngine(workSide: 3000)
        p = try engine.build(p)
        // Gemessen wird nur die Verformung: die Lage aus dem Aufbau bleibt außen vor.
        p.layers[1].matrix = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let id = p.layers[1].id
        engine.fillMask(id, white: true)
        p.layers[1].hasMask = true
        let t = Date()
        let w = try engine.localAlign(p, layer: id)
        let ms = Date().timeIntervalSince(t) * 1000
        var errors: [Double] = [], before: [Double] = []
        for g in 0..<(w.cols * w.rows) {
            let at = SIMD2((Double(g % w.cols) + 0.5) / Double(w.cols), (Double(g / w.cols) + 0.5) / Double(w.rows))
            guard at.x > 0.06, at.x < 0.94, at.y > 0.08, at.y < 0.92 else { continue }
            let v = truth.offset(at: at)
            before.append(hypot(v.x, v.y * aspect) * 100)
            errors.append(hypot(Double(w.dx[g]) - v.x, (Double(w.dy[g]) - v.y) * aspect) * 100)
        }
        errors.sort(); before.sort()
        print(String(format: "Welle %.2f %%: Versatz Median %.2f / 90 %% %.2f → Rest Median %.3f / 90 %% %.3f %% der Breite, %.0f ms",
                     percent, before[before.count / 2], before[before.count * 9 / 10], errors[errors.count / 2], errors[errors.count * 9 / 10], ms))
    }
}

private func meanLuma(_ t: MTLTexture) -> Double {
    let img = ctx.previewImage(t, maxSide: 256)
    let d = img.dataProvider!.data! as Data
    var s = 0.0
    for i in stride(from: 0, to: d.count, by: 4) { s += 0.2126 * Double(d[i]) + 0.7152 * Double(d[i + 1]) + 0.0722 * Double(d[i + 2]) }
    return s / Double(d.count / 4) / 255
}

/// Zustand der fünf Prüfschritte an der verbeulten Variante.
private struct RefineRun {
    let engine = CompositeEngine(workSide: 3000)
    let png: PreviewFolder
    var p: Project
    let id: UUID

    init(src: URL, dir: URL) throws {
        png = PreviewFolder(dir: dir, maxSide: 1600)
        // 1. Verbeulte Kopie: lokale Verformung, die eine Homographie nicht ausgleichen kann.
        let ci = try ImageLoader.loadCIImage(src)
        let distorted = dir.appendingPathComponent("verbeult.tif")
        try writeBumped(ci, strength: 0.12, to: distorted)
        p = waveProject(src, distorted, name: "refine")
        p = try engine.build(p)
        id = p.layers[1].id
        engine.fillMask(id, white: true)
        p.layers[1].hasMask = true
    }

    mutating func alignLocally() throws {
        let e0 = try engine.alignmentError(p, layer: id)
        try png(try engine.render(p, view: .difference(id)), "1-differenz-vorher")
        let t0 = Date()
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
                     warp.cols, warp.rows, warp.maxShift(width: engine.fullBaseWidth, height: engine.fullBaseHeight), ms, e0, e1))
    }

    /// Liefert die unverformte Variante samt Engine; der Stempel-Test braucht sie als Bild.
    func crossCheckIdentical(_ src: URL) throws -> (engine: CompositeEngine, project: Project) {
        // Gegenprobe: unverformte Kopie braucht keine Verformung
        var same = waveProject(src, src, name: "gleich")
        let e2 = CompositeEngine(workSide: 3000)
        same = try e2.build(same)
        e2.fillMask(same.layers[1].id, white: true)
        same.layers[1].hasMask = true
        let w0 = try e2.localAlign(same, layer: same.layers[1].id)
        print(String(format: "  Gegenprobe identisches Bild: max. %.2f px", w0.maxShift(width: e2.fullBaseWidth, height: e2.fullBaseHeight)))
        return (e2, same)
    }

    /// Liefert die mittlere Helligkeit ohne Eingriffe.
    mutating func testLayerCurve() throws -> Double {
        // 2. Kurve nur für diese Ebene
        let l0 = meanLuma(try engine.render(p))
        var c = Curves(); c.points[0] = [[0, 0], [0.5, 0.35], [1, 1]]
        p.layers[1].curves = c
        let l1 = meanLuma(try engine.render(p))
        try png(try engine.render(p), "2-kurve")
        print(String(format: "Ebenenkurve: mittlere Helligkeit %.3f → %.3f", l0, l1))
        p.layers[1].curves = nil
        return l0
    }

    mutating func testMaskRefinement() throws {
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
    }

    func testLightenDarken(plainLuma l0: Double) throws {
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
    }

    func testHaloStamp(on same: (engine: CompositeEngine, project: Project)) throws {
        // 5. Stempel Abdunkeln gegen hellen Saum
        let base = try same.engine.render(same.project)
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
    }
}
