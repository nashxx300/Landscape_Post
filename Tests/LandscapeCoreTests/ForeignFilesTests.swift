import PhotoSortCore
import XCTest
@testable import LandscapeCore

/// Präparierte Varianten und Sessions von anderen: dürfen nichts löschen, nichts starten, nichts abrufen und die App
/// nicht abstürzen lassen.
final class ForeignFilesTests: XCTestCase {
    private var dir: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("lp-fremd-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: dir) }

    // MARK: Verknüpfungen

    /// Variante, deren Unterordner auf fremde Bilder zeigt.
    private func linked(_ sub: String) throws -> (package: URL, photo: URL) {
        let victim = dir.appendingPathComponent("Bilder"), pkg = dir.appendingPathComponent("x.landscape")
        for u in [victim, pkg] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        let f = victim.appendingPathComponent("wichtig.jpg")
        try Data("Original".utf8).write(to: f)
        try fm.createSymbolicLink(at: pkg.appendingPathComponent(sub), withDestinationURL: victim)
        return (pkg, f)
    }

    func testMaskFolderLinkDeletesNothing() throws {
        let (pkg, f) = try linked("masks")
        try CompositeEngine(workSide: 64).saveMasks(Project(name: "x", frames: []), to: pkg)
        XCTAssertTrue(fm.fileExists(atPath: f.path))
        XCTAssertFalse(ForeignFiles.isLink(pkg.appendingPathComponent("masks")))
    }

    func testLightFolderLinkDeletesNothing() throws {
        let (pkg, f) = try linked("light")
        try LightEngine().save([], to: pkg)
        XCTAssertTrue(fm.fileExists(atPath: f.path))
    }

    /// Verknüpfung statt einer Datei im Paket: Speichern darf das Ziel nicht überschreiben.
    func testFileLinksAreNotWrittenThrough() throws {
        let f = dir.appendingPathComponent("wichtig.txt"), pkg = dir.appendingPathComponent("x.landscape")
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        try Data("Original".utf8).write(to: f)
        for n in ["project.json", "a.mask", "a.paint"] {
            try fm.createSymbolicLink(at: pkg.appendingPathComponent(n), withDestinationURL: f)
        }
        try Project(name: "x", frames: []).save(to: pkg)
        try MetalContext.shared.saveMask8(texture(), to: pkg.appendingPathComponent("a.mask"))
        try MetalContext.shared.saveRGBA16(texture(), to: pkg.appendingPathComponent("a.paint"))
        XCTAssertEqual(try String(contentsOf: f, encoding: .utf8), "Original")
        XCTAssertEqual(try Project.load(from: pkg).name, "x")
    }

    // MARK: Maskendateien

    private func maskFile(_ w: UInt32, _ h: UInt32, bytes n: Int) throws -> URL {
        var d = Data()
        for v in [w, h] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d += try (Data(repeating: 255, count: n) as NSData).compressed(using: .lzfse) as Data
        let u = dir.appendingPathComponent("a.mask")
        try d.write(to: u)
        return u
    }

    func testMaskWithWrongSizeIsRefused() throws {
        let ctx = MetalContext.shared
        for (w, h, n) in [(UInt32.max, UInt32.max, 16), (100_000, 1, 100_000), (0, 5, 16), (64, 64, 100), (1 << 31, 1 << 31, 8)] {
            let u = try maskFile(w, h, bytes: n)
            XCTAssertNil(ctx.loadMask8(u), "\(w)×\(h)")
            XCTAssertNil(ctx.loadRGBA16(u), "\(w)×\(h)")
        }
        try Data([1, 0, 0, 0, 1, 0, 0, 0, 9]).write(to: dir.appendingPathComponent("b.mask"))
        XCTAssertNil(ctx.loadMask8(dir.appendingPathComponent("b.mask")))
    }

    func testGoodMaskStillLoads() throws {
        let m = try XCTUnwrap(MetalContext.shared.loadMask8(maskFile(40, 30, bytes: 1_200)))
        XCTAssertEqual([m.width, m.height], [40, 30])
        let u = dir.appendingPathComponent("t.paint")
        try MetalContext.shared.saveRGBA16(texture(), to: u)
        XCTAssertEqual(MetalContext.shared.loadRGBA16(u)?.width, 32)
    }

    // MARK: Werte in project.json

    /// Aufnahme aus JSON, wie sie in einer Variante steht: `url` und weitere Felder.
    private func photo(_ url: String) throws -> PhotoInfo {
        try JSONDecoder().decode(PhotoInfo.self, from: Data(#"{"url":\#(url),"width":10,"height":10,"orientation":1,"isVideo":false}"#.utf8))
    }

    private func texture() -> MTLTexture { MetalContext.shared.makeTexture(32, 32) }

    /// Ebene mit veränderten JSON-Werten laden und rechnen.
    private func apply(_ kind: AdjustmentKind, _ change: (inout [String: Any]) -> Void) throws {
        var j = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Adjustment(kind: kind))) as? [String: Any])
        change(&j)
        let a = try JSONDecoder().decode(Adjustment.self, from: JSONSerialization.data(withJSONObject: j))
        _ = try LightEngine().apply(texture(), [a])
    }

    func testShortBlendIf() throws { try apply(.local) { $0["blendIf"] = ["thisLayer": [1.0], "thisRGB": [[Double]](), "underRGB": [[0.0]]] } }
    func testShortHSL() throws {
        try apply(.local) { $0["local"] = ["exposure": 1, "hsl": ["hue": [1.0], "saturation": [Double](), "luminance": [Double]()]] }
    }
    func testShortCurves() throws { try apply(.local) { $0["curves"] = ["points": [[[0.5], []], [], [[0, 0, 0]], [[1, 1]]]] } }
    func testShortBalance() throws {
        try apply(.local) { $0["colorBalance"] = ["shadows": [Double](), "midtones": [1.0], "highlights": [Double](), "preserveLuminosity": true] }
    }
    func testShortFill() throws { try apply(.solidColor) { $0["fillColor"] = [Double]() } }
    func testShortGradient() throws { try apply(.gradientMap) { $0["gradientMap"] = ["colors": [[1.0]], "midpoint": 50, "reverse": false] } }
    func testShortWeights() throws { try apply(.blackWhite) { $0["blackWhite"] = ["weights": [1.0]] } }
    func testBrokenRepairs() throws {
        try apply(.repair) {
            $0["repairs"] = [["points": [[0.5]], "radius": 10, "offset": [Double]()],
                             ["points": [[0.5, 0.5]], "radius": 1e300, "offset": [1e300, 0], "expand": 1e300, "variant": Int.max]]
        }
    }
    func testHugeGlow() throws { try apply(.glow) { $0["glow"] = ["centerX": 0.5, "centerY": 0.5, "size": 1e300, "spread": 1e300, "count": Int.max, "color": [1.0]] } }
    func testHugeStars() throws { try apply(.stars) { $0["stars"] = ["blur": 1e300, "noise": 1e300, "threshold": 0, "boost": 1e300] } }
    func testHugeStarReduce() throws { try apply(.starReduce) { $0["starReduce"] = ["amount": 1e300, "size": 1e300, "threshold": 1e300] } }

    /// Ganze Variante mit unbrauchbaren Ebenen: laden, Listen haben danach die richtige Länge.
    func testBrokenProjectIsRepaired() throws {
        let info = try photo(#""\#(dir.appendingPathComponent("a.jpg").absoluteString)","exposureTime":1e-300,"iso":1e300"#)
        var p = Project(name: "x", frames: [Frame(info: info, role: .base)])
        p.workflow = .landscape
        var l = Layer(frameID: p.frames[0].id)
        l.matrix = [1]
        l.nudge = []
        l.localWarp = LocalWarp(cols: .max, rows: .max, dx: [0], dy: [])
        l.pano = LayerPano(members: [], focal: 0)
        var s = LayerStack(members: [StackMember(frameID: p.frames[0].id)])
        s.members[0].matrix = []
        l.stack = s
        var m = ManualAlign()
        m.corners = []
        m.points = [[1]]
        l.manual = m
        l.maskAdjust = MaskAdjust()
        l.maskAdjust?.choke = 1e300
        p.layers = [l, Layer(frameID: UUID())]
        p.frames[0].info.width = .max
        p.develop.hsl.hue = []
        let pkg = dir.appendingPathComponent("x.landscape")
        try p.save(to: pkg)

        let q = try Project.load(from: pkg), r = try XCTUnwrap(q.layers.first)
        XCTAssertEqual(q.layers.count, 1, "Ebene ohne Aufnahme")
        XCTAssertEqual(r.matrix.count, 9)
        XCTAssertEqual(r.nudge.count, 2)
        XCTAssertNil(r.localWarp)
        XCTAssertNil(r.pano)
        XCTAssertEqual(r.stack?.members.first?.matrix.count, 9)
        XCTAssertEqual(r.manual?.corners.count, 8)
        XCTAssertEqual(r.manual?.points.count, 0)
        XCTAssertEqual(q.develop.hsl.hue.count, 8)
        XCTAssertLessThanOrEqual(try XCTUnwrap(r.maskAdjust).choke, 500)
        XCTAssertLessThanOrEqual(q.frames[0].info.width, 1_000_000)
        XCTAssertFalse(q.frames[0].info.exposureText.isEmpty)
    }

    func testTooManyLayersIsAnError() throws {
        var p = Project(name: "x", frames: [])
        p.adjustments = (0..<1_001).map { _ in Adjustment(kind: .group) }
        let pkg = dir.appendingPathComponent("x.landscape")
        try p.save(to: pkg)
        XCTAssertThrowsError(try Project.load(from: pkg))
    }

    /// Gültige Einstellungen dürfen durch die Prüfung nicht verändert werden.
    func testValidSettingsStayUnchanged() throws {
        for k in AdjustmentKind.allCases {
            let a = Adjustment(kind: k)
            let b = try JSONDecoder().decode(Adjustment.self, from: JSONEncoder().encode(a))
            if ![.colorBalance, .curves, .levels].contains(k) { XCTAssertEqual(a, b, k.rawValue) }
        }
        for d in [DevelopSettings.standard, .crispContrast] {
            var e = d
            e.sanitize()
            XCTAssertEqual(d, e)
        }
    }

    // MARK: Bildgröße

    /// Breiter als eine Metal-Textur (z. B. fertiges Panorama): wird verkleinert statt abzustürzen.
    func testVeryWideImage() throws {
        let u = dir.appendingPathComponent("breit.png")
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 20_000, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(d, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        let img = try Developer().decode(u, raw: DevelopSettings().rawParams)
        XCTAssertLessThanOrEqual(img.texture.width, 16_384)
        XCTAssertGreaterThan(img.texture.width, 16_000)
    }

    /// Breites Panorama (4:1): Bei 120 Megapixeln wäre es breiter als eine Textur.
    func testWidePanoramaFitsTexture() {
        var p = LayerPano(members: [], focal: 1)
        p.minX = -2; p.maxX = 2; p.minY = -0.5; p.maxY = 0.5
        let (w, h, k) = CompositeEngine.panoCanvas(p, srcWidth: 8_000, maxSide: nil)
        XCTAssertLessThanOrEqual(w, 16_384)
        XCTAssertEqual(Double(w) / Double(h), 4, accuracy: 0.01)
        XCTAssertEqual(Double(w), 32_000 * k, accuracy: 1)
    }

    // MARK: Internet und Programme

    func testWebAddressIsNotOpened() throws {
        let web = try XCTUnwrap(URL(string: "http://127.0.0.1:9/bild.jpg"))
        XCTAssertThrowsError(try Developer().decode(web, raw: DevelopSettings().rawParams, maxSide: 100)) {
            guard case LPError.cannotLoad = $0 else { return XCTFail("\($0)") }
        }
        let info = try photo(#""\#(web.absoluteString)""#)
        let pkg = dir.appendingPathComponent("x.landscape")
        try Project(name: "x", frames: [Frame(info: info, role: .base)]).save(to: pkg)
        XCTAssertTrue(try Project.load(from: pkg).frames[0].url.isFileURL)
    }

    func testProgramIsNotAPlainFolder() throws {
        let app = dir.appendingPathComponent("Bilder.app"), folder = dir.appendingPathComponent("Ausgabe"), link = dir.appendingPathComponent("Fotos")
        for u in [app.appendingPathComponent("Contents/MacOS"), folder] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(at: link, withDestinationURL: app)
        XCTAssertTrue(ForeignFiles.isPlainFolder(folder))
        for u in [app, link, dir.appendingPathComponent("fehlt")] { XCTAssertFalse(ForeignFiles.isPlainFolder(u), u.lastPathComponent) }
    }
}
