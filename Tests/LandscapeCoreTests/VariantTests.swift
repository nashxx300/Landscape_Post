import XCTest
import PhotoSortCore
@testable import LandscapeCore
@testable import LandscapeEditor

/// Varianten: Entwurf (Ansehen legt nichts an) und der Überblick `VariantIndex`.
@MainActor
final class VariantTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let fm = FileManager.default

    override func setUp() async throws {
        dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../build/test-variants/\(UUID().uuidString)")
            .standardizedFileURL
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? fm.removeItem(at: dir) }

    private func photo(_ name: String) -> URL { dir.appendingPathComponent(name) }

    private func project(_ name: String, _ photos: [String]) throws -> Project {
        let frames = try photos.enumerated().map { i, n in
            let d: [String: Any] = ["url": photo(n).absoluteString, "width": 60, "height": 40, "orientation": 1, "isVideo": false]
            let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
            return Frame(info: info, role: i == 0 ? .base : .focus)
        }
        var p = Project(name: name, frames: frames)
        if frames.count == 1 { p.workflow = .single; p.ensureSingleLayer() }
        return p
    }

    private func package(_ name: String) -> URL { dir.appendingPathComponent("\(name).landscape") }

    private func draft(_ name: String = "A 1") throws -> (Document, URL) {
        let doc = Document()
        doc.autosaveDelay = .seconds(600)
        let u = package(name)
        doc.create(try project(name, ["a.nef"]), at: u, draft: true)
        return (doc, u)
    }

    // MARK: Entwurf

    func testUnchangedDraftLeavesNothing() throws {
        let (doc, u) = try draft()
        XCTAssertTrue(doc.isDraft)
        XCTAssertTrue(doc.saveNow())
        doc.updateQuietly { $0.name = "still" }
        doc.checkpoint()
        XCTAssertTrue(doc.saveNow())
        doc.close()
        XCTAssertFalse(fm.fileExists(atPath: u.path))
    }

    func testRevertedChangeStaysDraft() throws {
        let (doc, u) = try draft()
        doc.project?.develop.exposure = 1
        doc.project?.develop.exposure = DevelopSettings.standard.exposure
        XCTAssertTrue(doc.saveNow())
        XCTAssertTrue(doc.isDraft)
        XCTAssertFalse(fm.fileExists(atPath: u.path))
    }

    func testFirstChangeCreatesPackage() throws {
        let (doc, u) = try draft()
        var created: [URL] = []
        doc.didMaterialize = { created.append($0) }
        doc.project?.develop.exposure = 1
        XCTAssertTrue(doc.saveNow())
        XCTAssertFalse(doc.isDraft)
        XCTAssertEqual(created, [u])
        XCTAssertEqual(try Project.load(from: u).develop.exposure, 1)
        doc.project?.develop.exposure = 2
        XCTAssertTrue(doc.saveNow())
        XCTAssertEqual(created.count, 1)
    }

    func testMaskOnlyChangeWritesWholePackage() throws {
        let (doc, u) = try draft()
        doc.maskRevision += 1
        XCTAssertTrue(doc.saveNow())
        XCTAssertFalse(doc.isDraft)
        XCTAssertNoThrow(try Project.load(from: u))
    }

    func testPersistCreatesUnchangedDraft() throws {
        let (doc, u) = try draft()
        XCTAssertTrue(doc.persist())
        XCTAssertFalse(doc.isDraft)
        XCTAssertNoThrow(try Project.load(from: u))
    }

    func testTakenNameIsNotOverwritten() throws {
        let (doc, u) = try draft()
        try project("fremd", ["b.nef"]).save(to: u)
        doc.project?.develop.exposure = 1
        XCTAssertTrue(doc.saveNow())
        XCTAssertEqual(doc.url?.lastPathComponent, "A 2.landscape")
        XCTAssertEqual(doc.project?.name, "A 2")
        XCTAssertEqual(try Project.load(from: u).name, "fremd")
        XCTAssertEqual(try Project.load(from: package("A 2")).develop.exposure, 1)
    }

    func testDiscardDraft() throws {
        let (doc, u) = try draft()
        doc.project?.develop.exposure = 1
        doc.discard()
        XCTAssertFalse(doc.isOpen)
        XCTAssertFalse(doc.isDraft)
        XCTAssertFalse(fm.fileExists(atPath: u.path))
    }

    // MARK: Index

    /// Speichert eine Variante und setzt ihr Änderungsdatum (Sekunden seit 1970).
    private func save(_ name: String, _ photos: [String], at time: TimeInterval) throws -> URL {
        let u = package(name)
        try project(name, photos).save(to: u)
        try touch(u, time)
        return u
    }

    private func touch(_ package: URL, _ time: TimeInterval) throws {
        let all = [package.path] + (fm.subpaths(atPath: package.path) ?? []).map { package.appendingPathComponent($0).path }
        for p in all { try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: p) }
    }

    func testIndexRules() throws {
        let old = try save("alt", ["a.nef"], at: 1000)
        let series = try save("reihe", ["a.nef", "b.nef"], at: 3000)
        let newer = try save("neu", ["a.nef"], at: 2000)
        let other = try save("anders", ["c.nef"], at: 4000)
        var index = VariantIndex()
        index.update([old, series, newer, other])
        let a = photo("a.nef"), b = photo("b.nef")
        XCTAssertEqual(index.variants(containing: a).map(\.name), ["reihe", "neu", "alt"])
        XCTAssertEqual(index.latest(containing: a)?.url, series)
        XCTAssertEqual(index.latest(containing: a, singleOnly: true)?.url, newer)
        XCTAssertNil(index.latest(containing: b, singleOnly: true))
        XCTAssertNil(index.latest(containing: photo("x.nef")))
        XCTAssertEqual(index.variants(withExactly: [b, a]).map(\.name), ["reihe"])
        XCTAssertEqual(index.variants(withExactly: [a]).map(\.name), ["neu", "alt"])
        XCTAssertEqual(index.siblings(of: newer).map(\.name), ["reihe", "alt"])
        XCTAssertTrue(index.siblings(of: other).isEmpty)
        XCTAssertEqual(index.latest(containing: b)?.kind, .series)
        XCTAssertEqual(index.latest(containing: a, singleOnly: true)?.layerCount, 1)
    }

    func testIndexReloadsOnlyChangedPackages() throws {
        let one = try save("eins", ["a.nef"], at: 1000)
        let two = try save("zwei", ["a.nef"], at: 2000)
        var index = VariantIndex()
        index.update([one, two])
        XCTAssertEqual(index.loadCount, 2)
        index.update([one, two])
        XCTAssertEqual(index.loadCount, 2)
        // Nur eine Datei im Paket ändert sich (Maske): zählt als Änderung.
        let masks = one.appendingPathComponent("masks")
        try fm.createDirectory(at: masks, withIntermediateDirectories: true)
        try Data([1]).write(to: masks.appendingPathComponent("x.mask"))
        try touch(one, 1000)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 3000)],
                             ofItemAtPath: masks.appendingPathComponent("x.mask").path)
        index.update([one, two])
        XCTAssertEqual(index.loadCount, 3)
        XCTAssertEqual(index.entries.map(\.name), ["eins", "zwei"])
        index.update([two])
        XCTAssertEqual(index.entries.map(\.name), ["zwei"])
    }

    func testIndexRelinksMovedPhoto() throws {
        try Data().write(to: photo("a.nef"))
        let u = try save("eins", ["a.nef"], at: 1000)
        var index = VariantIndex()
        index.update([u])
        let moved = photo("moved.nef")
        try fm.moveItem(at: photo("a.nef"), to: moved)
        index.update([u]) { p in p.frames[0].info.url = moved }
        XCTAssertEqual(index.latest(containing: moved)?.url, u)
        index.update([u])
        XCTAssertEqual(index.loadCount, 2)
    }
}
