import XCTest
import LandscapeCore
@testable import LandscapeEditor

/// Tasten der Station Sichten: eigene Befehle vor der Belegung der eingebetteten Ansicht.
final class SichtenKeyTests: XCTestCase {
    private func route(_ commands: [CommandID] = [], special: SichtenKey.Special? = nil, fallback: ShortcutAction? = nil,
                       _ c: SichtenKey.Context = .init()) -> SichtenKey {
        SichtenKey.route(commands: commands, special: special, fallback: fallback, context: c)
    }

    func testSterneUndAblehnen() {
        XCTAssertEqual(route([.stars3]), .run(.stars3))
        XCTAssertEqual(route([.reject]), .run(.reject))
        // Ohne Weiterspringen setzt die gleiche Taste zurück, mit Weiterspringen nicht.
        XCTAssertEqual(route([.stars3], .init(autoAdvance: false, commonStars: 3)), .run(.stars0))
        XCTAssertEqual(route([.stars3], .init(autoAdvance: true, commonStars: 3)), .run(.stars3))
    }

    func testEtikettenNichtAufDerKarte() {
        XCTAssertEqual(route([.labelRed]), .label("Rot"))
        XCTAssertEqual(route([.labelRed], .init(hasCard: true)), .ignore)
    }

    func testAnsichten() {
        XCTAssertEqual(route([.toggleGallery]), .run(.viewLoupe))
        XCTAssertEqual(route([.toggleGallery], .init(view: .vergleich)), .run(.viewGrid))
        XCTAssertEqual(route(special: .space), .run(.toggleLoupe))
        XCTAssertEqual(route(special: .enter), .run(.toggleLoupe))
        XCTAssertEqual(route(special: .enter, .init(view: .vergleich)), .standard)
        XCTAssertEqual(route(special: .enter, .init(view: .lupe)), .run(.toggleLoupe))
        XCTAssertEqual(route(special: .escape, .init(view: .lupe, zoomed: true)), .run(.zoomReset))
        XCTAssertEqual(route(special: .escape, .init(view: .lupe)), .standard)
        XCTAssertEqual(route([.loupeZoom], .init(view: .lupe)), .run(.toggleZoom))
        XCTAssertEqual(route([.toggleInfo]), .run(.toggleSidebar))
        XCTAssertEqual(route([.thumbsLarger]), .thumbs(1.25))
    }

    func testKuerzelInMenues() {
        XCTAssertEqual(SichtenKey.hintCommand(.stars4), .stars4)
        XCTAssertEqual(SichtenKey.hintCommand(.trashSelection), .moveToTrash)
        XCTAssertNil(SichtenKey.hintCommand(.viewCompare))
    }

    func testLoeschen() {
        XCTAssertEqual(route(special: .delete), .moveToTrash)
        XCTAssertEqual(route(special: .delete, .init(showingTrash: true)), .ignore)
        XCTAssertEqual(route(special: .delete, .init(hasCard: true)), .deleteFromSource)
        XCTAssertEqual(route(special: .delete, .init(hasSession: false)), .deleteFromSource)
        XCTAssertEqual(route(special: .delete, .init(isCollection: true)), .standard)
    }

    func testUmbelegteTasteWirktNichtMehr() {
        // „1“ ist keinem Befehl mehr zugeordnet: die Werksbelegung der Ansicht darf sie nicht wiederbeleben.
        XCTAssertEqual(route(fallback: .stars1), .ignore)
        XCTAssertEqual(route(fallback: .viewCompare), .standard)
    }
}
