import Foundation
import LandscapeCore

// `selftest`: XMP-Sterne und Projektformat in einer temporären Kopie.

func selftestCommand(_ args: [String]) throws {
    guard let src = args.first.map(url) else { fail(usage) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-selftest-\(UUID().uuidString)")
    try createFolder(dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let img = dir.appendingPathComponent("raw").appendingPathComponent(src.lastPathComponent)
    try FileManager.default.createDirectory(at: img.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: src, to: img)
    guard let info = PhotoInfo.read(img) else { fail("PhotoInfo nicht lesbar") }
    // Sidecar mit fremdem Inhalt, der erhalten bleiben muss.
    try """
    <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/"
      xmp:Label="Rot"><dc:creator><rdf:Seq><rdf:li>Test</rdf:li></rdf:Seq></dc:creator></rdf:Description>
    </rdf:RDF></x:xmpmeta>
    """.write(to: Library.sidecarURL(for: img), atomically: true, encoding: .utf8)
    var r = Library.rating(for: info)
    print("vorher:", r)
    r.stars = 4
    r.label = "Grün"
    try Library.setRating(r, for: img)
    let back = Library.rating(for: info)
    print("nachher:", back)
    let xmp = try String(contentsOf: Library.sidecarURL(for: img), encoding: .utf8)
    print("dc:creator erhalten:", xmp.contains("Test"))
    guard back == r, xmp.contains("Test") else { fail("XMP FEHLER") }

    var p = Project(series: Series(photos: [info], kind: .single, roles: [.base]))
    p.frames[0].adjust.exposure = 0.7
    let pkg = dir.appendingPathComponent("proj").appendingPathComponent("Test.landscape")
    try p.save(to: pkg)
    // Projekt- und RAW-Ordner gemeinsam verschieben: die RAW muss über den relativen Pfad gefunden werden.
    let moved = dir.appendingPathComponent("verschoben")
    try createFolder(moved)
    for d in ["raw", "proj"] {
        try FileManager.default.moveItem(at: dir.appendingPathComponent(d), to: moved.appendingPathComponent(d))
    }
    let q = try Project.load(from: moved.appendingPathComponent("proj/Test.landscape"))
    print("Variante geladen:", q.frames[0].url.path, "Belichtung", q.frames[0].adjust.exposure)
    guard FileManager.default.fileExists(atPath: q.frames[0].url.path), q.frames[0].adjust.exposure == 0.7,
          q.develop == p.develop else { fail("PROJEKT FEHLER") }
    print("ok")
}
