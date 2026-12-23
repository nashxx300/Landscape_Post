import PhotoSortCore
import XCTest
@testable import PhotoSortUI

final class CachedStubsTests: XCTestCase {
    func testKnownPhotosGetDateAndStarsImmediately() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString).plist")
        let cache = PhotoMetadataCache(url: file)
        // Der Cache schreibt verzögert; erst schreiben, dann aufräumen.
        defer { cache.saveNow(); try? FileManager.default.removeItem(at: file) }
        let known = URL(filePath: "/fotos/a.nef"), new = URL(filePath: "/fotos/b.nef")
        var info = Library.placeholder(for: known)
        info.date = Date(timeIntervalSince1970: 1_000)
        cache.store([info], ratings: [known: Rating(stars: 4, label: "Rot")])

        let r = BrowserModel.fillingFromCache([known, new].map(Library.placeholder(for:)), cache: cache)
        XCTAssertEqual(r.photos.map(\.url), [known, new])
        XCTAssertEqual(r.photos[0].date, info.date)
        XCTAssertNil(r.photos[1].date)
        XCTAssertEqual(r.ratings, [known: Rating(stars: 4, label: "Rot")])
    }
}
