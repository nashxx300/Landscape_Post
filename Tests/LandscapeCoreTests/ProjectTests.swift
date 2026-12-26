import XCTest
import PhotoSortCore
@testable import LandscapeCore

/// Dateiformat der Variante (`project.json`): Rundlauf, alte/teilweise Dateien, Aufnahmen und Rollen.
final class ProjectTests: XCTestCase {
    /// `PhotoInfo` hat keinen öffentlichen Init; über JSON bauen (nur die Pflichtfelder).
    func info(_ name: String, exposureTime: Double? = nil, fNumber: Double? = nil, iso: Double? = nil) throws -> PhotoInfo {
        var d: [String: Any] = ["url": "file:///tmp/\(name)", "width": 6000, "height": 4000, "orientation": 1, "isVideo": false]
        if let exposureTime { d["exposureTime"] = exposureTime }
        if let fNumber { d["fNumber"] = fNumber }
        if let iso { d["iso"] = iso }
        return try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
    }

    func sampleProject() throws -> Project {
        var p = Project(name: "Test", frames: [
            Frame(info: try info("a.nef", exposureTime: 1.0 / 125, fNumber: 8, iso: 100), role: .base),
            Frame(info: try info("b.nef", exposureTime: 1.0 / 125, fNumber: 8, iso: 100), role: .focus),
        ])
        p.develop.exposure = 0.5
        p.develop.hsl.hue[3] = 12
        p.develop.sharpen.amount = 70
        p.crop = CropRect(x: 0.1, y: 0.1, width: 0.8, height: 0.7)
        var a = Adjustment(kind: .local)
        a.local.shadows = 30
        a.opacity = 0.5
        p.adjustments = [a]
        p.layers = [Layer(frameID: p.frames[0].id)]
        p.timeBlend.style = .radialSlices
        return p
    }

    func tempPackage() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lp-test-\(UUID().uuidString).landscape")
    }

    func testSaveLoadRoundTrip() throws {
        let p = try sampleProject()
        let url = tempPackage()
        defer { try? FileManager.default.removeItem(at: url) }
        try p.save(to: url)
        let q = try Project.load(from: url)
        XCTAssertEqual(p, q)
    }

    func testJSONRoundTrip() throws {
        let p = try sampleProject()
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: data), p)
    }

    /// Eine alte Datei ohne die später hinzugekommenen Felder muss mit Vorgaben laden.
    func testOldPartialProjectKeepsDefaults() throws {
        let p = try sampleProject()
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        for k in ["layers", "crop", "adjustments", "backgroundLook", "timeBlend", "workflow", "relativePaths"] { obj[k] = nil }
        let q = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(q.frames.count, 2)
        XCTAssertTrue(q.layers.isEmpty)
        XCTAssertNil(q.crop)
        XCTAssertTrue(q.adjustments.isEmpty)
        XCTAssertEqual(q.timeBlend, TimeBlendConfig())
        XCTAssertTrue(q.backgroundLook.isNeutral)
        XCTAssertEqual(q.workflow, .landscape)
        XCTAssertEqual(q.develop.exposure, 0.5)
    }

    func testSingleFrameProjectBecomesSingleWorkflowWithLayer() throws {
        let p = Project(name: "Eins", frames: [Frame(info: try info("x.jpg"), role: .base)])
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        obj["workflow"] = nil
        let q = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(q.workflow, .single)
        XCTAssertEqual(q.layers.count, 1)
        XCTAssertEqual(q.layers[0].frameID, q.frames[0].id)
    }

    func testFrameWithoutOptionalFieldsDecodes() throws {
        let f = Frame(info: try info("a.nef"), role: .exposure)
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f)) as! [String: Any]
        obj["adjust"] = nil; obj["adjustments"] = nil; obj["lastRole"] = nil
        let g = try JSONDecoder().decode(Frame.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(g.adjust, FrameAdjust())
        XCTAssertTrue(g.adjustments.isEmpty)
        XCTAssertNil(g.lastRole)
        XCTAssertEqual(g.role, .exposure)
    }

    func testBrokenProjectFileThrows() {
        XCTAssertThrowsError(try JSONDecoder().decode(Project.self, from: Data("{\"version\":1}".utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(Project.self, from: Data("kein json".utf8)))
    }

    func testLoadFindsMovedRawViaRelativePath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lp-test-\(UUID().uuidString)")
        let moved = FileManager.default.temporaryDirectory.appendingPathComponent("lp-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: moved) }
        let raw = root.appendingPathComponent("raw", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        let file = raw.appendingPathComponent("a.nef")
        try Data([0]).write(to: file)
        var i = try info("a.nef"); i.url = file
        let p = Project(name: "V", frames: [Frame(info: i, role: .base)])
        try p.save(to: root.appendingPathComponent("V.landscape"))
        // Ordner verschieben: absoluter Pfad stimmt nicht mehr, relativer schon.
        try FileManager.default.moveItem(at: root, to: moved)
        let q = try Project.load(from: moved.appendingPathComponent("V.landscape"))
        XCTAssertEqual(q.frames[0].url.resolvingSymlinksInPath().path,
                       moved.appendingPathComponent("raw/a.nef").resolvingSymlinksInPath().path)
        XCTAssertNil(q.relativePaths)
    }

    func testRelativePath() {
        let base = URL(fileURLWithPath: "/a/b/c")
        XCTAssertEqual(Project.relativePath(from: base, to: URL(fileURLWithPath: "/a/b/c/d/x.nef")), "d/x.nef")
        XCTAssertEqual(Project.relativePath(from: base, to: URL(fileURLWithPath: "/a/b/x.nef")), "../x.nef")
        XCTAssertEqual(Project.relativePath(from: base, to: URL(fileURLWithPath: "/z/x.nef")), "../../../z/x.nef")
    }

    // MARK: Aufnahmen und Rollen

    func testAddFramesSkipsDuplicatesAndSuggestsRole() throws {
        var p = Project(name: "V", frames: [Frame(info: try info("a.nef", exposureTime: 1.0 / 125, fNumber: 8, iso: 100), role: .base)])
        let same = try info("a.nef")
        let focus = try info("b.nef", exposureTime: 1.0 / 125, fNumber: 8, iso: 100)
        let dark = try info("c.nef", exposureTime: 1.0 / 500, fNumber: 8, iso: 100) // 2 EV dunkler
        XCTAssertEqual(p.addFrames([same, focus, dark]), 2)
        XCTAssertEqual(p.frames.map(\.role), [.base, .focus, .exposure])
        XCTAssertEqual(p.addFrames([focus]), 0)
    }

    func testSetUsedRestoresLastRole() throws {
        var p = Project(name: "V", frames: [
            Frame(info: try info("a.nef"), role: .base), Frame(info: try info("b.nef"), role: .exposure)])
        let id = p.frames[1].id
        p.setUsed(id, false)
        XCTAssertEqual(p.frames[1].role, .unused)
        p.setUsed(id, true)
        XCTAssertEqual(p.frames[1].role, .exposure)
        // Basis lässt sich nicht abwählen.
        p.setUsed(p.frames[0].id, false)
        XCTAssertEqual(p.frames[0].role, .base)
    }

    func testLightStackSkipsNeutralBackground() throws {
        var p = try sampleProject()
        XCTAssertEqual(p.lightStack.count, 1)
        p.backgroundLook.local.exposure = 0.3
        XCTAssertEqual(p.lightStack.count, 2)
    }

    func testEditsSubscript() throws {
        var p = try sampleProject()
        let fid = p.frames[0].id
        p[edits: .frame(fid)] = [Adjustment(kind: .local)]
        XCTAssertEqual(p.frames[0].adjustments.count, 1)
        XCTAssertEqual(p[edits: .composite].count, 1)
        XCTAssertEqual(p.allAdjustments.count, 2)
        p[edits: .frame(UUID())] = []   // unbekannte Aufnahme: nichts passiert
        XCTAssertEqual(p.allAdjustments.count, 2)
    }

    // MARK: Entwicklung

    func testDevelopSettingsSetByName() throws {
        var d = DevelopSettings()
        try d.set("exposure", 1.5)
        try d.set("sharpen.amount", 60)
        try d.set("hsl.lum.5", -20)
        try d.set("lens", 0)
        XCTAssertEqual(d.exposure, 1.5)
        XCTAssertEqual(d.sharpen.amount, 60)
        XCTAssertEqual(d.hsl.luminance[5], -20)
        XCTAssertFalse(d.lensCorrection)
        XCTAssertThrowsError(try d.set("gibtsnicht", 1))
        XCTAssertThrowsError(try d.set("hsl.hue.8", 1))
        XCTAssertThrowsError(try d.set("sharpen.foo", 1))
    }

    func testDevelopSettingsCodableRoundTripAndPresets() throws {
        for d in [DevelopSettings.standard, .crispContrast, .openShadows, .milkyWay] {
            let back = try JSONDecoder().decode(DevelopSettings.self, from: JSONEncoder().encode(d))
            XCTAssertEqual(back, d)
        }
        XCTAssertNil(DevelopSettings.milkyWay.temperature, "Weißabgleich der Kamera")
        XCTAssertNotEqual(DevelopSettings.standard, DevelopSettings())
    }

    func testAdjustmentCodableAndNeutral() throws {
        var a = Adjustment(kind: .local)
        XCTAssertTrue(a.isNeutral)
        a.local.exposure = 1
        XCTAssertFalse(a.isNeutral)
        a.curves.points[0] = [[0, 0], [0.5, 0.6], [1, 1]]
        a.levels.gamma = 1.2
        let back = try JSONDecoder().decode(Adjustment.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
    }

    func testLayerHomographyRoundTrip() {
        var l = Layer(frameID: UUID())
        XCTAssertEqual(l.matrix, [1, 0, 0, 0, 1, 0, 0, 0, 1])
        var h = l.homography
        h[2][0] = 0.25
        l.homography = h
        XCTAssertEqual(l.matrix[6], 0.25)
        XCTAssertEqual(l.homography, h)
    }

    // MARK: Export-Rezepte

    func testExportRecipeBookRoundTripAndDefaults() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lp-rezepte-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var b = ExportRecipeBook()
        b.add()
        try b.save(to: url)
        XCTAssertEqual(ExportRecipeBook.load(from: url), b)
        // Leere Datei, kaputte Datei, fehlende Datei: immer brauchbare Vorgaben.
        try Data("{}".utf8).write(to: url)
        XCTAssertEqual(ExportRecipeBook.load(from: url).recipes.count, ExportRecipe.defaults.count)
        try Data("müll".utf8).write(to: url)
        XCTAssertEqual(ExportRecipeBook.load(from: url).recipes.count, ExportRecipe.defaults.count)
        XCTAssertEqual(ExportRecipeBook.load(from: url.appendingPathExtension("fehlt")).recipes.count, ExportRecipe.defaults.count)
    }

    func testExportRecipeBookAddRemove() {
        var b = ExportRecipeBook()
        let n = b.recipes.count
        b.add(); b.add()
        XCTAssertEqual(b.recipes.count, n + 2)
        XCTAssertEqual(Set(b.recipes.map(\.name)).count, b.recipes.count, "Namen bleiben eindeutig")
        XCTAssertEqual(Set(b.recipes.map(\.id)).count, b.recipes.count)
        while b.recipes.count > 1 { b.removeSelected() }
        b.removeSelected()
        XCTAssertEqual(b.recipes.count, 1, "das letzte Rezept bleibt")
    }
}
