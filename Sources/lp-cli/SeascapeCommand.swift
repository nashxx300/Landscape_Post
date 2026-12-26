import Foundation
import LandscapeCore
import Metal

// `seascape`: Stapelmodi, Momentpinsel, Feinausrichten, Sonnenstern, Tiefenmaske und Export an einer Variante.

private struct SeascapeRun {
    let engine = CompositeEngine(workSide: 3000)
    let dir: URL
    let png: PreviewFolder
    var p: Project

    mutating func build() throws {
        let t0 = Date()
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
    }

    func renderStackModes() throws {
        // Stapelmodi
        if let si = p.layers.firstIndex(where: { $0.stack != nil }) {
            for mode in StackBlend.allCases {
                var q = p
                q.layers[si].stack!.mode = mode
                let t0 = Date()
                let out = try engine.render(q, view: .source(q.layers[si].id))
                print(String(format: "  Stapel %@: %.0f ms", mode.title, Date().timeIntervalSince(t0) * 1000))
                try png(out, "stapel-" + mode.rawValue)
            }
            var q = p
            q.layers[si].stack!.members[1].included = false
            let t0 = Date()
            _ = try engine.render(q, view: .source(q.layers[si].id))
            print(String(format: "  Stapel ohne 2. Aufnahme: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        }
    }

    mutating func paintMomentBrush() throws {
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
    }

    mutating func refineTopAlignment() throws {
        // Feinausrichten: oberste Ebene künstlich verschieben, dann automatisch zurück
        if p.layers.count >= 2 {
            let i = p.layers.count - 1
            let id = p.layers[i].id
            let before = p.layers[i].nudge
            let r0 = try engine.refineAlignment(p, layer: id)
            print(String(format: "  Feinausrichten (unverändert): %+.2f %+.2f px, Korrelation %.3f", r0.nudge[0] - before[0], r0.nudge[1] - before[1], r0.score))
            p.layers[i].nudge = [before[0] + 7.3, before[1] - 4.6]
            try png(try engine.render(p, view: .difference(id)), "differenz-verschoben")
            let t0 = Date()
            let r = try engine.refineAlignment(p, layer: id)
            print(String(format: "  Feinausrichten nach +7,3/−4,6 px: neu %+.2f %+.2f (Ziel %+.2f %+.2f), Korrelation %.3f, %.0f ms",
                         r.nudge[0], r.nudge[1], r0.nudge[0], r0.nudge[1], r.score, Date().timeIntervalSince(t0) * 1000))
            p.layers[i].nudge = r.nudge
            try png(try engine.render(p, view: .difference(id)), "differenz-ausgerichtet")
        }
    }

    mutating func insertSunstar() throws {
        // Sonnenstern: oberste Ebene als Sonnenstern einsetzen
        if let l = p.layers.last, p.layers.count >= 2 {
            let pt = try engine.insertSunstar(p, layer: l.id)
            if let i = p.layers.firstIndex(where: { $0.id == l.id }) { p.layers[i].hasMask = true }
            print(String(format: "  Sonnenstern bei %.0f / %.0f", pt.x, pt.y))
            try png(try engine.render(p, view: .maskOverlay(l.id)), "sonnenstern-maske")
        }
    }

    func renderDepthMask() throws {
        // Tiefenmaske (Station 4) auf dem Ergebnis
        let comp = try engine.render(p)
        let light = LightEngine()
        light.fullScale = engine.fullScale
        let depth = Adjustment(kind: .depthMask)
        let t0 = Date()
        try png(try light.apply(comp, [depth]), "tiefenmaske")
        print(String(format: "  Tiefenmaske: %.0f ms", Date().timeIntervalSince(t0) * 1000))
        try png(try light.apply(comp, [depth], view: .maskOnly(depth.id)), "tiefenmaske-maske", 800)
        try png(comp, "tiefenmaske-vorher")
    }

    func saveAndExport(to pkg: URL) throws {
        try p.save(to: pkg)
        try engine.saveMasks(p, to: pkg)
        // Export in voller Auflösung (Stapel werden voll gerechnet)
        let t0 = Date()
        let full = CompositeEngine(workSide: nil)
        let tex = try full.renderFull(p, masks: engine.masks) { print("  " + $0) }
        let crop = engine.autoCrop(p, aspect: .r3x2)
        let exported = dir.appendingPathComponent("export.jpg")
        try ExportTarget(originals: p.frames.map(\.url)).check(exported)
        try ctx.export(tex, crop: crop, options: { var o = ExportOptions(); o.format = .jpeg; o.longSide = 3000; return o }(),
                       to: exported)
        print(String(format: "  Export %d × %d in %.1f s, Zuschnitt %.3f %.3f %.3f %.3f", tex.width, tex.height,
                     Date().timeIntervalSince(t0), crop.x, crop.y, crop.width, crop.height))
    }
}

func seascapeCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let pkg = url(args[0])
    let dir = url(args[1])
    try createFolder(dir)
    var run = SeascapeRun(dir: dir, png: PreviewFolder(dir: dir, maxSide: 1600), p: try Project.load(from: pkg))
    try run.build()
    try run.renderStackModes()
    try run.paintMomentBrush()
    try run.refineTopAlignment()
    try run.insertSunstar()
    try run.renderDepthMask()
    try run.saveAndExport(to: pkg)
}
