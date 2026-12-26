import Foundation
import LandscapeCore
import LandscapeEditor

// `clipboard-test`: Anpassungen von Bild 1 auf Bild 2 übertragen – in die offene Variante und ins gespeicherte Paket.

private struct ClipboardSource {
    let project: Project
    let clip: AdjustmentClipboard
    let painted: UUID
}

func clipboardTestCommand(_ args: [String]) throws {
    guard args.count >= 2, let i1 = PhotoInfo.read(url(args[0])), let i2 = PhotoInfo.read(url(args[1])) else { fail(usage) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-clipboard-test")
    try? FileManager.default.removeItem(at: dir)
    try createFolder(dir)
    try MainActor.assumeIsolated {
        let check = Checks()
        let source = try makeClipboardSource(i1, in: dir, check)
        let target = try checkOpenTarget(i2, source, in: dir, check)
        try checkPackageTarget(i2, source.clip, in: dir, check)
        checkSecondApply(target, source.clip, check)
        check.finish(removing: dir)
    }
}

private func singleProject(_ i: PhotoInfo) -> Project {
    var p = Project(series: Series(photos: [i], kind: .single, roles: [.base]))
    p.workflow = .single
    p.ensureSingleLayer()
    return p
}

/// Quelle: Weißabgleich, Belichtung, Kurve, Zuschnitt, gemalte Ebene in einer Gruppe, Reparatur.
@MainActor private func makeClipboardSource(_ i1: PhotoInfo, in dir: URL, _ check: Checks) throws -> ClipboardSource {
    let srcURL = dir.appendingPathComponent("Quelle.landscape")
    var src = singleProject(i1)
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
    return ClipboardSource(project: src, clip: clip, painted: painted)
}

/// Ziel 1: offen (mit Rückgängig).
@MainActor private func checkOpenTarget(_ i2: PhotoInfo, _ source: ClipboardSource, in dir: URL,
                                        _ check: Checks) throws -> Document {
    let src = source.project, clip = source.clip, painted = source.painted
    let dstURL = dir.appendingPathComponent("Ziel.landscape")
    var dst = singleProject(i2)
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
    return ddoc
}

/// Ziel 2: nur als Paket (nicht geöffnet).
private func checkPackageTarget(_ i2: PhotoInfo, _ clip: AdjustmentClipboard, in dir: URL, _ check: Checks) throws {
    let pkgURL = dir.appendingPathComponent("Paket.landscape")
    try singleProject(i2).save(to: pkgURL)
    try clip.apply(toPackage: pkgURL)
    let q = try Project.load(from: pkgURL)
    let qa = q[edits: q.mainScope]
    check(q.develop.exposure == 0.7 && qa.count == 2, "Paket: Einstellungen und Ebenen geschrieben")
    if let c = qa.first(where: { $0.kind != .group }) {
        check(FileManager.default.fileExists(atPath: pkgURL.appendingPathComponent("light/\(c.id.uuidString).mask").path),
              "Paket: Maskendatei geschrieben")
    }
}

@MainActor private func checkSecondApply(_ ddoc: Document, _ clip: AdjustmentClipboard, _ check: Checks) {
    // Zweimal anwenden: Ebenen kommen erneut dazu, eigene Maskentexturen.
    ddoc.apply(clip)
    let twice = ddoc.project![edits: ddoc.project!.mainScope].filter { $0.kind != .group }
    check(twice.count == 2 && ddoc.light.snapshot(twice[0].id).mask !== ddoc.light.snapshot(twice[1].id).mask,
          "zweites Anwenden: eigene Masken")
}
