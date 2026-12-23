import XCTest
@testable import PhotoSortUI

/// Wahl der Landscape-Post-App; nur erfundene Pfade.
final class LandscapePostLauncherTests: XCTestCase {
    func testAppNamesWithAndWithoutVersion() {
        XCTAssertTrue(LandscapePostLauncher.isAppName("Landscape Post.app"))
        XCTAssertTrue(LandscapePostLauncher.isAppName("Landscape Post 0.6.app"))
        XCTAssertFalse(LandscapePostLauncher.isAppName("Landscape Post Notizen.txt"))
        XCTAssertFalse(LandscapePostLauncher.isAppName("Photo_sort.app"))
    }

    func testNewestBuildWins() {
        let old = URL(filePath: "/Applications/Landscape Post 0.6.app")
        let build = URL(filePath: "/x/build/Landscape Post.app")
        let apps = [(old, Date(timeIntervalSince1970: 100)), (build, Date(timeIntervalSince1970: 200)),
                    (old, Date(timeIntervalSince1970: 100))]
        XCTAssertEqual(LandscapePostLauncher.newest(apps), build)
        XCTAssertNil(LandscapePostLauncher.newest([]))
    }
}
