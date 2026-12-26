import Foundation
import LandscapeCore
import simd

// Ausrichten und Aufnahmen einer Variante prüfen.

func localAlignCommand(_ args: [String]) throws {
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
            try createFolder(d)
            for (tag, pp) in [("vorher", p), ("nachher", q)] {
                try writePreview(try engine.render(pp, view: .difference(id)), maxSide: 1400,
                                          to: d.appendingPathComponent("\(i)-\(tag).png"))
            }
        }
        print(String(format: "%@: Abweichung %.4f → %.4f, max. %.1f px, %.0f ms", p.frame(p.layers[i].frameID)!.info.fileName,
                     e0, e1, q.layers[i].localWarp!.maxShift(width: engine.fullBaseWidth, height: engine.fullBaseHeight), Date().timeIntervalSince(t0) * 1000))
    }
}

func framesTestCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    var p = try Project.load(from: url(args[0]))
    let engine = CompositeEngine(workSide: 2000)
    p = try engine.build(p)
    let check = Checks()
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
    check.finish()
}

func pointsTestCommand(_ args: [String]) throws {
    guard let pkg = args.first.map(url) else { fail(usage) }
    var p = try Project.load(from: pkg)
    let engine = CompositeEngine(workSide: 3000)
    if p.layers.isEmpty { p = try engine.build(p) }
    _ = try engine.render(p)
    let W = engine.fullBaseWidth, H = W * Double(engine.height) / Double(engine.width)
    let check = Checks()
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
    check.finish()
}

func alignReportCommand(_ args: [String]) throws {
    guard let pkg = args.first.map(url) else { fail(usage) }
    var p = try Project.load(from: pkg)
    let engine = CompositeEngine(workSide: 3000)
    if p.layers.isEmpty { p = try engine.build(p) } else { engine.loadMasks(p, from: pkg) }
    let dir = args.count > 1 ? url(args[1]) : nil
    if let dir { try createFolder(dir) }
    for (k, l) in p.layers.enumerated().dropFirst() {
        let t0 = Date()
        let r = try engine.alignResidual(p, layer: l.id)
        let name = p.frame(l.frameID)?.info.fileName ?? "?"
        print(String(format: "%02d %@  %@  [%@]  messbar %.0f %%  Faktor %.2f  %.0f ms", k, name, r.summary, "\(r.rating)",
                     r.measuredFraction * 100, engine.exposureGain(p, layer: k), Date().timeIntervalSince(t0) * 1000))
        guard let dir else { continue }
        for (tag, c) in [("ueberblenden", AlignCompare.blend(0.5)), ("kanten", .edges), ("differenz", .difference), ("ebene", .layer)] {
            try writePreview(try engine.render(p, view: .align(l.id, c)), maxSide: 1600,
                                      to: dir.appendingPathComponent(String(format: "%02d-%@.png", k, tag)))
        }
        let tinted = try engine.render(p, view: .align(l.id, .blend(0.5)))
        engine.tintResidual(tinted, r)
        try writePreview(tinted, maxSide: 1600, to: dir.appendingPathComponent(String(format: "%02d-restfehler.png", k)))
    }
    if let dir {
        try writePreview(try engine.render(p, view: .align(p.layers[0].id, .base)), maxSide: 1600,
                                  to: dir.appendingPathComponent("00-basis.png"))
    }
}
