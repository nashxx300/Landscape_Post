import SwiftUI
import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

@MainActor
final class TimelineTests: XCTestCase {
    private var stripHeight = 0.0

    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "PhotoSort.showTimeline") }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func photo(_ name: String, _ date: Date?) -> PhotoInfo {
        var p = Library.placeholder(for: URL(filePath: "/tmp/photosort-test/\(name).jpg", directoryHint: .notDirectory))
        p.date = date
        return p
    }

    private func make(_ photos: [PhotoInfo], shown: [PhotoInfo]? = nil, stars: (PhotoInfo) -> Int = { _ in 0 }) -> PhotoTimeline {
        .make(all: photos, shown: shown ?? photos, date: { $0.date }, stars: stars)
    }

    /// Die Leiste ist nur so hoch wie ihre Felder, auch wenn sie rollen muss und das Fenster mehr Höhe anbietet.
    func testStripStaysLowAtEveryWidth() {
        let year = make((1...12).map { photo("m\($0)", day(2026, $0, 28)) } + [photo("x", nil)])
        for width in [300.0, 480, 860, 1400] {
            let host = NSHostingView(rootView: VStack(spacing: 0) {
                TimelineStrip(timeline: year, selection: .constant(year.fields[5].period))
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { self.stripHeight = $0 }
                Color.clear
            })
            host.frame = CGRect(x: 0, y: 0, width: width, height: 800)
            stripHeight = 0
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
            XCTAssertGreaterThan(stripHeight, 60, "Breite \(width)")
            XCTAssertLessThan(stripHeight, 150, "Breite \(width)")
        }
    }

    func testShortTripShowsDaysAcrossMonths() {
        let t = make([photo("a", day(2026, 11, 28)), photo("b", day(2026, 12, 2, 0)), photo("c", day(2026, 12, 2, 23)), photo("x", nil)])
        XCTAssertEqual(t.fields.map(\.label), ["Sa 28.", "So 29.", "Mo 30.", "Di 1.", "Mi 2."])
        XCTAssertEqual(t.fields.map(\.count), [1, 0, 0, 0, 2])
        XCTAssertEqual(t.undated, 1)
    }

    func testLongerRangeShowsWholeYear() {
        let t = make([photo("a", day(2026, 1, 1, 0)), photo("b", day(2026, 12, 31, 23))])
        XCTAssertEqual(t.fields.map(\.label), Array(CalendarSlot.shortNames.dropFirst()))
        XCTAssertEqual(t.fields.first?.count, 1)
        XCTAssertEqual(t.fields.last?.count, 1)
    }

    func testSeveralYearsShowOnlyMonthsWithPhotos() {
        let t = make([photo("a", day(1980, 1, 1)), photo("b", day(2025, 11, 3)), photo("c", day(2026, 11, 3))])
        XCTAssertEqual(t.fields.map(\.label), ["Jän 80", "Nov 25", "Nov 26"])
    }

    func testBestPhotosFirstAndFieldsStayWhenFiltered() {
        let photos = (0..<10).map { photo("p\($0)", day(2026, 5, 1 + $0 % 2)) }
        let t = make(photos, shown: [photos[0], photos[2], photos[4]], stars: { $0.url == photos[4].url ? 5 : 2 })
        XCTAssertEqual(t.fields.count, 2, "Der zweite Tag bleibt sichtbar, auch wenn der Sternfilter ihn leert")
        XCTAssertEqual(t.fields[0].best.first, photos[4].url)
        XCTAssertEqual(t.fields[0].best.count, 3)
        XCTAssertEqual(t.fields[1].count, 0)
        XCTAssertEqual(PhotoTimeline.spread(photos.map(\.url), 4).count, 4)
        XCTAssertTrue(make([]).fields.isEmpty)
    }

    func testPeriodFiltersAndIsClearedWithStrip() throws {
        let b = BrowserModel()
        b.showTimeline = true
        b.photos = [photo("a", day(2026, 5, 1)), photo("b", day(2026, 5, 2)), photo("x", nil)]
        let fields = try XCTUnwrap(b.timeline).fields
        b.filter.period = fields[1].period
        XCTAssertEqual(b.visiblePhotos.map(\.url.lastPathComponent), ["b.jpg"])
        XCTAssertEqual(b.selection.order, b.visiblePhotos.map(\.url), "Pfeiltasten und Alle auswählen gelten nur für Sichtbares")
        XCTAssertTrue(b.filter.isFiltered)
        XCTAssertEqual(b.timeline?.fields.map(\.count), [1, 1], "Die Zahlen der anderen Tage bleiben stehen")

        b.showTimeline = false
        XCTAssertNil(b.filter.period)
        XCTAssertNil(b.timeline)
        XCTAssertEqual(b.visiblePhotos.count, 3)
    }

    func testOtherSourceClearsPeriodButReloadKeepsIt() {
        let b = BrowserModel()
        var store = VirtualCollectionStore()
        let one = store.create(name: "Eins"), two = store.create(name: "Zwei")
        b.collectionStore = store
        b.loadSource(.collection(one.id))
        let period = DateInterval(start: day(2026, 5, 1, 0), duration: 86400)
        b.filter.period = period
        b.loadSource(.collection(one.id))
        XCTAssertEqual(b.filter.period, period, "⌘Z lädt die Sammlung neu und soll den Tag nicht verlieren")
        b.loadSource(.collection(two.id))
        XCTAssertNil(b.filter.period)
    }

    func testCalendarProjectUsesKnownDates() throws {
        let b = BrowserModel()
        b.showTimeline = true
        var store = VirtualCollectionStore()
        let u = URL(filePath: "/tmp/photosort-test/fertig.jpg", directoryHint: .notDirectory)
        store.createCurationGroup(name: "Kalender", tiers: [.mustHave: [u]])
        let info = FinishedPhoto(key: "k", originalPath: nil, versions: [], date: day(2026, 3, 9), hasEXIFDate: true, stars: 0)
        store.setSettings(CurationGroupSettings(folders: [], options: CurationOptions(), calendar: CalendarSettings(
            year: 2026, paper: .a4Landscape, includeMarked: false, allFinishedFolders: [], assignedSlots: [:],
            photos: [u.path: CalendarPhoto(info)], excludedFolders: [])), forGroup: "Kalender")
        b.collectionStore = store
        b.activeSource = .collection(try XCTUnwrap(store.collections(inGroup: "Kalender").first?.id))
        b.photos = [photo("fertig", nil)]
        XCTAssertEqual(b.timeline?.fields.map(\.name), ["Montag, 9. März"])
    }
}
