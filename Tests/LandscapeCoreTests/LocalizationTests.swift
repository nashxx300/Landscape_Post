import XCTest
@testable import LandscapeCore

/// Texte mit eingesetzten Werten (Übersetzungen): Schlüssel, Reihenfolge, nummerierte Platzhalter.
final class LocalizationTests: XCTestCase {
    func testKeyAndFallback() {
        let n = 3, name = "100 % %@"
        let t: LocalizedText = "\(n) von „\(name)“ bei 50 %"
        XCTAssertEqual(t.key, "%@ von „%@“ bei 50 %")
        // Ohne Übersetzung bleibt der deutsche Text; Prozentzeichen in Werten werden nicht als Platzhalter gelesen.
        XCTAssertEqual(tr("\(n) von „\(name)“ bei 50 %"), "3 von „100 % %@“ bei 50 %")
        XCTAssertEqual(tr("ohne Werte 50 %"), "ohne Werte 50 %")
        XCTAssertEqual(loc(""), "")
    }

    func testNumberedPlaceholders() {
        XCTAssertEqual(LocalizedText.fill("%2$@ of %1$@", ["a", "b"]), "b of a")
        XCTAssertEqual(LocalizedText.fill("%@ %@ %", ["a"]), "a  %")
        XCTAssertEqual(LocalizedText.fill("%9$@!", ["a"]), "!")
    }

    /// Text für String(format:) muss unverändert durchkommen.
    func testFormatStringsStayIntact() {
        XCTAssertEqual(String(format: tr("%.1f px · %.0f %%"), 1.25, 50.0), String(format: "%.1f px · %.0f %%", 1.25, 50.0))
    }

    func testContextFallsBackToPlainText() {
        XCTAssertEqual(loc("Basis", context: "Regler"), "Basis")
    }

    func testStoredNamesOnlyTranslateForDisplay() {
        XCTAssertEqual(Adjustment.shownName("Mein Himmel"), "Mein Himmel")
        XCTAssertEqual(AutoDevelopEngine.skyLayerName, "Himmel (Auto)")
        XCTAssertEqual(AutoDevelopEngine.wildlifeLayerName, "Wildlife (Auto)")
    }
}
