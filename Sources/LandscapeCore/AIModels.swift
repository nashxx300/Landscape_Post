import CoreML
import CryptoKit
import Foundation

// KI-Modelle (Konzept 3.7). Depth Anything V2 liegt fest im App-Bündel (`Contents/Resources/Modelle/`,
// scripts/fetch-depth-model.sh), weil die Himmelserkennung es auf jedem Mac braucht. SAM 2.1 wird beim ersten
// Benutzen geladen, übersetzt und unter `Application Support/Landscape Post/Modelle/` abgelegt; ebenso das
// Tiefenmodell, wo es kein Bündel gibt (lp-cli).
// Sicherheit: feste Revision statt `main`, SHA-256 je Datei, nur https zu
// Hugging Face und deren CDN. Ein ausgetauschtes Modell wird so nie übersetzt oder geladen. Das Bau-Skript liest
// Revision und Prüfsummen aus dieser Datei (Zeilenform beibehalten).

public enum AIModel: String, CaseIterable, Sendable {
    /// Depth Anything V2 Small (Apache-2.0), Core-ML-Fassung von Apple, Eingabe 518 × 392.
    case depth = "DepthAnythingV2SmallF16"
    /// SAM 2.1 Small (Apache-2.0), Core-ML-Fassung von Apple: Bildkodierer (1024 × 1024), Prompt-Kodierer,
    /// Maskendekodierer.
    case segment = "SAM2_1Small"

    public var title: String {
        switch self {
        case .depth: tr("Depth Anything V2 Small")
        case .segment: tr("SAM 2.1 Small")
        }
    }

    /// Ungefähre Downloadgröße in MB.
    public var sizeMB: Int {
        switch self {
        case .depth: 48
        case .segment: 90
        }
    }

    public var license: String {
        switch self {
        case .depth: tr("Apache-2.0 · Depth Anything V2 (Yang et al., 2024), Core ML von Apple")
        case .segment: tr("Apache-2.0 · SAM 2 (Ravi et al., Meta FAIR, 2024), Core ML von Apple")
        }
    }

    /// Feste Revision (Commit) des Hugging-Face-Repos – `main` könnte sich ändern.
    var repository: URL {
        switch self {
        case .depth: URL(string: "https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/cfef6f6f2a70783dedc0bfae40cecbc2052285d3/")!
        case .segment: URL(string: "https://huggingface.co/apple/coreml-sam2.1-small/resolve/883f5787eb0be35ce6965907a8bc1f5320a5a02e/")!
        }
    }

    /// SHA-256 je Datei („Teil/Datei“), Stand der Revision oben. Gegengeprüft mit den LFS-Prüfsummen von
    /// Hugging Face (04.11.2026).
    static let checksums: [String: String] = [
        "DepthAnythingV2SmallF16/Manifest.json": "2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7",
        "DepthAnythingV2SmallF16/Data/com.apple.CoreML/model.mlmodel": "44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042",
        "DepthAnythingV2SmallF16/Data/com.apple.CoreML/weights/weight.bin": "fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed",
        "SAM2_1SmallImageEncoderFLOAT16/Manifest.json": "442f9102d1a37c2699fce89b1f5257d35ebd0a7096f1773501cb0aba94fe95b6",
        "SAM2_1SmallImageEncoderFLOAT16/Data/com.apple.CoreML/model.mlmodel": "736602a3130875072f843df123ce3ceff41ec2f917a867da56f7c2264d81a567",
        "SAM2_1SmallImageEncoderFLOAT16/Data/com.apple.CoreML/weights/weight.bin": "6128a58f10cbcb7797bd12a7ec1e05ab4e9f8c80bd14ed05bbc43a9c9935a9c3",
        "SAM2_1SmallPromptEncoderFLOAT16/Manifest.json": "b368a8e831599464347890a79c054df143c163d9928e3e0a2ab6ef7c00a425d4",
        "SAM2_1SmallPromptEncoderFLOAT16/Data/com.apple.CoreML/model.mlmodel": "3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3",
        "SAM2_1SmallPromptEncoderFLOAT16/Data/com.apple.CoreML/weights/weight.bin": "e29c6c65ef7754f8f6ed26155ca39ea703de3a7f576be5a7d3b8e29545059f31",
        "SAM2_1SmallMaskDecoderFLOAT16/Manifest.json": "d95d732931f590dbf6a08ea1fe58a6659ced8971c5b2a671d79091be1a63b9e1",
        "SAM2_1SmallMaskDecoderFLOAT16/Data/com.apple.CoreML/model.mlmodel": "3536b71674dc706381f42833b55627fd3d1f2c1b68a365b49255284b4f7b55c7",
        "SAM2_1SmallMaskDecoderFLOAT16/Data/com.apple.CoreML/weights/weight.bin": "dbc4910c434fee657ed9f001da7abcb467d2a37ac235099c6aa47628b122ec4e",
    ]

    /// Teile des Modells (je ein .mlpackage).
    public var parts: [String] {
        switch self {
        case .depth: [rawValue]
        case .segment: ["ImageEncoder", "PromptEncoder", "MaskDecoder"].map { "SAM2_1Small\($0)FLOAT16" }
        }
    }

    /// Dateien des .mlpackage.
    var packageFiles: [String] {
        ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"]
    }
}

public final class ModelStore: @unchecked Sendable {
    public static let shared = ModelStore()

    private let lock = NSLock()
    private var loaded: [String: MLModel] = [:]

    /// Anderer Ablageort nur für Tests (setzt `lp-cli` aus `LP_MODEL_DIR`); die App liest keine Umgebungsvariable.
    nonisolated(unsafe) public static var directoryOverride: URL?
    /// Nur für Tests: Prüfsumme einer Datei absichtlich verfälschen, um das Verwerfen zu prüfen.
    nonisolated(unsafe) public static var corruptChecksumForTest = false

    public static var directory: URL {
        if let d = directoryOverride { return d }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/Modelle", isDirectory: true)
    }

    /// Mitgelieferte Modelle im App-Bündel (nur lesen). Für Tests einstellbar.
    nonisolated(unsafe) static var bundledDirectory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Modelle", isDirectory: true)

    private static func url(_ part: String, in dir: URL) -> URL { dir.appendingPathComponent(part + ".mlmodelc", isDirectory: true) }

    private static func exists(_ part: String, in dir: URL?) -> Bool {
        guard let dir else { return false }
        return FileManager.default.fileExists(atPath: url(part, in: dir).appendingPathComponent("coremldata.bin").path)
    }

    /// Fundort eines Teils: `directoryOverride`, dann das Bündel (damit alle Macs dasselbe Modell rechnen), dann
    /// Application Support. Fehlt es überall, der Ablageort für den Download.
    func compiledURL(_ part: String) -> URL {
        if let d = Self.directoryOverride, Self.exists(part, in: d) { return Self.url(part, in: d) }
        if let d = Self.bundledDirectory, Self.exists(part, in: d) { return Self.url(part, in: d) }
        return Self.url(part, in: Self.directory)
    }

    /// Kommt das Modell mit der App? Dann gibt es nichts zu laden oder zu entfernen.
    public func isBundled(_ m: AIModel) -> Bool {
        m.parts.allSatisfy { Self.exists($0, in: Self.bundledDirectory) }
    }

    public func isInstalled(_ m: AIModel) -> Bool {
        m.parts.allSatisfy { FileManager.default.fileExists(atPath: compiledURL($0).appendingPathComponent("coremldata.bin").path) }
    }

    /// Lädt das Modell herunter und übersetzt es. `progress` 0…1 (Download). Mitgelieferte Modelle: nichts zu tun.
    public func install(_ m: AIModel, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if isInstalled(m) { return }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("lp-model-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        let files = m.packageFiles
        let total = Double(files.count * m.parts.count)
        var done = 0.0
        try fm.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        for part in m.parts {
            let pkg = tmp.appendingPathComponent(part + ".mlpackage", isDirectory: true)
            for f in files {
                let dst = pkg.appendingPathComponent(f)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                let src = m.repository.appendingPathComponent(part + ".mlpackage").appendingPathComponent(f)
                let (loc, resp) = try await URLSession.shared.download(from: src, delegate: HFRedirectGuard())
                if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
                    throw LPError.message(tr("Modell \(m.title): Download fehlgeschlagen (HTTP \(h.statusCode))."))
                }
                try fm.moveItem(at: loc, to: dst)
                // Erst wenn alle Dateien stimmen, wird übersetzt; sonst bleibt nichts liegen (tmp wird gelöscht).
                var expected = AIModel.checksums["\(part)/\(f)"]
                if Self.corruptChecksumForTest, f == files.first { expected = String(repeating: "0", count: 64) }
                guard let expected, try Self.sha256(dst) == expected else {
                    throw LPError.message(tr("Modell \(m.title): Prüfsumme stimmt nicht – Download verworfen."))
                }
                done += 1
                progress(done / total)
            }
            let compiled = try await MLModel.compileModel(at: pkg)
            let target = Self.url(part, in: Self.directory)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: compiled, to: target)
        }
    }

    /// SHA-256 einer Datei, in Blöcken gelesen (Gewichte bis ≈ 80 MB).
    static func sha256(_ url: URL) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var h = SHA256()
        while let d = try fh.read(upToCount: 1 << 20), !d.isEmpty { h.update(data: d) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Entfernt ein geladenes Modell (Platz freigeben). Das App-Bündel bleibt unberührt.
    public func remove(_ m: AIModel) throws {
        lock.lock(); loaded = loaded.filter { key, _ in !m.parts.contains { key.hasPrefix($0 + "@") } }; lock.unlock()
        for p in m.parts {
            let u = Self.url(p, in: Self.directory)
            if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.removeItem(at: u) }
        }
    }

    /// Geladenes Modell (bei mehrteiligen der erste Teil) oder nil, wenn es nicht installiert ist.
    public func model(_ m: AIModel) throws -> MLModel? { try model(m, part: 0) }

    /// Geladener Teil eines Modells oder nil, wenn es nicht installiert ist.
    public func model(_ m: AIModel, part i: Int) throws -> MLModel? {
        // SAM 2.1: auf CPU/GPU ausführen (ANE kann beim Laden/Kompilieren hängen oder je Klick neu übersetzen).
        try model(m, part: i, units: m == .segment ? .cpuAndGPU : .all)
    }

    /// Wie oben mit vorgegebenen Recheneinheiten; je Teil und Einheit ein eigenes geladenes Modell.
    public func model(_ m: AIModel, part i: Int = 0, units: MLComputeUnits) throws -> MLModel? {
        lock.lock(); defer { lock.unlock() }
        let part = m.parts[i]
        let key = "\(part)@\(units.rawValue)"
        if let x = loaded[key] { return x }
        guard isInstalled(m) else { return nil }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = units
        let x = try MLModel(contentsOf: compiledURL(part), configuration: cfg)
        loaded[key] = x
        return x
    }
}

/// Weiterleitungen beim Modell-Download nur über https zu Hugging Face (huggingface.co) oder deren CDN (*.hf.co).
/// Die Prüfsumme sichert den Inhalt ohnehin; das hier verhindert, dass die App überhaupt anderswo anfragt.
final class HFRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host == "hf.co" || host.hasSuffix(".hf.co")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        Self.allowed(request.url) ? request : nil
    }
}
