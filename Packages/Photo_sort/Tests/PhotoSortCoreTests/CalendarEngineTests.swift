import XCTest
@testable import PhotoSortCore

/// Vorschlag für den Jahreskalender (nur künstliche Pfade, kein Dateizugriff).
final class CalendarEngineTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private var photos: [FinishedPhoto] = []
    private var records: [PhotoCurationRecord] = []

    override func setUp() {
        photos = []
        records = []
    }

    private func print(_ axis: Int) -> Data {
        var v = [Float](repeating: 0, count: 768)
        v[axis] = 1
        return v.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// `axis`: gleiches Motiv = gleiche Zahl; ohne Angabe ein eigenes Motiv.
    private func add(_ name: String, month: Int?, year: Int = 2026, day: Int = 5, second: Int = 0, stars: Int = 3,
                     aesthetic: Float = 0, axis: Int? = nil, size: (Int, Int)? = (6000, 4000), utility: Bool = false, record: Bool = true) {
        let path = "/kalender/\(name).jpg"
        let date = month.map { calendar.date(from: DateComponents(year: year, month: $0, day: day, hour: 12, second: second))! }
        photos.append(FinishedPhoto(
            key: name, originalPath: size == nil ? path : nil,
            versions: size.map { [FinishedVersion(path: path, width: $0.0, height: $0.1)] } ?? [],
            date: date, hasEXIFDate: date != nil, stars: stars))
        guard record else { return }
        records.append(PhotoCurationRecord(
            url: URL(filePath: path, directoryHint: .notDirectory), date: date, camera: "Kamera A", isRAW: false, userStars: stars,
            metrics: PhotoAnalysisMetrics(aestheticScore: aesthetic, isUtility: utility, featurePrintData: print(axis ?? 100 + photos.count))))
    }

    private func options(_ must: Int = 13, _ nice: Int = 24, _ additional: Int = 36) -> CurationOptions {
        var o = CurationOptions()
        (o.mustHaveCount, o.niceCount, o.additionalCount) = (must, nice, additional)
        return o
    }

    private func propose(_ o: CurationOptions? = nil, paper: CalendarPaper = .a3Landscape) -> CalendarProposal {
        let r = CalendarEngine.propose(photos: photos, records: records, options: o ?? options(), paper: paper, calendar: calendar)
        let all = CurationTier.allCases.flatMap { r.tiers[$0] ?? [] }.map(\.path)
        XCTAssertEqual(all.sorted(), photos.compactMap(\.displayPath).sorted(), "Jedes Foto genau einmal")
        XCTAssertTrue(CalendarSlot.all.flatMap { r.slots[$0] ?? [] } == (r.tiers[.mustHave] ?? []).map(\.path), "Alles in Must Have hat ein Feld")
        return r
    }

    private func names(_ r: CalendarProposal, _ tier: CurationTier) -> [String] {
        (r.tiers[tier] ?? []).map { $0.deletingPathExtension().lastPathComponent }
    }

    private func slot(_ r: CalendarProposal, _ i: Int) -> [String] {
        (r.slots[i] ?? []).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    func testBestPhotoPerMonthThenTitleAndEmptyMonthsStayEmpty() {
        add("sep_a", month: 9, aesthetic: 0.2)
        add("sep_b", month: 9, year: 2024, aesthetic: 0.6)
        add("nov_a", month: 11, aesthetic: 0.9)
        add("nov_b", month: 11, aesthetic: 0.8)
        add("nov_c", month: 11, aesthetic: 0.7)
        let r = propose(options(3, 1, 0))
        XCTAssertEqual(slot(r, 9), ["sep_b"], "Das Jahr spielt keine Rolle")
        XCTAssertEqual(slot(r, 11), ["nov_a"])
        XCTAssertEqual(slot(r, 0), ["nov_b"])
        XCTAssertEqual(r.slots.count, 3)
        XCTAssertEqual(names(r, .mustHave), ["nov_b", "sep_b", "nov_a"], "Reihenfolge der Felder")
        XCTAssertEqual(names(r, .nice).count, 1)
        XCTAssertEqual(names(r, .rest).count, 1)
    }

    func testStars() {
        add("top", month: 1, stars: 5, aesthetic: -0.9)
        add("schoen", month: 1, stars: 3, aesthetic: 0.9)
        add("ausschuss", month: 2, stars: 1, aesthetic: 1)
        add("abgelehnt", month: 3, stars: -1, aesthetic: 1)
        add("reihe", month: 4, stars: 2, aesthetic: 0.31)
        add("standard", month: 4, stars: 3, aesthetic: 0.3)
        var r = propose(options(2))
        XCTAssertEqual(slot(r, 1), ["top"])
        XCTAssertNil(r.slots[2])
        XCTAssertNil(r.slots[3])
        XCTAssertEqual(slot(r, 4), ["reihe"], "2★ ist bei fertigen Fotos kein Nachteil")
        XCTAssertEqual(Set(names(r, .rest)), ["ausschuss", "abgelehnt"])

        var o = options(4)
        o.respectRatings = false
        r = propose(o)
        XCTAssertEqual(slot(r, 1), ["schoen"])
        XCTAssertEqual(slot(r, 2), ["ausschuss"])
    }

    func testSimilarMotifsAcrossMonths() {
        // Jänner hat nur das Motiv 1; März weicht deshalb aus, obwohl sein Foto mit Motiv 1 besser ist.
        add("jan", month: 1, aesthetic: 0.1, axis: 1)
        add("maerz_gleich", month: 3, aesthetic: 0.9, axis: 1)
        add("maerz_anders", month: 3, aesthetic: 0.2, axis: 2)
        // Mai hat nur Ähnliches: besser als ein leeres Feld.
        add("mai", month: 5, aesthetic: 0.0, axis: 1)
        let r = propose(options(3))
        XCTAssertEqual(slot(r, 1), ["jan"])
        XCTAssertEqual(slot(r, 3), ["maerz_anders"])
        XCTAssertEqual(slot(r, 5), ["mai"])
        XCTAssertEqual(names(r, .nice), ["maerz_gleich"])
        XCTAssertNil(propose().slots[0], "Das Titelbild wiederholt kein Motiv")
    }

    func testBracketSeriesCountsAsOneMotif() {
        add("a", month: 1, second: 0, stars: 4, aesthetic: 0.9)
        add("b", month: 1, second: 2, stars: 2, aesthetic: 0.8)
        add("c", month: 1, day: 9, stars: 3, aesthetic: 0.1)
        let r = propose(options(2))
        XCTAssertEqual(slot(r, 1), ["a"])
        XCTAssertEqual(slot(r, 0), ["c"])
    }

    func testSizeAndExportDecideOnlyAtEqualQuality() {
        // Ausrichtung zählt nur beim Titelbild: Auf ein Monatsblatt passt beides.
        add("a_hoch", month: 1, size: (4000, 6000))
        add("b_quer", month: 1)
        add("a_web", month: 2, size: (1500, 1000))
        add("b_druck", month: 2)
        add("a_gruen", month: 3, size: nil)
        add("b_fertig", month: 3)
        add("klein_besser", month: 4, aesthetic: 0.8, size: (1500, 1000))
        add("gross_schwach", month: 4, aesthetic: 0)
        add("nur_gruen", month: 5, size: nil)
        let r = propose(options(5))
        XCTAssertEqual((1...5).map { slot(r, $0) }, [["a_hoch"], ["b_druck"], ["b_fertig"], ["klein_besser"], ["nur_gruen"]])
    }

    func testTitleFitsTheWholePage() {
        add("monat", month: 1, aesthetic: 0.9)
        add("a_hoch", month: 1, size: (4000, 6000))
        add("b_web", month: 1, size: (2048, 1365))
        add("c_quer", month: 1)
        XCTAssertEqual(slot(propose(options(2)), 0), ["c_quer"])
        XCTAssertEqual(slot(propose(options(2), paper: .a3Portrait), 0), ["a_hoch"])
    }

    func testEveryMonthGetsThreeToSixPhotos() {
        // Viele starke Fotos im November, wenige schwache in den anderen Monaten.
        for i in 0..<30 { add("nov_\(i)", month: 11, day: 1 + i % 28, aesthetic: 0.9) }
        for m in 1...10 { for i in 0..<5 { add("m\(m)_\(i)", month: m, day: 1 + i, aesthetic: -0.5) } }
        add("dez", month: 12)
        let r = propose(options(49))
        XCTAssertEqual(slot(r, 0).count, 1)
        XCTAssertEqual(slot(r, 11).count, 6, "Nie mehr als sechs, auch wenn es mehr gute gibt")
        for m in 1...10 { XCTAssertTrue((3...5).contains(slot(r, m).count)) }
        XCTAssertEqual(slot(r, 12), ["dez"], "Wo es nur eines gibt, bleibt es bei einem")
        XCTAssertEqual(r.tiers[.mustHave]?.count, 49)
        // Knapp: reihum, kein Monat bekommt drei, solange ein anderer mit Auswahl nur eines hat.
        let tight = propose(options(24))
        for m in 1...11 { XCTAssertEqual(slot(tight, m).count, 2) }
    }

    func testMonthWithOnlySimilarPhotosStillGetsThree() {
        for i in 0..<5 { add("feb_\(i)", month: 2, day: 1 + i, axis: 7) }
        XCTAssertEqual(slot(propose(options(49)), 2).count, 3)
    }

    func testPhotosWithoutDateAndWithoutRecord() {
        add("ohne_datum", month: nil, stars: 5)
        add("ohne_analyse", month: 6, record: false)
        add("juni", month: 6, aesthetic: 0.9)
        let r = propose(options(2))
        XCTAssertEqual(slot(r, 0), ["ohne_datum"])
        XCTAssertEqual(slot(r, 6), ["juni"])
        XCTAssertEqual(r.slots.count, 2)
        XCTAssertEqual(names(r, .nice), ["ohne_analyse"])
    }

    func testUtilityGoesToRestUnlessRated() {
        add("beleg", month: 1, stars: 0, utility: true)
        add("bewertet", month: 2, stars: 2, utility: true)
        let r = propose()
        XCTAssertEqual(names(r, .rest), ["beleg"])
        XCTAssertEqual(slot(r, 2), ["bewertet"])
    }

    func testMustHaveCountIsUpperLimit() {
        for m in 1...12 {
            for i in 0..<3 { add("m\(m)_\(i)", month: m, aesthetic: Float(m) * 0.05 - Float(i) * 0.01) }
        }
        XCTAssertEqual(propose().slots.count, 13)
        XCTAssertEqual(propose().tiers[.mustHave]?.count, 13)

        let twelve = propose(options(12))
        XCTAssertNil(twelve.slots[0], "Zuerst entfällt das Titelbild")
        XCTAssertEqual(twelve.slots.count, 12)
        XCTAssertEqual(Set(propose(options(3)).slots.keys), [10, 11, 12], "Dann bleiben die besten Monate")
        XCTAssertEqual(propose(options(0)).tiers[.mustHave], [])

        let sixteen = propose(options(16))
        XCTAssertEqual(sixteen.slots.count, 13)
        XCTAssertEqual(sixteen.tiers[.mustHave]?.count, 16)
    }

    func testOneMonthDoesNotFillTheOthers() {
        for i in 0..<20 { add("nov_\(i)", month: 11, day: 1 + i) }
        XCTAssertEqual(propose(options(49)).tiers[.mustHave]?.count, 7, "Titel und sechs im November")
    }

    func testNiceIsSpreadOverMonths() {
        for i in 0..<40 { add("nov_\(i)", month: 11, day: 1 + i % 28, aesthetic: 0.9) }
        for m in [9, 10, 12] { for i in 0..<4 { add("m\(m)_\(i)", month: m, day: 1 + i, aesthetic: -0.5) } }
        let r = propose(options(5, 8, 4))
        func perMonth(_ tier: CurationTier) -> [String: Int] {
            Dictionary(names(r, tier).map { (String($0.prefix { $0 != "_" }), 1) }, uniquingKeysWith: +)
        }
        XCTAssertEqual(perMonth(.nice), ["nov": 2, "m9": 2, "m10": 2, "m12": 2])
        XCTAssertEqual(perMonth(.additional), ["nov": 1, "m9": 1, "m10": 1, "m12": 1])
        XCTAssertEqual(names(r, .rest).count, 52 - 5 - 8 - 4)
    }

    func testDeterministicForAnyInputOrder() {
        for m in 1...6 { for i in 0..<5 { add("m\(m)_\(i)", month: m, day: 1 + i, axis: i) } }
        let first = propose(options(8, 6, 6))
        for _ in 0..<5 {
            photos.shuffle()
            records.shuffle()
            XCTAssertEqual(propose(options(8, 6, 6)), first)
        }
    }

    func testEmptyInput() {
        let r = propose()
        XCTAssertTrue(r.slots.isEmpty)
        XCTAssertEqual(r.tiers[.mustHave], [])
    }
}
