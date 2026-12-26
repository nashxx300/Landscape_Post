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

    // ------------------------------------------------------------ Mitgeliefertes Modell (ohne Netz)

    /// Zwei leere Ordner als Bündel und Download-Ablage; danach wird alles zurückgestellt.
    private func withDirectories(_ body: (_ bundle: URL, _ store: URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lp-modelle-\(UUID().uuidString)")
        let bundle = root.appendingPathComponent("bundle"), store = root.appendingPathComponent("store")
        let oldOverride = ModelStore.directoryOverride, oldBundled = ModelStore.bundledDirectory
        ModelStore.directoryOverride = store
        ModelStore.bundledDirectory = bundle
        defer {
            ModelStore.directoryOverride = oldOverride
            ModelStore.bundledDirectory = oldBundled
            try? FileManager.default.removeItem(at: root)
        }
        try await body(bundle, store)
    }

    /// Attrappe eines übersetzten Modells (nur die Datei, an der `ModelStore` es erkennt).
    @discardableResult
    private func fakeModel(in dir: URL) throws -> URL {
        let m = dir.appendingPathComponent(AIModel.depth.rawValue + ".mlmodelc")
        try FileManager.default.createDirectory(at: m, withIntermediateDirectories: true)
        let f = m.appendingPathComponent("coremldata.bin")
        try Data("x".utf8).write(to: f)
        return f
    }

    private func location() -> String { ModelStore.shared.compiledURL(AIModel.depth.rawValue).standardizedFileURL.path }

    func testBundledModelIsFound() async throws {
        try await withDirectories { bundle, _ in
            try fakeModel(in: bundle)
            XCTAssertTrue(ModelStore.shared.isBundled(.depth))
            XCTAssertTrue(ModelStore.shared.isInstalled(.depth))
            XCTAssertTrue(location().hasPrefix(bundle.standardizedFileURL.path))
            XCTAssertFalse(ModelStore.shared.isBundled(.segment))
            XCTAssertFalse(ModelStore.shared.isInstalled(.segment))
        }
    }

    func testRemoveKeepsBundledModel() async throws {
        try await withDirectories { bundle, store in
            let shipped = try fakeModel(in: bundle)
            let downloaded = try fakeModel(in: store)
            try ModelStore.shared.remove(.depth)
            XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: shipped.path))
            XCTAssertTrue(ModelStore.shared.isInstalled(.depth))
            try ModelStore.shared.remove(.depth)
            XCTAssertTrue(FileManager.default.fileExists(atPath: shipped.path))
        }
    }

    func testInstallDoesNothingForBundledModel() async throws {
        try await withDirectories { bundle, store in
            try fakeModel(in: bundle)
            try await ModelStore.shared.install(.depth) { _ in XCTFail("Download gestartet") }
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.path))
        }
    }

    func testDirectoryOverrideBeatsBundle() async throws {
        try await withDirectories { bundle, store in
            try fakeModel(in: bundle)
            try fakeModel(in: store)
            XCTAssertTrue(location().hasPrefix(store.standardizedFileURL.path))
        }
    }

    func testMissingModel() async throws {
        try await withDirectories { _, _ in
            XCTAssertFalse(ModelStore.shared.isBundled(.depth))
            XCTAssertFalse(ModelStore.shared.isInstalled(.depth))
            XCTAssertNil(try ModelStore().model(.depth))
            XCTAssertNil(try ModelStore().model(.depth, part: 0, units: .cpuOnly))
        }
    }

    /// Mit dem echten Modell aus `build/modelle/` (sonst übersprungen): je Recheneinheit ein eigenes geladenes Modell.
    func testModelPerComputeUnits() async throws {
        let real = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("build/modelle")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: real.appendingPathComponent(AIModel.depth.rawValue + ".mlmodelc/coremldata.bin").path),
                          "build/modelle fehlt (scripts/fetch-depth-model.sh)")
        try await withDirectories { _, _ in
            ModelStore.bundledDirectory = real
            let s = ModelStore()
            let all = try XCTUnwrap(s.model(.depth))
            let cpu = try XCTUnwrap(s.model(.depth, part: 0, units: .cpuOnly))
            XCTAssertEqual(all.configuration.computeUnits, .all)
            XCTAssertEqual(cpu.configuration.computeUnits, .cpuOnly)
            XCTAssertTrue(try s.model(.depth, part: 0) === all)
            XCTAssertTrue(try s.model(.depth, part: 0, units: .cpuOnly) === cpu)
        }
    }
}
