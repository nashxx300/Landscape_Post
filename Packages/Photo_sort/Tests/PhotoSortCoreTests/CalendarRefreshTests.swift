import XCTest
@testable import PhotoSortCore

/// Aktualisieren und Speichern des Jahreskalenders (nur künstliche Pfade; Dateien höchstens im Temp-Ordner).
final class CalendarRefreshTests: XCTestCase {
    private let s = "/kalender/Sitzung"

    private func v(_ name: String, _ width: Int) -> FinishedVersion {
        FinishedVersion(path: "\(s)/Output/\(name)", width: width, height: width * 2 / 3)
    }

    /// `original`: Dateiname der Aufnahme; ohne Aufnahme Schlüssel = Sitzung + Name.
    private func photo(_ original: String?, _ versions: [FinishedVersion] = []) -> FinishedPhoto {
        let path = original.map { "\(s)/Capture/\($0)" }
        let stem = versions.first.map { (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension } ?? ""
        return FinishedPhoto(key: path ?? "\(s)/\(stem)", originalPath: path, versions: versions,
                             date: Date(timeIntervalSince1970: 1_790_000_000), hasEXIFDate: true, stars: 3)
    }

    private func settings(_ photos: [FinishedPhoto], slots: [String: Int] = [:], isNew: Bool = false) -> CalendarSettings {
        CalendarSettings(year: 2026, assignedSlots: slots,
                         photos: Dictionary(uniqueKeysWithValues: photos.map { ($0.displayPath!, CalendarPhoto($0, isNew: isNew)) }))
    }

    // MARK: - merge

    func testNewPhotosGoToRestAndDecisionsStay() {
        let a = photo("a.nef", [v("a.jpg", 5000)]), b = photo("b.nef", [v("b.jpg", 5000)]), c = photo("c.nef", [v("c.jpg", 5000)])
        let neu = photo("neu.nef", [v("neu.jpg", 5000)])
        let pa = a.displayPath!, pb = b.displayPath!, pc = c.displayPath!
        let o = CalendarRefresh.merge(scan: [neu, c, b, a], tiers: [.mustHave: [pb, pa], .rest: [pc]],
                                      settings: settings([a, b, c], slots: [pa: 0, pb: 9], isNew: true))
        XCTAssertEqual(o.tiers, [.mustHave: [pb, pa], .nice: [], .additional: [], .rest: [pc, neu.displayPath!]])
        XCTAssertEqual(o.settings.assignedSlots, [pa: 0, pb: 9])
        XCTAssertEqual(o.settings.photos.filter(\.value.isNew).map(\.key), [neu.displayPath!])
        XCTAssertEqual([o.added, o.upgraded, o.missing], [1, 0, 0])
        XCTAssertTrue(o.pathChanges.isEmpty)

        // Noch einmal: nichts mehr neu, sonst alles gleich.
        let again = CalendarRefresh.merge(scan: [neu, c, b, a], tiers: o.tiers, settings: o.settings)
        XCTAssertEqual(again.tiers, o.tiers)
        XCTAssertEqual(again.added, 0)
        XCTAssertFalse(again.settings.photos.values.contains(where: \.isNew))
    }

    func testLargerVersionReplacesShownPathEverywhere() {
        let web = v("Web/a.jpg", 2048), druck = v("Druck/a.jpg", 6000)
        let other = photo("b.nef", [v("b.jpg", 5000)])
        let old = settings([photo("a.nef", [web]), other], slots: [web.path: 5])
        let tiers: [CurationTier: [String]] = [.mustHave: [web.path, other.displayPath!]]
        let scan = [photo("a.nef", [druck, web]), other]
        let o = CalendarRefresh.merge(scan: scan, tiers: tiers, settings: old)
        XCTAssertEqual(o.tiers[.mustHave], [druck.path, other.displayPath!])
        XCTAssertEqual(o.settings.assignedSlots, [druck.path: 5])
        XCTAssertNil(o.settings.photos[web.path])
        XCTAssertEqual(o.settings.photos[druck.path]?.versions, [druck, web])
        XCTAssertEqual(o.pathChanges, [web.path: druck.path])
        XCTAssertEqual([o.added, o.upgraded, o.missing], [0, 1, 0])

        var pinned = old
        pinned.photos[web.path]?.versionPinned = true
        let p = CalendarRefresh.merge(scan: scan, tiers: tiers, settings: pinned)
        XCTAssertEqual(p.tiers[.mustHave], [web.path, other.displayPath!])
        XCTAssertEqual(p.settings.photos[web.path]?.versions, [druck, web], "Die neue Fassung bleibt wählbar")
        XCTAssertEqual(p.settings.photos[web.path]?.versionPinned, true)
        XCTAssertEqual(p.upgraded, 0)
    }

    func testEqualSizeKeepsShownVersion() {
        let a = v("B/a.jpg", 5000), b = v("A/a.jpg", 5000)
        let o = CalendarRefresh.merge(scan: [photo("a.nef", [b, a])], tiers: [.nice: [a.path]], settings: settings([photo("a.nef", [a])]))
        XCTAssertEqual(o.tiers[.nice], [a.path])
        XCTAssertEqual(o.upgraded, 0)
    }

    func testMarkedPhotoSwitchesToFirstExport() {
        let green = photo("a.nef"), out = v("a.jpg", 2048)
        let raw = green.displayPath!
        let o = CalendarRefresh.merge(scan: [photo("a.nef", [out])], tiers: [.mustHave: [raw]], settings: settings([green], slots: [raw: 1]))
        XCTAssertEqual(o.tiers[.mustHave], [out.path])
        XCTAssertEqual(o.settings.assignedSlots, [out.path: 1])
        XCTAssertEqual(o.pathChanges, [raw: out.path])
        XCTAssertEqual(o.settings.photos[out.path]?.needsExport, false)
        XCTAssertEqual(o.upgraded, 1)
    }

    func testMissingPhotosStay() {
        let a = photo("a.nef", [v("a.jpg", 5000)])
        let p = a.displayPath!
        let old = settings([a], slots: [p: 3])
        let o = CalendarRefresh.merge(scan: [], tiers: [.mustHave: [p]], settings: old)
        XCTAssertEqual(o.tiers[.mustHave], [p])
        XCTAssertEqual(o.settings, old)
        XCTAssertEqual(o.missing, 1)
    }

    func testDeletedVersionFallsBackUnlessPinned() {
        let big = v("gross.jpg", 6000), small = v("klein.jpg", 2048)
        var old = settings([photo("a.nef", [big, small])])
        let scan = [photo("a.nef", [small])]
        let o = CalendarRefresh.merge(scan: scan, tiers: [.nice: [big.path]], settings: old)
        XCTAssertEqual(o.tiers[.nice], [small.path])
        XCTAssertEqual([o.upgraded, o.missing], [0, 0])

        old.photos[big.path]?.versionPinned = true
        let p = CalendarRefresh.merge(scan: scan, tiers: [.nice: [big.path]], settings: old)
        XCTAssertEqual(p.tiers[.nice], [big.path])
        XCTAssertEqual(p.settings.photos[big.path]?.versions, [big, small])
        XCTAssertEqual(p.missing, 1)
    }

    func testOriginalAppearsOrDisappears() {
        let one = v("a 1.jpg", 5000), two = v("a 1_2.jpg", 2048)
        let alone = [photo(nil, [one]), photo(nil, [two])]
        let together = photo("a.nef", [one, two])

        // Aufnahme kommt dazu: Zwei Einträge werden einer, die höhere Stufe gilt.
        let joined = CalendarRefresh.merge(scan: [together], tiers: [.mustHave: [two.path], .rest: [one.path]],
                                           settings: settings(alone, slots: [two.path: 7]))
        XCTAssertEqual(joined.tiers, [.mustHave: [one.path], .nice: [], .additional: [], .rest: []])
        XCTAssertEqual(joined.settings.assignedSlots, [one.path: 7])
        XCTAssertEqual(joined.settings.photos.count, 1)
        XCTAssertEqual(joined.settings.photos[one.path]?.key, together.key)
        XCTAssertEqual(joined.added, 0)

        // Aufnahme fehlt: Das Foto bleibt eines, in beiden Reihenfolgen und auch beim nächsten Mal.
        for scan in [alone, alone.reversed()] {
            var o = CalendarRefresh.merge(scan: scan, tiers: [.nice: [one.path]], settings: settings([together]))
            for _ in 0..<2 {
                XCTAssertEqual(o.tiers, [.mustHave: [], .nice: [one.path], .additional: [], .rest: []])
                XCTAssertEqual(o.settings.photos[one.path]?.versions, [one, two])
                XCTAssertEqual([o.added, o.upgraded, o.missing], [0, 0, 0])
                o = CalendarRefresh.merge(scan: scan, tiers: o.tiers, settings: o.settings)
            }
        }
    }

    func testVersionWithItsOwnOriginalBecomesOwnPhoto() {
        let a = v("a.jpg", 5000), a1 = v("a 1.jpg", 4000)
        let o = CalendarRefresh.merge(scan: [photo("a.nef", [a]), photo("a 1.nef", [a1])], tiers: [.nice: [a.path]],
                                      settings: settings([photo("a.nef", [a, a1])]))
        XCTAssertEqual(o.tiers[.nice], [a.path])
        XCTAssertEqual(o.tiers[.rest], [a1.path])
        XCTAssertEqual(o.settings.photos[a.path]?.versions, [a])
    }

    func testRemovedPhotosDoNotComeBack() {
        let web = v("a.jpg", 2048), big = v("Druck/a.jpg", 6000)
        let o = CalendarRefresh.merge(scan: [photo("a.nef", [big, web])], tiers: [:], settings: settings([photo("a.nef", [web])]))
        XCTAssertTrue(o.tiers.values.allSatisfy(\.isEmpty))
        XCTAssertEqual([o.added, o.upgraded, o.missing], [0, 0, 0])
        let again = CalendarRefresh.merge(scan: [photo("a.nef", [big, web])], tiers: o.tiers, settings: o.settings)
        XCTAssertTrue(again.tiers.values.allSatisfy(\.isEmpty))
    }

    func testManuallyAddedFileIsRecognised() {
        let a = photo("a.nef", [v("a.jpg", 5000)])
        let o = CalendarRefresh.merge(scan: [a], tiers: [.nice: [a.originalPath!]], settings: CalendarSettings(year: nil))
        XCTAssertEqual(o.tiers[.nice], [a.displayPath!])
        XCTAssertEqual(o.tiers[.rest], [])
        XCTAssertEqual(o.settings.photos.count, 1)
    }

    // MARK: - Sammlungen

    private func url(_ path: String) -> URL { URL(filePath: path, directoryHint: .notDirectory) }

    private func store(_ photos: [FinishedPhoto], tiers: [CurationTier: [String]], slots: [String: Int] = [:]) -> VirtualCollectionStore {
        var st = VirtualCollectionStore()
        st.createCurationGroup(name: "K", tiers: tiers.mapValues { $0.map(url) })
        var cal = settings(photos, slots: slots)
        cal.allFinishedFolders = [s]
        st.setSettings(CurationGroupSettings(folders: [URL(filePath: s, directoryHint: .isDirectory)], options: CurationOptions(), calendar: cal),
                       forGroup: "K")
        return st
    }

    private func items(_ st: VirtualCollectionStore, _ tier: CurationTier) -> [String] {
        st.collections(inGroup: "K").first { $0.tier == tier }?.items ?? []
    }

    func testSetCalendarSlot() {
        let a = photo("a.nef", [v("a.jpg", 5000)]), b = photo("b.nef", [v("b.jpg", 5000)])
        let pa = a.displayPath!, pb = b.displayPath!
        var st = store([a, b], tiers: [.mustHave: [pa], .nice: [pb]], slots: [pa: 1])
        XCTAssertTrue(st.isCalendar(group: "K"))
        XCTAssertFalse(st.isCalendar(group: "Andere"))
        func slots() -> [Int: [String]]? { st.settings(forGroup: "K")?.calendar?.slots(mustHave: items(st, .mustHave)) }
        let own = CalendarPhoto(a).month

        st.setCalendarSlot(1, for: url(pb), inGroup: "K")
        XCTAssertEqual(slots(), [1: [pa, pb]], "Ein Monat nimmt mehrere Fotos auf")
        XCTAssertEqual(items(st, .mustHave), [pa, pb])
        XCTAssertEqual(items(st, .nice), [])

        st.setCalendarSlot(0, for: url(pb), inGroup: "K")
        XCTAssertEqual(slots(), [0: [pb], 1: [pa]], "Ein Foto hat höchstens ein Feld")
        st.setCalendarSlot(0, for: url(pa), inGroup: "K")
        XCTAssertEqual(slots(), [0: [pa], own: [pb]], "Das alte Titelbild geht in seinen Monat zurück")
        st.setCalendarSlot(13, for: url(pa), inGroup: "K")
        XCTAssertEqual(slots(), [0: [pa], own: [pb]])
        st.setCalendarSlot(nil, for: url(pa), inGroup: "K")
        XCTAssertEqual(slots(), [own: [pa, pb]])
        st.setCalendarSlot(own, for: url(pa), inGroup: "K")
        XCTAssertEqual(st.settings(forGroup: "K")?.calendar?.assignedSlots, [:], "Der eigene Monat braucht keine Zuordnung")
        XCTAssertEqual(items(st, .mustHave), [pa, pb])
    }

    func testPhotoWithoutDateHasNoMonthUntilAssigned() {
        var p = photo("a.nef", [v("a.jpg", 5000)])
        p.hasEXIFDate = false
        let path = p.displayPath!
        var cal = settings([p])
        XCTAssertEqual(cal.slots(mustHave: [path]), [:])
        cal.assignedSlots = [path: 4]
        XCTAssertEqual(cal.slots(mustHave: [path]), [4: [path]])
        XCTAssertEqual(cal.slots(mustHave: []), [:])
    }

    func testChooseCalendarVersion() {
        let big = v("gross.jpg", 6000), small = v("klein.jpg", 2048)
        let a = photo("a.nef", [big, small]), b = photo("b.nef", [v("b.jpg", 5000)])
        let pb = b.displayPath!
        var st = store([a, b], tiers: [.mustHave: [big.path, pb]], slots: [big.path: 4])
        st.place(url(big.path), in: .mustHave, settled: true, inGroup: "K")

        let before = st
        st.chooseCalendarVersion(of: url(big.path), version: b.versions[0], inGroup: "K")
        XCTAssertEqual(st, before, "Fremde Datei ist keine Fassung")

        st.chooseCalendarVersion(of: url(big.path), version: small, inGroup: "K")
        XCTAssertEqual(items(st, .mustHave), [small.path, pb])
        let cal = st.settings(forGroup: "K")?.calendar
        XCTAssertEqual(cal?.assignedSlots, [small.path: 4])
        XCTAssertNil(cal?.photos[big.path])
        XCTAssertEqual(cal?.photos[small.path]?.versionPinned, true)
        XCTAssertEqual(st.groupReview?["K"], [small.path: .mustHave])
    }

    func testApplyRefreshKeepsCollectionsAndReview() {
        let web = v("a.jpg", 2048), big = v("Druck/a.jpg", 6000), neu = photo("n.nef", [v("n.jpg", 5000)])
        var st = store([photo("a.nef", [web])], tiers: [.mustHave: [web.path]], slots: [web.path: 2])
        st.place(url(web.path), in: .mustHave, settled: true, inGroup: "K")
        let ids = st.collections.map(\.id)
        let tiers = Dictionary(uniqueKeysWithValues: CurationTier.allCases.map { ($0, items(st, $0)) })
        let o = CalendarRefresh.merge(scan: [photo("a.nef", [big, web]), neu], tiers: tiers, settings: st.settings(forGroup: "K")!.calendar!)
        st.applyCalendarRefresh(o, inGroup: "K")
        XCTAssertEqual(st.collections.map(\.id), ids)
        XCTAssertEqual(items(st, .mustHave), [big.path])
        XCTAssertEqual(items(st, .rest), [neu.displayPath!])
        XCTAssertEqual(st.groupReview?["K"], [big.path: .mustHave])
        XCTAssertEqual(st.settings(forGroup: "K")?.calendar, o.settings)
    }

    func testRemapFilesAndFolder() throws {
        let a = photo("a.nef", [v("a.jpg", 5000)]), alone = photo(nil, [v("b.jpg", 5000)])
        let pa = a.displayPath!, raw = a.originalPath!
        var st = store([a, alone], tiers: [.mustHave: [pa], .rest: [alone.displayPath!]], slots: [pa: 1])
        st.remapFiles([url(pa): url("\(s)/Output/neu.jpg"), url(raw): url("\(s)/Capture/neu.nef")])
        var cal = try XCTUnwrap(st.settings(forGroup: "K")?.calendar)
        XCTAssertEqual(cal.assignedSlots, ["\(s)/Output/neu.jpg": 1])
        XCTAssertNil(cal.photos[pa])
        XCTAssertEqual(cal.photos["\(s)/Output/neu.jpg"]?.key, "\(s)/Capture/neu.nef")
        XCTAssertEqual(cal.photos["\(s)/Output/neu.jpg"]?.originalPath, "\(s)/Capture/neu.nef")
        XCTAssertEqual(cal.photos["\(s)/Output/neu.jpg"]?.versions.map(\.path), ["\(s)/Output/neu.jpg"])

        st.remapFolder(from: URL(filePath: s, directoryHint: .isDirectory), to: URL(filePath: "/anders/S2", directoryHint: .isDirectory))
        cal = try XCTUnwrap(st.settings(forGroup: "K")?.calendar)
        XCTAssertEqual(items(st, .mustHave), ["/anders/S2/Output/neu.jpg"])
        XCTAssertEqual(cal.assignedSlots, ["/anders/S2/Output/neu.jpg": 1])
        XCTAssertEqual(cal.allFinishedFolders, ["/anders/S2"])
        XCTAssertEqual(st.settings(forGroup: "K")?.folders, ["/anders/S2"])
        XCTAssertEqual(Set(cal.photos.keys), ["/anders/S2/Output/neu.jpg", "/anders/S2/Output/b.jpg"])
        XCTAssertEqual(cal.photos["/anders/S2/Output/b.jpg"]?.key, "/anders/S2/b")
    }

    func testStoreRoundtripAndOldFormat() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("KalenderTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("collections.json")
        let a = photo("a.nef", [v("a.jpg", 5000)]), green = photo("g.nef")
        var st = store([a, green], tiers: [.mustHave: [a.displayPath!], .rest: [green.displayPath!]], slots: [a.displayPath!: 0])
        // Ganze Sekunden, damit das Datum den Umweg über JSON exakt übersteht.
        for i in st.collections.indices { st.collections[i].created = Date(timeIntervalSince1970: 1_790_000_000) }
        try st.save(to: file)
        XCTAssertEqual(VirtualCollectionStore.load(from: file), st)

        // Projekt aus 1.1.1: `groupSettings` ohne `calendar`.
        let old = """
        {"collections":[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","name":"Ski – Must Have","created":700000000,
          "items":["/ski/a.nef"],"groupName":"Ski","tier":"mustHave"}],
         "groupSettings":{"Ski":{"folders":["/ski"],"options":{"mustHaveCount":42},"skipSessionTrashAndOutput":true}},
         "groupReview":{"Ski":{"/ski/a.nef":"mustHave"}}}
        """
        var decoded = try JSONDecoder().decode(VirtualCollectionStore.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.mustHaveTarget(forGroup: "Ski"), 42)
        XCTAssertFalse(decoded.isCalendar(group: "Ski"))

        // Fotobuch: Kalender-Funktionen ändern nichts, Quellordner bleiben beim Umbenennen wie bisher.
        let before = decoded
        decoded.setCalendarSlot(1, for: url("/ski/a.nef"), inGroup: "Ski")
        decoded.applyCalendarRefresh(.init(tiers: [.mustHave: []], settings: CalendarSettings(year: nil)), inGroup: "Ski")
        XCTAssertEqual(decoded, before)
        decoded.remapFolder(from: URL(filePath: "/ski"), to: URL(filePath: "/neu"))
        XCTAssertEqual(decoded.collections[0].items, ["/neu/a.nef"])
        XCTAssertEqual(decoded.settings(forGroup: "Ski")?.folders, ["/ski"])
    }
}
