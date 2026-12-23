import PhotoSortCore
import XCTest
@testable import PhotoSortUI

@MainActor
final class UsabilityTests: XCTestCase {
    func testFilterClicks() {
        let all = IngestSettings.allStars
        XCTAssertEqual(StarFilterPicker.filter(all, toggling: 5), [5], "Der erste Klick zeigt nur diese Stufe")
        XCTAssertEqual(StarFilterPicker.filter([5], toggling: 4), [4, 5])
        XCTAssertEqual(StarFilterPicker.filter([4, 5], toggling: 4), [5])
        XCTAssertEqual(StarFilterPicker.filter([5], toggling: 5), all, "Ohne Auswahl ist nichts gefiltert")
    }

    func testErrorsStayUntilClosed() {
        let b = BrowserModel()
        b.fail("Kaputt"); b.fail("Kaputt")
        XCTAssertEqual(b.status, "Kaputt")
        XCTAssertEqual(b.toasts.toasts.filter(\.isError).count, 1)
        b.announce("Fertig")
        XCTAssertEqual(b.toasts.toasts.map(\.isError), [true, false])
    }

    func testStartScreenOnlyWithoutPhotos() {
        let b = BrowserModel()
        XCTAssertTrue(b.isStartScreen)
        b.workspace = .import
        XCTAssertFalse(b.isStartScreen)
        XCTAssertFalse(BrowserModel(initialFolder: FileManager.default.temporaryDirectory).isStartScreen)
    }

    /// Findet die Seite zur Sprungmarke. Ordner aus dem App-Bundle sind relative Adressen; WebKit braucht eine vollständige.
    func testHelpPageURL() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Hilfe-\(UUID().uuidString)", isDirectory: true)
        let folder = URL(fileURLWithPath: "en.lproj", isDirectory: true, relativeTo: base)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data("<h1><a name=\"assistent\"></a>A</h1>".utf8).write(to: folder.appendingPathComponent("a.html"))
        try Data("<h2><a name=\"jahreskalender\"></a>J</h2>".utf8).write(to: folder.appendingPathComponent("b.html"))
        let url = try XCTUnwrap(HelpWindow.pageURL(.jahreskalender, in: folder))
        XCTAssertEqual(url.scheme, "file")
        XCTAssertEqual(url.lastPathComponent, "b.html")
        XCTAssertEqual(url.fragment, "jahreskalender")
        XCTAssertNil(HelpWindow.pageURL(.faq, in: folder))
    }
}
