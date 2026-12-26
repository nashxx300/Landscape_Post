import CoreImage
import Foundation
import LandscapeCore
import LandscapeEditor
import Metal

// `editor-test`: LandscapeEditor ohne Oberfläche – Variante öffnen, Ebenen-Befehle, Rückgängig, Speichern.

func editorTestCommand(_ args: [String]) throws {
    let pkg = FileManager.default.temporaryDirectory.appendingPathComponent("lp-editor-test.landscape")
    try? FileManager.default.removeItem(at: pkg)
    if let src = args.first {
        try FileManager.default.copyItem(at: url(src), to: pkg)
    } else {
        try editorTestVariant(at: pkg)
    }
    try MainActor.assumeIsolated {
        let doc = Document()
        var errors: [String] = []
        doc.report = { errors.append($0) }
        doc.open(try Project.load(from: pkg), at: pkg)
        doc.light.setSize(400, 300)   // sonst setzt das erst das Rendern
        let ed = LayerEditor(doc)
        var selections = 0
        ed.onSelect = { _ in selections += 1 }
        let check = Checks()
        checkMaskVisibility(check)
        let n0 = ed.layers.count
        let first = checkLayerCommands(ed, startCount: n0, check)
        checkUndo(doc, ed, startCount: n0, check)
        try checkSaveAndReload(doc, ed, painted: first, at: pkg, check)
        let layerID = checkParameters(doc, ed, check)
        checkCommandCatalog(ed, layer: layerID, check)
        let canvas = checkRadialShape(doc, ed, check)
        checkCanvasTools(doc, ed, canvas, layer: layerID, check)
        checkBackgroundRendering(doc, ed, canvas.editor, layer: first, check)
        check(errors.isEmpty, "keine Fehlermeldungen \(errors)")
        check(selections > 0, "Auswahl-Hook lief \(selections) ×")
        check.finish(removing: pkg)
    }
}

/// Kleine Variante für `editor-test`: ein erzeugtes Bild mit Himmel, Sonne und Boden.
private func editorTestVariant(at pkg: URL) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lp-editor-test-bild", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let image = folder.appendingPathComponent("erzeugt.jpg")
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let c = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("Kein Testbild") }
    func fill(_ r: Double, _ g: Double, _ b: Double, _ rect: CGRect, round: Bool = false) {
        c.setFillColor(red: r, green: g, blue: b, alpha: 1)
        if round { c.fillEllipse(in: rect) } else { c.fill(rect) }
    }
    fill(0.45, 0.62, 0.85, CGRect(x: 0, y: 240, width: 800, height: 360))
    fill(1, 0.85, 0.55, CGRect(x: 560, y: 380, width: 90, height: 90), round: true)
    fill(0.22, 0.30, 0.16, CGRect(x: 0, y: 0, width: 800, height: 240))
    fill(0.40, 0.33, 0.25, CGRect(x: 180, y: 90, width: 220, height: 130), round: true)
    guard let cg = c.makeImage() else { fail("Kein Testbild") }
    try CIContext().writeJPEGRepresentation(of: CIImage(cgImage: cg), to: image, colorSpace: space)
    var p = Project(series: Series(photos: Library.scan([image]), kind: .single, roles: [.base]))
    p.workflow = .single
    p.ensureSingleLayer()
    p.name = "editor-test"
    try p.save(to: pkg)
}

@MainActor private func layerNames(_ ed: LayerEditor) -> String {
    ed.layers.displayOrder.map { String(repeating: "·", count: ed.layers.depth(of: $0.id)) + $0.name }.joined(separator: ", ")
}

/// Maskenanzeige: M hält, die Automatik nicht.
private func checkMaskVisibility(_ check: Checks) {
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
}

/// Liefert die zuerst angelegte Ebene.
@MainActor private func checkLayerCommands(_ ed: LayerEditor, startCount n0: Int, _ check: Checks) -> UUID? {
    print("Start:", layerNames(ed))
    ed.addLayer(filled: true)
    let first = ed.selected
    check(ed.layers.count == n0 + 1 && ed.current?.name.hasPrefix("Ebene") == true, "Ebene hinzugefügt und gewählt")
    ed.addSpecial(.gradientMap)
    ed.groupSelected()
    let g = ed.selected!
    check(ed.current?.kind == .group, "Gruppe angelegt und gewählt")
    ed.addLayer(filled: true)
    check(ed.layers.parentOf(ed.current!) == g, "neue Ebene landet in der gewählten Gruppe")
    print("Mit Gruppe:", layerNames(ed))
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
    print("Aufgelöst:", layerNames(ed))
    return first
}

@MainActor private func checkUndo(_ doc: Document, _ ed: LayerEditor, startCount n0: Int, _ check: Checks) {
    // Rückgängig bis zum Anfang und wieder vor
    var steps = 0
    while doc.canUndo { doc.undo(); steps += 1 }
    check(ed.layers.count == n0, "\(steps) × Rückgängig → Ausgangszustand")
    for _ in 0..<steps { doc.redo() }
    check(ed.layers.count == n0 + 3 && !doc.canRedo, "\(steps) × Wiederholen → Endzustand")
}

@MainActor private func checkSaveAndReload(_ doc: Document, _ ed: LayerEditor, painted first: UUID?, at pkg: URL,
                                           _ check: Checks) throws {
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
}

/// Liefert die Ebene, an der die weiteren Schritte arbeiten.
@MainActor private func checkParameters(_ doc: Document, _ ed: LayerEditor, _ check: Checks) -> UUID {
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
    return layerID
}

@MainActor private func checkCommandCatalog(_ ed: LayerEditor, layer layerID: UUID, _ check: Checks) {
    // Befehlskatalog
    check(CommandID.matching("g", .command) == [.groupLayer] && CommandID.matching("G", [.command, .shift]) == [.ungroupLayer],
          "⌘G / ⇧⌘G")
    check(CommandID.matching("q", []) == [.toolRepair] && CommandID.matching("s", []) == [.toggleSource],
          "Q: Reparieren, S: Aufnahme allein")
    check(CommandID.matching("t", []) == [.toolRadial] && CommandID.matching("f", []) == [.toolRadial], "T und F = Radial")
    let free = ShortcutStore(defaults: nil)
    let clash = CommandID.allCases.filter { c in c.defaultShortcuts.contains { !free.conflicts($0, for: c).isEmpty } }
    check(clash.isEmpty, "keine Taste in einer Station doppelt \(clash)")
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
}

/// Zeigerfläche der Prüfung und das graue Bild, das sie „unter“ der Ebene sieht.
private struct TestCanvas {
    let editor: CanvasEditor
    let grey: MTLTexture
}

@MainActor private func drag(_ cv: CanvasEditor, _ from: CGPoint, _ to: CGPoint, _ mods: KeyShortcut.Modifiers = []) {
    cv.stroke(PointerEvent(.began, from, modifiers: mods))
    cv.stroke(PointerEvent(.moved, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), modifiers: mods))
    cv.stroke(PointerEvent(.ended, to, modifiers: mods))
}

/// Interaktionen im Bild (CanvasEditor) mit simulierten Zeigerereignissen, Bild 400 × 300.
@MainActor private func checkRadialShape(_ doc: Document, _ ed: LayerEditor, _ check: Checks) -> TestCanvas {
    let cv = CanvasEditor(ed)
    doc.light.setSize(400, 300)   // das Dokument wurde neu geöffnet: frische Engine
    var renders = 0, maskShown = 0
    cv.imageSize = { (400, 300) }
    cv.requestRender = { renders += 1 }
    cv.onMaskEdited = { maskShown += 1 }
    let grey = MetalContext.shared.makeTexture(8, 8)
    cv.belowImage = { grey }
    ed.selected = nil
    let count0 = ed.layers.count
    cv.tool = .radial
    drag(cv, CGPoint(x: 200, y: 150), CGPoint(x: 300, y: 200))
    let r = ed.current!.mask
    check(ed.layers.count == count0 + 1 && r.shape == .radial && abs(r.centerX - 0.5) < 1e-9
          && abs(r.radiusX - 0.25) < 1e-9 && abs(r.radiusY - 0.125) < 1e-9, "Radial auf dem Hintergrund aufgezogen = neue Ebene")
    check(renders >= 2 && maskShown >= 1 && cv.live == nil, "live gerendert, Maske gezeigt, danach gespeichert")
    cv.grabbed = .rotate
    drag(cv, CGPoint(x: 200, y: 100), CGPoint(x: 260, y: 150), .shift)   // von oben nach rechts ≈ +90°
    check(ed.current!.mask.angle == 90, "Drehen am Anfasser mit ⇧ rastet auf \(ed.current!.mask.angle)°")
    let f0 = ed.current!.mask.feather
    cv.grabbed = .feather
    drag(cv, CGPoint(x: 200, y: 140), CGPoint(x: 200, y: 110))
    check(ed.current!.mask.feather < f0, "Übergang nach außen gezogen: weiche Kante \(f0) → \(ed.current!.mask.feather)")
    ed.selected = nil
    cv.stroke(PointerEvent(.began, CGPoint(x: 50, y: 50))); cv.stroke(PointerEvent(.ended, CGPoint(x: 51, y: 50)))
    check(ed.layers.count == count0 + 1 && ed.selected == nil, "Klick ohne Ziehen legt keine Ebene an")
    return TestCanvas(editor: cv, grey: grey)
}

@MainActor private func checkCanvasTools(_ doc: Document, _ ed: LayerEditor, _ canvas: TestCanvas, layer layerID: UUID,
                                         _ check: Checks) {
    let cv = canvas.editor, grey = canvas.grey
    cv.tool = .brush
    let rev = doc.lightRevision
    drag(cv, CGPoint(x: 100, y: 100), CGPoint(x: 150, y: 120))
    check(ed.current?.hasPaintMask == true && doc.lightRevision > rev, "Pinsel auf dem Hintergrund malt in neue Ebene")
    cv.addSpecial(.repair)
    check(cv.tool == .repair && ed.current?.kind == .repair, "Reparaturebene wählt das Reparatur-Werkzeug")
    cv.stroke(PointerEvent(.began, CGPoint(x: 80, y: 60), modifiers: .option))
    cv.stroke(PointerEvent(.ended, CGPoint(x: 80, y: 60), modifiers: .option))
    check(cv.sourcePoint == CGPoint(x: 0.2, y: 0.2), "⌥-Klick setzt die Reparaturquelle")
    drag(cv, CGPoint(x: 300, y: 200), CGPoint(x: 320, y: 210))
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
}

/// Rendern im Hintergrund: Anforderungen alle 2 ms bündeln, währenddessen im Hauptthread malen.
@MainActor private func checkBackgroundRendering(_ doc: Document, _ ed: LayerEditor, _ cv: CanvasEditor, layer first: UUID?,
                                                 _ check: Checks) {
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
}
