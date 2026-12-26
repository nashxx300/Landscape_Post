import PhotoSortCore
import XCTest
@testable import LandscapeCore

final class ExportTargetTests: XCTestCase {
    private var dir: URL!
    private var session: Session!
    private var own: URL!

    override func setUpWithError() throws {
        // Bewusst unter /tmp: Das ist ein Symlink auf /private/tmp.
        dir = URL(fileURLWithPath: "/tmp/ExportTargetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        session = try Session.create(name: "Test", in: dir)
        own = try file("Eigene.jpg", in: dir.appendingPathComponent("Fotos"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func file(_ name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let u = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: u)
        return u
    }

    private var target: ExportTarget { ExportTarget(originals: [own], session: session) }

    func testOwnShotIsProtected() {
        XCTAssertTrue(target.isProtected(own))
        XCTAssertThrowsError(try target.check(own)) { XCTAssertTrue($0.localizedDescription.contains("Eigene.jpg")) }
    }

    func testSymlinkAndHardlinkToOwnShot() throws {
        let soft = dir.appendingPathComponent("weich.jpg"), hard = dir.appendingPathComponent("hart.jpg")
        try FileManager.default.createSymbolicLink(at: soft, withDestinationURL: own)
        try FileManager.default.linkItem(at: own, to: hard)
        XCTAssertTrue(target.isProtected(soft))
        XCTAssertTrue(target.isProtected(hard))
    }

    func testOtherSpellingOfPath() throws {
        XCTAssertTrue(target.isProtected(URL(fileURLWithPath: "/private" + own.path)))
        let upper = own.deletingLastPathComponent().appendingPathComponent("EIGENE.JPG")
        // Nur auf Laufwerken ohne Unterscheidung der Groß-/Kleinschreibung ist das dieselbe Datei.
        try XCTSkipUnless(FileManager.default.fileExists(atPath: upper.path))
        XCTAssertTrue(target.isProtected(upper))
    }

    func testAnyRawFileIsProtected() throws {
        let raw = try file("Fremd.NEF", in: dir.appendingPathComponent("Anderswo"))
        XCTAssertTrue(target.isProtected(raw))
        XCTAssertTrue(ExportTarget().isProtected(raw))
        let link = dir.appendingPathComponent("harmlos.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: raw)
        XCTAssertTrue(ExportTarget().isProtected(link))
    }

    func testMediaInShotFoldersIsProtected() throws {
        for role in [SessionFolderRole.capture, .selects, .videos, .trash] {
            let name = role == .videos ? "clip.mov" : "andere.jpg"
            let u = try file(name, in: session.url(role).appendingPathComponent("unter"))
            XCTAssertTrue(target.isProtected(u), "\(role)")
        }
    }

    func testHardlinkToFileInCaptureFolder() throws {
        let u = try file("andere.jpg", in: session.url(.capture))
        let hard = session.url(.output).appendingPathComponent("hart.jpg")
        try FileManager.default.createDirectory(at: session.url(.output), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: u, to: hard)
        XCTAssertTrue(target.isProtected(hard))
    }

    func testEarlierExportMayBeReplaced() throws {
        let inOutput = try file("Export.jpg", in: session.url(.output).appendingPathComponent("Web"))
        let elsewhere = try file("Export.jpg", in: dir.appendingPathComponent("Anderswo"))
        XCTAssertFalse(target.isProtected(inOutput))
        XCTAssertFalse(target.isProtected(elsewhere))
    }

    func testNewNameIsAllowed() {
        XCTAssertFalse(target.isProtected(own.deletingLastPathComponent().appendingPathComponent("Neu.jpg")))
        XCTAssertFalse(target.isProtected(session.url(.capture).appendingPathComponent("Neu.jpg")))
        XCTAssertFalse(target.isProtected(dir.appendingPathComponent("Neu.nef")))
    }
}
