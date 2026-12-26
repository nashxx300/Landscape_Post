import XCTest
import PhotoSortCore
@testable import LandscapeCore
@testable import LandscapeEditor

/// Zeichen in der Stationsleiste.
final class StationProgressTests: XCTestCase {
    private func project(_ count: Int) throws -> Project {
        let frames = try (0..<count).map { i in
            let d: [String: Any] = ["url": "file:///tmp/\(i).nef", "width": 60, "height": 40, "orientation": 1, "isVideo": false]
            let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
            return Frame(info: info, role: i == 0 ? .base : .focus)
        }
        var p = Project(name: "A", frames: frames)
        if count == 1 { p.workflow = .single; p.ensureSingleLayer() }
        return p
    }

    func testFreshSeries() throws {
        let p = try project(3)
        XCTAssertEqual(StationProgress.of(.develop, in: p), .open)
        XCTAssertEqual(StationProgress.of(.combine, in: p), .attention)
        XCTAssertEqual(StationProgress.of(.light, in: p), .open)
        XCTAssertEqual(StationProgress.of(.export, in: p), .open)
    }

    func testEdited() throws {
        var p = try project(3)
        p.develop.exposure = 1
        p.layers = [Layer(frameID: p.frames[0].id)]
        p.adjustments = [Adjustment(kind: .local)]
        XCTAssertEqual(StationProgress.of(.develop, in: p), .done)
        XCTAssertEqual(StationProgress.of(.combine, in: p), .done)
        XCTAssertEqual(StationProgress.of(.light, in: p), .done)
    }

    func testExportStaysDoneOnlyWhileUnchanged() throws {
        var p = try project(1)
        let exported = p
        XCTAssertEqual(StationProgress.of(.export, in: p, exported: exported), .done)
        p.develop.exposure = 1
        XCTAssertEqual(StationProgress.of(.export, in: p, exported: exported), .open)
    }

    func testSingleImageCountsCropAsDeveloped() throws {
        var p = try project(1)
        XCTAssertEqual(StationProgress.of(.develop, in: p), .open)
        p.crop = CropRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(StationProgress.of(.develop, in: p), .done)
    }
}
