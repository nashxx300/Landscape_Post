import XCTest
@testable import PhotoSortCore

final class StoreFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("StoreFile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = StorageProblems.drain()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try FileManager.default.removeItem(at: dir)
        _ = StorageProblems.drain()
    }

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() }

    func testDamagedCollectionsAreKeptBeforeOverwriting() throws {
        let url = dir.appendingPathComponent("collections.json")
        let damaged = Data("{\"collections\": [abgeschnitten".utf8)
        try damaged.write(to: url)

        XCTAssertEqual(VirtualCollectionStore.load(from: url), VirtualCollectionStore())
        _ = VirtualCollectionStore.load(from: url)
        XCTAssertEqual(try names().count, 2, "Mehrfaches Laden darf nur eine Sicherung ergeben")
        XCTAssertEqual(StorageProblems.drain().filter(\.important).count, 1)

        try VirtualCollectionStore().save(to: url)
        let backup = try XCTUnwrap(names().first { $0.contains(".defekt-") })
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(backup)), damaged)
    }

    func testUnreadableFileIsNotOverwritten() throws {
        let url = dir.appendingPathComponent("collections.json")
        try Data("{}".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        _ = VirtualCollectionStore.load(from: url)
        XCTAssertThrowsError(try VirtualCollectionStore().save(to: url))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertEqual(try Data(contentsOf: url), Data("{}".utf8))
    }

    func testMissingFileIsNoProblem() throws {
        _ = VirtualCollectionStore.load(from: dir.appendingPathComponent("neu.json"))
        XCTAssertTrue(try names().isEmpty)
        XCTAssertTrue(StorageProblems.drain().isEmpty)
    }

    /// Früher schrieb `save` ISO-Daten, die `load` nicht lesen konnte: Varianten waren nach dem Neustart weg.
    func testEditVariantsSurviveReload() throws {
        let url = dir.appendingPathComponent("edit_variants.json")
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        var store = EditVariantStore()
        store.links["/a/b.tif"] = .init(original: "/a/b.nef", editor: .rawDeveloper, added: date)
        store.pending = [.init(original: "/a/c.nef", editor: .imageEditor, started: date, folders: ["/a/Output"])]
        try store.save(to: url)
        XCTAssertEqual(EditVariantStore.load(from: url), store)
    }

    func testPartlyFailedMoveReturnsMovedPhotos() throws {
        let src = dir.appendingPathComponent("a.jpg"), missing = dir.appendingPathComponent("fehlt.jpg")
        try Data("x".utf8).write(to: src)
        var session: Session?
        let moved = try PhotoFileOperations.movePhotos([src, missing], to: dir.appendingPathComponent("Ziel"), session: &session)
        XCTAssertEqual(moved.count, 1)
        XCTAssertTrue(StorageProblems.drain().contains { $0.message.contains("fehlt.jpg") })
        XCTAssertThrowsError(try PhotoFileOperations.movePhotos([missing], to: dir.appendingPathComponent("Ziel"), session: &session))
    }
}
