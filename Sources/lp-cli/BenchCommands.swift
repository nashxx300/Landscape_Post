import CoreImage
import Foundation
import LandscapeCore
import Metal

// Speicherbudget und Renderzeiten messen.

func budgetCommand(_ args: [String]) throws {
    print("RAM jetzt: \(MemoryBudget.physical >> 30) GB → Budget \(MemoryBudget.bytes >> 30) GB")
    for gb in [8.0, 16, 24, 36, 64] {
        setenv("LP_MEMORY_GB", String(gb), 1)
        let sides = [1, 5, 10, 20, 40].map { "\($0): \(MemoryBudget.workSide(frames: $0))" }
        print(String(format: "%3.0f GB  ", gb) + sides.joined(separator: "  "))
    }
}

func dragBenchCommand(_ args: [String]) throws {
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
}

func paintBenchCommand(_ args: [String]) throws {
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
        let maxDiff = maxByteDifference(a, c)
        let sorted = times.dropFirst().sorted()
        print(String(format: "Malen auf Ebene %2d: Median %.1f ms (erster Strich %.1f ms, ohne Zwischenspeicher %.1f ms), Abweichung %d",
                     k, sorted[sorted.count / 2], times[0], fullMs, maxDiff))
    }
}
