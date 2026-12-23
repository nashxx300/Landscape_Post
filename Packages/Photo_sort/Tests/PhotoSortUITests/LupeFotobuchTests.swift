import XCTest
import PhotoSortCore
@testable import PhotoSortUI

final class AnalysisProgressInfoTests: XCTestCase {
    func testNoRateInTheFirstSecond() {
        let p = AnalysisProgressInfo(done: 5, total: 100, cacheHits: 0, elapsed: 0.5)
        XCTAssertNil(p.photosPerSecond)
        XCTAssertNil(p.remainingSeconds)
        XCTAssertEqual(AnalysisProgressInfo(done: 0, total: 100, cacheHits: 0, elapsed: 10).photosPerSecond, nil)
    }

    func testRateAndRemainingTime() {
        let p = AnalysisProgressInfo(done: 200, total: 1000, cacheHits: 50, elapsed: 20)
        XCTAssertEqual(p.photosPerSecond ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(p.remainingSeconds ?? 0, 80, accuracy: 1e-9)
    }

    func testDurationText() {
        XCTAssertEqual(AnalysisProgressInfo.durationText(0), "0 s")
        XCTAssertEqual(AnalysisProgressInfo.durationText(44.2), "45 s")
        XCTAssertEqual(AnalysisProgressInfo.durationText(82), "1 Min 22 s")
        XCTAssertEqual(AnalysisProgressInfo.durationText(3900), "1 Std 05 Min")
    }

    func testTextContainsAllParts() {
        let t = AnalysisProgressInfo(done: 200, total: 1000, cacheHits: 50, elapsed: 20).text
        XCTAssertTrue(t.contains("Fotos/s"), t)
        XCTAssertTrue(t.contains("noch ca. 1 Min 20 s"), t)
        XCTAssertTrue(t.contains("aus dem Cache"), t)
        let early = AnalysisProgressInfo(done: 1, total: 10, cacheHits: 0, elapsed: 0.2).text
        XCTAssertFalse(early.contains("Fotos/s"))
        XCTAssertFalse(early.contains("Cache"))
    }

    func testFinishedHasNoRemainingText() {
        let t = AnalysisProgressInfo(done: 100, total: 100, cacheHits: 0, elapsed: 10).text
        XCTAssertFalse(t.contains("noch"))
    }
}

final class InspectorSectionStateTests: XCTestCase {
    func testRoundTrip() {
        let all = Set(PhotobookInspectorField.allCases)
        XCTAssertEqual(PhotobookInspectorField.decode(PhotobookInspectorField.encode(all)), all)
        XCTAssertEqual(PhotobookInspectorField.decode(PhotobookInspectorField.encode([])), [])
        XCTAssertEqual(PhotobookInspectorField.decode(PhotobookInspectorField.encode(PhotobookInspectorField.defaultOpen)),
                       PhotobookInspectorField.defaultOpen)
    }

    func testUnknownEntriesAreIgnored() {
        XCTAssertEqual(PhotobookInspectorField.decode("sources,zukunft,,rules"), [.sources, .rules])
    }
}

final class DragPreviewStackTests: XCTestCase {
    private func u(_ n: Int) -> URL { URL(filePath: "/tmp/p/IMG_\(n).jpg") }

    func testSingleDragWithoutSelection() {
        let s = PhotobookDragPreview.stack(dragged: u(1), selection: [], order: (0..<5).map(u))
        XCTAssertEqual(s.urls, [u(1)])
        XCTAssertEqual(s.count, 1)
    }

    func testDraggedOutsideSelectionDragsOnlyItself() {
        let s = PhotobookDragPreview.stack(dragged: u(4), selection: [u(1), u(2)], order: (0..<5).map(u))
        XCTAssertEqual(s.urls, [u(4)])
        XCTAssertEqual(s.count, 1)
    }

    func testMultiSelectionStacksThreeWithCount() {
        let sel = Set((0..<6).map(u))
        let s = PhotobookDragPreview.stack(dragged: u(3), selection: sel, order: (0..<8).map(u))
        XCTAssertEqual(s.urls, [u(3), u(0), u(1)])
        XCTAssertEqual(s.count, 6)
    }
}

@MainActor
final class ProjectLoupeTests: XCTestCase {
    private var keep: BrowserModel?
    private func u(_ n: Int) -> URL { URL(filePath: "/tmp/photosort-test/IMG_\(n).jpg") }

    func testLoupeShowsOnlyProjectPhotosAndRestoresSelectionOrder() {
        let b = BrowserModel()
        keep = b
        let original = [u(100), u(101)]
        b.selection.order = original
        XCTAssertNil(b.projectLoupe)
        XCTAssertEqual(b.effectiveViewMode, b.viewMode)

        let project = [u(3), u(1), u(2)]
        b.openProjectLoupe(at: u(1), in: project)
        XCTAssertEqual(b.effectiveViewMode, .loupe)
        XCTAssertEqual(b.viewMode, .grid, "Der Ansichtsmodus des Sichten-Tabs bleibt unberührt")
        XCTAssertEqual(b.loupePhotos.map(\.url), project)
        XCTAssertEqual(b.selection.order, project)
        XCTAssertEqual(b.selection.focus, u(1))

        b.selection.move(1)   // ← → blättern innerhalb der Projektfolge
        XCTAssertEqual(b.selection.focus, u(2))

        b.closeProjectLoupe()
        XCTAssertNil(b.projectLoupe)
        XCTAssertEqual(b.selection.order, original)
        XCTAssertEqual(b.effectiveViewMode, b.viewMode)
        XCTAssertEqual(b.loupeZoom, 1)
    }

    func testOpenWithPhotoOutsideSequenceDoesNothing() {
        let b = BrowserModel()
        keep = b
        b.openProjectLoupe(at: u(9), in: [u(1)])
        XCTAssertNil(b.projectLoupe)
    }

    func testNeighbourIsClampedAtEnds() {
        let seq = ProjectLoupeSequence(urls: [u(1), u(2), u(3)], savedOrder: [])
        XCTAssertEqual(seq.neighbour(of: u(2), step: 1), u(3))
        XCTAssertEqual(seq.neighbour(of: u(3), step: 1), u(3))
        XCTAssertEqual(seq.neighbour(of: u(1), step: -1), u(1))
        XCTAssertNil(seq.neighbour(of: u(7), step: 1))
    }

    func testZoomCommandChangesOnEverySend() {
        var c = LoupeZoomCommand()
        let t0 = c.token
        c.send(.zoomIn)
        c.send(.zoomIn)
        XCTAssertEqual(c.token, t0 + 2)
        XCTAssertEqual(c.kind, .zoomIn)
    }
}
