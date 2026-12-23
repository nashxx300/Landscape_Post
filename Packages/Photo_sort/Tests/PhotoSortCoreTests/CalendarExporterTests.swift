import ImageIO
import XCTest
@testable import PhotoSortCore

final class CalendarExporterTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("calexport-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: tmp) }

    private func at(_ path: String) -> URL { tmp.appendingPathComponent(path) }
    private var out: URL { at("out") }
    private func version(_ path: String, _ w: Int = 300, _ h: Int = 200, orientation: Int = 1,
                         space: CFString = CGColorSpace.sRGB) throws -> FinishedVersion {
        try TestImage.write(at(path), w, h, orientation: orientation, space: space)
        return FinishedVersion(path: at(path).path, width: w, height: h)
    }
    private func size(_ url: URL) -> [Int]? { PhotoInfo.read(url).map { [$0.width, $0.height, $0.orientation] } }

    // MARK: Kalender

    func testFileNames() {
        XCTAssertEqual(CalendarExporter.fileName(slot: 0, title: "A_0041"), "00_Titel_A_0041.jpg")
        XCTAssertEqual(CalendarExporter.fileName(slot: 1, title: "A"), "01_Jänner_A.jpg")
        XCTAssertEqual(CalendarExporter.fileName(slot: 1, number: 2, title: "A"), "01_Jänner_02_A.jpg")
        XCTAssertEqual(CalendarExporter.fileName(slot: 12, title: "A/B"), "12_Dezember_A-B.jpg")
        XCTAssertEqual(CalendarExporter.fileName(slot: nil, title: "A"), "A.jpg")
        XCTAssertLessThan(CalendarExporter.fileName(slot: 9, number: 12, title: String(repeating: "ü", count: 250)).utf8.count, 255)
    }

    func testExportNamesFoldersAndNoOverwrite() async throws {
        let a = try version("src/A 1.jpg"), b = try version("src/B.tif")
        let source = try Data(contentsOf: a.url)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let old = Data("alt".utf8)
        try old.write(to: out.appendingPathComponent("01_Jänner_A 1.jpg"))
        let items = [CalendarExportItem(slot: 0, photo: b), CalendarExportItem(slot: 1, photo: a), CalendarExportItem(slot: nil, photo: b)]
        let r = await CalendarExporter.export(items: items, destination: out, maxLongEdge: 0, jpegQuality: 0.9)
        XCTAssertEqual(r.errors, [])
        XCTAssertFalse(r.cancelled)
        XCTAssertEqual(r.exported.map { String($0.path.dropFirst(out.path.count + 1)) },
                       ["00_Titel_B.jpg", "01_Jänner_A 1_2.jpg", "Ersatz/B.jpg"])
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("01_Jänner_A 1.jpg")), old)
        XCTAssertEqual(try Data(contentsOf: a.url), source)
        // Keine Zwischendateien.
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath: out.path).count, 5)
    }

    func testNeverEnlargesAndLimitsLongEdge() async throws {
        let a = try version("a.jpg", 301, 200)
        for (limit, long) in [(0, 301), (5000, 301), (150, 150), (97, 97)] {
            let r = await CalendarExporter.export(items: [CalendarExportItem(slot: 1, photo: a)], destination: out, maxLongEdge: limit)
            XCTAssertEqual(size(try XCTUnwrap(r.exported.first))?[0], long, "\(limit)")
        }
    }

    func testOrientationAndColorSpace() async throws {
        let a = try version("a.jpg", 300, 200, orientation: 6, space: CGColorSpace.displayP3)
        let r = await CalendarExporter.export(items: [CalendarExportItem(slot: 1, photo: a)], destination: out)
        let url = try XCTUnwrap(r.exported.first)
        XCTAssertEqual(size(url), [200, 300, 1])
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        XCTAssertTrue((p?[kCGImagePropertyProfileName] as? String ?? "").hasPrefix("sRGB"), "\(p ?? [:])")
    }

    func testMissingAndRawAreReported() async throws {
        let raw = try version("a.NEF")
        let items = [CalendarExportItem(slot: 1, photo: raw),
                     CalendarExportItem(slot: 2, photo: FinishedVersion(path: at("weg.jpg").path, width: 1, height: 1))]
        let r = await CalendarExporter.export(items: items, destination: out)
        XCTAssertEqual(r.exported, [])
        XCTAssertEqual(r.errors, ["a.NEF: Noch nicht ausgegeben", "weg.jpg: Datei fehlt"])
    }

    func testCancel() async throws {
        let a = try version("a.jpg"), dest = out
        let t = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await CalendarExporter.export(items: [CalendarExportItem(slot: 1, photo: a)], destination: dest)
        }
        let r = await t.value
        XCTAssertTrue(r.cancelled)
        XCTAssertFalse(fm.fileExists(atPath: out.path))
    }

    // MARK: Fertige Dateien im Fotobuch

    func testFindExternalOutputBySize() throws {
        _ = try version("S/Capture/A_0041.NEF", 800, 600)
        _ = try version("S/Capture/A_004.NEF", 800, 600)
        _ = try version("S/Output/Web/Web/A_0041 1.jpg", 200, 150)
        let raw = at("S/Capture/A_0041.NEF")
        XCTAssertNil(PhotobookExporter.findExternalOutput(for: raw))
        XCTAssertNil(PhotobookExporter.findExternalOutput(for: raw, maxLongEdge: 360))
        XCTAssertEqual(PhotobookExporter.findExternalOutput(for: raw, maxLongEdge: 200)?.lastPathComponent, "A_0041 1.jpg")
        XCTAssertNil(PhotobookExporter.findExternalOutput(for: at("S/Capture/A_004.NEF"), maxLongEdge: 200))

        // Druckfassung mit leichtem Zuschnitt reicht, auch bei Originalgröße und über der Größe des Originals.
        _ = try version("T/Capture/Tag/B.NEF", 800, 600)
        _ = try version("T/Output/Web/B 1.jpg", 200, 150)
        _ = try version("T/Output/Druck/B 1_2.jpg", 640, 480)
        for edge in [0, 360, 5000] {
            XCTAssertEqual(PhotobookExporter.findExternalOutput(for: at("T/Capture/Tag/B.NEF"), maxLongEdge: edge)?.lastPathComponent,
                           "B 1_2.jpg")
        }
    }

    func testExactNameDirectlyInOutputStillWins() throws {
        _ = try version("S/Capture/A.NEF", 800, 600)
        _ = try version("S/Output/A.jpg", 200, 150)
        _ = try version("S/Output/Druck/A.jpg", 800, 600)
        XCTAssertEqual(PhotobookExporter.findExternalOutput(for: at("S/Capture/A.NEF"))?.path, at("S/Output/A.jpg").path)
    }

    func testPhotobookExportUsesPrintVersionButNotItsOwnOlderExport() async throws {
        _ = try version("S/Capture/A.jpg", 400, 300)
        _ = try version("S/Capture/B.jpg", 400, 300)
        _ = try version("S/Output/Druck/A 1.jpg", 390, 290)
        var o = PhotobookExportOptions(destinationFolder: at("S/Output/Buch"))
        o.maxLongEdge = 0
        o.chronologicalNumbering = false
        let urls = [at("S/Capture/A.jpg"), at("S/Capture/B.jpg")]
        for _ in 0..<2 {
            let r = await PhotobookExporter.export(urls: urls, developStore: QuickDevelopStore(), options: o)
            XCTAssertEqual(r.usedExternalCount, 1)
            XCTAssertEqual(r.exported.map { size($0)?[0] }, [390, 400])
        }
    }
}
