import XCTest
@testable import LandscapeCore

/// Schlüssel der Zwischenspeicher müssen sich bei jeder Änderung ändern, egal an welcher Stelle sie steht.
final class CacheKeyTests: XCTestCase {
    private func key(_ fill: (inout Hasher) -> Void) -> Int {
        var h = Hasher()
        fill(&h)
        return h.finalize()
    }

    func testEveryByteCounts() {
        let plain = Data(repeating: 65, count: 400)
        let base = key { $0.combine(allBytes: plain) }
        for i in plain.indices {
            var changed = plain
            changed[i] = 66
            XCTAssertNotEqual(key { $0.combine(allBytes: changed) }, base, "Byte \(i)")
        }
        XCTAssertNotEqual(key { $0.combine(allBytes: nil) }, key { $0.combine(allBytes: Data()) })
    }

    /// Gleich lange Werte weit hinten im JSON: Darauf fiel der frühere Schlüssel unter macOS 26 herein.
    func testChangedSettingGivesNewKey() {
        var a = Adjustment(kind: .local)
        a.local.contrast = 20
        var b = a
        b.local.contrast = 30
        XCTAssertNotEqual(key { $0.combine(settings: a) }, key { $0.combine(settings: b) })
        XCTAssertEqual(key { $0.combine(settings: a) }, key { $0.combine(settings: a) })
    }
}
