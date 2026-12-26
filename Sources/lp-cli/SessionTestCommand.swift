import Foundation
import LandscapeCore

// `session-test`: anlegen, importieren, Selects, Papierkorb, Alben, Ausgabe, Wiederöffnen, fremde Session.

private let fm = FileManager.default

private struct SessionRun {
    let srcs: [URL]
    let dir: URL
    let check = RequiredChecks(errorLabel: "SESSION FEHLER")
    var card: URL { dir.appendingPathComponent("Karte/DCIM") }

    /// Karte mit zwei DCIM-Ordnern, gleicher Dateiname in beiden (Zählerüberlauf).
    func makeCard() throws {
        for (i, s) in srcs.enumerated() {
            let sub = card.appendingPathComponent(i == srcs.count - 1 ? "101NZ_8" : "100NZ_8")
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            let name = i == srcs.count - 1 ? srcs[0].lastPathComponent : s.lastPathComponent
            try fm.copyItem(at: s, to: sub.appendingPathComponent(name))
        }
        try Library.setRating(Rating(stars: 5, label: "Grün"), for: card.appendingPathComponent("100NZ_8/" + srcs[0].lastPathComponent))
    }

    func createSession() throws -> Session {
        let s = try Session.create(name: "Test: Dolomiten", in: dir)
        check(s.name == "Test- Dolomiten", "Name gesäubert (\(s.name))")
        for r in SessionFolderRole.allCases { check(fm.fileExists(atPath: s.url(r).path), "Ordner \(r.defaultName)") }
        check(s.manifest.smartAlbums.count == 4, "Vorlage Standard: 4 intelligente Alben")
        return s
    }

    /// Liefert die importierten Dateien.
    func importCard(into s: inout Session) throws -> [URL] {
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
        return imported
    }

    func checkFinderDrop(_ s: Session, imported: [URL]) throws {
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
    }

    /// Liefert die mit 5★ bewertete Aufnahme.
    func checkImportedFiles(_ s: Session, imported: [URL]) -> URL? {
        let all = s.allImages()
        check(all.count == srcs.count, "Session findet \(all.count) Bilder")
        let rated = imported.first { Library.rating(at: $0).stars == 5 }
        check(rated != nil, "XMP-Sidecar mitkopiert")
        return rated
    }

    /// Liefert das Album und die gespeicherte Variante.
    func checkSelects(_ s: inout Session, imported: [URL], rated: URL?) throws -> (album: SessionAlbum, variant: URL) {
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
        return (album, pkg)
    }

    func checkTrash(_ s: inout Session, imported: [URL], variant pkg: URL) throws {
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
    }

    func checkOutputNames(_ s: inout Session) throws {
        // Ausgabe-Benennung.
        s.manifest.naming.outputFolder = "{format}"
        let out1 = s.outputURL(project: "Zinnen", format: "JPEG", ext: "jpg")
        try fm.createDirectory(at: out1.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: out1)
        let out2 = s.outputURL(project: "Zinnen", format: "JPEG", ext: "jpg")
        check(out1.lastPathComponent == "Zinnen.jpg" && out2.lastPathComponent == "Zinnen_2.jpg"
              && out1.deletingLastPathComponent().lastPathComponent == "JPEG", "Ausgabe Output/JPEG/Zinnen(_2).jpg")
    }

    func checkExportRecipes(_ s: inout Session) throws {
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
    }

    func checkReopen(_ s: Session, album: SessionAlbum) throws {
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
    }

    func checkForeignSession() throws {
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
    }
}

func sessionTestCommand(_ args: [String]) throws {
    let srcs = args.map(url)
    guard srcs.count >= 3 else { fail("mindestens 3 Bilder") }
    let dir = fm.temporaryDirectory.appendingPathComponent("lp-session-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let run = SessionRun(srcs: srcs, dir: dir)
    try run.makeCard()
    var s = try run.createSession()
    let imported = try run.importCard(into: &s)
    try run.checkFinderDrop(s, imported: imported)
    let rated = run.checkImportedFiles(s, imported: imported)
    let selects = try run.checkSelects(&s, imported: imported, rated: rated)
    try run.checkTrash(&s, imported: imported, variant: selects.variant)
    try run.checkOutputNames(&s)
    try run.checkExportRecipes(&s)
    try run.checkReopen(s, album: selects.album)
    try run.checkForeignSession()
    print("ok")
}
