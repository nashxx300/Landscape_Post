import Metal
import XCTest
import simd
@testable import LandscapeCore

/// Himmelsmaske der Rechenart 4: ohne Tiefenmodell, Netzgrößen, Regeln zur Tiefe (ohne Metal) und, falls vorhanden,
/// mit dem echten Modell.
final class SkyDepthTests: XCTestCase {
    private typealias Paint = (_ u: Float, _ v: Float) -> SIMD3<Float>

    // ------------------------------------------------------------ Hilfen

    /// Führt `body` nur mit den Modellen aus `dir` aus (nil = gar keine) und stellt danach alles zurück.
    private func withModels(_ dir: URL?, _ body: () throws -> Void) throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("lp-ohne-modell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let oldOverride = ModelStore.directoryOverride, oldBundled = ModelStore.bundledDirectory
        // `remove` leert auch den Zwischenspeicher geladener Modelle; es löscht nur im (leeren) Testordner.
        func forget() throws {
            ModelStore.directoryOverride = empty
            ModelStore.bundledDirectory = empty
            try ModelStore.shared.remove(.depth)
        }
        defer {
            try? forget()
            ModelStore.directoryOverride = oldOverride
            ModelStore.bundledDirectory = oldBundled
            try? FileManager.default.removeItem(at: empty)
        }
        try forget()
        if let dir { ModelStore.directoryOverride = dir }
        try body()
    }

    private func image(_ w: Int, _ h: Int, _ paint: Paint) -> MTLTexture {
        var px = [Float16](repeating: 1, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = paint((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h))
                for k in 0..<3 { px[(y * w + x) * 4 + k] = Float16(pow(min(max(c[k], 0), 1), 2.2)) }
            }
        }
        let t = MetalContext.shared.makeTexture(w, h, .rgba16Float, storage: .shared)
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 8)
        return t
    }

    private func values(_ t: MTLTexture) -> [Float] {
        MetalContext.shared.readSmallPublic(t, maxSide: max(t.width, t.height)).map(\.x)
    }

    /// Verlaufshimmel über dunklem Hügel.
    private func hill(_ u: Float, _ v: Float) -> SIMD3<Float> {
        if v > 0.66 - 0.08 * sin(u * 3.1) { return SIMD3(0.09, 0.08, 0.06) * (1 + 0.25 * sin(u * 90) * sin(v * 70)) }
        let a: SIMD3<Float> = [0.25, 0.42, 0.72], b: SIMD3<Float> = [0.78, 0.84, 0.92]
        return a + (b - a) * min(v / 0.65, 1)
    }

    /// Kleines Arbeitsbild: oben blauer Himmel, unten dunkler Boden.
    private let w = 40, h = 30
    private var upper: [Bool] { (0..<(w * h)).map { $0 / w < h / 2 } }
    private func plane() -> SkyPlane {
        SkyPlane(w: w, h: h, rgb: upper.map { $0 ? SIMD3(0.45, 0.6, 0.85) : SIMD3(0.12, 0.1, 0.08) })
    }

    // ------------------------------------------------------------ Ohne Modell

    func testWithoutModelProcess4MatchesProcess3() throws {
        let ctx = MetalContext.shared
        let night: Paint = { u, v in
            if v > 0.7 { return [0.03, 0.03, 0.03] }
            return (Int(u * 900) / 3 * 7919 + Int(v * 600) / 3 * 104_729) % 331 == 0 ? [0.8, 0.8, 0.85] : [0.07, 0.09, 0.16]
        }
        try withModels(nil) {
            XCTAssertFalse(ModelStore.shared.isInstalled(.depth))
            XCTAssertFalse(ModelStore.shared.isBundled(.depth))
            XCTAssertNil(try ModelStore.shared.model(.depth, units: .cpuAndGPU))
            for (name, paint) in [("Hügel", { self.hill($0, $1) }), ("Nacht", night)] {
                let t = image(900, 600, paint)
                let a = values(ctx.autoSkyMask(t, process: 3)), b = values(ctx.autoSkyMask(t, process: 4))
                XCTAssertGreaterThan(a.reduce(0, +), 0, name)
                XCTAssertEqual(a, b, name)
            }
        }
    }

    // ------------------------------------------------------------ Größen

    func testNetworkAndChoiceSizes() {
        XCTAssertFalse(SkyNets.learned.nets.isEmpty)
        for net in SkyNets.learned.nets {
            XCTAssertEqual(net.mean.count, 35)
            XCTAssertEqual(net.scale.count, 35)
            XCTAssertEqual(net.weights.count, SkyNet.weightCount(features: 35))
        }
        XCTAssertEqual(SkyNet.learned.mean.count, 30)
        XCTAssertEqual(SkyNet.learned.scale.count, 30)
        XCTAssertEqual(SkyNet.learned.weights.count, SkyNet.weightCount(features: 30))

        var p = plane()
        let score = upper.map { $0 ? Float(4) : -4 }
        let masks: [(SkyChoice.Source, [Bool])] = [(.old, upper), (.rules, upper), (.path, upper), (.depth, upper)]
        for f in SkyChoice.features(p, score, masks) { XCTAssertEqual(f.count, SkyChoice.learned.count) }
        p.depth = upper.map { $0 ? 0 : 0.5 }
        for f in SkyChoice.features(p, score, masks) { XCTAssertEqual(f.count, SkyChoice.learnedWithDepth.count) }
    }

    func testDepthOnlyAppendsFeatures() {
        var p = plane()
        XCTAssertEqual(SkyFeatures.count(p), 30)
        let flat = SkyFeatures.compute(p, prior: upper)
        p.depth = (0..<(w * h)).map { $0 / w < h / 2 ? 0 : Float($0 % w) / Float(w) }
        XCTAssertEqual(SkyFeatures.count(p), 35)
        let deep = SkyFeatures.compute(p, prior: upper)
        XCTAssertEqual(flat.count, w * h * 30)
        XCTAssertEqual(deep.count, w * h * 35)
        for i in 0..<(w * h) {
            XCTAssertEqual(Array(deep[(i * 35)..<(i * 35 + 30)]), Array(flat[(i * 30)..<(i * 30 + 30)]), "Pixel \(i)")
        }
    }

    // ------------------------------------------------------------ Regeln

    func testIsNight() {
        func grey(_ a: [Float]) -> SkyPlane { SkyPlane(w: 20, h: 10, rgb: a.map { SIMD3(repeating: $0) }) }
        XCTAssertFalse(SkyChoice.isNight(grey([Float](repeating: 0.6, count: 200))))
        XCTAssertTrue(SkyChoice.isNight(grey([Float](repeating: 0.15, count: 200))))
        // Dunkel mit großer heller Fläche (mehr als 5 %): belichtet, keine Nacht.
        XCTAssertFalse(SkyChoice.isNight(grey((0..<200).map { $0 < 30 ? 0.9 : 0.15 })))
    }

    func testIsDepthWrong() {
        let n = w * h, half = upper, all = [Bool](repeating: true, count: n)
        func score(_ s: Float, _ g: Float) -> [Float] { half.map { $0 ? s : g } }
        func wrong(_ depth: [Float], _ score: [Float], _ path: [Bool]) -> Bool {
            var p = plane()
            p.depth = depth
            return SkyChoice.isDepthWrong(p, score, path)
        }
        let noFar = [Float](repeating: 0.5, count: n)
        // Keine Ferne, aber klare Trennung.
        XCTAssertTrue(wrong(noFar, score(6, -6), half))
        XCTAssertFalse(wrong(noFar, score(1, -1), half))
        // Keine Ferne und kein Boden (Milchstraße).
        XCTAssertTrue(wrong(noFar, score(3, 3), all))
        XCTAssertFalse(wrong(noFar, score(0.6, 0.6), all))
        // Mit Ferne: mehr als ein Fünftel des Bilds (240) ist nah im klaren Himmel.
        func near(_ count: Int) -> [Float] { (0..<n).map { $0 < count ? 0.5 : (half[$0] ? 0 : 0.5) } }
        XCTAssertTrue(wrong(near(300), score(6, -6), half))
        XCTAssertFalse(wrong(near(200), score(6, -6), half), "zu wenig nah")
        XCTAssertFalse(wrong(near(300), score(3, -3), half), "Netz nicht sicher genug")
        // „Nichts ist fern“ gilt unter 2 % ferner Fläche (Nebelwald): 18 Pixel sind 1,5 %, 36 sind 3 %.
        func far(_ count: Int) -> [Float] { (0..<n).map { $0 < count ? 0 : 0.5 } }
        XCTAssertTrue(wrong(far(18), score(6, 0), half), "1,5 % fern")
        XCTAssertFalse(wrong(far(36), score(6, 0), half), "3 % fern")
        // Zu wenig Himmel im Weg: nie.
        XCTAssertFalse(wrong(noFar, score(6, -6), (0..<n).map { $0 < n / 10 }))
    }

    func testDepthMasks() {
        var p = plane()
        // Zwei Gruppen über allen festen Grenzen: Nur die Teilung der Tiefe selbst trennt sie.
        p.depth = upper.map { $0 ? 0.05 : 0.6 }
        var masks = SkyChoice.depthMasks(p)
        XCTAssertEqual(masks.count, 4)
        for k in 0..<3 { XCTAssertFalse(masks[k].contains(true), "feste Grenze \(k)") }
        XCTAssertEqual(masks[3], upper)
        p.depth = upper.map { $0 ? 0 : 0.5 }
        for m in SkyChoice.depthMasks(p) { XCTAssertEqual(m, upper) }
        for value: Float in [0, 0.3, 1] {
            p.depth = [Float](repeating: value, count: w * h)
            masks = SkyChoice.depthMasks(p)
            XCTAssertEqual(masks.count, 4)
            for m in masks { XCTAssertEqual(m.count, w * h) }
        }
    }

    func testBrightHoles() {
        func holes(_ spot: Float) -> Float {
            let at = 2 * 10 + 5
            let p = SkyPlane(w: 10, h: 10, rgb: (0..<100).map { SIMD3(repeating: $0 == at ? spot : 0.8) })
            return SkyChoice.brightHoles(p, (0..<100).map { $0 != at })
        }
        XCTAssertEqual(holes(0.8), 0.01, accuracy: 1e-6)
        XCTAssertEqual(holes(0.1), 0, "dunkle Silhouette")
        XCTAssertEqual(SkyChoice.brightHoles(plane(), [Bool](repeating: false, count: w * h)), 0)
    }

    func testCandidates() {
        var p = plane()
        let score = upper.map { $0 ? Float(6) : -6 }
        // Verschieden, damit sich die Plätze unterscheiden lassen.
        let old = (0..<(w * h)).map { $0 / w < 10 }, rules = upper
        let way = SkyPath.Weights.withDepth
        func path(_ k: Int) -> [Bool] {
            SkyChoice.mask(line: SkyPath.line(p, score, way.variants[k]), h, score: score, rules: rules)
        }

        p.depth = upper.map { $0 ? 0 : 0.5 }
        let good = SkyChoice.candidates(p, score, old: old, rules: rules, way)
        XCTAssertEqual(good.map(\.0), [.old, .rules, .path, .path, .path, .depth, .depth, .depth, .depth])
        XCTAssertEqual(good[0].1, old)
        XCTAssertEqual(good[1].1, rules)
        for k in 0..<3 { XCTAssertEqual(good[2 + k].1, path(k)) }
        XCTAssertEqual(good.suffix(4).map(\.1), SkyChoice.depthMasks(p))

        p.depth = [Float](repeating: 0.5, count: w * h)
        let bad = SkyChoice.candidates(p, score, old: old, rules: rules, way)
        XCTAssertEqual(bad.map(\.0), [.old, .rules, .path])
        XCTAssertEqual(bad[0].1, old)
        XCTAssertEqual(bad[1].1, rules)
        XCTAssertEqual(bad[2].1, path(1), "der großzügige Weg")
    }

    // ------------------------------------------------------------ Mit Modell

    /// `build/modelle/` des Projekts (scripts/fetch-depth-model.sh), ersatzweise `LP_MODEL_DIR`.
    private func modelFolder() throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let env = ProcessInfo.processInfo.environment["LP_MODEL_DIR"].map { URL(fileURLWithPath: $0) }
        let file = AIModel.depth.rawValue + ".mlmodelc/coremldata.bin"
        let found = [env, root.appendingPathComponent("build/modelle")].compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(file).path) }
        guard let found else { throw XCTSkip("Tiefenmodell fehlt (scripts/fetch-depth-model.sh)") }
        return found
    }

    func testWithModelSkyOverHillAtBothSizes() throws {
        try withModels(try modelFolder()) {
            XCTAssertNotNil(try ModelStore.shared.model(.depth, units: .cpuAndGPU))
            let ctx = MetalContext.shared
            func mask(_ w: Int, _ h: Int) -> (w: Int, h: Int, v: [Float]) {
                let m = ctx.autoSkyMask(image(w, h) { self.hill($0, $1) }, process: 4)
                return (m.width, m.height, values(m))
            }
            let a = mask(1400, 934), b = mask(4096, 2731)
            for m in [a, b] {
                // Oberes Viertel Himmel, unteres Fünftel Boden.
                let top = m.v[0..<(m.w * (m.h / 4))], bottom = m.v[(m.w * (m.h * 4 / 5))...]
                XCTAssertGreaterThan(top.reduce(0, +) / Float(top.count), 0.9, "\(m.w) px oben")
                XCTAssertLessThan(bottom.reduce(0, +) / Float(bottom.count), 0.1, "\(m.w) px unten")
            }
            var diff: Float = 0
            for y in 0..<a.h {
                for x in 0..<a.w { diff += abs(a.v[y * a.w + x] - b.v[(y * b.h / a.h) * b.w + x * b.w / a.w]) }
            }
            XCTAssertLessThan(diff / Float(a.v.count), 0.01)
        }
    }
}
