import XCTest
@testable import PhotoSortCore

final class LocalizationTests: XCTestCase {
    /// Ohne Übersetzungen im Bundle gilt der deutsche Text; Zahlen bleiben ohne Tausenderpunkt („2027“, nicht „2.027“).
    func testNumbersStayUngrouped() {
        XCTAssertEqual(L("Jahreskalender \(2027)"), "Jahreskalender 2027")
        XCTAssertEqual(L("\(12) von \(3602) Fotos"), "12 von 3602 Fotos")
    }

    /// Gespeichert werden immer die festen Werte, übersetzt wird nur die Anzeige.
    func testStoredLabelsAreNotLocalized() {
        XCTAssertEqual(Rating.labels, ["Rot", "Gelb", "Grün", "Blau", "Lila"])
        XCTAssertEqual(Rating.title(ofLabel: "Eigenes"), "Eigenes")
    }

    /// Die englische Tabelle liefert für jeden Text etwas und behält die Platzhalter in richtiger Zuordnung.
    func testEnglishTable() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: root.appending(path: "Localization")))
        let path = try XCTUnwrap(bundle.path(forResource: "en", ofType: "lproj"))
        let en = try XCTUnwrap(Bundle(path: path))
        let name = "A.jpg", folder = "Trip"
        XCTAssertEqual(String(localized: "\(name) nach „\(folder)“ verschieben", bundle: en), "Move A.jpg to “Trip”")
        XCTAssertEqual(String(localized: "Grün", bundle: en), "Green")
    }

    /// „Wie der Mac“ löscht den Eintrag; auch Werte aus den Systemeinstellungen („de-AT“) werden erkannt.
    func testLanguageChoice() throws {
        let domain = "PhotoSortTest-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { d.removePersistentDomain(forName: domain) }
        XCTAssertEqual(LanguageChoice.stored(domain: domain), .system)
        for c in [LanguageChoice.en, .de, .system] {
            c.store(in: d)
            XCTAssertEqual(LanguageChoice.stored(domain: domain), c)
        }
        d.set(["de-AT", "en"], forKey: "AppleLanguages")
        XCTAssertEqual(LanguageChoice.stored(domain: domain), .de)
    }
}
