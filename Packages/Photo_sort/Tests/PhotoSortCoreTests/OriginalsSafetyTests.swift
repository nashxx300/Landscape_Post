import XCTest
@testable import PhotoSortCore

/// Originale schützen: nichts still überspringen, überschreiben oder wegräumen.
final class OriginalsSafetyTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("safety-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("card"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("out"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: tmp) }

    private var card: URL { tmp.appendingPathComponent("card") }
    private func plan() -> SessionImport {
        SessionImport.plan(source: card, newSessionIn: tmp.appendingPathComponent("out"), sessionName: "S",
                           options: SessionImport.Options())
    }

    func testOccupiedTargetIsNeitherOverwrittenNorCountedAsImported() throws {
        for n in ["A", "B"] { try Data(repeating: 1, count: 1000).write(to: card.appendingPathComponent("\(n).JPG")) }
        let p = plan()
        let target = try XCTUnwrap(p.items.first { $0.source.lastPathComponent == "A.JPG" }?.target)
        // Nach dem Planen taucht im Ziel eine andere Datei gleichen Namens auf.
        final class Once: @unchecked Sendable { var done = false }
        let once = Once(), other = Data(repeating: 9, count: 1000)   // gleich groß, anderer Inhalt
        let done = try p.run(workers: 1, shouldStop: {
            if !once.done, FileManager.default.fileExists(atPath: target.deletingLastPathComponent().path) {
                once.done = true
                try? other.write(to: target)
            }
            return false
        })
        XCTAssertEqual(done.map(\.lastPathComponent), ["B.JPG"])
        XCTAssertEqual(try Data(contentsOf: target), other)
    }

    func testSymlinkOnCardIsCopiedAsRealFile() throws {
        let real = tmp.appendingPathComponent("real.jpg")
        try Data(repeating: 3, count: 2000).write(to: real)
        try fm.createSymbolicLink(at: card.appendingPathComponent("L.JPG"), withDestinationURL: real)
        let p = plan()
        try XCTSkipIf(p.toCopy == 0, "Symlinks werden gar nicht erst eingeplant")
        let target = try XCTUnwrap(try p.run().first)
        XCTAssertEqual(try fm.attributesOfItem(atPath: target.path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try Data(contentsOf: target).count, 2000)
    }

    func testDamagedSidecarStaysAndPhotoCountsAsCopied() throws {
        try Data(repeating: 1, count: 1000).write(to: card.appendingPathComponent("A.JPG"))
        let broken = Data("kein xmp".utf8)
        let photo = card.appendingPathComponent("A.JPG")
        try broken.write(to: Library.sidecarURL(for: photo))
        XCTAssertThrowsError(try Library.setRating(Rating(stars: 3), for: photo))
        XCTAssertEqual(try Data(contentsOf: Library.sidecarURL(for: photo)), broken)

        var o = SessionImport.Options()
        o.ratings = [photo: 5]
        let p = SessionImport.plan(source: card, newSessionIn: tmp.appendingPathComponent("out"), sessionName: "S", options: o)
        final class Box: @unchecked Sendable { var n = 0 }
        let box = Box()
        let done = try p.run(workers: 1, warning: { _ in box.n += 1 })
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(box.n, 1)
    }

    func testNewSidecarIsStillCreated() throws {
        let photo = card.appendingPathComponent("A.JPG")
        try Data(repeating: 1, count: 10).write(to: photo)
        try Library.setRating(Rating(stars: 4), for: photo)
        XCTAssertNotNil(XMPSidecar.read(Library.sidecarURL(for: photo)))
    }

    func testSkeletonCleanupKeepsForeignFiles() throws {
        let s = try Session.create(name: "S", in: tmp.appendingPathComponent("out"))
        let note = s.root.appendingPathComponent("Notiz.txt")
        try Data("wichtig".utf8).write(to: note)
        XCTAssertFalse(Session.trashIfSkeleton(s.root))
        XCTAssertTrue(fm.fileExists(atPath: note.path))
    }

    func testTrashMustLieInsideSession() throws {
        var s = try Session.create(name: "S", in: tmp.appendingPathComponent("out"))
        XCTAssertTrue(s.isSafeTrash(s.url(.trash)))
        try Data([1]).write(to: card.appendingPathComponent("A.JPG"))
        try s.setFolder(.trash, card)
        XCTAssertThrowsError(try s.emptyTrash())
        try s.setFolder(.trash, s.url(.capture))
        XCTAssertThrowsError(try s.emptyTrash())
        XCTAssertTrue(fm.fileExists(atPath: card.appendingPathComponent("A.JPG").path))
    }

    func testNamesStayShortAndPresetsInsideFolder() {
        XCTAssertLessThanOrEqual(NameTemplate.safe(String(repeating: "ü", count: 300)).utf8.count, NameTemplate.maxNameBytes)
        XCTAssertNil(IngestPreset.file("../x", in: tmp))
    }
}
