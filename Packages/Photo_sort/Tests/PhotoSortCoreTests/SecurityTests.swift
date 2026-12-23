import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore

/// Präparierte Dateien aus fremden Ordnern dürfen die App weder zum Absturz bringen noch außerhalb etwas ändern.
final class SecurityTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("Sicherheit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func jpeg(_ name: String, exif: [CFString: Any] = [:]) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let url = dir.appendingPathComponent(name)
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, try XCTUnwrap(ctx.makeImage()), [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        return url
    }

    /// Belichtungszeit 0 ergab 1/0 = unendlich und einen Absturz beim Umwandeln in eine Ganzzahl.
    func testZeroExposureTime() throws {
        let info = try XCTUnwrap(PhotoInfo.read(jpeg("null.jpg", exif: [kCGImagePropertyExifExposureTime: 0.0, kCGImagePropertyExifFNumber: 8.0])))
        XCTAssertEqual(info.exposureTime, 0, "Die präparierte Datei muss die 0 wirklich enthalten")
        XCTAssertEqual(info.exposureText, "f/8")
    }

    func testExtremeNumbers() {
        var info = PhotoInfo.stub(dir.appendingPathComponent("a.jpg"))!
        for v in [Double.infinity, -.infinity, .nan, 1e300, 1e-300, -1] {
            info.exposureTime = v; info.iso = v; info.fNumber = v; info.focalLength = v; info.duration = v
            _ = info.exposureText
            _ = info.durationText
        }
    }

    /// „SubsecTimeOriginal“ ist Text aus der Datei: „1e300“ machte aus dem Datum eine Zahl außerhalb jeder Ganzzahl.
    func testSubsecondsWithExponent() throws {
        let url = try jpeg("sub.jpg", exif: [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00",
                                             kCGImagePropertyExifSubsecTimeOriginal: "1e300"])
        let info = try XCTUnwrap(PhotoInfo.read(url))
        _ = CardRatings.key(info)
        // Apples Bildbibliothek zählt bei diesem Wert selbst einige Sekunden dazu; wichtig ist nur ein brauchbares Datum.
        let wanted = try XCTUnwrap(PhotoInfo.exifDateFormatter.date(from: "2026:05:01 10:00:00"))
        XCTAssertLessThan(abs(try XCTUnwrap(info.date).timeIntervalSince(wanted)), 60)
    }

    func testRatingsAreClamped() throws {
        for (text, want) in [("9223372036854775807", 5), ("-9223372036854775808", -1), ("3", 3)] {
            let url = try jpeg("r\(want).jpg")
            try """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="\(text)"/></rdf:RDF></x:xmpmeta>
            """.write(to: Library.sidecarURL(for: url), atomically: true, encoding: .utf8)
            XCTAssertEqual(Library.rating(for: try XCTUnwrap(PhotoInfo.read(url))).stars, want)
        }
    }

    /// Zwei gleichnamige Einträge in einer fremden Fremd-Datenbank beendeten die App beim Öffnen der Sitzung.
    func testForeignDatabaseWithDuplicateEntities() throws {
        let file = dir.appendingPathComponent("Fremd.cosessiondb")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE ZENTITIES (ZNAME, Z_ENT); INSERT INTO ZENTITIES VALUES ('AlbumCollection', 1), ('AlbumCollection', 2);", nil, nil, nil)
        sqlite3_close(db)
        XCTAssertNoThrow(try Session.open(dir))
    }

    /// Das gemeinsame Import-Protokoll liegt auf der Platte und kann von woanders stammen.
    func testImportLogTimesDoNotOverflow() {
        XCTAssertFalse(ImportLog.sameShot(.min, 1))
        XCTAssertFalse(ImportLog.sameShot(.max, -1))
        XCTAssertTrue(ImportLog.sameShot(3600, 0))
    }

    /// Eine Sitzungsdatei aus fremder Hand darf beim Öffnen keine Ordner außerhalb der Sitzung anlegen.
    func testOpeningSessionCreatesNothingOutside() throws {
        let root = dir.appendingPathComponent("Sitzung", isDirectory: true)
        var s = try Session.create(name: "Sitzung", in: dir)
        let away = dir.appendingPathComponent("Woanders")
        s.manifest.folders[.selects] = away.path
        s.manifest.folders[.output] = "../Daneben"
        try s.save()
        _ = try Session.open(root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: away.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Daneben").path))
    }

    /// Ebenso beim Zurücklegen aus dem Papierkorb: Der Herkunftsort steht in der Sitzungsdatei.
    func testRestoreCreatesNoFolderOutside() throws {
        var s = try Session.create(name: "Sitzung", in: dir)
        let photo = s.url(.trash).appendingPathComponent("a.jpg")
        try FileManager.default.copyItem(at: try jpeg("a.jpg"), to: photo)
        let away = dir.appendingPathComponent("Woanders")
        s.manifest.trashOrigins[s.store(photo)] = away.path
        let moved = try s.restore([photo])
        XCTAssertFalse(FileManager.default.fileExists(atPath: away.path))
        XCTAssertEqual(moved.values.first?.deletingLastPathComponent().path, s.url(.capture).path)
    }

    /// Eine Verknüpfung als Begleitdatei: Bewerten ersetzt sie, die Datei dahinter bleibt unverändert.
    func testRatingDoesNotWriteThroughSymlink() throws {
        let url = try jpeg("b.jpg"), victim = dir.appendingPathComponent("Opfer.txt")
        try "".write(to: victim, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: Library.sidecarURL(for: url), withDestinationURL: victim)
        try? Library.setRating(Rating(stars: 4), for: url)
        XCTAssertEqual(try Data(contentsOf: victim).count, 0)
    }

    /// Begleitdateien, die keine normalen Dateien sind (benannte Pipe), dürfen die App nicht anhalten.
    func testSidecarsThatAreNotFiles() throws {
        let url = try jpeg("p.jpg")
        XCTAssertEqual(mkfifo(Library.sidecarURL(for: url).path, 0o600), 0)
        XCTAssertEqual(mkfifo(Library.dopURL(for: url).path, 0o600), 0)
        let c1 = dir.appendingPathComponent("CaptureOne/Settings", isDirectory: true)
        try FileManager.default.createDirectory(at: c1, withIntermediateDirectories: true)
        XCTAssertEqual(mkfifo(c1.appendingPathComponent("p.jpg.cos").path, 0o600), 0)
        let info = try XCTUnwrap(PhotoInfo.read(url))
        let done = expectation(description: "liest nicht endlos")
        DispatchQueue.global().async { _ = Library.rating(for: info); done.fulfill() }
        wait(for: [done], timeout: 3)
    }

    func testSidecarPointingToEndlessDevice() throws {
        let link = dir.appendingPathComponent("z.xmp")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: "/dev/null"))
        XCTAssertNil(XMPSidecar.data(link), "Geräte werden nie gelesen; /dev/zero hört nie auf")
    }
}
