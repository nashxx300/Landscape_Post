import Metal
import XCTest
@testable import LandscapeCore

/// Schutz für die Abstimmung der mitgelieferten Looks, Vorgaben und der Automatik auf Rechenart 2 (echter Shader):
/// Weiß wird nicht grau, keine Farbe läuft auf 0, Mittelgrau bleibt Mittelton.
final class LookTuningTests: XCTestCase {
    private typealias C = SIMD3<Float>
    private let ctx = MetalContext.shared, dev = Developer()
    private let side = 96
    /// Felder nebeneinander: Weiß, Mittelgrau, Himmel, Laub, Gelb, Rot, Wasser, Schatten.
    private let patches: [C] = [C(1, 1, 1), C(0.18, 0.18, 0.18), C(0.25, 0.4, 0.7), C(0.08, 0.2, 0.04),
                                C(0.8, 0.55, 0.03), C(0.5, 0.04, 0.03), C(0.1, 0.22, 0.3), C(0.02, 0.02, 0.025)]

    private func scene() -> MTLTexture {
        let w = patches.count * side, t = ctx.makeTexture(w, side, .rgba16Float, storage: .shared)
        var b = [SIMD4<Float16>]()
        for _ in 0..<side {
            for x in 0..<w { let c = patches[x / side]; b.append(SIMD4(Float16(c.x), Float16(c.y), Float16(c.z), 1)) }
        }
        t.replace(region: MTLRegionMake2D(0, 0, w, side), mipmapLevel: 0, withBytes: b, bytesPerRow: w * 8)
        return t
    }

    /// Mitte jedes Feldes.
    private func centres(_ t: MTLTexture) -> [C] {
        let s = ctx.makeTexture(t.width, t.height, .rgba16Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        let blit = cb.makeBlitCommandEncoder()!
        blit.copy(from: t, to: s)
        blit.endEncoding()
        cb.commit(); cb.waitUntilCompleted()
        return patches.indices.map { i in
            var p = SIMD4<Float16>()
            s.getBytes(&p, bytesPerRow: 8, from: MTLRegionMake2D(i * side + side / 2, side / 2, 1, 1), mipmapLevel: 0)
            return C(Float(p.x), Float(p.y), Float(p.z))
        }
    }

    private func lum(_ c: C) -> Float { (c * C(0.2126, 0.7152, 0.0722)).sum() }
    private func srgb(_ v: Float) -> Float {
        255 * (v <= 0.0031308 ? 12.92 * max(v, 0) : 1.055 * pow(min(v, 1), 1 / 2.4) - 0.055)
    }

    /// `white` = Mindestwert für Weiß (8 Bit). Ebenen, die absichtlich abdunkeln, dürfen etwas darunter bleiben;
    /// nil = dunkelt stark ab, Weiß und Mittelgrau werden nicht geprüft.
    private func check(_ out: [C], _ name: String, white: Float? = 235, file: StaticString = #filePath, line: UInt = #line) {
        if let white {
            XCTAssertGreaterThanOrEqual(srgb(lum(out[0])), white, "\(name): Weiß wird grau", file: file, line: line)
            XCTAssertLessThan(abs(log2(lum(out[1]) / 0.18)), 0.8, "\(name): Mittelgrau", file: file, line: line)
        }
        for (i, c) in out.enumerated() where i > 0 {
            XCTAssertGreaterThan(min(c.x, c.y, c.z), 0, "\(name): Kanal auf 0 in Feld \(i)", file: file, line: line)
        }
    }

    private func develop(_ s: DevelopSettings) -> [C] {
        let src = scene(), out = ctx.makeTexture(src.width, src.height, .rgba16Float)
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(src, scale: 1, reserve: false, process: DevelopSettings.currentProcess, veil: s.dehaze != 0, cb)
        dev.develop(img, s, FrameAdjust(), into: out, cb)
        cb.commit(); cb.waitUntilCompleted()
        return centres(out)
    }

    /// Jede Ebene ohne Maske auf das ganze Bild: strenger als im Look, unabhängig von Himmels- und Motivsuche.
    private func apply(_ layer: Adjustment) throws -> [C] {
        var a = layer
        a.mask = Adjustment.layer(filled: true, name: "").mask
        a.opacity = 1
        let src = scene(), engine = LightEngine(developer: dev)
        engine.setSize(src.width, src.height)
        return centres(try engine.apply(src, [a].stamped(process: DevelopSettings.currentProcess, reserve: false)))
    }

    func testBuiltInLooksKeepWhiteColourAndMidtones() throws {
        for look in Look.builtIns {
            for layer in look.layers {
                // Die Wildlife-Looks dunkeln den Hintergrund absichtlich ab, Low Key stark.
                var white: Float? = 235
                if look.id == "low-key-wildlife", layer.mask.subjectInvert { white = nil }
                if look.id == "natural-wildlife", layer.mask.subjectInvert { white = 220 }
                check(try apply(layer), "\(look.id) / \(layer.name)", white: white)
            }
        }
    }

    func testPresetsKeepWhiteColourAndMidtones() {
        for (name, s) in [("standard", DevelopSettings.standard), ("crispContrast", .crispContrast),
                          ("openShadows", .openShadows), ("milkyWay", .milkyWay)] {
            check(develop(s), name)
        }
    }

    func testAutomaticKeepsWhiteColourAndMidtones() throws {
        func analysis(_ scene: SceneKind, p05: Double, p50: Double, p99: Double, haze: Double) -> ImageAnalysis {
            ImageAnalysis(url: URL(fileURLWithPath: "/x.nef"), p01: p05 / 2, p05: p05, p50: p50, p95: min(p99, 0.95), p99: p99,
                          clipHigh: p99 >= 1 ? 0.1 : 0, clipLow: 0, satP50: 0.15, satP90: 0.4, hazeIndex: haze,
                          skyContrast: 1.4, neutralRGB: nil, asShotTemperature: nil, asShotTint: nil, scene: scene,
                          iso: 100, exposureTime: 0.01)
        }
        let cases = [analysis(.goldenHour, p05: 0.1, p50: 0.35, p99: 0.7, haze: 0.1),
                     analysis(.overcastFog, p05: 0.4, p50: 0.85, p99: 1, haze: 0.8),
                     analysis(.highContrast, p05: 0.03, p50: 0.25, p99: 1, haze: 0),
                     analysis(.landscape, p05: 0.1, p50: 0.45, p99: 0.85, haze: 0.3)]
        for preset in BulkPreset.builtIns {
            for a in cases {
                let name = "\(preset.name) / \(a.scene.rawValue)"
                check(develop(AutoDevelopEngine.developSettings(for: a, preset: preset)), name)
                if let sky = AutoDevelopEngine.skyLayer(for: a, preset: preset) { check(try apply(sky), name + " Himmel", white: 215) }
            }
        }
    }
}
