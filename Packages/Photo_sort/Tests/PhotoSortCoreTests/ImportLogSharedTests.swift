import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore

/// Import auf mehreren Macs: Was ein Mac importiert hat, erkennt der andere über das Protokoll im Zielordner
/// oder, ohne Protokoll, an gleicher Größe und Aufnahmezeit.
final class ImportLogSharedTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default
    private var card: URL { tmp.appendingPathComponent("card") }
    private var lib: URL { tmp.appendingPathComponent("lib") }

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("shared-\(UUID().uuidString)", isDirectory: true)
        for d in [card, lib] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        LibraryIndex.shared.invalidate()
    }
    override func tearDown() { try? fm.removeItem(at: tmp) }

    /// JPEG mit Aufnahmezeit im EXIF.
    private func photo(_ url: URL, date: String = "2026:11:28 14:03:12", seed: UInt8 = 0) throws {
        let ctx = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: CGFloat(seed) / 255, green: 0.5, blue: 0.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, ctx.makeImage()!, [kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: date]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
    }

    private func importOnMac(_ name: String, roots: [URL]) throws -> SessionImport {
        var o = SessionImport.Options()
        o.skipExisting = true
        o.importLog = ImportLog(url: tmp.appendingPathComponent("\(name).json"), roots: roots)
        return SessionImport.plan(source: card, newSessionIn: lib, sessionName: "S", options: o)
    }

    func testSecondMacSeesImportOfFirstThroughSharedLog() throws {
        try photo(card.appendingPathComponent("DSC_0001.JPG"))
        try photo(card.appendingPathComponent("DSC_0002.JPG"), date: "2026:11:28 14:03:13", seed: 40)
        let a = try importOnMac("macA", roots: [lib])
        XCTAssertEqual(a.items.filter { !$0.skip }.count, 2)
        _ = try a.run(workers: 1, shouldStop: { false })

        // Gemeinsames Protokoll im Zielordner, Pfade relativ.
        let shared = ImportLog.readShared(lib)
        XCTAssertEqual(shared.count, 2)
        XCTAssertTrue(shared.values.allSatisfy { !$0.hasPrefix("/") })

        // Mac B: eigenes (leeres) Protokoll, gleicher Zielordner → nichts neu zu importieren.
        let b = try importOnMac("macB", roots: [lib])
        XCTAssertEqual(b.items.filter(\.alreadyImported).count, 2)
        XCTAssertTrue(b.items.allSatisfy(\.skip))
    }

    func testSharedLogFollowsTheDiskToAnotherMountPoint() throws {
        try photo(card.appendingPathComponent("DSC_0001.JPG"))
        _ = try importOnMac("macA", roots: [lib]).run(workers: 1, shouldStop: { false })
        // Die Platte heißt am anderen Mac anders (/Volumes/Lexar 1).
        let moved = tmp.appendingPathComponent("lib-anderer-mac")
        try fm.moveItem(at: lib, to: moved)
        LibraryIndex.shared.invalidate()
        let log = ImportLog(url: tmp.appendingPathComponent("macB.json"), roots: [moved])
        let info = try XCTUnwrap(PhotoInfo.read(card.appendingPathComponent("DSC_0001.JPG")))
        let found = try XCTUnwrap(log.target(info))
        XCTAssertTrue(found.path.hasPrefix(moved.path + "/"))
    }

    func testSecondMacKeepsEntriesOfFirstWhenSaving() throws {
        var a = ImportLog(url: tmp.appendingPathComponent("macA.json"), roots: [lib])
        var b = ImportLog(url: tmp.appendingPathComponent("macB.json"), roots: [lib])
        a.add(key: "A.NEF|1|10", target: lib.appendingPathComponent("S/Capture/a.nef"))
        b.add(key: "B.NEF|2|20", target: lib.appendingPathComponent("S/Capture/b.nef"))
        try a.save(); try b.save()
        XCTAssertEqual(Set(ImportLog.readShared(lib).keys), ["A.NEF|1|10", "B.NEF|2|20"])
    }

    func testWithoutLogFindsSameShotByTimeAndSize() throws {
        let src = card.appendingPathComponent("DSC_0001.JPG")
        try photo(src)
        let copy = lib.appendingPathComponent("2026-05-28_Kurs/Capture/Kurs_2026-11-28_0001.jpg")
        try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: src, to: copy)
        let log = ImportLog(url: tmp.appendingPathComponent("leer.json"), roots: [lib])
        let info = try XCTUnwrap(PhotoInfo.read(src))
        XCTAssertEqual(log.target(info)?.lastPathComponent, copy.lastPathComponent)

        // Andere Aufnahme gleicher Größe, aber anderer Zeit: kein Treffer.
        let other = card.appendingPathComponent("DSC_0002.JPG")
        try photo(other, date: "2026:11:28 14:05:00")
        if let i2 = PhotoInfo.read(other), (try? other.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            == (try? copy.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            XCTAssertNil(log.target(i2))
        }
    }

    func testSearchSkipsTrashAndPhotosAlreadyInLibrary() throws {
        let src = card.appendingPathComponent("DSC_0001.JPG")
        try photo(src)
        let trashed = lib.appendingPathComponent("S/Trash/x.jpg")
        try fm.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: src, to: trashed)
        let log = ImportLog(url: tmp.appendingPathComponent("leer.json"), roots: [lib])
        XCTAssertNil(log.target(try XCTUnwrap(PhotoInfo.read(src))), "Papierkorb zählt nicht als importiert")

        // Eine Datei, die selbst im Zielordner liegt, findet sich nicht selbst.
        let inLib = lib.appendingPathComponent("S/Capture/y.jpg")
        try fm.createDirectory(at: inLib.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: src, to: inLib)
        LibraryIndex.shared.invalidate()
        XCTAssertNil(log.target(try XCTUnwrap(PhotoInfo.read(inLib))))
    }

    func testSharedLogCannotPointOutsideTheFolder() throws {
        let bad = ["X.NEF|1|1": "../../etc/passwd", "Y.NEF|1|1": "/etc/passwd", "Z.NEF|1|1": "S/Capture/z.nef"]
        try JSONEncoder().encode(bad).write(to: lib.appendingPathComponent(ImportLog.sharedFileName))
        XCTAssertEqual(Array(ImportLog.readShared(lib).keys), ["Z.NEF|1|1"])
    }

    func testAppLogUsesSettingsRootsTestLogsNone() {
        XCTAssertTrue(ImportLog(url: tmp.appendingPathComponent("x.json")).roots.isEmpty)
        var s = IngestSettings()
        s.primary = "/Volumes/Lexar/Fotos"; s.secondary = "/Volumes/Backup"; s.useSecondary = false
        XCTAssertEqual(ImportLog.settingsRoots(s).map(\.path), ["/Volumes/Lexar/Fotos"])
        s.useSecondary = true
        XCTAssertEqual(ImportLog.settingsRoots(s).count, 2)
    }
}
