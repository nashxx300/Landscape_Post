import CoreImage
import Foundation
import LandscapeCore
import Metal

// KI-Modelle laden und ihre Ergebnisse ansehen.

func modelInstallCommand(_ args: [String]) throws {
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
}

func segmentCommand(_ args: [String]) throws {
    guard args.count >= 3 else { fail(usage) }
    let u = url(args[0]), dir = url(args[1])
    try createFolder(dir)
    let box = args.dropFirst(2).first { $0.hasPrefix("box:") }.map { a -> SelectBox in
        let f: [Double] = a.dropFirst(4).split(separator: ",").map { parsed(String($0)) }
        guard f.count == 4 else { fail("Rahmen als box:x0,y0,x1,y1 angeben") }
        return SelectBox(x0: f[0], y0: f[1], x1: f[2], y1: f[3])
    }
    let pts = args.dropFirst(2).filter { !$0.hasPrefix("box:") }.map { a -> SelectPoint in
        let f = a.split(separator: ",").map(String.init)
        guard f.count >= 2 else { fail("Punkt als x,y oder x,y,- angeben") }
        return SelectPoint(x: parsed(f[0]), y: parsed(f[1]), positive: f.count < 3)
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
        drawMask(m, into: view, mode: 0)
        try writePreview(view, maxSide: 1600, to: dir.appendingPathComponent("\(name)-objekt-\(k).png"))
        if k == pts.count {
            let v = ctx.makeTexture(m.width, m.height)
            drawMask(m, into: v, mode: 1)
            try writePreview(v, maxSide: 4096, to: dir.appendingPathComponent("\(name)-objekt-maske.png"))
            // Wie im Werkzeug: leere Ebene, gemalte Maske = Auswahl, Belichtung −1.
            var adj = Adjustment.layer(filled: false, name: "Objekt")
            adj.hasPaintMask = true
            adj.local.exposure = -1
            let engine = LightEngine(developer: dev)
            engine.setSize(t.width, t.height)
            engine.setPaintMask(adj, m)
            let res = try engine.apply(t, [adj])
            try writePreview(res, maxSide: 1600, to: dir.appendingPathComponent("\(name)-objekt-ebene.png"))
        }
    }
}

func depthCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    let dir = url(args.last!)
    try createFolder(dir)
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
            drawMask(tex, into: v, mode: 1)
            try writePreview(v, maxSide: 4096, to: dir.appendingPathComponent(name + suffix + ".png"))
        }
        let view = ctx.copy(t)
        drawMask(m, into: view, mode: 0)
        try writePreview(view, maxSide: 1600, to: dir.appendingPathComponent(name + "-tiefe-overlay.png"))
        // Durch die LightEngine: Ebene „Nur Hintergrund (KI-Tiefe)“, Belichtung +1, als Maske schwarz-weiß.
        var adj = Adjustment(kind: .local)
        adj.local.exposure = 1
        adj.mask.useAIDepth(near: false)
        adj.mask.shape = .full
        let engine = LightEngine(developer: dev)
        let res = try engine.apply(t, [adj])
        try writePreview(res, maxSide: 1600, to: dir.appendingPathComponent(name + "-hintergrund-hell.png"))
        let mk = try engine.apply(t, [adj], view: .maskOnly(adj.id))
        try writePreview(mk, maxSide: 1600, to: dir.appendingPathComponent(name + "-hintergrund-maske.png"))
        print(String(format: "%@: Modell %.0f ms, mit Kante %.0f ms (%d×%d)", name, t1.timeIntervalSince(t0) * 1000,
                     t2.timeIntervalSince(t1) * 1000, m.width, m.height))
    }
}
