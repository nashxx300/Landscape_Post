import LandscapeCore
@testable import LandscapeEditor
import XCTest

/// Eigene Tastenbelegung (`ShortcutStore`). Nie mit den Einstellungen der App: Speicher ohne bzw. mit eigenem Bereich.
final class ShortcutTests: XCTestCase {
    private func key(_ s: String) -> KeyShortcut { KeyShortcut(stored: s)! }

    func testVorgabenSindEindeutigUndErlaubt() {
        let store = ShortcutStore(defaults: nil)
        for c in CommandID.allCases {
            for s in c.defaultShortcuts {
                XCTAssertTrue(store.conflicts(s, for: c).isEmpty, "\(c) \(s.display) doppelt: \(store.conflicts(s, for: c))")
                XCTAssertTrue(c.isFixed || ShortcutStore.problem(s, for: c) == nil, "\(c) \(s.display): eigene Vorgabe nicht erlaubt")
                XCTAssertTrue(KeyShortcut(stored: s.stored) == s)
            }
            XCTAssertTrue(!c.stations.isEmpty && !c.title.isEmpty && !c.symbol.isEmpty)
        }
    }

    func testJederBefehlStehtGenauEinmalInDerUebersicht() {
        let all = CommandID.groups.flatMap(\.commands)
        XCTAssertTrue(all.count == Set(all).count)
        XCTAssertTrue(Set(all) == Set(CommandID.allCases))
    }

    func testNeueTasteWirktUndDieAlteNichtMehr() {
        let s = ShortcutStore(defaults: nil)
        XCTAssertTrue(s.assign(key("k"), to: .toolBrush))
        XCTAssertTrue(s.matching([key("k")], in: .light) == [.toolBrush])
        XCTAssertTrue(s.matching([key("b")], in: .light).isEmpty)
        XCTAssertTrue(s.isCustom(.toolBrush) && !s.isCustom(.toolErase))
        // Zurück auf die Vorgabe von Hand: keine Abweichung mehr.
        s.assign(key("b"), to: .toolBrush)
        XCTAssertTrue(s.custom.isEmpty)
    }

    func testBelegteTasteWechseltDenBefehl() {
        let s = ShortcutStore(defaults: nil)
        XCTAssertTrue(s.conflicts(key("b"), for: .toolRepair) == [.toolBrush])
        s.assign(key("b"), to: .toolRepair)
        XCTAssertTrue(s.matching([key("b")], in: .develop) == [.toolRepair])
        XCTAssertTrue(s.shortcuts(.toolBrush).isEmpty && s.isCustom(.toolBrush))
        // Radial hat zwei Tasten: Nur die vergebene geht verloren.
        s.assign(key("t"), to: .toolSelect)
        XCTAssertTrue(s.shortcuts(.toolRadial) == [key("f")])
    }

    func testGleicheTasteInVerschiedenenStationen() {
        let s = ShortcutStore(defaults: nil)
        // Q: nur Reparieren; S: Aufnahme allein in Kombinieren; X: Farbe tauschen und in Sichten Ablehnen.
        XCTAssertTrue(s.matching([key("q")], in: .light) == [.toolRepair] && s.matching([key("q")], in: .combine).isEmpty)
        XCTAssertTrue(s.matching([key("s")], in: .combine) == [.toggleSource])
        XCTAssertTrue(s.matching([key("x")], in: .library) == [.reject] && s.matching([key("x")], in: .light) == [.swapColor])
        XCTAssertTrue(s.conflicts(key("l"), for: .toggleDifference).isEmpty)
        // Mit ⌘ gilt eine Taste überall.
        XCTAssertTrue(s.conflicts(key("⌘e"), for: .groupLayer) == [.exportNow])
    }

    func testZuruecksetzenLaesstNieDoppelteTasten() {
        let s = ShortcutStore(defaults: nil)
        s.assign(key("b"), to: .toolRepair)      // nimmt dem Pinsel das B
        s.assign(key("q"), to: .toolErase)       // und Q gehört jetzt dem Radierer
        s.reset(.toolBrush)
        XCTAssertTrue(s.shortcuts(.toolBrush) == [key("b")])
        for c in CommandID.allCases { for k in s.shortcuts(c) { XCTAssertTrue(s.conflicts(k, for: c).isEmpty, "\(c) \(k.display)") } }
        XCTAssertTrue([.toolBrush, .toolRepair, .toolErase].allSatisfy { !s.isCustom($0) })
        // Wer seine Taste abgegeben hat, bekommt sie erst mit dem eigenen Zurücksetzen wieder.
        s.assign(key("s"), to: .toolErase)
        s.reset(.toolErase)
        XCTAssertTrue(s.shortcuts(.toggleSource).isEmpty)
        s.reset(.toggleSource)
        XCTAssertTrue(s.custom.isEmpty)
        s.assign(key("k"), to: .toolHand)
        s.resetAll()
        XCTAssertTrue(s.custom.isEmpty)
    }

    func testUnpassendeTastenWerdenAbgelehnt() {
        let s = ShortcutStore(defaults: nil)
        XCTAssertTrue(ShortcutStore.problem(key("k"), for: .newSession) == .needsCommand)
        XCTAssertTrue(ShortcutStore.problem(key("⌘k"), for: .toolBrush) == .noCommand)
        for r in ["⌘q", "⌘w", "⌘c", "⌘z", "⇧⌘z", "⌘,", "⌘h"] { XCTAssertTrue(ShortcutStore.problem(key(r), for: .newSession) == .reserved, "\(r)") }
        XCTAssertTrue(ShortcutStore.problem(key("↑"), for: .layerUp) == .reserved)
        XCTAssertTrue(ShortcutStore.problem(key("⌘y"), for: .undo) == .reserved)
        XCTAssertTrue(!s.assign(key("k"), to: .newSession) && !s.assign(key("⌘y"), to: .undo) && s.custom.isEmpty)
        // Ebenenbefehle gehen mit und ohne ⌘.
        XCTAssertTrue(s.assign(key("n"), to: .newEmptyLayer) && s.assign(key("⌘l"), to: .newEmptyLayer))
        for k in ["", " ", "\t", "\u{1B}", "\u{F708}", "ab", "⌘", "⇧⌘"] { XCTAssertTrue(KeyShortcut(stored: k) == nil, "„\(k)“") }
    }

    func testDeutscheTastatur() {
        // ⌥5 = „[“: Pinsel kleiner, als Taste und beim Festlegen.
        let bracket = KeyShortcut.candidates(key: "5", base: "5", typed: "[", .option)
        let s = ShortcutStore(defaults: nil)
        XCTAssertTrue(s.matching(bracket, in: .light) == [.brushSmaller])
        XCTAssertTrue(KeyShortcut.recorded(key: "5", base: "5", typed: "[", .option) == key("["))
        // Zeichen mit ⇧ („?“): das Zeichen zählt. ⇧K: eigene Taste, ohne eigene Belegung wie K.
        XCTAssertTrue(KeyShortcut.recorded(key: "?", base: "'", typed: "?", .shift) == key("?"))
        XCTAssertTrue(KeyShortcut.recorded(key: "K", base: "k", typed: "K", .shift) == key("⇧k"))
        XCTAssertTrue(s.matching(KeyShortcut.candidates(key: "B", base: "b", typed: "B", .shift), in: .light) == [.toolBrush])
        s.assign(key("⇧b"), to: .toolSelect)
        XCTAssertTrue(s.matching(KeyShortcut.candidates(key: "B", base: "b", typed: "B", .shift), in: .light) == [.toolSelect])
        XCTAssertTrue(s.matching([key("b")], in: .light) == [.toolBrush])
        // ⇧⌘7 ist dieselbe Taste wie „⌘/“ (Tastenbelegung).
        let slash = KeyShortcut.candidates(key: "/", base: "7", typed: "/", [.command, .shift])
        XCTAssertTrue(s.conflicts(key("⇧⌘7"), pressed: slash, for: .openFolder) == [.showShortcuts])
        s.assign(key("⇧⌘7"), pressed: slash, to: .openFolder)
        XCTAssertTrue(s.matching(slash) == [.openFolder] && s.shortcuts(.showShortcuts).isEmpty)
    }

    /// ⇧⌘N und ⌘N sind zwei Tasten: Wer die eine vergibt, darf die andere nicht verlieren.
    func testUmschaltTasteLaesstDieTasteOhneUmschaltInRuhe() {
        let s = ShortcutStore(defaults: nil)
        let shiftN = KeyShortcut.candidates(key: "N", base: "n", typed: "N", [.command, .shift])
        XCTAssertEqual(s.conflicts(key("⇧⌘n"), pressed: shiftN, for: .newAlbum), [], "eigene Vorgabe noch einmal")
        XCTAssertEqual(s.conflicts(key("⇧⌘n"), pressed: shiftN, for: .openFolder), [.newAlbum])
        s.assign(key("⇧⌘n"), pressed: shiftN, to: .openFolder)
        XCTAssertEqual(s.shortcuts(.newSession), [key("⌘n")])
        let shiftB = KeyShortcut.candidates(key: "B", base: "b", typed: "B", .shift)
        XCTAssertEqual(s.conflicts(key("⇧b"), pressed: shiftB, for: .toolSelect), [])
        s.assign(key("⇧b"), pressed: shiftB, to: .toolSelect)
        XCTAssertEqual(s.shortcuts(.toolBrush), [key("b")])
    }

    func testBelegungUeberlebtDenNeustart() throws {
        let name = "lp-test-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        let a = ShortcutStore(defaults: d)
        a.assign(key("b"), to: .toolRepair)
        a.assign(key("⌥⌘k"), to: .cullCard)
        a.clear(.reject)
        let b = ShortcutStore(defaults: d)
        XCTAssertTrue(b.custom == a.custom && b.shortcuts(.toolRepair) == [key("b")] && b.shortcuts(.toolBrush).isEmpty && b.shortcuts(.reject).isEmpty)
        b.resetAll()
        XCTAssertTrue(d.dictionary(forKey: ShortcutStore.key) == nil)
    }

    /// S ist die neue Vorgabe für „Aufnahme allein“: Wer S schon selbst vergeben hat, behält seine Belegung.
    func testNeueVorgabeVerdraengtKeineEigeneTaste() {
        let c = ShortcutStore.cleaned(["toolBrush": ["s"]])
        XCTAssertTrue(c[.toolBrush] == [key("s")] && c[.toggleSource] == [])
    }

    func testBeschaedigteEinstellungenSchadenNicht() {
        let raw: [String: Any] = [
            "gibtEsNicht": ["b"], "toolBrush": 7, "toolErase": ["", "ab", "⌘e"], "undo": ["k"],
            "toolHand": ["k"], "toolSelect": ["k"],          // zweimal dieselbe Taste: Die erste gilt
            "newSession": ["n"],                             // Menübefehl ohne ⌘
            "toolRepair": ["b"],                             // B gehört ohne eigene Belegung dem Pinsel
            "toolCrop": Array(repeating: "9", count: 100_000),
        ]
        let c = ShortcutStore.cleaned(raw)
        XCTAssertTrue(c[.toolBrush] == [] && c[.toolRepair] == [key("b")])
        XCTAssertTrue(c[.toolErase] == nil && c[.undo] == nil && c[.newSession] == nil)
        XCTAssertTrue(c[.toolHand] == [key("k")] && c[.toolSelect] == nil)
        XCTAssertTrue(c[.toolCrop]!.count <= 4)
    }
}
