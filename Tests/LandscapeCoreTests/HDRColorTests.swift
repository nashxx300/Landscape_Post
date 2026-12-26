import Metal
import XCTest
@testable import LandscapeCore

/// Ab Rechenart 3 verändert das Dekodieren die Farbe über Weiß: HDR nimmt sie aus den dunkleren Aufnahmen.
final class HDRColorTests: XCTestCase {
    private let ctx = MetalContext.shared, dev = Developer()

    /// Reihe mit drei Aufnahmen (+1, 0, −1 EV) eines orangen Himmels; die helle zeigt ihn über Weiß zu gelb.
    private func merged(process: Int) throws -> SIMD4<Float> {
        let frames = try [10, 11, 12].map { ev in
            let d: [String: Any] = ["url": "file:///hdr-\(ev).nef", "width": 64, "height": 64, "orientation": 1,
                                    "isVideo": false, "exposureTime": pow(2, -Double(ev)),
                                    "fNumber": 1, "iso": 100]
            let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
            return Frame(info: info, role: .stack)
        }
        var p = Project(name: "Reihe", frames: frames)
        p.develop.process = process
        var layer = Layer(frameID: frames[0].id)
        var stack = LayerStack(members: frames.map { StackMember(frameID: $0.id) })
        stack.mode = .hdr
        layer.stack = stack

        let engine = CompositeEngine(workSide: nil)
        engine.setSize(64, 64)
        let out = try engine.hdrTexture(layer, layer.stack!.members, p, isBase: true) { f in
            let gain = Float(pow(2, 11 - f.info.exposureValue!))
            var c = SIMD3<Float>(0.9, 0.5, 0.2) * gain
            if c.x > 1 { c.y = 1.4 }
            // Die oberste Zeile ist die Sonne: in jeder Aufnahme der Höchstwert.
            let px = (0..<64 * 64).map { $0 < 64 ? SIMD4<Float>(3.2, 3.2, 3.2, 1) : SIMD4<Float>(c, 1) }
            let t = ctx.makeTexture(64, 64, .rgba32Float, storage: .shared)
            t.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: px, bytesPerRow: 64 * 16)
            let cb = ctx.queue.makeCommandBuffer()!
            let img = dev.prepare(t, scale: 1, reserve: true, process: process, cb)
            cb.commit(); cb.waitUntilCompleted()
            return img
        }
        let small = ctx.readSmall(out, maxSide: 64)
        return small.data[32 * 64 + 32] // Bildmitte (der Rand bleibt beim Ausrichten leer)
    }

    func testColorAboveWhiteComesFromDarkerExposures() throws {
        let new = try merged(process: 3), old = try merged(process: 2)
        XCTAssertEqual(new.y / new.x, 0.5 / 0.9, accuracy: 0.02)
        XCTAssertGreaterThan(old.y / old.x, new.y / new.x + 0.02, "ohne den Zusatz mischt sich die helle Aufnahme ein")
    }
}
