import XCTest
@testable import PhotoSortCore

/// „Bearbeiten mit“: Erkennen der Exporte und Stapel; nur erfundene Pfade.
final class EditVariantsTests: XCTestCase {
    private func url(_ p: String) -> URL { URL(filePath: p) }
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func store() -> EditVariantStore {
        var s = EditVariantStore()
        let o = url("/S/Capture/IMG_1234.CR3")
        s.begin(o, editor: .rawDeveloper, folders: EditVariantStore.watchFolders(for: o, output: url("/S/Output")), at: t0)
        return s
    }

    func testNameRules() {
        let o = url("/x/IMG_1234.CR3")
        XCTAssertTrue(EditVariantStore.isNamedAfter(url("/y/IMG_1234.jpg"), original: o))
        XCTAssertTrue(EditVariantStore.isNamedAfter(url("/y/IMG_1234_DxO.jpg"), original: o))
        XCTAssertTrue(EditVariantStore.isNamedAfter(url("/y/img_1234-Bearbeitet.tif"), original: o))
        XCTAssertFalse(EditVariantStore.isNamedAfter(url("/y/IMG_12345.jpg"), original: o))
        XCTAssertFalse(EditVariantStore.isNamedAfter(url("/y/IMG_1234a.jpg"), original: o))
    }

    func testMatchNeedsFolderTimeAndImageType() {
        let s = store()
        let later = t0.addingTimeInterval(60)
        XCTAssertNotNil(s.match(.init(url: url("/S/Output/IMG_1234_DxO.jpg"), modified: later)))
        XCTAssertNotNil(s.match(.init(url: url("/S/Capture/DxO/IMG_1234_DxO.dng"), modified: later)))
        XCTAssertNil(s.match(.init(url: url("/S/Output/IMG_1234_DxO.jpg"), modified: t0.addingTimeInterval(-3600))), "alte Datei")
        XCTAssertNil(s.match(.init(url: url("/S/Anderswo/IMG_1234.jpg"), modified: later)), "fremder Ordner")
        XCTAssertNil(s.match(.init(url: url("/S/Capture/IMG_1234.CR3.dop"), modified: later)), "Begleitdatei")
        XCTAssertNil(s.match(.init(url: url("/S/Capture/IMG_1234.CR3"), modified: later)), "Original selbst")
    }

    func testAdoptOnceAndLatestEditorWins() {
        var s = store()
        let o = url("/S/Capture/IMG_1234.CR3")
        s.begin(o, editor: .imageEditor, folders: [url("/S/Output")], at: t0.addingTimeInterval(10))
        let f = EditVariantStore.FoundFile(url: url("/S/Output/IMG_1234.jpg"), modified: t0.addingTimeInterval(60))
        let got = s.adopt([f], at: t0.addingTimeInterval(61))
        XCTAssertEqual(got.map(\.link.editor), [.imageEditor])
        XCTAssertTrue(s.adopt([f], at: t0.addingTimeInterval(62)).isEmpty)
        XCTAssertEqual(s.original(of: f.url), o)
        XCTAssertEqual(s.variantsByOriginal[o], [f.url])
    }

    func testExpireRemapPrune() {
        var s = store()
        _ = s.adopt([.init(url: url("/S/Output/IMG_1234_DxO.jpg"), modified: t0.addingTimeInterval(5))], at: t0)
        s.remap(from: url("/S/Capture/IMG_1234.CR3"), to: url("/S/Capture/Rom_1.CR3"))
        XCTAssertEqual(s.original(of: url("/S/Output/IMG_1234_DxO.jpg")), url("/S/Capture/Rom_1.CR3"))
        XCTAssertEqual(s.pending.first?.original, "/S/Capture/Rom_1.CR3")
        s.expire(now: t0.addingTimeInterval(EditVariantStore.pendingLifetime + 1))
        XCTAssertFalse(s.hasPending)
        XCTAssertEqual(s.prune { $0 != "/S/Capture/Rom_1.CR3" }, 1)
        XCTAssertTrue(s.links.isEmpty)
    }

    func testOutputFolderPrefersExistingSessionOutput() {
        let o = url("/S/Capture/2026/IMG.CR3")
        XCTAssertEqual(EditVariantStore.outputFolder(for: o, exists: { $0.path == "/S/Output" }), url("/S/Output/"))
        XCTAssertEqual(EditVariantStore.outputFolder(for: o, exists: { _ in false }).path, "/S/Capture/2026/Output")
    }

    func testStacksHideVariantsUntilExpanded() {
        let a = url("/a.CR3"), b = url("/b.CR3"), av = url("/Output/a_DxO.jpg"), lone = url("/Output/c.jpg")
        let map = [av: a, lone: url("/fehlt.CR3")]
        let closed = VariantStacks.arrange([av, a, b, lone], originalOf: map, expanded: [])
        XCTAssertEqual(closed.order, [a, b, lone])
        XCTAssertEqual(closed.counts, [a: 2])
        XCTAssertEqual(VariantStacks.arrange([av, a, b], originalOf: map, expanded: [a]).order, [a, av, b])
        XCTAssertEqual(VariantStacks.arrange([a, b], originalOf: [:], expanded: []).order, [a, b])
    }

    func testEditorAppNames() {
        XCTAssertTrue(ExternalEditor.rawDeveloper.matchesAppName("DXOPhotoLab10.app"))
        XCTAssertTrue(ExternalEditor.rawDeveloper.matchesAppName("DxO PhotoLab 8.app"))
        XCTAssertTrue(ExternalEditor.imageEditor.matchesAppName("Luminar Neo.app"))
        XCTAssertFalse(ExternalEditor.imageEditor.matchesAppName("Luminar AI.app"))
    }
}
