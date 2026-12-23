import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Fenster „Sitzungen & Ordner“: Quellen und ausgeschlossene Ordner, gleich für Fotobuch und Kalender.
@MainActor
final class ProjectSourcesTests: XCTestCase {
    private func dir(_ path: String) -> URL { URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL }
    private func file(_ path: String) -> URL { URL(filePath: path, directoryHint: .notDirectory) }

    func testExcludedStaysMinimalAndInsideSources() {
        var s = ProjectSources(sources: [dir("/V/Jahr"), dir("/V/Jahr")], excluded: [dir("/V/Jahr/A/Output"), dir("/V/Jahr/A"), dir("/X/B")])
        XCTAssertEqual(s.sources.map(\.path), ["/V/Jahr"])
        XCTAssertEqual(s.excluded, ["/V/Jahr/A"])
        XCTAssertTrue(s.isExcluded("/V/Jahr/A/Output"))
        XCTAssertFalse(s.isExcluded("/V/Jahr/AB"))
        s.setExcluded("/V/Jahr/A", false)
        XCTAssertEqual(s.excluded, [])
    }

    func testRemoveDropsSourcesAndExcludesSubfolders() {
        var s = ProjectSources(sources: [dir("/V/Jahr"), dir("/V/Rom")], excluded: [dir("/V/Rom/Test")])
        s.remove([dir("/V/Rom"), dir("/V/Jahr/A")])
        XCTAssertEqual(s.sources.map(\.path), ["/V/Jahr"])
        XCTAssertEqual(s.excluded, ["/V/Jahr/A"], "Rom/Test entfällt mit seiner Quelle")
        s.add([dir("/V/Jahr/A")])
        XCTAssertEqual(s.excluded, [], "ausdrücklich hinzugefügt")
    }

    func testCounts() {
        let counts = ProjectSources.folderCounts(["/V/J/A/1.jpg", "/V/J/A/2.jpg", "/V/J/B/3.jpg"])
        XCTAssertEqual(counts, ["/V": 3, "/V/J": 3, "/V/J/A": 2, "/V/J/B": 1])
        let s = ProjectSources(sources: [dir("/V/J")], excluded: [dir("/V/J/A")])
        XCTAssertEqual(s.includedCount("/V/J", counts: counts), 1)
        XCTAssertEqual(s.excludedBelow("/V/J"), ["/V/J/A"])
        XCTAssertNil(s.includedCount("/V/Z", counts: counts))
    }

    // MARK: Fotobuch

    private var keep: BrowserModel?

    private func makeModel() -> (BrowserModel, PhotobookModel) {
        let b = BrowserModel()
        keep = b
        b.persistCollections = { _ in }
        b.collectionStore = VirtualCollectionStore()
        let m = b.photobook!
        let urls = (1...4).map { file("/tmp/ps-src/Rom/Capture/Tag\($0 % 2)/\($0).jpg") }
        m.scanner = { dirs, _, _, _ in (urls, Dictionary(uniqueKeysWithValues: dirs.map { ($0, urls.count) })) }
        m.analyzer = { urls, _, _, _ in urls.map { PhotoCurationRecord(url: $0, date: .now, camera: "Canon", isRAW: false, userStars: 3,
                                                                       metrics: PhotoAnalysisMetrics(aestheticScore: 0.5)) } }
        return (b, m)
    }

    func testPhotobookLeavesOutExcludedFolders() async throws {
        let (b, m) = makeModel()
        m.startNewProject()
        m.projectName = "Rom"
        m.setSources([dir("/tmp/ps-src/Rom")])
        m.analyze()
        await m.waitForWork()
        XCTAssertEqual(m.pendingTiers?.values.map(\.count).reduce(0, +), 4)

        let folder = try XCTUnwrap(m.excludableFolder(of: file("/tmp/ps-src/Rom/Capture/Tag1/1.jpg")))
        XCTAssertEqual(folder.path, "/tmp/ps-src/Rom/Capture/Tag1", "die Sitzung selbst ist die Quelle")
        m.setExcludedFolders([folder])
        XCTAssertFalse(m.canRedistributeWithoutAnalysis)
        XCTAssertNotNil(m.createDisabledReason, "der alte Vorschlag enthält den Ordner noch")
        m.analyze()
        await m.waitForWork()
        XCTAssertNil(m.createDisabledReason)
        XCTAssertEqual(Set(m.pendingTiers!.values.flatMap { $0 }.map(\.lastPathComponent)), ["2.jpg", "4.jpg"])
        XCTAssertEqual(m.draft.sources.map(\.photoCount), [2])
        XCTAssertEqual(m.folderCounts[folder.path], 2, "auch ausgeschlossene Ordner zeigen ihre Zahl")

        m.commitCollections()
        XCTAssertEqual(b.collectionStore.settings(forGroup: "Rom")?.excludedFolders, [folder.path])
        m.closeProject()
        XCTAssertEqual(m.projectSources.excluded, [])
        m.openProject("Rom")
        await m.waitForWork()
        XCTAssertEqual(m.projectSources.excluded, [folder.path])
        XCTAssertEqual(m.draft.sources.map(\.photoCount), [2])

        // Umbenannter Ordner bleibt ausgeschlossen.
        var store = b.collectionStore
        store.remapFolder(from: folder, to: dir("/tmp/ps-src/Rom/Capture/Montag"))
        XCTAssertEqual(store.settings(forGroup: "Rom")?.excludedFolders, ["/tmp/ps-src/Rom/Capture/Montag"])

        m.removeAllSources()
        XCTAssertEqual(m.projectSources.excluded, [])
    }

    func testOlderSettingsStayReadable() throws {
        let data = try JSONEncoder().encode(CurationGroupSettings(folders: [dir("/V")], options: CurationOptions()))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("excludedFolders"))
        XCTAssertNil(try JSONDecoder().decode(CurationGroupSettings.self, from: data).excludedFolders)
    }
}
