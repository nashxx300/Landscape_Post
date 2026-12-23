import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore

/// Künstliche Bilder in temporären Ordnern.
enum TestImage {
    static func write(_ url: URL, _ width: Int, _ height: Int, date: String? = "2026:10:18 10:00:00", tiffDate: String? = nil,
                      orientation: Int = 1, stars: Int? = nil, type: UTType = .jpeg, space: CFString = CGColorSpace.sRGB) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: ctx.colorSpace!, components: [0.9, 0.3, 0.2, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var props: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if let date { props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: date] }
        if let tiffDate { props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFDateTime: tiffDate] }
        if let stars { props[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCStarRating: stars] }
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dst, ctx.makeImage()!, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
    }

    /// Sidecar ohne `Library.setRating`, damit kein Zwischenspeicher im Spiel ist.
    static func sidecar(for url: URL, stars: Int = 0, label: String? = nil) throws {
        try XMPSidecar.update(Library.sidecarURL(for: url)) { m in
            CGImageMetadataSetValueWithPath(m, nil, "xmp:Rating" as CFString, String(stars) as CFString)
            if let label { CGImageMetadataSetValueWithPath(m, nil, "xmp:Label" as CFString, label as CFString) }
        }
    }
}

final class FinishedPhotoScannerTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("finished-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: tmp) }

    private func at(_ path: String) -> URL { tmp.appendingPathComponent(path) }
    private func image(_ path: String, _ w: Int = 60, _ h: Int = 40, date: String? = "2026:10:18 10:00:00") throws {
        try TestImage.write(at(path), w, h, date: date)
    }
    private func scan(_ paths: [String], all: [String] = [], marked: Bool = true, year: Int? = nil) -> FinishedPhotoScanner.Result {
        FinishedPhotoScanner.scan(folders: paths.map { at($0) }, allFinishedFolders: Set(all.map { at($0).path }),
                                  includeMarked: marked, year: year)
    }
    private func rel(_ path: String?) -> String? { path.map { String($0.dropFirst(tmp.path.count + 1)) } }

    // MARK: Namen

    func testNameSuffixes() {
        func match(_ stem: String, _ captures: Set<String>) -> String? {
            PhotoName.capture(for: stem, isCapture: captures.contains)
        }
        let h = "hornisse_2026-10-18_0129"
        for s in ["", " 1", " 1_2", "_DxO", "_DxO-1", "-Web", " (2)", "_DxO_Export 2", "_2048px"] {
            XCTAssertEqual(match("Hornisse_2026-10-18_0129" + s, [h]), h, s)
        }
        XCTAssertNil(match("a_0041", ["a_004"]))
        XCTAssertNil(match("a_0041", ["a"]))
        XCTAssertNil(match("a_0041b", ["a_0041"]))
        XCTAssertEqual(match("a_0041_2 1", ["a_0041", "a_0041_2"]), "a_0041_2")
        // Umlaute zerlegt (HFS+) und zusammengesetzt sind derselbe Name.
        XCTAssertNotNil(match("Mu\u{308}hle_0001 1", ["m\u{fc}hle_0001"]))
    }

    // MARK: Eigene Ausgaben, Sterne, Datum

    func testOwnExportsAreNotFinishedPhotos() async throws {
        try image("S/Capture/A_0001.jpg", 300, 200)
        try image("S/Capture/B_0002.NEF", 300, 200)
        // Ältere Version: nummeriert, ohne Kennzeichen.
        try image("S/Output/Alt/001_B_0002.jpg", 300, 200, date: nil)
        for numbered in [true, false] {
            var o = PhotobookExportOptions(destinationFolder: at("S/Output/Buch\(numbered)"))
            o.chronologicalNumbering = numbered
            let store = QuickDevelopStore()
            let r = await PhotobookExporter.export(urls: [at("S/Capture/A_0001.jpg")], developStore: store, options: o)
            XCTAssertEqual(r.exported.count, 1)
            // Die zweite Ausgabe nimmt nicht die erste als fertige Datei.
            XCTAssertEqual(r.usedExternalCount, 0)
            XCTAssertTrue(PhotobookExporter.isOwnExport(r.exported[0]))
        }
        XCTAssertNil(PhotobookExporter.findExternalOutput(for: at("S/Capture/A_0001.jpg")))
        XCTAssertEqual(scan(["S"]).photos, [])
        XCTAssertEqual(scan(["S/Output/Buchfalse"], all: ["S/Output/Buchfalse"]).photos.count, 1)
    }

    func testStarsOfFinishedFileWinOverCapture() throws {
        try image("S/Capture/A_0001.NEF")
        try image("S/Output/A_0001 1.jpg")
        try TestImage.sidecar(for: at("S/Capture/A_0001.NEF"), stars: 3)
        XCTAssertEqual(scan(["S"]).photos.map(\.stars), [3])
        try TestImage.sidecar(for: at("S/Output/A_0001 1.jpg"), stars: 1)
        XCTAssertEqual(scan(["S"]).photos.map(\.stars), [1])
    }

    func testFileDateNeverFillsAMonth() throws {
        try image("S/Output/ohne.jpg", date: nil)
        let photos = scan(["S"]).photos
        XCTAssertEqual(photos.map(\.hasEXIFDate), [false])
        XCTAssertNil(CalendarPhoto(photos[0]).date)
        let p = CalendarEngine.propose(photos: photos, records: [], options: CurationOptions(), paper: .a3Landscape)
        XCTAssertTrue(p.slots.keys.allSatisfy { $0 == 0 })
    }

    func testExcludedFolders() throws {
        try image("Jahr/A/Capture/A_0001.NEF")
        try image("Jahr/A/Output/Web/A_0001 1.jpg", 60, 40)
        try image("Jahr/A/Output/Druck/A_0001 1.jpg", 120, 80)
        try image("Jahr/B/Output/B_0001.jpg")
        func found(_ ex: [String]) -> [[String]] {
            FinishedPhotoScanner.scan(folders: [at("Jahr")], allFinishedFolders: [], excludedFolders: Set(ex.map { at($0).path }),
                                      includeMarked: true, year: nil).photos.map { $0.versions.compactMap { rel($0.path) } }.sorted { $0[0] < $1[0] }
        }
        let a = ["Jahr/A/Output/Druck/A_0001 1.jpg", "Jahr/A/Output/Web/A_0001 1.jpg"], b = ["Jahr/B/Output/B_0001.jpg"]
        XCTAssertEqual(found([]), [a, b])
        XCTAssertEqual(found(["Jahr/B"]), [a])
        XCTAssertEqual(found(["Jahr/A/Output/Druck"]), [[a[1]], b])
        // Ausgeschlossene Aufnahmen: Ihre Fassungen stehen nicht für sich weiter da.
        XCTAssertEqual(found(["Jahr/A/Capture"]), [b])
        XCTAssertEqual(FinishedPhotoScanner.subfolders(of: at("Jahr")).map(\.lastPathComponent), ["A", "B"])
    }

    // MARK: Fassungen

    func testVersionsAreMergedLargestFirst() throws {
        try image("S/Capture/Hornisse_2026-10-18_0129.NEF", 300, 200)
        try image("S/Capture/Hohe Wand_2026-10-27_0041.NEF", date: "2026:10:27 09:00:00")
        try image("S/Output/Web/Web/Hornisse_2026-10-18_0129 1.jpg", 60, 40)
        try image("S/Output/Druck/Hornisse_2026-10-18_0129 1_2.jpg", 240, 160)
        try image("S/Output/Hohe Wand_2026-10-27_0041_DxO.tif")
        try image("S/Output/Hohe Wand_2026-10-27_0041_DxO-1.tif", 90, 60)
        let r = scan(["S"])
        XCTAssertEqual(r.photos.map { rel($0.originalPath) },
                       ["S/Capture/Hornisse_2026-10-18_0129.NEF", "S/Capture/Hohe Wand_2026-10-27_0041.NEF"])
        XCTAssertEqual(r.photos.map(\.key), r.photos.map(\.originalPath))
        XCTAssertEqual(r.photos[0].versions.map { rel($0.path) },
                       ["S/Output/Druck/Hornisse_2026-10-18_0129 1_2.jpg", "S/Output/Web/Web/Hornisse_2026-10-18_0129 1.jpg"])
        XCTAssertEqual(r.photos[0].versions.map(\.longEdge), [240, 60])
        XCTAssertEqual(r.photos[1].versions.map(\.width), [90, 60])
        XCTAssertEqual(r.finishedFiles, 4)
        XCTAssertEqual(r.counts, [at("S"): 2])
    }

    func testMissingOriginalStandsAloneExceptSameName() throws {
        try image("S/Capture/A_004.NEF")
        try image("S/Output/Web/A_0041.jpg")
        try image("S/Output/Druck/A_0041.jpg", 90, 60)
        try image("S/Output/Web/A_0041 1.jpg")
        let r = scan(["S"])
        XCTAssertEqual(r.photos.compactMap { rel($0.key) }.sorted(), ["S/A_0041", "S/A_0041 1"])
        XCTAssertTrue(r.photos.allSatisfy { $0.originalPath == nil })
        XCTAssertEqual(r.photos.first { $0.key.hasSuffix("A_0041") }?.versions.count, 2)
    }

    func testSameNameInTwoCaptureFoldersIsDecidedByTime() throws {
        try image("S/Capture/Tag1/DSC_0001.NEF", date: "2026:10:18 10:00:00")
        try image("S/Capture/Tag2/DSC_0001.NEF", date: "2026:10:19 10:00:00")
        try image("S/Output/DSC_0001 1.jpg", date: "2026:10:19 10:00:00")
        XCTAssertEqual(scan(["S"]).photos.map { rel($0.originalPath) }, ["S/Capture/Tag2/DSC_0001.NEF"])
    }

    func testRawIsOriginalOfJpegPairAndOfDevelopedFileBesideIt() throws {
        try image("S/Capture/A_0001.JPG")
        try image("S/Capture/A_0001.NEF")
        try image("S/Capture/A_0001_DxO.tif")
        try image("S/Output/A_0001_DxO.jpg")
        XCTAssertEqual(scan(["S"]).photos.map { rel($0.originalPath) }, ["S/Capture/A_0001.NEF"])
    }

    func testOrientationSwapsSizeAndBrokenFilesAreIgnored() throws {
        try TestImage.write(at("S/Output/hoch.jpg"), 60, 40, orientation: 6)
        try Data().write(to: at("S/Output/leer.jpg"))
        let r = scan(["S"])
        XCTAssertEqual(r.photos.first?.versions, [FinishedVersion(path: at("S/Output/hoch.jpg").path, width: 40, height: 60)])
        XCTAssertEqual(r.finishedFiles, 1)
    }

    // MARK: Grün, Sterne, Datum

    func testGreenWithoutOutput() throws {
        for n in ["gruen", "green", "rot", "ohne", "fertig"] { try image("S/Capture/\(n).NEF") }
        try TestImage.sidecar(for: at("S/Capture/gruen.NEF"), stars: 4, label: "Grün")
        try TestImage.sidecar(for: at("S/Capture/green.NEF"), label: "Green")
        try TestImage.sidecar(for: at("S/Capture/rot.NEF"), label: "Red")
        try TestImage.sidecar(for: at("S/Capture/fertig.NEF"), stars: 5, label: "Green")
        try image("S/Output/fertig 1.jpg")
        let r = scan(["S"])
        XCTAssertEqual(r.photos.compactMap { rel($0.displayPath) },
                       ["S/Capture/green.NEF", "S/Capture/gruen.NEF", "S/Output/fertig 1.jpg"])
        XCTAssertEqual(r.photos.map(\.needsExport), [true, true, false])
        XCTAssertEqual(r.photos.map(\.stars), [0, 4, 5])
        XCTAssertEqual(r.markedOnly, 2)
        XCTAssertEqual(scan(["S"], marked: false).photos.map(\.stars), [5])
    }

    func testGreenFromForeignSettings() throws {
        try image("S/Capture/A.NEF")
        let dir = at("S/Capture/CaptureOne/Settings160")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"<E K="Basic_Rating" V="3"/><E K="Color_Tag_Index" V="4"/>"#.utf8).write(to: dir.appendingPathComponent("A.NEF.cos"))
        let r = scan(["S"])
        XCTAssertEqual(r.photos.map(\.stars), [3])
        XCTAssertEqual(r.markedOnly, 1)
    }

    func testCopyInSelectsCountsOnce() throws {
        for d in ["Capture", "Selects"] {
            try image("S/\(d)/A.NEF")
            try TestImage.sidecar(for: at("S/\(d)/A.NEF"), label: "Green")
        }
        XCTAssertEqual(scan(["S"]).photos.map { rel($0.originalPath) }, ["S/Capture/A.NEF"])
    }

    func testYearAndDates() throws {
        try image("S/Output/alt.jpg", date: "2025:12:31 23:59:59")
        try image("S/Output/neu.jpg", date: "2026:01:01 00:00:00")
        // Nur das Datum der Bearbeitung: kein Aufnahmedatum.
        try TestImage.write(at("S/Output/ohne.jpg"), 60, 40, date: nil, tiffDate: "2020:01:01 00:00:00")
        // Die Aufnahme zählt vor der fertigen Datei.
        try image("S/Capture/raw.NEF", date: "2025:05:05 00:00:00")
        try image("S/Output/raw 1.jpg", date: "2026:05:05 00:00:00")
        let r = scan(["S"], year: 2026)
        XCTAssertEqual(Set(r.photos.compactMap { rel($0.key) }), ["S/neu", "S/ohne"])
        XCTAssertEqual(r.outsideYear, 2)
        let ohne = try XCTUnwrap(r.photos.first { $0.key.hasSuffix("ohne") })
        XCTAssertFalse(ohne.hasEXIFDate)
        XCTAssertNotNil(ohne.date)
        XCTAssertEqual(scan(["S"]).photos.count, 4)
    }

    func testDateAndStarsFromFinishedFile() throws {
        let url = at("S/Output/lp.jpg")
        try TestImage.write(url, 60, 40, date: nil, stars: 4)
        let d = try XCTUnwrap(PhotoInfo.exifDateFormatter.date(from: "2026:03:04 05:06:07"))
        try XMPSidecar.embed([:], created: d, into: url)
        let p = try XCTUnwrap(scan(["S"]).photos.first)
        XCTAssertEqual(p.date, d)
        XCTAssertTrue(p.hasEXIFDate)
        XCTAssertEqual(p.stars, 4)
    }

    // MARK: Quellen

    func testParentFolderAndOverlappingSources() throws {
        // Gleiche Namen in zwei Sitzungen bleiben getrennt.
        for s in ["P/S1", "P/Reise/S2"] {
            try image("\(s)/Capture/A_0001.NEF")
            try image("\(s)/Output/Web/A_0001 1.jpg")
            try image("\(s)/Output/fremd.jpg")
        }
        let sources = ["P", "P/S1", "P/S1/Capture", "P/S1/Output", "P/S1/Output/Web"]
        let r = scan(sources)
        XCTAssertEqual(r.photos.count, 4)
        XCTAssertEqual(Set(r.photos.map(\.key)).count, 4)
        XCTAssertEqual(sources.map { r.counts[at($0)] }, [4, 2, 2, 2, 1])
        // Jede Quelle für sich liefert dieselben Fotos mit denselben Schlüsseln, die Reihenfolge ist fest.
        XCTAssertEqual(scan(["P/S1/Capture"]).photos, scan(["P/S1"]).photos)
        XCTAssertEqual(scan(["P/S1/Output"]).photos, scan(["P/S1"]).photos)
        XCTAssertEqual(scan(sources.reversed()).photos, r.photos)
    }

    func testCaptureSubfolderBringsOnlyItsOwnOutput() throws {
        try image("S/Capture/Tag1/A_0001.NEF")
        try image("S/Capture/Tag2/B_0001.NEF")
        try image("S/Output/A_0001 1.jpg")
        try image("S/Output/B_0001 1.jpg")
        XCTAssertEqual(scan(["S/Capture/Tag1"]).photos.map { rel($0.originalPath) }, ["S/Capture/Tag1/A_0001.NEF"])
    }

    func testFolderNamesIgnoreCaseAndGermanName() throws {
        try image("S1/capture/A.NEF")
        try image("S1/OUTPUT/a 1.JPG")
        try image("S2/RAW/B.NEF")
        try image("S2/Ausgabe/B_2.png")
        let r = scan(["S1", "S2"])
        XCTAssertEqual(r.photos.compactMap { rel($0.originalPath) }.sorted(), ["S1/capture/A.NEF", "S2/RAW/B.NEF"])
    }

    func testAllFinishedFolder() throws {
        try image("Entwickelt/2022/IMG_0001.jpg")
        try image("Entwickelt/2023/IMG_0001.jpg")
        try image("Entwickelt/2023/IMG_0001.tif")
        try image("Entwickelt/2023/Trash/IMG_0002.jpg")
        XCTAssertTrue(scan(["Entwickelt"]).photos.isEmpty)
        let r = scan(["Entwickelt"], all: ["Entwickelt"])
        XCTAssertEqual(r.photos.compactMap { rel($0.key) }.sorted(), ["Entwickelt/2022/IMG_0001", "Entwickelt/2023/IMG_0001"])
        XCTAssertEqual(r.finishedFiles, 3)
    }

    func testExclusions() throws {
        for d in ["Output/Trash", "Output/papierkorb", "Output/CaptureOne/Cache", "Output/Proxies", "Output/previews", "Output/Thumbnails",
                  "Output/cache", "Output/Caches", "Output/X.landscape", "Output/Y.exfoto", "Output/.versteckt", "Trash/Output"] {
            try image("S/\(d)/x.jpg")
        }
        try image("S/Output/.x.jpg")
        try Data([1]).write(to: at("S/Output/film.mov"))
        try image("S/Output/raw.dng")
        try image("S/Trash/weg.NEF")
        try TestImage.sidecar(for: at("S/Trash/weg.NEF"), label: "Green")
        try image("S/Output/2026.10.18/gut.jpg")
        try image("S/Output/St. Pölten/gut2.jpg")
        XCTAssertEqual(Set(scan(["S"]).photos.compactMap { rel($0.key) }), ["S/gut", "S/gut2"])
        XCTAssertTrue(scan(["S/Trash"]).photos.isEmpty)
    }

    func testUnreachableCancelAndProgress() throws {
        for i in 0..<20 { try image("S/Output/a\(i).jpg") }
        let r = scan(["fehlt", "S"])
        XCTAssertEqual(r.unreachableFolders, [at("fehlt")])
        XCTAssertEqual(r.photos.count, 20)

        final class Box: @unchecked Sendable { var steps: [Int] = [] }
        let box = Box()
        _ = FinishedPhotoScanner.scan(folders: [at("S")], allFinishedFolders: [], includeMarked: true, year: nil,
                                      progress: { n, _ in box.steps.append(n) })
        XCTAssertEqual(box.steps, Array(1...20))
        let c = FinishedPhotoScanner.scan(folders: [at("S")], allFinishedFolders: [], includeMarked: true, year: nil, isCancelled: { true })
        XCTAssertTrue(c.photos.isEmpty)
    }

    func testScanWritesNothing() throws {
        try image("S/Capture/A.NEF")
        try image("S/Output/A 1.jpg")
        try Data("{}".utf8).write(to: at("S/S.lpsession"))
        let before = try fm.subpathsOfDirectory(atPath: tmp.path).sorted()
        XCTAssertEqual(scan(["S"]).photos.count, 1)
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: tmp.path).sorted(), before)
    }
}
