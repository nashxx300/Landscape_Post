import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Texte und Logik der Kalender-Ansichten; nur erfundene Pfade, kein Dateizugriff.
final class CalendarViewsTests: XCTestCase {
    private func url(_ path: String) -> URL { URL(filePath: path) }

    // MARK: Druckgröße

    func testTooSmallTextMatchesConcept() {
        XCTAssertEqual(CalendarUIText.tooSmall(longEdge: 2048, paper: .a3Landscape, fullPage: true),
                       "Für eine ganze A3-Seite zu klein (124 dpi), in Landscape Post mit dem Rezept ‚Druck‘ neu ausgeben")
        XCTAssertTrue(CalendarUIText.tooSmall(longEdge: 1000, paper: .a4Portrait, fullPage: false).hasPrefix("Für eine halbe A4-Seite zu klein (171 dpi)"))
        XCTAssertFalse(CalendarPaper.a3Landscape.isTooSmall(longEdge: 2048, fullPage: false), "Web-Dateien reichen für Monatsfotos")
    }

    func testDpiNeverRoundsUpToTheLimitWhenTooSmall() {
        // 3300 px auf A3 sind 199,6 dpi.
        XCTAssertTrue(CalendarPaper.a3Landscape.isTooSmall(longEdge: 3300))
        XCTAssertEqual(CalendarUIText.dpi(longEdge: 3300, paper: .a3Landscape, fullPage: true), 199)
        XCTAssertEqual(CalendarUIText.dpi(longEdge: 3308, paper: .a3Landscape, fullPage: true), 200)
    }

    func testPixelTexts() {
        XCTAssertEqual(CalendarUIText.pixels(width: 3307, height: 4961, paper: .a3Portrait, fullPage: true), "3307 × 4961 px · 300 dpi")
        XCTAssertEqual(CalendarUIText.printPixels(.a3Landscape), 4961)
        XCTAssertEqual(CalendarUIText.printPixels(.a4Landscape), 3508)
    }

    func testSearchScopeNamesSourcesAndExclusions() {
        let a = url("/x/Alpen"), b = url("/x/Meer")
        XCTAssertEqual(CalendarUIText.searchScope(ProjectSources(sources: [a], excluded: [])), "Durchsucht wird „Alpen“.")
        XCTAssertEqual(CalendarUIText.searchScope(ProjectSources(sources: [a, b], excluded: [url("/x/Alpen/Test")])),
                       "Durchsucht werden 2 Ordner, 1 Unterordner ist ausgeschlossen.")
    }

    // MARK: Monats-Streifen

    func testSlotAccessibilityText() {
        XCTAssertEqual(CalendarUIText.slot(3, photos: [url("/x/a.jpg"), url("/x/b.jpg")], count: 12, warning: false), "März, 2 von 12 Fotos im Kalender")
        XCTAssertEqual(CalendarUIText.slot(1, photos: [], count: 1, warning: true), "Jänner, 0 von 1 Foto im Kalender")
        XCTAssertEqual(CalendarUIText.slot(0, photos: [url("/x/T.jpg")], count: nil, warning: true),
                       "Titel, belegt mit T.jpg, Warnung: zu klein oder noch nicht ausgegeben")
    }

    func testClickTogglesMonthButNotTitle() {
        XCTAssertEqual(CalendarMonthStrip.selection(nil, clicked: 5), 5)
        XCTAssertEqual(CalendarMonthStrip.selection(4, clicked: 5), 5)
        XCTAssertNil(CalendarMonthStrip.selection(5, clicked: 5))
        XCTAssertNil(CalendarMonthStrip.selection(nil, clicked: 0))
        XCTAssertEqual(CalendarMonthStrip.selection(5, clicked: 0), 5)
    }

    func testDropUsesFirstURLAndIgnoresSameField() {
        let a = url("/x/a.jpg"), b = url("/x/b.jpg")
        XCTAssertEqual(CalendarMonthStrip.dropped([a, b], on: 2, slots: [:]), a)
        XCTAssertEqual(CalendarMonthStrip.dropped([a], on: 2, slots: [1: [a], 2: [b]]), a)
        XCTAssertNil(CalendarMonthStrip.dropped([a], on: 2, slots: [2: [b, a]]))
        XCTAssertNil(CalendarMonthStrip.dropped([], on: 2, slots: [:]))
        XCTAssertNil(CalendarMonthStrip.dropped([URL(string: "https://example.com/a.jpg")!], on: 2, slots: [:]))
    }

    // MARK: Inspektor

    func testFindingsText() {
        XCTAssertEqual(CalendarUIText.findings(.init(finished: 81, markedOnly: 12, otherYears: 30)),
                       "81 fertige Dateien, 12 nur markiert, 30 aus anderen Jahren")
        XCTAssertEqual(CalendarUIText.findings(.init(finished: 1)), "1 fertige Datei")
        XCTAssertEqual(CalendarUIText.findings(.init(finished: 0, undated: 2)), "0 fertige Dateien, 2 ohne Datum")
    }

    func testMonthRanges() {
        XCTAssertEqual(CalendarUIText.months([8, 1, 2, 3, 4, 5, 6, 7]), "Jänner bis August")
        XCTAssertEqual(CalendarUIText.months([1, 2, 5, 10, 11, 12]), "Jänner, Februar, Mai, Oktober bis Dezember")
        XCTAssertEqual(CalendarUIText.months([]), "")
    }

    func testHintTexts() {
        XCTAssertEqual(CalendarUIText.hint(.emptyMonths([2])), "1 Monat leer: Februar")
        XCTAssertEqual(CalendarUIText.hint(.emptyMonths(Array(1...8))), "8 Monate leer: Jänner bis August")
        XCTAssertEqual(CalendarUIText.hint(.emptyMonths(Array(1...12))), "Alle Monate sind leer")
        XCTAssertEqual(CalendarUIText.hint(.fewPhotos([2, 5])), "2 Monate mit weniger als 3 Fotos: Februar, Mai")
        XCTAssertEqual(CalendarUIText.hint(.manyPhotos([11])), "1 Monat mit mehr als 6 Fotos: November")
        XCTAssertEqual(CalendarUIText.hint(.tooSmall(4, .a3Landscape)), "4 Fotos für A3 zu klein")
        XCTAssertEqual(CalendarUIText.hint(.notExported(1)), "1 Foto noch nicht ausgegeben")
        XCTAssertEqual(CalendarUIText.hint(.unreachableFolders([url("/V/Rom")])), "Ordner nicht erreichbar: Rom")
        XCTAssertEqual(CalendarUIText.hint(.unreachableFolders([url("/V/Rom"), url("/V/Wien")])), "2 Ordner nicht erreichbar")
        XCTAssertEqual(CalendarUIText.hint(.missingFiles(1)), "1 Datei fehlt")
        XCTAssertEqual(CalendarUIText.hint(.newPhotos(3)), "3 neue Fotos im Rest")
    }

    func testSourceNameAddsParentOnlyForDuplicates() {
        let a = url("/V/Rom/Output"), b = url("/V/Wien/Output"), c = url("/V/Graz")
        XCTAssertEqual(CalendarUIText.sourceName(a, among: [a, b, c]), "Rom/Output")
        XCTAssertEqual(CalendarUIText.sourceName(c, among: [a, b, c]), "Graz")
    }

    func testYearListAlwaysContainsSelectedYear() {
        XCTAssertEqual(CalendarInspector.years(available: [2024, 2026], selected: 2025), [2026, 2025, 2024])
        XCTAssertEqual(CalendarInspector.years(available: [2024], selected: 2024), [2024])
        XCTAssertEqual(CalendarInspector.years(available: [], selected: nil), [])
    }

    // MARK: Abzeichen

    func testCellNotes() {
        func photo(_ versions: [FinishedVersion], isNew: Bool = false) -> CalendarPhoto {
            CalendarPhoto(FinishedPhoto(key: "k", originalPath: "/x/a.CR3", versions: versions, date: nil, hasEXIFDate: false, stars: 0), isNew: isNew)
        }
        let web = FinishedVersion(path: "/x/Web/a.jpg", width: 2048, height: 1365)
        let print = FinishedVersion(path: "/x/Druck/a.jpg", width: 6000, height: 4000)
        XCTAssertEqual(CalendarCellNoteKind.notes(for: photo([], isNew: true), path: "/x/a.CR3", paper: .a3Landscape), [.new, .notExported])
        XCTAssertEqual(CalendarCellNoteKind.notes(for: photo([print, web]), path: print.path, paper: .a3Landscape), [])
        // Gezeigte Fassung zählt, nicht die größte.
        XCTAssertEqual(CalendarCellNoteKind.notes(for: photo([print, web]), path: web.path, paper: .a3Landscape, fullPage: true),
                       [.tooSmall(longEdge: 2048, paper: .a3Landscape, fullPage: true)])
        XCTAssertEqual(CalendarCellNoteKind.notes(for: photo([print, web]), path: web.path, paper: .a3Landscape), [])
    }

    // MARK: Ausgabe

    func testExportListsAllFieldsAndSkipsUnfinished() {
        let info = CalendarExportSheetInfo(title: "K", paper: .a3Landscape,
                                           fields: [.init(slot: 11, url: url("/x/b.CR3")), .init(slot: 0, url: url("/x/t.jpg"), width: 6000, height: 4000)],
                                           niceCount: 2, niceNotExported: [url("/x/n.CR3")])
        XCTAssertEqual(info.allFields.map(\.slot), CalendarSlot.all)
        XCTAssertEqual(info.skipped(includeNice: false).map(\.place), ["November"])
        XCTAssertEqual(info.skipped(includeNice: true).map(\.place), ["November", "Nice"])
        XCTAssertEqual(CalendarExportSheet.summary(info: info, includeNice: true),
                       "A3 quer · 1 Foto für 1 von 13 Feldern · 2 aus „Nice“ in einen Unterordner")
        XCTAssertTrue(CalendarExportSheet.skippedMessage(1, finished: false).hasPrefix("1 Foto wird ausgelassen."))
        XCTAssertTrue(CalendarExportSheet.skippedMessage(2, finished: true).hasPrefix("2 Fotos wurden ausgelassen."))
    }

    func testExportBlockReason() {
        var info = CalendarExportSheetInfo(title: "K", paper: .a3Landscape, fields: [.init(slot: 1, url: url("/x/b.CR3"))], niceCount: 2)
        var draft = CalendarExportSheetDraft(destination: url("/x/ziel"))
        XCTAssertEqual(CalendarExportSheet.blockReason(info: info, draft: draft), Tip.Calendar.exportNothing)
        draft.includeNice = true
        XCTAssertNil(CalendarExportSheet.blockReason(info: info, draft: draft))
        draft.includeNice = false
        info.fields = [.init(slot: 1, url: url("/x/b.jpg"), width: 100, height: 100)]
        XCTAssertNil(CalendarExportSheet.blockReason(info: info, draft: draft))
        draft.destination = nil
        XCTAssertEqual(CalendarExportSheet.blockReason(info: info, draft: draft), Tip.Export.needFolder)
    }

    func testExportResultText() {
        XCTAssertEqual(CalendarUIText.exportResult(.init(exportedCount: 13)), "13 Dateien ausgegeben")
        XCTAssertEqual(CalendarUIText.exportResult(.init(exportedCount: 1, wasCancelled: true)), "Abgebrochen, 1 Datei bereits ausgegeben")
    }
}
