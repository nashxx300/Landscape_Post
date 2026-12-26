import Foundation
import ImageIO
import LandscapeCore

// `ingest-test`: den Import prüfen – Variablen, Zähler, Filter, Karte, Protokoll, XMP.

private let fm = FileManager.default

private func same(_ a: URL, _ b: URL) -> Bool { a.resolvingSymlinksInPath() == b.resolvingSymlinksInPath() }

/// Testkarte, Zielordner und Grundeinstellung, mit denen alle Importschritte arbeiten.
private struct IngestRun {
    let srcs: [URL]
    let dir: URL
    let check: RequiredChecks
    var card = URL(fileURLWithPath: "/")
    var cardFiles: [URL] = []
    var jpg = URL(fileURLWithPath: "/")
    var ziel = URL(fileURLWithPath: "/")
    var sich = URL(fileURLWithPath: "/")
    var o = SessionImport.Options()
    var expected: Int { srcs.count >= 4 ? 3 : 2 }

    /// Karte: 3★, 1★, unbewertet, 5★, dazu ein JPEG zum ersten RAW.
    mutating func makeCard() throws {
        card = dir.appendingPathComponent("Karte/DCIM/100NZ_8")
        try fm.createDirectory(at: card, withIntermediateDirectories: true)
        for (k, s) in srcs.prefix(4).enumerated() {
            let t = card.appendingPathComponent(s.lastPathComponent)
            try fm.copyItem(at: s, to: t)
            cardFiles.append(t)
            let stars = [3, 1, 0, 5][k]
            if stars > 0 { try Library.setRating(Rating(stars: stars), for: t) }
            else { try Library.setRating(Rating(stars: 0), for: t) }
        }
        // Echtes JPEG mit derselben Aufnahmezeit wie die RAW (RAW+JPEG der Kamera).
        jpg = cardFiles[0].deletingPathExtension().appendingPathExtension("JPG")
        if let src = CGImageSourceCreateWithURL(cardFiles[0] as CFURL, nil), let th = Thumbnail.make(cardFiles[0], maxPixel: 800),
           let dst = CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil) {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
            var keep: [CFString: Any] = [:]
            for k in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary] { keep[k] = props[k] }
            CGImageDestinationAddImage(dst, th, keep as CFDictionary)
            CGImageDestinationFinalize(dst)
        }
    }

    mutating func makeTargets() throws {
        ziel = dir.appendingPathComponent("Sessions")
        sich = dir.appendingPathComponent("SSD")
        try fm.createDirectory(at: ziel, withIntermediateDirectories: true)
        try fm.createDirectory(at: sich, withIntermediateDirectories: true)
        o.minStars = 2
        o.name = "Foto_{event}_{datesortdash}_{seqn}"
        o.seqn = "0030"; o.iseq = "050"
        o.metadata = [.event: "Grünfink", .city: "Musterstadt", .keywords: "Voegel, Morgen"]
        o.transliterate = true
        o.backup = sich
    }

    /// Liefert den Plan und darin die erste RAW-Datei.
    func checkPlan() -> (plan: SessionImport, raw0: SessionImport.Item) {
        let plan = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                      sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o)
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let first = plan.items.first else { fail("Plan leer") }
        print("  Session:", plan.newSessionRoot!.lastPathComponent, "·", plan.items.map(\.target.lastPathComponent))
        check(plan.items.count == expected && plan.filtered == cardFiles.count + 1 - expected, "Filter ≥ 2★: \(plan.items.count) Dateien, \(plan.filtered) weggelassen")
        check(plan.newSessionRoot!.lastPathComponent.hasPrefix("Foto-050_") && plan.newSessionRoot!.lastPathComponent.hasSuffix("_Gruenfink"),
              "Session-Name aus Vorlage, Umlaute ersetzt")
        let raw0 = plan.items.first { same($0.source, cardFiles[0]) }!, jpg0 = plan.items.first { same($0.source, jpg) }!
        check(raw0.target.deletingPathExtension().lastPathComponent == jpg0.target.deletingPathExtension().lastPathComponent,
              "RAW und JPEG bekommen dieselbe Nummer")
        check(plan.nextSeqn == IngestSequence.advance("0030", by: expected - 1) && plan.nextISeq == "051", "Zähler danach \(plan.nextSeqn) / \(plan.nextISeq)")
        check(first.target.deletingLastPathComponent().lastPathComponent == "Capture", "direkt in Capture/")
        // Event nur für den Namen (Metadaten nicht ins XMP schreiben).
        var o2 = o
        o2.nameMetadata = o.metadata
        o2.metadata = [:]
        let plan2 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o2)
        check(plan2.newSessionRoot!.lastPathComponent.hasSuffix("_Gruenfink")
              && plan2.items.first!.target.lastPathComponent.hasPrefix("Foto_Gruenfink_"), "IPTC nur im Namen (XMP aus)")
        check(MetaField.used(in: "Foto_{Event}_{stadt}_{seqn}") == [.event, .city], "IPTC-Felder im Namen erkannt")
        return (plan, raw0)
    }

    func checkCopiedSession(_ plan: SessionImport, raw0: SessionImport.Item) throws {
        let done = try plan.run()
        check(done.count == expected, "\(done.count) kopiert")
        let s = try Session.open(plan.newSessionRoot!)
        check(s.allImages().count == expected, "Session öffnet und findet \(expected) Aufnahmen")
        let side = Library.sidecarURL(for: raw0.target)
        if ProcessInfo.processInfo.environment["LP_XMP"] != nil { print(try String(contentsOf: side, encoding: .utf8)) }
        check(XMPSidecar.value(.event, in: side) == ["Grünfink"], "XMP Event (Feld behält Umlaute)")
        check(XMPSidecar.value(.city, in: side) == ["Musterstadt"], "XMP Stadt")
        check(XMPSidecar.value(.keywords, in: side) == ["Voegel", "Morgen"], "XMP Stichwörter \(XMPSidecar.value(.keywords, in: side))")
        check(Library.rating(at: raw0.target).stars == 3, "Sterne mitgenommen")
        let meta = XMPSidecar.read(side)!
        check(XMPSidecar.strings(meta, "xmpMM:PreservedFileName") == [cardFiles[0].lastPathComponent], "Originalname im XMP")
        let five = plan.items.first { $0.rating == 5 }
        if let five { check(Library.rating(at: five.target).stars == 5, "5★ mitgenommen") }
        let bk = sich.appendingPathComponent(plan.newSessionRoot!.lastPathComponent)
        check((try? Session.open(bk)) != nil && fm.fileExists(atPath: bk.appendingPathComponent("Capture/" + raw0.target.lastPathComponent).path),
              "Sicherung als zweite Session")
        let et = Process()
        et.executableURL = URL(fileURLWithPath: "/usr/local/bin/exiftool")
        et.arguments = ["-s", "-Event", "-City", "-Subject", "-Rating", "-PreservedFileName", side.path]
        if fm.fileExists(atPath: et.executableURL!.path) { try et.run(); et.waitUntilExit() }
    }

    func checkCardRatings() throws {
        // Sterne beim Sichten der Karte: in der App gespeichert, Karte unverändert, Import nimmt sie.
        setenv("LP_CARD_ANY", "1", 1)
        let cardRoot = CardRatings.cardRoot(of: card)
        check(cardRoot?.lastPathComponent == "Karte" && CardRatings.cardRoot(of: dir) == nil, "Karte erkannt (DCIM)")
        let cdir = dir.appendingPathComponent("Kartenbewertungen")
        var cr = CardRatings(id: CardRatings.cardID(cardRoot!), directory: cdir)
        let infos = Library.scan(cardFiles)
        let before = try fm.contentsOfDirectory(atPath: card.path).sorted()
        cr.set(1, for: infos.first { same($0.url, cardFiles[0]) }!)       // war 3★ → jetzt nicht importieren
        cr.set(4, for: infos.first { same($0.url, cardFiles[2]) }!)       // war unbewertet → 4★
        try cr.save()
        check(try fm.contentsOfDirectory(atPath: card.path).sorted() == before, "Karte unverändert")
        let cr2 = CardRatings(id: CardRatings.cardID(cardRoot!), directory: cdir)
        check(cr2.entries.count == 2, "Sterne wieder geladen")
        var oc = o
        oc.backup = nil
        oc.ratingLookup = cr2.lookup
        let cplan = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Karte-{iseq}", options: oc)
        let picked = Set(cplan.items.map { $0.source.resolvingSymlinksInPath().lastPathComponent })
        check(!picked.contains(cardFiles[0].lastPathComponent) && !picked.contains(jpg.lastPathComponent)
              && picked.contains(cardFiles[2].lastPathComponent),
              "Import folgt den Sternen der Karte: \(picked.sorted())")
        check(cplan.items.first { same($0.source, cardFiles[2]) }?.rating == 4, "4★ kommt ins XMP")
        var os = oc
        os.minStars = 0
        os.only = [cardFiles[1]]
        check(SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: os).items.count == 1,
              "nur Auswahl")
        // Sterne einzeln ankreuzen: nur 1★ (sonst nie importiert) und nur 4★.
        var oset = oc
        oset.stars = [1]
        let one = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: oset)
        check(one.items.map { $0.source.resolvingSymlinksInPath().lastPathComponent }.contains(cardFiles[0].lastPathComponent)
              && !one.items.contains { same($0.source, cardFiles[2]) }, "Filter nur 1★")
        oset.stars = [4]
        check(SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "x", options: oset)
              .items.allSatisfy { $0.rating == 4 }, "Filter nur 4★")
        // Ordner wie eine Karte sichten: eigene Bewertungsdatei, nur wenn schon gesichtet.
        check(CardRatings.forSource(dir) == nil, "ungesichteter Ordner ohne Bewertungen")
    }

    func checkImportLog() throws {
        // Import-Protokoll: zweiter Import derselben Karte überspringt alles, ohne Nummern zu verbrauchen.
        let logURL = dir.appendingPathComponent("Importe.json")
        var ol = o
        ol.backup = nil
        ol.importLog = ImportLog(url: logURL)
        let lp1 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-1", options: ol)
        _ = try lp1.run()
        ol.importLog = ImportLog(url: logURL)
        check(ol.importLog!.entries.count == lp1.toCopy, "Protokoll: \(lp1.toCopy) Einträge")
        let lp2 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-2", options: ol)
        check(lp2.toCopy == 0 && lp2.alreadyImported == lp1.toCopy && lp2.nextSeqn == o.seqn,
              "zweiter Import: alles schon importiert, keine Nummer verbraucht")
        try fm.removeItem(at: lp1.items[0].target)
        let lp3 = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel, sessionName: "Log-3", options: ol)
        check(lp3.toCopy == 1, "gelöschte Kopie wird wieder importiert")
        // Zeitzonenwechsel (z. B. Bretagne UTC+0 -> MEZ UTC+1 = 3600 s): bleibt als importiert erkannt.
        var tzLog = ImportLog(url: dir.appendingPathComponent("Importe-TZ.json"))
        let tzTarget = lp1.items[1].target
        tzLog.add(key: "DSC_4914.DNG|1794396557|25339563", target: tzTarget)
        check(tzLog.target(forKey: "DSC_4914.DNG|1794392957|25339563") == tzTarget,
              "Zeitzonen-Versatz (+1h) wird als schon importiert erkannt")
        check(tzLog.target(forKey: "DSC_4914.DNG|1794392958|25339563") == nil,
              "nicht-zeitzonenartiger Versatz wird nicht verwechselt")
    }

    func checkPresets() throws {
        // Vorgaben: Zähler bleiben, Rest kommt aus der Vorgabe.
        let pdir = dir.appendingPathComponent("Vorgaben")
        var ps = IngestSettings(); ps.sessionName = "X-{event}"; ps.seqn = "0001"
        var pm = MetadataTemplate(); pm[.event] = "Island"; pm.enabled = [.event]
        try IngestPreset(settings: ps, metadata: pm).save(as: "Reise", in: pdir)
        var cs = IngestSettings(); cs.seqn = "0123"
        var cm = MetadataTemplate(); cm.recents[.city] = ["Paris"]
        IngestPreset.load("Reise", in: pdir)!.apply(to: &cs, &cm)
        check(IngestPreset.names(in: pdir) == ["Reise"] && cs.sessionName == "X-{event}" && cs.seqn == "0123"
              && cm[.event] == "Island" && cm.recents[.city] == ["Paris"], "Vorgabe laden behält Zähler und Verlauf")
    }

    func checkExportMetadata() throws {
        // Export: IPTC in JPEG und TIFF, ohne neu zu kodieren.
        for ext in ["jpg", "tif", "heic", "png"] {
            let out = dir.appendingPathComponent("export." + ext)
            let th = Thumbnail.make(cardFiles[0], maxPixel: 600)!
            let d = CGImageDestinationCreateWithURL(out as CFURL, ["jpg": "public.jpeg", "tif": "public.tiff", "heic": "public.heic", "png": "public.png"][ext]! as CFString, 1, nil)!
            CGImageDestinationAddImage(d, th, nil); CGImageDestinationFinalize(d)
            let before = try Data(contentsOf: out).count
            try XMPSidecar.embed([.event: "Grünfink", .keywords: "Voegel, Morgen", .city: "Musterstadt"],
                                 created: Date(timeIntervalSince1970: 1_791_000_000), into: out)
            let src = CGImageSourceCreateWithURL(out as CFURL, nil)!
            let m = CGImageSourceCopyMetadataAtIndex(src, 0, nil)!
            check(XMPSidecar.strings(m, "Iptc4xmpExt:Event") == ["Grünfink"] && XMPSidecar.strings(m, "dc:subject") == ["Voegel", "Morgen"]
                  && XMPSidecar.strings(m, "photoshop:City") == ["Musterstadt"] && CGImageSourceGetCount(src) == 1,
                  "Export \(ext): IPTC eingebettet (\(before) → \(try Data(contentsOf: out).count) Bytes)")
        }
    }

    func checkCaptureInfo() {
        // Aufnahmeinfo und RAW in voller Größe.
        let info = PhotoInfo.read(srcs[0])!
        print("  Info:", info.program ?? "-", info.focusMode ?? "-", info.whiteBalance ?? "-")
        check(info.program != nil && info.focusMode != nil && info.whiteBalance != nil, "Programm, Fokus, Weißabgleich")
        let t0 = Date()
        let full = Thumbnail.developedFullResolution(srcs[0])!, jpgFull = Thumbnail.make(srcs[0], maxPixel: 20000)!
        print(String(format: "  RAW %d×%d in %.2f s, eingebettetes JPEG %d×%d", full.width, full.height, Date().timeIntervalSince(t0), jpgFull.width, jpgFull.height))
        check(abs(full.width - jpgFull.width) < 64 && abs(full.height - jpgFull.height) < 64, "RAW und JPEG gleich groß und gleich ausgerichtet")
    }

    func checkSecondImport(after plan: SessionImport) {
        // Zweiter Import an dasselbe Ziel: eigener Ordner mit _2.
        let again = SessionImport.plan(source: card.deletingLastPathComponent(), newSessionIn: ziel,
                                       sessionName: "Foto-{iseq}_{datesortdash}_{event}", options: o)
        check(again.newSessionRoot!.lastPathComponent == plan.newSessionRoot!.lastPathComponent + "_2", "vorhandener Ordner → _2")
    }
}

private func checkNameTemplates(_ check: RequiredChecks) {
    // Variablen.
    var v = NameTemplate.Values(date: ISO8601DateFormatter().date(from: "2026-10-03T06:45:15Z")!)
    v.iseq = "050"; v.seqn = "0030"; v.original = "_DSC0948"
    v.metadata = [.event: "Gruenfink", .city: "Muster/stadt"]
    let day = "2026-10-03"
    check(NameTemplate.render("Foto-{iseq}_{datesortdash}_{event}", v) == "Foto-050_\(day)_Gruenfink", "Ordnername")
    check(NameTemplate.render("Foto_{Event}_{DATESORTDASH}_{seqn}", v) == "Foto_Gruenfink_\(day)_0030", "Groß-/Kleinschreibung egal")
    check(NameTemplate.render("{importnr} {datum} {stadt} {bildnr}", v) == "050 \(day) Muster-stadt 0948", "deutsche Namen, / im Feld, Bildnummer")
    v.metadata = [:]
    check(NameTemplate.render("Foto-{iseq}_{datesortdash}_{event}", v) == "Foto-050_\(day)", "leeres Event am Ende fällt samt Trenner weg")
    check(NameTemplate.render("Foto_{event}_{datesortdash}_{seqn}", v) == "Foto_\(day)_0030", "leeres Event in der Mitte")
    check(NameTemplate.render("{event} {datum}", v) == day, "leeres Event am Anfang")
    check(NameTemplate.emptyTokens("Foto_{event}_{seqn}", v) == ["{event}"], "leere Felder erkannt")
    check(NameTemplate.render("{datesort}_{unbekannt}", v) == "20261003_{unbekannt}", "unbekannte Platzhalter bleiben stehen")
    check(IngestSequence.advance("0030", by: 3) == "0033" && IngestSequence.advance("9999", by: 1) == "10000"
          && IngestSequence.advance("050", by: 1) == "051" && IngestSequence.advance("PM-0030", by: 2) == "PM-0032", "Zähler")
    check(NameTemplate.transliterate("Grünfink Größe") == "Gruenfink Groesse", "Umlaute ersetzen")
}

func ingestTestCommand(_ args: [String]) throws {
    let srcs = args.map(url).filter { ImageLoader.rawExtensions.contains($0.pathExtension.lowercased()) }
    guard srcs.count >= 3 else { fail("mindestens 3 RAWs") }
    let dir = fm.temporaryDirectory.appendingPathComponent("lp-ingest-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let check = RequiredChecks(errorLabel: "IMPORT FEHLER")
    checkNameTemplates(check)

    var run = IngestRun(srcs: srcs, dir: dir, check: check)
    try run.makeCard()
    try run.makeTargets()
    let (plan, raw0) = run.checkPlan()
    try run.checkCopiedSession(plan, raw0: raw0)
    try run.checkCardRatings()
    try run.checkImportLog()
    try run.checkPresets()
    try run.checkExportMetadata()
    run.checkCaptureInfo()
    run.checkSecondImport(after: plan)
    print("ok")
}
