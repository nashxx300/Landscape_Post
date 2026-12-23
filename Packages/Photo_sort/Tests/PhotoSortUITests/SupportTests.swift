import XCTest
@testable import PhotoSortUI

final class SupportTests: XCTestCase {
    func testOnlyPublishedBuildShowsSupport() {
        XCTAssertNil(Support.link(info: nil))
        XCTAssertNil(Support.link(info: [:]))
        XCTAssertNil(Support.link(info: [Support.infoKey: false]))
        XCTAssertEqual(Support.link(info: [Support.infoKey: true])?.absoluteString, "https://ko-fi.com/nashxx300")
    }
}
