import XCTest
@testable import LandscapeCore

/// Sicherheit der KI-Modelle: Prüfsummen vollständig, Weiterleitungen nur zu Hugging Face.
final class AIModelsTests: XCTestCase {
    func testChecksumForEveryFileOfEveryPart() {
        for m in AIModel.allCases {
            for part in m.parts {
                for f in m.packageFiles {
                    XCTAssertNotNil(AIModel.checksums["\(part)/\(f)"], "Prüfsumme fehlt: \(part)/\(f)")
                }
            }
        }
    }

    func testNoOrphanChecksums() {
        let expected = Set(AIModel.allCases.flatMap { m in m.parts.flatMap { p in m.packageFiles.map { "\(p)/\($0)" } } })
        XCTAssertEqual(Set(AIModel.checksums.keys), expected)
    }

    func testChecksumsAre64LowercaseHex() {
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        for (k, v) in AIModel.checksums {
            XCTAssertEqual(v.count, 64, k)
            XCTAssertTrue(v.unicodeScalars.allSatisfy(hex.contains), "kein Kleinbuchstaben-Hex: \(k)")
            XCTAssertNotEqual(v, String(repeating: "0", count: 64), k)
        }
        XCTAssertEqual(Set(AIModel.checksums.values).count, AIModel.checksums.count, "doppelte Prüfsumme verdächtig")
    }

    func testRepositoriesArePinnedHTTPSToHuggingFace() {
        for m in AIModel.allCases {
            let u = m.repository
            XCTAssertEqual(u.scheme, "https")
            XCTAssertEqual(u.host, "huggingface.co")
            XCTAssertFalse(u.pathComponents.contains("main"), "feste Revision statt main")
            let rev = u.pathComponents.last { $0 != "/" } ?? ""
            XCTAssertEqual(rev.count, 40, "Commit-Hash erwartet")
            XCTAssertTrue(HFRedirectGuard.allowed(u))
        }
    }

    func testRedirectGuardAllowsHuggingFace() {
        XCTAssertTrue(HFRedirectGuard.allowed(URL(string: "https://huggingface.co/apple/x/resolve/abc/file")))
        XCTAssertTrue(HFRedirectGuard.allowed(URL(string: "https://us.aws.cdn.hf.co/repos/xx")))
        XCTAssertTrue(HFRedirectGuard.allowed(URL(string: "https://cdn-lfs.huggingface.co/x")))
        XCTAssertTrue(HFRedirectGuard.allowed(URL(string: "https://HuggingFace.co/x")))
        XCTAssertTrue(HFRedirectGuard.allowed(URL(string: "https://hf.co/x")))
    }

    func testRedirectGuardRejectsPlainHTTP() {
        XCTAssertFalse(HFRedirectGuard.allowed(URL(string: "http://huggingface.co/x")))
        XCTAssertFalse(HFRedirectGuard.allowed(URL(string: "http://us.aws.cdn.hf.co/x")))
        XCTAssertFalse(HFRedirectGuard.allowed(URL(string: "ftp://huggingface.co/x")))
        XCTAssertFalse(HFRedirectGuard.allowed(URL(string: "file:///etc/passwd")))
    }

    func testRedirectGuardRejectsOtherAndLookalikeHosts() {
        for s in ["https://example.com/x", "https://huggingface.co.evil.com/x", "https://evilhuggingface.co/x",
                  "https://nothf.co/x", "https://hf.co.evil.com/x", "https://huggingface.com/x",
                  "https://evil.com/huggingface.co", "https://huggingface.co@evil.com/x", "https://github.com/x"] {
            XCTAssertFalse(HFRedirectGuard.allowed(URL(string: s)), s)
        }
        XCTAssertFalse(HFRedirectGuard.allowed(nil))
        XCTAssertFalse(HFRedirectGuard.allowed(URL(string: "huggingface.co/x")), "ohne Schema")
    }

    func testModelPartsAndMetadata() {
        XCTAssertEqual(AIModel.depth.parts, ["DepthAnythingV2SmallF16"])
        XCTAssertEqual(AIModel.segment.parts.count, 3)
        XCTAssertEqual(Set(AIModel.allCases.flatMap(\.parts)).count, 4)
        for m in AIModel.allCases {
            XCTAssertFalse(m.title.isEmpty)
            XCTAssertTrue(m.license.contains("Apache-2.0"))
            XCTAssertGreaterThan(m.sizeMB, 0)
        }
    }

    func testSHA256OfKnownFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lp-sha-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try ModelStore.sha256(url), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testNotInstalledInEmptyDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lp-modelle-\(UUID().uuidString)")
        let old = ModelStore.directoryOverride
        ModelStore.directoryOverride = dir
        defer { ModelStore.directoryOverride = old }
        for m in AIModel.allCases { XCTAssertFalse(ModelStore.shared.isInstalled(m)) }
        XCTAssertNil(try ModelStore.shared.model(.depth))
    }
}
