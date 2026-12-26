import Foundation
import LandscapeCore

// Sessions anlegen, fremde Sessions lesen, importieren.

func sessionNewCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    var s = try Session.create(name: args[1], in: url(args[0]))
    print("Session:", s.manifestURL.path)
    if args.count >= 3 {
        let plan = SessionImport.plan(source: url(args[2]), session: s, options: SessionImport.Options())
        let done = try plan.run()
        if let f = plan.folders.last { try s.setFolder(.capture, f) }
        print("\(done.count) importiert nach", plan.folders.map { s.store($0) })
    }
}

func c1ReadCommand(_ args: [String]) throws {
    guard let first = args.first else { fail(usage) }
    let base = url(first)
    let t0 = Date()
    let found = CaptureOne.findSessions(under: base)
    print("\(found.count) Fremd-Sessions (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s)")
    for f in found.prefix(found.count == 1 ? 1 : 200) {
        let c = try? CaptureOne.collections(db: f.database, root: f.root)
        print("  \(f.name): \(c?.imageCount ?? -1) Bilder, Alben \(c?.albums.map { "\($0.name) (\($0.files.count))" } ?? []), "
              + "intelligent \(c?.smartAlbums.map(\.name) ?? []), nicht abbildbar \(c?.skipped ?? [])\(f.adopted ? " · übernommen" : "")")
    }
    // Eine Session im Detail: Sterne/Etikett aus fremder Session gegen XMP.
    guard found.count == 1, let f = found.first else { return }
    let t1 = Date()
    let files = Session.imagesRecursive(in: f.root.appendingPathComponent("Capture"))
        + Library.imageFiles(in: f.root.appendingPathComponent("Selects"))
    let infos = Library.scan(files)
    var stars = [Int: Int](), labels = [String: Int](), fromC1 = 0, differ = 0
    for i in infos {
        let r = Library.rating(for: i)
        stars[r.stars, default: 0] += 1
        labels[r.label ?? "–", default: 0] += 1
        if let cos = CaptureOne.settingsURL(for: i.url), let c = CaptureOne.rating(settings: cos) {
            fromC1 += 1
            if c != r { differ += 1 }
        }
    }
    print("\(infos.count) Bilder gelesen in \(String(format: "%.1f", Date().timeIntervalSince(t1))) s, \(fromC1) mit Fremd-Einstellungen, \(differ) davon mit neuerem XMP")
    print("  Sterne: \(stars.sorted { $0.key < $1.key }.map { "\($0.key)★ \($0.value)" }.joined(separator: ", "))")
    print("  Etiketten: \(labels.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    if let c = try? CaptureOne.collections(db: f.database, root: f.root) {
        for a in c.albums {
            let missing = a.files.filter { !FileManager.default.fileExists(atPath: $0.path) }
            print("  Album \(a.name): \(a.files.count) Bilder, \(missing.count) nicht gefunden\(missing.first.map { " (z. B. \($0.path))" } ?? "")")
        }
    }
}

func ingestCommand(_ args: [String]) throws {
    guard args.count >= 2 else { fail(usage) }
    var o = SessionImport.Options()
    var sessionName = "{datesortdash}_{event}", run = false
    o.name = "{event}_{datesortdash}_{seqn}"
    var i = 2
    while i < args.count {
        if args[i] == "--run" { run = true; i += 1; continue }
        let v = value(after: i, in: args)
        switch args[i] {
        case "--session": sessionName = v
        case "--name": o.name = v
        case "--event": o.metadata[.event] = v
        case "--city": o.metadata[.city] = v
        case "--keywords": o.metadata[.keywords] = v
        case "--min-stars": o.minStars = Int(v) ?? 0
        case "--stars": o.stars = Set(v.split(separator: ",").compactMap { Int($0) })
        case "--seqn": o.seqn = v
        case "--iseq": o.iseq = v
        case "--log": o.importLog = ImportLog(url: url(v)); o.skipExisting = true
        default: fail("unbekannt: \(args[i])")
        }
        i += 2
    }
    let plan = SessionImport.plan(source: url(args[0]), newSessionIn: url(args[1]), sessionName: sessionName, options: o)
    for r in plan.newSessionRoots { print("Neue Session:", r.lastPathComponent) }
    for r in plan.joinedSessionRoots { print("In bestehende Session:", r.lastPathComponent) }
    print("\(plan.toCopy) Aufnahmen, \(plan.filtered) weggelassen, \(plan.bytes / 1_000_000) MB")
    for it in plan.items.prefix(5) + (plan.items.count > 5 ? [plan.items.last!] : []) {
        print("  \(it.source.lastPathComponent) (\(it.rating ?? 0)★) → Capture/\(it.target.lastPathComponent)")
    }
    print("Nächste Nr.: \(plan.nextSeqn), nächste Importnummer: \(plan.nextISeq)")
    if run { print("\(try plan.run().count) kopiert") }
}
