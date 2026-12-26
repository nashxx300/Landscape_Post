import Foundation
import LandscapeCore
import Metal
import simd

// Milchstraße: Sternausrichtung und die Bausteine dazu.

func nightCommand(_ args: [String]) throws {
    // Milchstraße: Sterne finden, Himmelsmaske aus Sterndichte, alle Aufnahmen auf die mittlere ausrichten.
    guard args.count >= 3 else { fail(usage) }
    let dir = url(args.last!)
    try createFolder(dir)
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
    drawMask(night.mask, into: view, mode: 0)
    try writePreview(view, maxSide: 4096, to: dir.appendingPathComponent("himmel.png"))
    try writePreview(night.mask, maxSide: 4096, to: dir.appendingPathComponent("himmel-maske.png"))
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
}

func astroCommand(_ args: [String]) throws {
    // Milchstraße-Bausteine in Station 4: Lichtverschmutzung, Sterne verkleinern (vorher/nachher).
    guard args.count >= 2 else { fail(usage) }
    let dir = url(args[1])
    try createFolder(dir)
    var p = try Project.load(from: url(args[0]))
    if args.contains("--milkyway") {
        p.develop = .milkyWay
        if let ev = option("--ev", in: args) { p.develop.exposure = parsed(ev) }
    }
    let engine = CompositeEngine(workSide: 4096)
    engine.loadMasks(p, from: url(args[0]))
    let comp = try engine.render(p)
    let light = LightEngine()
    light.fullScale = engine.fullScale
    light.skyMaskOverride = engine.compositeSkyMask(p)
    print("Himmelsmaske aus Kombinieren:", light.skyMaskOverride != nil)
    let bg = Adjustment(kind: .skyBackground), sr = Adjustment(kind: .starReduce)
    let png = PreviewFolder(dir: dir, maxSide: 4096)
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
}
