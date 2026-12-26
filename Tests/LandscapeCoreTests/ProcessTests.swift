import XCTest
import PhotoSortCore
@testable import LandscapeCore
@testable import LandscapeEditor

/// Rechenart der Entwicklung: Alte Varianten bleiben alt, bis man sie ausdrücklich umstellt.
@MainActor
final class ProcessTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private let fm = FileManager.default
    private let current = DevelopSettings.currentProcess

    override func setUp() async throws {
        dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../build/test-process/\(UUID().uuidString)")
            .standardizedFileURL
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? fm.removeItem(at: dir) }

    private func project() throws -> Project {
        let d: [String: Any] = ["url": dir.appendingPathComponent("a.nef").absoluteString, "width": 60, "height": 40,
                                "orientation": 1, "isVideo": false]
        let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
        var p = Project(name: "A 1", frames: [Frame(info: info, role: .base)])
        p.workflow = .single
        p.ensureSingleLayer()
        return p
    }

    private func manifest(_ u: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: u.appendingPathComponent("project.json"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(all["develop"] as? [String: Any])
    }

    /// Ein Paket, wie es frühere Versionen geschrieben haben: ohne den Schlüssel `process`.
    private func oldPackage(_ name: String = "alt") throws -> URL {
        var p = try project()
        p.develop.process = nil
        let u = dir.appendingPathComponent("\(name).landscape")
        try p.save(to: u)
        XCTAssertNil(try manifest(u)["process"])
        return u
    }

    func testOldVariantStaysOldThroughLoadAndSave() throws {
        let u = try oldPackage()
        let p = try Project.load(from: u)
        XCTAssertNil(p.develop.process)
        XCTAssertTrue(p.usesOlderProcess)
        try p.save(to: u)
        XCTAssertNil(try manifest(u)["process"])
    }

    func testNewVariantIsCurrent() throws {
        XCTAssertEqual(try project().develop.process, current)
        for d in [DevelopSettings(), .standard, .crispContrast, .openShadows, .milkyWay] {
            XCTAssertEqual(d.process, current)
            XCTAssertFalse(d.isLegacy)
        }
        let u = dir.appendingPathComponent("neu.landscape")
        try project().save(to: u)
        XCTAssertEqual(try manifest(u)["process"] as? Int, current)
    }

    func testSetByName() throws {
        var d = DevelopSettings()
        try d.set("process", 1)
        XCTAssertTrue(d.isLegacy)
        try d.set("process", 99)
        XCTAssertEqual(d.process, current)
    }

    func testPresetKeepsProcess() throws {
        var old = DevelopSettings.standard
        old.process = nil
        old.noiseReduction = 30
        for preset in [DevelopSettings(), .standard, .crispContrast, .openShadows, .milkyWay] {
            let n = old.applying(preset: preset)
            XCTAssertNil(n.process)
            XCTAssertEqual(n.noiseReduction, 30)
            XCTAssertEqual(DevelopSettings.standard.applying(preset: preset).process, current)
        }
    }

    /// Der Weißabgleich bleibt, außer die Vorgabe setzt etwas davon: Milchstraße nur die Tönung gegen den Grünstich.
    func testPresetKeepsWhiteBalance() {
        var d = DevelopSettings.standard
        d.temperature = 5200
        d.tint = -4
        XCTAssertEqual(d.applying(preset: .crispContrast).tint, -4)
        XCTAssertEqual(d.applying(preset: .crispContrast).temperature, 5200)
        XCTAssertEqual(d.applying(preset: .milkyWay).tint, DevelopSettings.milkyWay.tint)
        XCTAssertNotNil(DevelopSettings.milkyWay.tint)
        XCTAssertEqual(d.applying(preset: .milkyWay).temperature, 5200)
    }

    func testAutomaticOfOldPresetIsCurrent() throws {
        var base = DevelopSettings.standard
        base.process = nil
        let preset = BulkPreset(id: UUID(), name: "alt", builtIn: false, adaptive: false, strength: 1, tone: 0, color: 0,
                                structure: 0, wbMode: .off, optimizeSky: false, baseDevelop: base)
        let item = BulkEditor()
        item.activePreset = preset
        XCTAssertEqual(item.settings(for: BulkItem(photo: try project().frames[0].info)).process, current)
    }

    func testOldVariantIsNotShownAsEdited() throws {
        var p = try project()
        p.develop.process = nil
        XCTAssertTrue(p.develop.sameValues(as: .standard))
        XCTAssertEqual(StationProgress.of(.develop, in: p), .open)
        p.develop.exposure = 1
        XCTAssertEqual(StationProgress.of(.develop, in: p), .done)
    }

    func testClipboardKeepsTargetProcess() throws {
        var source = try project()
        source.develop.exposure = 0.5
        var clip = AdjustmentClipboard(project: source, light: LightEngine())
        clip.selectAll()

        var old = try project()
        old.develop.process = nil
        clip.apply(to: &old)
        XCTAssertNil(old.develop.process)
        XCTAssertEqual(old.develop.exposure, 0.5)

        let u = try oldPackage()
        try clip.apply(toPackage: u)
        XCTAssertNil(try manifest(u)["process"])
        XCTAssertEqual(try Project.load(from: u).develop.exposure, 0.5)

        // Von einer alten Variante kopiert: die neue bleibt neu.
        var fromOld = AdjustmentClipboard(project: old, light: LightEngine())
        fromOld.selectAll()
        var new = try project()
        fromOld.apply(to: &new)
        XCTAssertEqual(new.develop.process, current)
    }

    /// Duplizieren (App) lädt, benennt um und speichert die Kopie.
    func testDuplicateKeepsProcess() throws {
        let u = try oldPackage()
        var p = try Project.load(from: u)
        p.name = "alt 2"
        let dst = dir.appendingPathComponent("alt 2.landscape")
        try fm.copyItem(at: u, to: dst)
        try p.save(to: dst)
        XCTAssertNil(try manifest(dst)["process"])
    }

    func testResetKeepsProcess() throws {
        var p = try project()
        p.develop.process = nil
        p.develop.exposure = 1
        p.resetValue(.exposure, on: .background, scope: .composite)
        XCTAssertNil(p.develop.process)
    }

    func testConvertingCanBeUndone() throws {
        let u = try oldPackage()
        let doc = Document()
        doc.autosaveDelay = .seconds(600)
        doc.open(try Project.load(from: u), at: u)
        let before = try XCTUnwrap(doc.project)

        doc.convertToCurrentProcess()
        XCTAssertEqual(doc.project?.develop.process, current)
        var expected = before
        expected.develop.process = current
        XCTAssertEqual(doc.project, expected)
        XCTAssertTrue(doc.saveNow())
        XCTAssertEqual(try manifest(u)["process"] as? Int, current)

        doc.undo()
        XCTAssertEqual(doc.project, before)
        XCTAssertTrue(doc.saveNow())
        XCTAssertNil(try manifest(u)["process"])
        doc.redo()
        XCTAssertEqual(doc.project?.develop.process, current)

        // Schon neu: kein zusätzlicher Schritt.
        let fresh = Document()
        fresh.autosaveDelay = .seconds(600)
        fresh.create(try project(), at: dir.appendingPathComponent("frisch.landscape"), draft: true)
        fresh.convertToCurrentProcess()
        XCTAssertFalse(fresh.canUndo)
    }

    /// Varianten aus 0.5.7 (Rechenart 2) bleiben, wie sie sind, und lassen sich wie die alten umstellen.
    func testSecondProcessStaysAndCanBeConverted() throws {
        var p = try project()
        p.develop.process = 2
        XCTAssertTrue(p.usesOlderProcess)
        XCTAssertFalse(p.develop.isLegacy)
        XCTAssertEqual(p.develop.applying(preset: .standard).process, 2)
        XCTAssertEqual(p.quickEditProcess, current)
        p.adjustments = [Adjustment(kind: .local)]
        XCTAssertEqual(p.quickEditProcess, 2)
        let u = dir.appendingPathComponent("zwei.landscape")
        try p.save(to: u)
        XCTAssertEqual(try manifest(u)["process"] as? Int, 2)
        let doc = Document()
        doc.autosaveDelay = .seconds(600)
        doc.open(try Project.load(from: u), at: u)
        XCTAssertEqual(doc.project?.develop.process, 2)
        doc.convertToCurrentProcess()
        XCTAssertEqual(doc.project?.develop.process, current)
        doc.undo()
        XCTAssertEqual(doc.project?.develop.process, 2)
    }

    /// Aus 0.5.8 ändert Umstellen nur Himmelsmasken: Der Hinweis erscheint nur, wo es welche gibt.
    func testNoticeForThirdProcessOnlyWithSky() throws {
        var p = try project()
        XCTAssertFalse(p.gainsFromCurrentProcess)
        p.develop.process = 2
        XCTAssertTrue(p.gainsFromCurrentProcess)
        XCTAssertFalse(p.onlySkyIsOlder)
        p.develop.process = 3
        XCTAssertTrue(p.usesOlderProcess && p.onlySkyIsOlder)
        p.layers = Array(p.layers.prefix(1))
        p.adjustments = [Adjustment(kind: .local)]
        XCTAssertFalse(p.gainsFromCurrentProcess)
        p.adjustments[0].mask.skyEnabled = true
        XCTAssertTrue(p.gainsFromCurrentProcess)
        p.adjustments = []
        p.frames[0].adjustments = [Adjustment(kind: .local)]
        p.frames[0].adjustments[0].mask.skyEnabled = true
        XCTAssertTrue(p.gainsFromCurrentProcess)
    }

    func testQuickEditKeepsOldVariantWithOwnLayers() throws {
        var p = try project()
        XCTAssertEqual(p.quickEditProcess, current)
        p.develop.process = nil
        XCTAssertEqual(p.quickEditProcess, current)

        // Nur Ebenen der Automatik (die Tier-Ebene ist eine Gruppe mit Inhalt).
        var sky = Adjustment(kind: .local)
        sky.name = AutoDevelopEngine.skyLayerName
        var group = Adjustment(kind: .group)
        group.name = AutoDevelopEngine.wildlifeLayerName
        var child = Adjustment(kind: .local)
        child.parent = group.id
        p.adjustments = [sky, child, group]
        XCTAssertEqual(p.quickEditProcess, current)

        // Eigene Ebene über dem Composite oder auf der Aufnahme.
        var own = p
        own.adjustments.append(Adjustment(kind: .local))
        XCTAssertNil(own.quickEditProcess)
        own = p
        own.frames[0].adjustments = [Adjustment(kind: .local)]
        XCTAssertNil(own.quickEditProcess)
    }
}
