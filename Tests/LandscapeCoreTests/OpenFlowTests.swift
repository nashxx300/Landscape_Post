import LandscapeCore
@testable import LandscapeEditor
import XCTest

/// Statuspunkte in allen Bearbeitungsstationen, Rückfrage vor dem Kopieren, Maske auf Reparatur-Ebenen.
final class OpenFlowTests: XCTestCase {
    /// Karte im Finder ausgeworfen: Fenster erkennen, die sie zeigen. Kartennamen enden bei manchen Kameras mit Leerzeichen.
    func testOrtAufDemLaufwerk() {
        let card = URL(fileURLWithPath: "/Volumes/KARTE  ", isDirectory: true)
        XCTAssertTrue(OutsideImport.lies(card, on: card))
        XCTAssertTrue(OutsideImport.lies(card.appendingPathComponent("DCIM/100ABC"), on: card))
        XCTAssertFalse(OutsideImport.lies(URL(fileURLWithPath: "/Volumes/KARTE   2/DCIM"), on: card))
        XCTAssertFalse(OutsideImport.lies(URL(fileURLWithPath: "/Volumes/KARTE/DCIM"), on: card))
        XCTAssertFalse(OutsideImport.lies(URL(fileURLWithPath: "/Users/x"), on: URL(fileURLWithPath: "/")))
    }

    func testFehlendeDateienVorDemKopieren() throws {
        let there = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".NEF")
        try Data([1]).write(to: there)
        defer { try? FileManager.default.removeItem(at: there) }
        let gone = URL(fileURLWithPath: "/Volumes/KARTE  /DCIM/1.NEF")
        XCTAssertEqual(OutsideImport.unreachable([there, gone]), [gone])
    }

    func testStatusTastenGeltenVonEntwickelnBisExport() {
        let store = ShortcutStore(defaults: nil)
        for s in [StationID.develop, .combine, .light, .export] {
            for (k, c) in [("6", CommandID.statusRejected), ("7", .statusInProgress), ("8", .statusDone)] {
                XCTAssertEqual(store.matching([KeyShortcut(stored: k)!], in: s), [c], "\(s) \(k)")
            }
            XCTAssertTrue(ToolbarItemID.standard(s).contains(.status), "\(s)")
        }
        XCTAssertFalse(CommandID.statusDone.stations.contains(.library))
    }

    /// Eine vor den Statuspunkten gespeicherte eigene Leiste bekommt sie dazu, sonst bleibt sie, wie sie war.
    func testAlteEigeneLeisteBekommtDenStatus() throws {
        let json = #"{"name":"Eigen","stations":{"combine":{"docks":{},"toolbar":["build","undo","hand"]},"#
            + #""export":{"docks":{},"toolbar":["clipping"]},"light":{"docks":{},"toolbar":["crop","undo"]}}}"#
        let w = try WorkspaceLayout.decode(Data(json.utf8))
        XCTAssertEqual(w[.combine].toolbar?.filter { $0 != .status }, [.build, .undo, .hand])
        XCTAssertEqual(w[.combine].toolbar?.filter { $0 == .status }.count, 1)
        XCTAssertEqual(w[.export].toolbar, [.clipping, .status])
        XCTAssertEqual(w[.light].toolbar, [.crop, .undo], "dort gab es den Status schon: ausgeblendet bleibt")
    }

    func testAusgeblendeterStatusBleibtAusgeblendet() throws {
        var w = WorkspaceLayout.standard
        var l = w[.combine]
        l.toggleToolbarItem(.status, station: .combine)
        w.stations[.combine] = l
        let loaded = try WorkspaceLayout.decode(try w.encoded())
        XCTAssertFalse(loaded[.combine].toolbarItems(.combine).contains(.status))
        XCTAssertEqual(loaded[.combine].toolbar, l.toolbar)
    }

    func testRueckfrageNurWennKopiertWirdUndJemandAntwortenKann() {
        XCTAssertTrue(OutsideImport.shouldAsk(newCopies: 2, arguments: ["app"], suppressed: false))
        XCTAssertFalse(OutsideImport.shouldAsk(newCopies: 0, arguments: ["app"], suppressed: false))
        XCTAssertFalse(OutsideImport.shouldAsk(newCopies: 2, arguments: ["app"], suppressed: true))
        XCTAssertFalse(OutsideImport.shouldAsk(newCopies: 2, arguments: ["app", "--do", "open:a.jpg"], suppressed: false))
    }

    /// Nach dem Kopieren zeigen alle Aufnahmen in die Session: Übersprungene Duplikate auf die vorhandene Datei.
    func testAufnahmenNachDemKopieren() {
        func photo(_ path: String) -> PhotoInfo { PhotoInfo.stub(URL(fileURLWithPath: path))! }
        let card = ["/card/a.jpg", "/card/b.jpg", "/card/c.jpg"].map { URL(fileURLWithPath: $0) }
        let photos = card.map { photo($0.path) } + [photo("/s/Capture/d.jpg")]
        let copy = URL(fileURLWithPath: "/s/Capture/a.jpg"), old = URL(fileURLWithPath: "/s/Capture/alt.jpg")
        let moved = OutsideImport.relocated(photos, outside: card, copies: [card[0]: copy, card[1]: old, card[2]: old])
        XCTAssertEqual(moved?.map(\.url.path), ["/s/Capture/a.jpg", "/s/Capture/alt.jpg", "/s/Capture/d.jpg"])
        XCTAssertNil(OutsideImport.relocated(photos, outside: card, copies: [card[0]: copy]), "eine fehlt: kein Blatt")
    }

    func testDasNaechsteBlattWartetBisDasSichtbareZuIst() {
        var chain = SheetChain<String>()
        XCTAssertTrue(chain.request("Session wählen"), "nichts zu sehen: sofort")
        chain.appeared()
        XCTAssertFalse(chain.request("Kopieren?"), "während das erste noch zugeht: warten")
        XCTAssertEqual(chain.dismissed(), "Kopieren?")
        chain.appeared()
        XCTAssertNil(chain.dismissed(), "nichts wartet")
        XCTAssertTrue(chain.request("Schnellbearbeitung"), "schon zu: sofort")
    }

    /// Auf einer Reparatur-Ebene geht die Maske weder beim Ändern noch durch „Immer“ von selbst auf.
    func testReparaturEbeneOeffnetKeineMaske() {
        for auto in MaskAutoDisplay.allCases {
            var v = MaskVisibility(auto: auto)
            v.selected(layer: true, repair: true)
            v.edited(repair: true)
            XCTAssertEqual(v.shown, .image, "\(auto): Maske-Menü")
            v.setAuto(.always, layer: true, repair: true)
            XCTAssertEqual(v.shown, .image, "\(auto): auf „Immer“ gestellt")
            v.controlUsed(); v.controlReleased()
            XCTAssertEqual(v.shown, .image, "\(auto): Regler")
            v.selected(layer: true)
            XCTAssertEqual(v.shown, .overlay, "die nächste Ebene zeigt sie wieder")
        }
    }

    /// Von Hand eingeschaltet bleibt die Maske auch beim Ändern auf der Reparatur-Ebene.
    func testMaskeVonHandBleibt() {
        var v = MaskVisibility()
        v.toggleBlackWhite()
        v.selected(layer: true, repair: true)
        v.edited(repair: true)
        XCTAssertEqual(v.shown, .mask)
    }
}
