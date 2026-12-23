import Foundation
import XCTest
@testable import PhotoSortCore

final class PhotoSortCoreTests: XCTestCase {
    func testMediaTypes() {
        XCTAssertTrue(MediaTypes.rawExtensions.contains("nef"))
        for e in ["ori", "crw", "rwl", "3fr", "fff", "iiq", "srw"] {
            XCTAssertTrue(MediaTypes.allMediaExtensions.contains(e), e)
        }
        XCTAssertTrue(MediaTypes.isVideo(URL(fileURLWithPath: "/tmp/clip.MOV")))
        XCTAssertFalse(MediaTypes.isVideo(URL(fileURLWithPath: "/tmp/photo.NEF")))
    }

    func testNameTemplateAndTransliterate() {
        var v = NameTemplate.Values()
        v.metadata = [.event: "Grünfink"]
        v.seqn = "0030"
        let rendered = NameTemplate.render("Foto_{event}_{seqn}", v)
        XCTAssertEqual(rendered, "Foto_Grünfink_0030")
        XCTAssertEqual(NameTemplate.transliterate(rendered), "Foto_Gruenfink_0030")
    }

    func testFileTypesFilter() {
        let nef = URL(fileURLWithPath: "/tmp/A.NEF")
        let jpg = URL(fileURLWithPath: "/tmp/A.JPG")
        let mov = URL(fileURLWithPath: "/tmp/A.MOV")
        XCTAssertTrue(SessionImport.FileTypes.raw.accepts(nef))
        XCTAssertFalse(SessionImport.FileTypes.raw.accepts(jpg))
        XCTAssertTrue(SessionImport.FileTypes.nonRaw.accepts(jpg))
        XCTAssertTrue(SessionImport.FileTypes.video.accepts(mov))
    }

    func testPhotoRenameCopyMoveWithCompanions() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoSortTest-\(UUID().uuidString)", isDirectory: true)
        let dirA = root.appendingPathComponent("A", isDirectory: true)
        let dirB = root.appendingPathComponent("B", isDirectory: true)
        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let img = dirA.appendingPathComponent("IMG_0001.JPG")
        let xmp = dirA.appendingPathComponent("IMG_0001.xmp")
        try Data("jpg".utf8).write(to: img)
        try Data("xmp".utf8).write(to: xmp)

        var session: Session? = nil

        // Rename preserves extension & moves companion
        let renamed = try PhotoFileOperations.renamePhoto(img, to: "Sonnenaufgang", session: &session)
        XCTAssertEqual(renamed.lastPathComponent, "Sonnenaufgang.JPG")
        XCTAssertTrue(fm.fileExists(atPath: renamed.path))
        XCTAssertTrue(fm.fileExists(atPath: dirA.appendingPathComponent("Sonnenaufgang.xmp").path))
        XCTAssertFalse(fm.fileExists(atPath: xmp.path))

        // Copy duplicates photo & companion to B
        let copied = try PhotoFileOperations.copyPhotos([renamed], to: dirB)
        let copyURL = try XCTUnwrap(copied[renamed.standardizedFileURL])
        XCTAssertTrue(fm.fileExists(atPath: copyURL.path))
        XCTAssertTrue(fm.fileExists(atPath: dirB.appendingPathComponent("Sonnenaufgang.xmp").path))

        // Move to B creates unique _2 without overwriting
        let moved = try PhotoFileOperations.movePhotos([renamed], to: dirB, session: &session)
        let movedURL = try XCTUnwrap(moved[renamed.standardizedFileURL])
        XCTAssertEqual(movedURL.lastPathComponent, "Sonnenaufgang_2.JPG")
        XCTAssertTrue(fm.fileExists(atPath: movedURL.path))
        XCTAssertTrue(fm.fileExists(atPath: dirB.appendingPathComponent("Sonnenaufgang_2.xmp").path))
        XCTAssertFalse(fm.fileExists(atPath: renamed.path))
    }

    func testFolderRenameCopyMoveAndProtection() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoSortFolderTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var session: Session? = try Session.create(name: "TestSession", in: root)
        let s = try XCTUnwrap(session)

        // Protected session root folders
        XCTAssertTrue(PhotoFileOperations.isProtectedFolder(s.url(.capture), session: s))
        XCTAssertTrue(PhotoFileOperations.isProtectedFolder(URL(fileURLWithPath: "/"), session: s))

        // Subfolder under Capture is NOT protected
        let sub = s.url(.capture).appendingPathComponent("Berge", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        XCTAssertFalse(PhotoFileOperations.isProtectedFolder(sub, session: s))

        // Add as favorite, rename -> favorite updates automatically
        var mutS = s
        try mutS.addFavorite(sub)
        session = mutS

        let renamed = try PhotoFileOperations.renameFolder(sub, to: "Alpen", session: &session)
        XCTAssertEqual(renamed.lastPathComponent, "Alpen")
        XCTAssertEqual(session?.favoriteURLs.map(\.lastPathComponent), ["Alpen"])

        // Copy / duplicate in same parent -> Alpen_2
        let dup = try PhotoFileOperations.copyFolder(renamed, to: renamed.deletingLastPathComponent())
        XCTAssertEqual(dup.lastPathComponent, "Alpen_2")
        XCTAssertTrue(fm.fileExists(atPath: dup.path))

        // Move Alpen_2 into Selects
        let moved = try PhotoFileOperations.moveFolder(dup, to: s.url(.selects), session: &session)
        XCTAssertEqual(moved.deletingLastPathComponent().standardizedFileURL, s.url(.selects).standardizedFileURL)
        XCTAssertTrue(fm.fileExists(atPath: moved.path))
    }

    func testShortcutSettingsPresetsAndConflicts() {
        var settings = ShortcutSettings(preset: .numberLabels)
        XCTAssertEqual(
            settings.action(for: "6", shift: false, option: false, control: false, command: false),
            .labelRed
        )
        XCTAssertEqual(
            settings.action(for: "5", shift: false, option: false, control: false, command: false),
            .stars5
        )
        XCTAssertTrue(settings.conflicts().isEmpty)

        // The letters preset uses "-" for Rot and "+" for Grün
        settings.apply(preset: .letterLabels)
        XCTAssertEqual(
            settings.action(for: "-", shift: false, option: false, control: false, command: false),
            .labelRed
        )
        XCTAssertEqual(
            settings.action(for: "+", shift: false, option: false, control: false, command: false),
            .labelGreen
        )
        XCTAssertTrue(settings.conflicts().isEmpty)

        // Introduce conflict
        settings.setShortcut(RatingShortcut(key: "5"), for: .labelRed)
        XCTAssertEqual(settings.conflicts().count, 1)
    }

    func testVirtualCollectionStoreLifecycleAndRemap() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("PhotoSortColTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let storeURL = tmp.appendingPathComponent("collections.json")
        let img1 = tmp.appendingPathComponent("Tag1/IMG_0001.JPG")
        let img2 = tmp.appendingPathComponent("Tag2/IMG_0002.JPG")
        try fm.createDirectory(at: img1.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: img2.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0x01]).write(to: img1)
        try Data([0x02]).write(to: img2)

        var store = VirtualCollectionStore()
        let col = store.create(name: "Fotobuch Madeira", initialFiles: [img1])
        XCTAssertEqual(store.targetCollectionID, col.id)
        XCTAssertTrue(store.contains(img1))
        XCTAssertFalse(store.contains(img2))

        // Add & deduplicate
        XCTAssertEqual(store.add([img1, img2], to: col.id), 1)
        XCTAssertEqual(store.collection(id: col.id)?.sourceFolders.count, 2)

        // Remap folder
        let oldFolder = tmp.appendingPathComponent("Tag1")
        let newFolder = tmp.appendingPathComponent("Madeira_Tag1")
        store.remapFolder(from: oldFolder, to: newFolder)
        let expectedNewImg1 = newFolder.appendingPathComponent("IMG_0001.JPG").standardizedFileURL
        XCTAssertTrue(store.contains(expectedNewImg1))

        // Save & reload
        try store.save(to: storeURL)
        let reloaded = VirtualCollectionStore.load(from: storeURL)
        XCTAssertEqual(reloaded.collections.count, 1)
        XCTAssertEqual(reloaded.collections[0].name, "Fotobuch Madeira")
        XCTAssertTrue(reloaded.contains(expectedNewImg1))
    }

    func testCurationGroupAndTierPromotionDemotion() {
        let u1 = URL(fileURLWithPath: "/tmp/fuerte_1.jpg")
        let u2 = URL(fileURLWithPath: "/tmp/fuerte_2.jpg")
        let u3 = URL(fileURLWithPath: "/tmp/fuerte_3.jpg")

        var store = VirtualCollectionStore()
        let created = store.createCurationGroup(
            name: "Madeira 2026",
            tiers: [.mustHave: [u1], .nice: [u2], .additional: [u3], .rest: []]
        )
        XCTAssertEqual(created.count, 4)
        XCTAssertEqual(store.groupNames, ["Madeira 2026"])

        let mustID = created.first(where: { $0.tier == .mustHave })!.id
        let niceID = created.first(where: { $0.tier == .nice })!.id

        // Promote u2 from Nice -> Must Have
        let promoted = store.moveBetweenTiers([u2], fromCollectionID: niceID, promote: true)
        XCTAssertEqual(promoted?.target.tier, .mustHave)
        XCTAssertEqual(promoted?.moved, 1)
        XCTAssertTrue(store.collection(id: mustID)?.contains(u2) == true)
        XCTAssertTrue(store.collection(id: niceID)?.contains(u2) == false)

        // Demote u1 from Must Have -> Nice
        let demoted = store.moveBetweenTiers([u1], fromCollectionID: mustID, promote: false)
        XCTAssertEqual(demoted?.target.tier, .nice)
        XCTAssertTrue(store.collection(id: niceID)?.contains(u1) == true)

        // Delete entire group
        store.deleteGroup("Madeira 2026")
        XCTAssertTrue(store.collections.isEmpty)
    }

    func testCurationEngineDayBalanceRatingsAndUtility() {
        let day1 = Date(timeIntervalSince1970: 1_760_000_000)
        let day2 = day1.addingTimeInterval(86_400)

        var records: [PhotoCurationRecord] = []
        // Tag 1: 6 Fotos (inkl. 1× 5★ und 1× Utility-Screenshot)
        for i in 0..<6 {
            let isUtil = (i == 5)
            let stars = (i == 0) ? 5 : 0
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/day1_\(i).nef"),
                date: day1.addingTimeInterval(Double(i) * 1200),
                camera: "Kamera A",
                isRAW: true,
                userStars: stars,
                metrics: PhotoAnalysisMetrics(
                    aestheticScore: Float(0.8 - Double(i) * 0.1),
                    isUtility: isUtil,
                    sharpness: 0.8,
                    exposureQuality: 0.85
                )
            ))
        }
        // Tag 2: 6 Fotos (inkl. 1× abgelehnt)
        for i in 0..<6 {
            let stars = (i == 5) ? -1 : 0
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/day2_\(i).jpg"),
                date: day2.addingTimeInterval(Double(i) * 1200),
                camera: "iPhone",
                isRAW: false,
                userStars: stars,
                metrics: PhotoAnalysisMetrics(
                    aestheticScore: Float(0.75 - Double(i) * 0.1),
                    isUtility: false,
                    sharpness: 0.75,
                    exposureQuality: 0.8
                )
            ))
        }

        var opts = CurationOptions()
        opts.mustHaveCount = 4
        opts.niceCount = 3
        opts.additionalCount = 2
        opts.balanceByDay = true
        opts.utilityToRest = true
        opts.respectRatings = true

        let res = CurationEngine.curate(records: records, options: opts)
        XCTAssertEqual(res.totalAnalyzed, 12)
        XCTAssertEqual(res.urls(for: .mustHave).count, 4)
        XCTAssertEqual(res.urls(for: .nice).count, 3)
        XCTAssertEqual(res.urls(for: .additional).count, 2)
        XCTAssertEqual(res.urls(for: .rest).count, 3)

        // 5★-Bild muss in Must Have sein
        XCTAssertTrue(res.urls(for: .mustHave).contains(URL(fileURLWithPath: "/tmp/day1_0.nef")))
        // Utility-Screenshot und Abgelehntes müssen in Rest sein
        XCTAssertTrue(res.urls(for: .rest).contains(URL(fileURLWithPath: "/tmp/day1_5.nef")))
        XCTAssertTrue(res.urls(for: .rest).contains(URL(fileURLWithPath: "/tmp/day2_5.jpg")))
        // Beide Tage sind in Must Have vertreten
        XCTAssertEqual(res.dayBreakdowns.count, 2)
        XCTAssertGreaterThan(res.dayBreakdowns[0].mustHave, 0)
        XCTAssertGreaterThan(res.dayBreakdowns[1].mustHave, 0)
    }

    func testQuickDevelopStorePersistenceAndIdentity() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoSortDev-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let storeURL = tmp.appendingPathComponent("quick_develop.json")
        let p1 = tmp.appendingPathComponent("IMG_1.NEF")
        let p2 = tmp.appendingPathComponent("IMG_1_renamed.NEF")

        var s = QuickDevelopSettings()
        XCTAssertTrue(s.isIdentity)
        s.exposure = 0.5
        s.shadows = 0.35
        s.aspectCrop = .ratio3x2
        XCTAssertFalse(s.isIdentity)

        var store = QuickDevelopStore()
        store.set(s, for: p1)
        XCTAssertTrue(store.hasAdjustments(for: p1))

        store.remapFiles([p1: p2])
        XCTAssertFalse(store.hasAdjustments(for: p1))
        XCTAssertTrue(store.hasAdjustments(for: p2))

        try store.save(to: storeURL)
        let reloaded = QuickDevelopStore.load(from: storeURL)
        XCTAssertEqual(reloaded.settings(for: p2), s)
    }

    func testCurationDateRangeFiltersByEXIFDate() {
        let cal = Calendar.current
        let day1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 10))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 23, minute: 30))!
        let day3 = cal.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 0, minute: 10))!

        func rec(_ name: String, _ date: Date?, exif: Bool) -> PhotoCurationRecord {
            PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/\(name).jpg"),
                date: date,
                camera: nil,
                isRAW: false,
                userStars: 0,
                metrics: PhotoAnalysisMetrics(aestheticScore: 0.5),
                hasEXIFDate: exif
            )
        }
        let records = [
            rec("vorher", day1, exif: true),
            rec("drin_spaet", day2, exif: true),   // 23:30 am letzten Tag → noch drin
            rec("danach", day3, exif: true),       // 00:10 am Folgetag → draußen
            rec("ohne_exif", day3, exif: false),   // nur Datei-Datum
        ]

        var opts = CurationOptions()
        opts.mustHaveCount = 10
        opts.limitToDateRange = true
        opts.dateRangeStart = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 18))!
        opts.dateRangeEnd = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 6))!

        var res = CurationEngine.curate(records: records, options: opts)
        let all = Set(CurationTier.allCases.flatMap { res.urls(for: $0) }.map(\.lastPathComponent))
        XCTAssertEqual(all, ["drin_spaet.jpg", "ohne_exif.jpg"])
        XCTAssertEqual(res.excludedByDateCount, 2)
        XCTAssertEqual(res.totalIncluded, 2)

        opts.keepPhotosWithoutEXIFDate = false
        res = CurationEngine.curate(records: records, options: opts)
        XCTAssertEqual(res.excludedByDateCount, 3)

        opts.limitToDateRange = false
        res = CurationEngine.curate(records: records, options: opts)
        XCTAssertEqual(res.excludedByDateCount, 0)
        XCTAssertEqual(res.totalIncluded, 4)
    }

    func testMoveToTierRenameGroupAndSettings() {
        var store = VirtualCollectionStore()
        let a = URL(fileURLWithPath: "/tmp/a.nef")
        let b = URL(fileURLWithPath: "/tmp/b.nef")
        let created = store.createCurationGroup(name: "Ski", tiers: [.rest: [a, b]])
        let rest = created.first { $0.tier == .rest }!
        store.setSettings(CurationGroupSettings(folders: [URL(fileURLWithPath: "/tmp")], options: CurationOptions()), forGroup: "Ski")

        // Direkt von Rest nach Must Have
        let moved = store.moveToTier([a], fromCollectionID: rest.id, tier: .mustHave)
        XCTAssertEqual(moved?.moved, 1)
        XCTAssertEqual(store.collections(inGroup: "Ski").first { $0.tier == .mustHave }?.items, [a.path])
        XCTAssertEqual(store.collection(id: rest.id)?.items, [b.path])
        // Gleiche Stufe → nichts zu tun
        XCTAssertNil(store.moveToTier([b], fromCollectionID: rest.id, tier: .rest))

        // Umbenennen inkl. Stufen-Namen & Einstellungen
        XCTAssertTrue(store.renameGroup("Ski", to: "Skitour 2026"))
        XCTAssertEqual(store.groupNames, ["Skitour 2026"])
        XCTAssertEqual(store.collection(id: rest.id)?.name, "Skitour 2026 – Rest")
        XCTAssertNotNil(store.settings(forGroup: "Skitour 2026"))
        XCTAssertNil(store.settings(forGroup: "Ski"))

        // Namenskollision wird abgelehnt
        store.createCurationGroup(name: "Andere", tiers: [:])
        XCTAssertFalse(store.renameGroup("Andere", to: "Skitour 2026"))

        store.deleteGroup("Skitour 2026")
        XCTAssertNil(store.settings(forGroup: "Skitour 2026"))
    }

    func testCollectionStoreDecodesOldFormatAndTolerantOptions() throws {
        // Alte collections.json ohne groupSettings
        let old = #"{"collections":[]}"#.data(using: .utf8)!
        let store = try JSONDecoder().decode(VirtualCollectionStore.self, from: old)
        XCTAssertNil(store.groupSettings)
        // Ältere gespeicherte Optionen ohne Zeitraum-Felder
        let opts = try JSONDecoder().decode(CurationOptions.self, from: #"{"mustHaveCount":42}"#.data(using: .utf8)!)
        XCTAssertEqual(opts.mustHaveCount, 42)
        XCTAssertFalse(opts.limitToDateRange)
        XCTAssertTrue(opts.keepPhotosWithoutEXIFDate)
    }

    func testTierShortcutsDefaultsAndMigration() {
        let fresh = ShortcutSettings(preset: .letterLabels)
        XCTAssertEqual(fresh.action(for: "1", shift: false, option: true, control: false, command: false), .tierMustHave)
        XCTAssertEqual(fresh.action(for: "4", shift: false, option: true, control: false, command: false), .tierRest)
        XCTAssertEqual(fresh.action(for: "1", shift: false, option: false, control: false, command: false), .stars1)

        // Ältere Einstellungen ohne Stufen-Kürzel werden ergänzt
        var old = ShortcutSettings()
        for a in RatingAction.tierActions { old.bindings[a.rawValue] = nil }
        old.addMissingDefaults()
        XCTAssertEqual(old.shortcut(for: .tierNice), RatingShortcut(key: "2", option: true))
    }

    func testFourStarSeriesDoesNotFloodMustHave() {
        // 10 fast gleiche 4★-Serienbilder (je 5 s Abstand) + 10 unterschiedliche Motive (je 30 min Abstand)
        func fp(_ seed: Int, jitter: Float) -> Data {
            var v = [Float](repeating: 0, count: 768)
            v[seed % 768] = 1
            v[(seed * 7 + 3) % 768] = jitter
            let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
            return v.map { $0 / n }.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        let t0 = Date(timeIntervalSince1970: 1_763_000_000)
        var records: [PhotoCurationRecord] = []
        for i in 0..<10 {
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/serie_\(i).nef"),
                date: t0.addingTimeInterval(Double(i) * 5),
                camera: "Kamera A", isRAW: true, userStars: 4,
                metrics: PhotoAnalysisMetrics(aestheticScore: 0.5, sharpness: 0.8, exposureQuality: 0.8,
                                              featurePrintData: fp(1, jitter: 0.1 + Float(i) * 0.02))
            ))
        }
        for i in 0..<10 {
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/motiv_\(i).nef"),
                date: t0.addingTimeInterval(3600 + Double(i) * 1800),
                camera: "Kamera A", isRAW: true, userStars: 0,
                metrics: PhotoAnalysisMetrics(aestheticScore: 0.3, sharpness: 0.7, exposureQuality: 0.8,
                                              featurePrintData: fp(100 + i * 13, jitter: 0))
            ))
        }
        var opts = CurationOptions()
        opts.mustHaveCount = 6
        opts.niceCount = 4
        opts.additionalCount = 4
        let res = CurationEngine.curate(records: records, options: opts)
        let mustSerie = res.urls(for: .mustHave).filter { $0.lastPathComponent.hasPrefix("serie_") }
        let niceSerie = res.urls(for: .nice).filter { $0.lastPathComponent.hasPrefix("serie_") }
        XCTAssertEqual(mustSerie.count, 1, "Aus einer Serie darf nur das beste Bild in Must Have")
        XCTAssertLessThanOrEqual(niceSerie.count, 1)
        XCTAssertEqual(res.urls(for: .mustHave).count, 6)
    }

    func testStarSchemeBracketSeriesAndRejects() {
        // Belichtungsreihe: 3 Bilder (4★/2★/2★) im 1-s-Abstand mit völlig unterschiedlichem FeaturePrint
        // (Helligkeit!) → muss trotzdem als EIN Motiv zählen. Dazu 1★ (Ausschuss) und 3★-Standardfotos.
        func fp(_ axis: Int) -> Data {
            var v = [Float](repeating: 0, count: 768)
            v[axis] = 1
            return v.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        let t0 = Date(timeIntervalSince1970: 1_763_100_000)
        func rec(_ name: String, _ sec: Double, stars: Int, axis: Int, aesthetic: Float = 0.6) -> PhotoCurationRecord {
            PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/\(name).nef"),
                date: t0.addingTimeInterval(sec), camera: "Kamera A", isRAW: true, userStars: stars,
                metrics: PhotoAnalysisMetrics(aestheticScore: aesthetic, sharpness: 0.8, exposureQuality: 0.8,
                                              featurePrintData: fp(axis))
            )
        }
        var records = [
            rec("reihe_a", 0, stars: 4, axis: 1, aesthetic: 0.9),
            rec("reihe_b", 1, stars: 2, axis: 2, aesthetic: 0.9),
            rec("reihe_c", 2, stars: 2, axis: 3, aesthetic: 0.9),
            rec("ausschuss", 4000, stars: 1, axis: 4, aesthetic: 0.95),
        ]
        for i in 0..<6 {
            records.append(rec("standard_\(i)", 8000 + Double(i) * 3600, stars: 3, axis: 10 + i * 20, aesthetic: 0.2))
        }
        var opts = CurationOptions()
        opts.mustHaveCount = 3
        opts.niceCount = 2
        opts.additionalCount = 2
        opts.balanceByDay = false
        let res = CurationEngine.curate(records: records, options: opts)
        let keep = res.urls(for: .mustHave) + res.urls(for: .nice) + res.urls(for: .additional)
        // Aus der Reihe höchstens 1 Bild je Stufe (Must Have / Nice: 1, Additional: max 2 → insgesamt ≤ 3,
        // aber in Must Have genau eines)
        XCTAssertEqual(res.urls(for: .mustHave).filter { $0.lastPathComponent.hasPrefix("reihe_") }.count, 1)
        XCTAssertLessThanOrEqual(res.urls(for: .nice).filter { $0.lastPathComponent.hasPrefix("reihe_") }.count, 1)
        // Vertreter der Reihe ist das 4★-Bild (bei gleichem Score vor 2★)
        XCTAssertTrue(res.urls(for: .mustHave).contains(URL(fileURLWithPath: "/tmp/reihe_a.nef")))
        // 1★ = Ausschuss → Rest, trotz bester Ästhetik
        XCTAssertFalse(keep.contains(URL(fileURLWithPath: "/tmp/ausschuss.nef")))
        XCTAssertTrue(res.urls(for: .rest).contains(URL(fileURLWithPath: "/tmp/ausschuss.nef")))
    }

    func testUnratedPhonePhotosGetFairShareAndRAWWinsSameMotif() {
        func fp(_ axis: Int) -> Data {
            var v = [Float](repeating: 0, count: 768)
            v[axis] = 1
            return v.withUnsafeBufferPointer { Data(buffer: $0) }
        }
        let t0 = Date(timeIntervalSince1970: 1_763_200_000)
        var records: [PhotoCurationRecord] = []
        // 6 Kamera-Motive (3★) und 4 eigene Handy-Motive (unbewertet), alle 1 h auseinander
        for i in 0..<6 {
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/kamera_\(i).nef"), date: t0.addingTimeInterval(Double(i) * 3600),
                camera: "Kamera A", isRAW: true, userStars: 3,
                metrics: PhotoAnalysisMetrics(aestheticScore: 0.5, sharpness: 0.8, exposureQuality: 0.8, featurePrintData: fp(i * 10))
            ))
        }
        for i in 0..<4 {
            records.append(PhotoCurationRecord(
                url: URL(fileURLWithPath: "/tmp/handy_\(i).heic"), date: t0.addingTimeInterval(30_000 + Double(i) * 3600),
                camera: i.isMultiple(of: 2) ? "iPhone 15 Pro" : "iPhone 14", isRAW: false, userStars: 0,
                metrics: PhotoAnalysisMetrics(aestheticScore: 0.4, sharpness: 0.7, exposureQuality: 0.8, featurePrintData: fp(200 + i * 10))
            ))
        }
        // Gleiches Motiv von Kamera + Handy, 5 s auseinander: Handy etwas „schöner“, RAW soll trotzdem gewinnen
        records.append(PhotoCurationRecord(
            url: URL(fileURLWithPath: "/tmp/gleich_kamera.nef"), date: t0.addingTimeInterval(60_000),
            camera: "Kamera B", isRAW: true, userStars: 3,
            metrics: PhotoAnalysisMetrics(aestheticScore: 0.5, sharpness: 0.8, exposureQuality: 0.8, featurePrintData: fp(500))
        ))
        records.append(PhotoCurationRecord(
            url: URL(fileURLWithPath: "/tmp/gleich_handy.heic"), date: t0.addingTimeInterval(60_005),
            camera: "iPhone 15 Pro", isRAW: false, userStars: 0,
            metrics: PhotoAnalysisMetrics(aestheticScore: 0.6, sharpness: 0.8, exposureQuality: 0.8, featurePrintData: fp(500))
        ))

        var opts = CurationOptions()
        opts.mustHaveCount = 5
        opts.niceCount = 0
        opts.additionalCount = 0
        opts.balanceByDay = false
        let res = CurationEngine.curate(records: records, options: opts)
        let must = res.urls(for: .mustHave)
        // 11 Motive, davon 4 Handy-Motive → ~36 % → 2 von 5 Must Have vom Handy
        XCTAssertEqual(must.filter { $0.pathExtension == "heic" }.count, 2)
        XCTAssertFalse(must.contains(URL(fileURLWithPath: "/tmp/gleich_handy.heic")))
        XCTAssertEqual(res.automaticPhoneShare, 4.0 / 11.0, accuracy: 0.001)
        XCTAssertEqual(res.phoneCountsByTier[.mustHave], 2)
        XCTAssertEqual(res.phonePhotoCount, 5)

        // Manueller Anteil: 0 % → kein Handyfoto in Must Have, 60 % → 3 von 5
        opts.phoneShareOverride = 0
        XCTAssertEqual(CurationEngine.curate(records: records, options: opts).phoneCountsByTier[.mustHave] ?? 0, 0)
        opts.phoneShareOverride = 0.6
        XCTAssertEqual(CurationEngine.curate(records: records, options: opts).phoneCountsByTier[.mustHave], 3)
    }

    func testParallelCopyFolderAndPhotosWithProgressAndCancellation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoSortParallelCopy-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let src = root.appendingPathComponent("Source")
        let sub = src.appendingPathComponent("Sub")
        let c1 = src.appendingPathComponent("CaptureOne/Settings50")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try fm.createDirectory(at: c1, withIntermediateDirectories: true)

        var photos: [URL] = []
        for i in 1...8 {
            let p = src.appendingPathComponent("IMG_\(i).ARW")
            try Data(repeating: UInt8(i), count: 2048).write(to: p)
            try Data("xmp-\(i)".utf8).write(to: src.appendingPathComponent("IMG_\(i).xmp"))
            try Data("cos-\(i)".utf8).write(to: c1.appendingPathComponent("IMG_\(i).ARW.cos"))
            photos.append(p)
        }
        try Data("nested".utf8).write(to: sub.appendingPathComponent("EXTRA.JPG"))

        // Batch-Companion-Lookup entspricht Einzel-Lookup
        let batch = Session.companionsByFile(for: photos)
        for p in photos {
            XCTAssertEqual(Set(batch[p] ?? []), Set(Session.companions(of: p)))
            XCTAssertEqual(batch[p]?.count, 2)
        }

        // Parallele Ordnerkopie mit Fortschritt
        let dstParent = root.appendingPathComponent("DestFolder")
        final class LockedBox<T>: @unchecked Sendable {
            private let lock = NSLock()
            private var _value: T
            init(_ value: T) { _value = value }
            func set(_ v: T) { lock.lock(); _value = v; lock.unlock() }
            var value: T { lock.lock(); defer { lock.unlock() }; return _value }
        }
        let lastProgressBox = LockedBox<FileTransferProgress?>(nil)
        let copiedFolder = try PhotoFileOperations.copyFolder(src, to: dstParent, workers: 4, progress: { p in
            lastProgressBox.set(p)
        })
        XCTAssertTrue(fm.fileExists(atPath: copiedFolder.appendingPathComponent("Sub/EXTRA.JPG").path))
        XCTAssertTrue(fm.fileExists(atPath: copiedFolder.appendingPathComponent("IMG_8.ARW").path))
        let lastProgress = lastProgressBox.value
        XCTAssertEqual(lastProgress?.completedFiles, lastProgress?.totalFiles)
        XCTAssertGreaterThan(lastProgress?.totalBytes ?? 0, 0)

        // Parallele Fotokopie samt Begleitdateien
        let dstPhotos = root.appendingPathComponent("DestPhotos")
        let copiedMap = try PhotoFileOperations.copyPhotos(photos, to: dstPhotos, workers: 4)
        XCTAssertEqual(copiedMap.count, photos.count)
        XCTAssertTrue(fm.fileExists(atPath: dstPhotos.appendingPathComponent("IMG_1.xmp").path))
        XCTAssertTrue(fm.fileExists(atPath: dstPhotos.appendingPathComponent("CaptureOne/Settings50/IMG_1.ARW.cos").path))

        // Abbruch wirft CancellationError
        XCTAssertThrowsError(
            try PhotoFileOperations.copyFolder(src, to: root.appendingPathComponent("Cancelled"), shouldStop: { true })
        ) { err in
            XCTAssertTrue(err is CancellationError)
        }
    }

    func testCopyFolderKeepsLinksRejectsUnreadableAndCleansUp() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoSortLinks-\(UUID().uuidString)")
        let locked = root.appendingPathComponent("Src/Gesperrt")
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fm.removeItem(at: root)
        }
        let src = root.appendingPathComponent("Src")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("aussen.jpg"))
        try Data("y".utf8).write(to: src.appendingPathComponent("innen.jpg"))
        try Data("z".utf8).write(to: locked.appendingPathComponent("wichtig.jpg"))
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("linkAussen").path, withDestinationPath: "../aussen.jpg")
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("linkInnen").path, withDestinationPath: "innen.jpg")

        let copy = try PhotoFileOperations.copyFolder(src, to: root.appendingPathComponent("Ziel"))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("linkAussen").path), "../aussen.jpg")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("linkInnen").path), "innen.jpg")
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("innen.jpg")), Data("y".utf8))
        XCTAssertTrue(fm.fileExists(atPath: copy.appendingPathComponent("Gesperrt/wichtig.jpg").path))

        // Abbruch lässt keinen halben Ordner zurück
        let cancelled = root.appendingPathComponent("Abbruch")
        XCTAssertThrowsError(try PhotoFileOperations.copyFolder(src, to: cancelled, shouldStop: { true }))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: cancelled.path), [])

        // Nicht lesbarer Unterordner ist ein Fehler, keine stille Lücke
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        XCTAssertThrowsError(try PhotoFileOperations.copyFolder(src, to: root.appendingPathComponent("Ziel2"))) {
            XCTAssertTrue($0.localizedDescription.contains("nicht vollständig lesbar"), $0.localizedDescription)
        }
    }

    func testSessionImportRunParallelWithSharedSidecar() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoSortParallelImport-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let src = root.appendingPathComponent("Card")
        let sessionParent = root.appendingPathComponent("Sessions")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: sessionParent, withIntermediateDirectories: true)

        // RAW + JPG Paar (teilen sich ein XMP) + weitere Dateien
        for i in 1...4 {
            try Data(repeating: UInt8(i), count: 1024).write(to: src.appendingPathComponent("DSC000\(i).ARW"))
            try Data(repeating: UInt8(i + 10), count: 512).write(to: src.appendingPathComponent("DSC000\(i).JPG"))
        }

        var opts = SessionImport.Options()
        opts.ratings = [
            src.appendingPathComponent("DSC0001.ARW"): 5,
            src.appendingPathComponent("DSC0002.JPG"): 4
        ]
        let plan = SessionImport.plan(source: src, newSessionIn: sessionParent, sessionName: "TestSession", options: opts)

        final class LockedBox<T>: @unchecked Sendable {
            private let lock = NSLock()
            private var _value: T
            init(_ value: T) { _value = value }
            func set(_ v: T) { lock.lock(); _value = v; lock.unlock() }
            var value: T { lock.lock(); defer { lock.unlock() }; return _value }
        }
        let countBox = LockedBox((0, 0))
        let bytesBox = LockedBox<(Int64, Int64)>((0, 0))
        let done = try plan.run(
            workers: 4,
            progress: { c, t in countBox.set((c, t)) },
            byteProgress: { cb, tb in bytesBox.set((cb, tb)) }
        )
        let lastCount = countBox.value
        let lastBytes = bytesBox.value
        XCTAssertEqual(done.count, 8)
        XCTAssertEqual(lastCount.0, 8)
        XCTAssertEqual(lastCount.1, 8)
        XCTAssertEqual(lastBytes.0, lastBytes.1)
        XCTAssertEqual(lastBytes.1, Int64(4 * (1024 + 512)))
    }

    /// Projekte aus der Testfassung mit deutschen Stufennamen: beim Laden umbenennen, sonst bleibt alles gleich.
    func testStoredTrialTierNamesAreRenamed() throws {
        var old = VirtualCollectionStore()
        _ = old.createCurationGroup(name: "Reise", tiers: [.mustHave: [URL(filePath: "/tmp/a.jpg")], .nice: [URL(filePath: "/tmp/b.jpg")]])
        let free = old.create(name: "Frei – Unbedingt")
        for i in old.collections.indices {
            if let t = old.collections[i].tier { old.collections[i].name = "Reise – \(t.trialTitle)" }
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "tiers-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(old).write(to: file)
        let new = VirtualCollectionStore.load(from: file)
        XCTAssertEqual(new.collections(inGroup: "Reise").map(\.name),
                       ["Reise – Must Have", "Reise – Nice", "Reise – Additional", "Reise – Rest"])
        XCTAssertEqual(new.collections.map(\.id), old.collections.map(\.id))
        XCTAssertEqual(new.collections.map(\.items), old.collections.map(\.items))
        XCTAssertEqual(new.collections.map(\.tier), old.collections.map(\.tier))
        XCTAssertEqual(new.collection(id: free.id)?.name, "Frei – Unbedingt", "eigene Sammlungen bleiben unberührt")
    }

    /// Präparierte oder beschädigte Fotos mit Belichtungszeit 0: Die Anzeige darf die App nicht beenden.
    func testExposureTextWithBrokenValues() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("ps-null-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: u) }
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let d = CGImageDestinationCreateWithURL(u as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifExposureTime: 0]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        var info = try XCTUnwrap(PhotoInfo.read(u))
        print("BELICHTUNG", info.exposureTime as Any)
        _ = info.exposureText
        for v in [0, -1, 1e-300, 1e300, .infinity, .nan] as [Double] {
            info.exposureTime = v; info.iso = v; info.fNumber = v; info.focalLength = v; info.duration = v
            _ = info.exposureText
            _ = info.durationText
        }
    }

    /// Ältere Varianten kennen `isVideo` und weitere Felder noch nicht und müssen trotzdem lesbar bleiben.
    func testPhotoInfoFromOlderFiles() throws {
        let old = #"{"url":"file:///a/b.NEF","width":6000,"height":4000,"orientation":1,"iso":64}"#
        let p = try JSONDecoder().decode(PhotoInfo.self, from: Data(old.utf8))
        XCTAssertFalse(p.isVideo)
        XCTAssertEqual(p.iso, 64)
        var q = p
        q.isVideo = true; q.duration = 3; q.hasGPS = true; q.program = "M"; q.focalLength35 = 24; q.meteringMode = 5
        XCTAssertEqual(try JSONDecoder().decode(PhotoInfo.self, from: JSONEncoder().encode(q)), q)
    }
}
