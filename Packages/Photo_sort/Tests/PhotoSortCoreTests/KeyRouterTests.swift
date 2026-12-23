import Foundation
import XCTest
@testable import PhotoSortCore

final class KeyRouterTests: XCTestCase {
    private func router(_ preset: ShortcutPreset) -> KeyRouter {
        KeyRouter(settings: ShortcutSettings(preset: preset))
    }

    func testPresetsHaveNoConflicts() {
        for preset in ShortcutPreset.allCases {
            XCTAssertEqual(ShortcutSettings(preset: preset).conflictList(), [], "\(preset)")
            XCTAssertEqual(preset.bindings.count, ShortcutAction.allCases.count, "\(preset)")
        }
    }

    func testForeignTargetCollectionViaShiftB() {
        let r = router(.letterLabels)
        let ctx = KeyContext()
        XCTAssertEqual(r.route(key: "B", modifiers: [.shift], context: ctx), .toggleTargetCollection)
        XCTAssertEqual(r.route(key: "b", modifiers: [], context: ctx), .labelBlue)
        let lr = router(.numberLabels)
        XCTAssertEqual(lr.route(key: "b", modifiers: [], context: ctx), .toggleTargetCollection)
    }

    func testMigrationOfOldSettings() throws {
        // Alter Stand: nur Sterne/Etiketten/Stufen 1–4, Fremd-Belegung.
        var old = ShortcutSettings(preset: .letterLabels)
        let keep: Set<String> = Set(ShortcutAction.starActions.map(\.rawValue)
            + ShortcutAction.colorActions.map(\.rawValue) + ShortcutAction.tierActions.map(\.rawValue))
        old.bindings = old.bindings.filter { keep.contains($0.key) }
        let data = try JSONEncoder().encode(old)
        let migrated = try XCTUnwrap(ShortcutSettings.migrated(from: data))
        XCTAssertEqual(migrated.shortcut(for: .labelBlue), RatingShortcut(key: "b"))
        XCTAssertEqual(migrated.shortcut(for: .toggleTargetCollection), RatingShortcut(key: "b", shift: true))
        XCTAssertEqual(migrated.shortcut(for: .viewGrid), RatingShortcut(key: "g"))
        XCTAssertEqual(migrated.shortcut(for: .tierPromote), RatingShortcut(key: "up", option: true))
        for action in ShortcutAction.allCases { XCTAssertNotNil(migrated.bindings[action.rawValue], "\(action)") }
        XCTAssertEqual(migrated.conflictList(), [])
    }

    func testMigrationKeepsUserChoiceAndLeavesTakenKeyUnassigned() throws {
        // Nutzer hat „G“ bereits für Etikett Lila vergeben → neue Aktion „Raster“ bleibt unbelegt.
        var old = ShortcutSettings(preset: .numberLabels)
        old.bindings = old.bindings.filter { ShortcutAction.colorActions.map(\.rawValue).contains($0.key) }
        old.setShortcut(RatingShortcut(key: "g"), for: .labelPurple)
        let migrated = try XCTUnwrap(ShortcutSettings.migrated(from: JSONEncoder().encode(old)))
        XCTAssertEqual(migrated.shortcut(for: .labelPurple), RatingShortcut(key: "g"))
        XCTAssertFalse(migrated.shortcut(for: .viewGrid).isAssigned)
        XCTAssertEqual(migrated.conflictList(), [])
    }

    func testExistingB5ConflictIsReportedNotOverwritten() throws {
        var s = ShortcutSettings(preset: .letterLabels)
        s.setShortcut(RatingShortcut(key: "b"), for: .toggleTargetCollection)
        let loaded = try XCTUnwrap(ShortcutSettings.migrated(from: JSONEncoder().encode(s)))
        XCTAssertEqual(loaded.shortcut(for: .toggleTargetCollection), RatingShortcut(key: "b"))
        let list = loaded.conflictList()
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(Set(list[0].actions), [.labelBlue, .toggleTargetCollection])
        XCTAssertEqual(loaded.conflicts()[RatingShortcut(key: "b")]?.count, 2)
    }

    func testConflictDetectionAllActions() {
        var s = ShortcutSettings(preset: .numberLabels)
        // global vs. Ansicht-Aktion: Konflikt
        s.setShortcut(RatingShortcut(key: "1", command: true), for: .viewGrid)
        XCTAssertEqual(s.conflictList().count, 1)
        XCTAssertEqual(Set(s.conflictList()[0].actions), [.workspaceImport, .viewGrid])
    }

    func testContextSeparationAllowsSameKey() {
        var s = ShortcutSettings(preset: .numberLabels)
        // Info (nur Lupe) und Dichte (nur Raster) dürfen dieselbe Taste haben.
        s.setShortcut(RatingShortcut(key: "i"), for: .toggleInfo)
        s.setShortcut(RatingShortcut(key: "i"), for: .cycleDensity)
        XCTAssertEqual(s.conflictList(), [])
        let r = KeyRouter(settings: s)
        XCTAssertEqual(r.route(key: "i", modifiers: [], context: KeyContext(view: .lupe)), .toggleInfo)
        XCTAssertEqual(r.route(key: "i", modifiers: [], context: KeyContext(view: .raster)), .cycleDensity)
        // Aber gleiche Taste wie eine Aktion, die in allen Ansichten gilt, kollidiert.
        s.setShortcut(RatingShortcut(key: "i"), for: .labelRed)
        XCTAssertFalse(s.conflictList().isEmpty)
    }

    func testViewScopedKeys() {
        let r = router(.numberLabels)
        XCTAssertNil(r.route(key: "s", modifiers: [], context: KeyContext(view: .lupe)))
        XCTAssertEqual(r.route(key: "s", modifiers: [], context: KeyContext(view: .raster)), .toggleStacks)
        XCTAssertEqual(r.route(key: "z", modifiers: [], context: KeyContext(view: .lupe)), .toggleZoom)
        XCTAssertNil(r.route(key: "z", modifiers: [], context: KeyContext(view: .raster)))
        XCTAssertEqual(r.route(key: "down", modifiers: [], context: KeyContext(view: .lupe)), .nextPhoto)
        XCTAssertNil(r.route(key: "down", modifiers: [], context: KeyContext(view: .raster)))
        XCTAssertEqual(r.route(key: " ", modifiers: [], context: KeyContext()), .toggleLoupe)
        XCTAssertEqual(r.route(key: "escape", modifiers: [], context: KeyContext(view: .lupe)), .closeLoupe)
        XCTAssertEqual(r.route(key: "=", modifiers: [.command], context: KeyContext(view: .lupe)), .zoomIn)
        XCTAssertEqual(r.route(key: "x", modifiers: [], context: KeyContext(workspace: .importieren)), nil)
    }

    func testOptionBaseCharacters() {
        let r = router(.numberLabels)
        let tierCtx = KeyContext(workspace: .fotobuch, isPhotobookCollection: true)
        XCTAssertEqual(r.route(key: "¡", baseCharacters: "1", modifiers: [.option], context: tierCtx), .tierMustHave)
        XCTAssertEqual(r.route(key: "⁄", baseCharacters: "4", modifiers: [.option], context: tierCtx), .tierRest)
        // Ohne Fotobuch-Kontext keine Stufenaktion.
        XCTAssertNil(r.route(key: "¡", baseCharacters: "1", modifiers: [.option], context: KeyContext()))
        // ⌥⌘S: Grundzeichen „s“.
        XCTAssertEqual(
            r.route(key: "ß", baseCharacters: "s", modifiers: [.option, .command], context: KeyContext()),
            .toggleSidebar
        )
        XCTAssertEqual(r.route(key: "up", modifiers: [.option], context: tierCtx), .tierPromote)
        XCTAssertEqual(
            r.route(key: "return", modifiers: [.option], context: KeyContext(view: .vergleich, isPhotobookCollection: true)),
            .swapCompareTiers
        )
    }

    func testCompareContext() {
        let r = router(.numberLabels)
        let cmp = KeyContext(view: .vergleich)
        XCTAssertEqual(r.route(key: "return", modifiers: [], context: cmp), .promoteCandidate)
        XCTAssertNil(r.route(key: "return", modifiers: [], context: KeyContext(view: .raster)))
        XCTAssertNil(r.route(key: "return", modifiers: [], context: KeyContext(view: .lupe)))
        // ⌥⏎ nur im Fotobuch-Kontext.
        XCTAssertNil(r.route(key: "return", modifiers: [.option], context: cmp))
        XCTAssertEqual(
            r.route(key: "return", modifiers: [.option], context: KeyContext(view: .vergleich, isPhotobookCollection: true)),
            .swapCompareTiers
        )
        XCTAssertEqual(r.route(key: "left", modifiers: [], context: cmp), .previousPhoto)
        XCTAssertEqual(r.route(key: "z", modifiers: [], context: cmp), .toggleZoom)
        XCTAssertEqual(r.route(key: "f", modifiers: [], context: cmp), .toggleFilmstrip)
        XCTAssertEqual(r.route(key: "escape", modifiers: [], context: cmp), .closeLoupe)
        XCTAssertEqual(r.route(key: "3", modifiers: [], context: cmp), .stars3)
        XCTAssertEqual(r.route(key: "x", modifiers: [], context: cmp), .reject)
        XCTAssertEqual(r.route(key: "6", modifiers: [], context: cmp), .labelRed)
        // ⌫ löscht im Vergleich nichts aus der Sammlung.
        XCTAssertNil(r.route(key: "delete", modifiers: [], context: KeyContext(view: .vergleich, isCollection: true)))
        XCTAssertNil(r.route(key: "i", modifiers: [], context: cmp))
    }

    func testSurveyContext() {
        let r = router(.numberLabels)
        let sv = KeyContext(view: .uebersicht, isCollection: true)
        XCTAssertEqual(r.route(key: "delete", modifiers: [], context: sv), .removeFromSurvey)
        XCTAssertEqual(r.route(key: "delete", modifiers: [], context: KeyContext(view: .uebersicht)), .removeFromSurvey)
        XCTAssertEqual(r.route(key: "return", modifiers: [], context: sv), .adoptSurvey)
        XCTAssertEqual(r.route(key: "escape", modifiers: [], context: sv), .closeLoupe)
        XCTAssertEqual(r.route(key: "g", modifiers: [], context: sv), .viewGrid)
        XCTAssertEqual(r.route(key: "4", modifiers: [], context: sv), .stars4)
        XCTAssertNil(r.route(key: "z", modifiers: [], context: sv))
        // Im Raster bleibt ⌫ „Aus Sammlung entfernen“.
        XCTAssertEqual(
            r.route(key: "delete", modifiers: [], context: KeyContext(view: .raster, isCollection: true)),
            .removeFromCollection
        )
        // Ansichtswechsel aus jeder Ansicht.
        for view in KeyView.allCases {
            XCTAssertEqual(r.route(key: "c", modifiers: [], context: KeyContext(view: view)), .viewCompare)
            XCTAssertEqual(r.route(key: "n", modifiers: [], context: KeyContext(view: view)), .viewOverview)
        }
    }

    func testTextFieldFocusedBlocksSingleKeys() {
        let r = router(.numberLabels)
        let typing = KeyContext(isTextFieldFocused: true)
        for key in ["1", "x", "b", "g", "e", "space", "left", "delete", "tab", "z"] {
            XCTAssertNil(r.route(key: key, modifiers: [], context: typing), key)
        }
        XCTAssertNil(r.route(key: "delete", modifiers: [.command], context: typing))
        XCTAssertNil(r.route(key: "z", modifiers: [.command], context: typing))
        // Globale Befehle bleiben möglich.
        XCTAssertEqual(r.route(key: "2", modifiers: [.command], context: typing), .workspaceBrowse)
        XCTAssertEqual(r.route(key: "e", modifiers: [.command], context: typing), .openInLandscapePost)
        // Ohne Fokus normal.
        XCTAssertEqual(r.route(key: "x", modifiers: [], context: KeyContext()), .reject)
        XCTAssertEqual(r.route(key: "tab", modifiers: [], context: KeyContext()), .toggleBothSidebars)
    }

    func testCollectionDeleteAndTrash() {
        let r = router(.numberLabels)
        XCTAssertNil(r.route(key: "delete", modifiers: [], context: KeyContext()))
        XCTAssertEqual(r.route(key: "delete", modifiers: [], context: KeyContext(isCollection: true)), .removeFromCollection)
        XCTAssertEqual(r.route(key: "delete", modifiers: [.command], context: KeyContext()), .trashSelection)
        XCTAssertEqual(r.route(key: "j", modifiers: [.command], context: KeyContext()), .moveToSelects)
        XCTAssertEqual(r.route(key: "z", modifiers: [.command, .shift], context: KeyContext()), .redo)
    }
}
