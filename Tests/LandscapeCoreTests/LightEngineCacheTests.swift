import Metal
import XCTest
@testable import LandscapeCore

/// Zwischenspeicher der Licht-Engine hängt an der Identität der Basis-Textur, nicht an ihrer Adresse.
final class LightEngineCacheTests: XCTestCase {
    private func texture(_ ctx: MetalContext, value: Float) -> MTLTexture {
        let t = ctx.makeTexture(32, 32, .rgba16Float, storage: .shared)
        let px = [Float16](repeating: Float16(value), count: 32 * 32 * 4)
        t.replace(region: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0, withBytes: px, bytesPerRow: 32 * 8)
        return t
    }

    func testSkyCacheHitsSameBaseAndMissesOtherBase() throws {
        let ctx = MetalContext.shared
        let engine = LightEngine(context: ctx)
        let a = texture(ctx, value: 0.2)
        let b = texture(ctx, value: 0.8)

        engine.skyBase = a
        let first = engine.skyTexture(a)
        XCTAssertTrue(engine.skyTexture(a) === first, "gleiche Basis muss den Zwischenspeicher treffen")

        engine.skyBase = b
        let second = engine.skyTexture(b)
        XCTAssertFalse(second === first, "andere Basis darf nicht das alte Ergebnis liefern")
    }

    func testSkyCacheKeepsBaseAlive() throws {
        let ctx = MetalContext.shared
        let engine = LightEngine(context: ctx)
        weak var weakBase: MTLTexture?
        var first: MTLTexture?
        autoreleasepool {
            let a = texture(ctx, value: 0.2)
            weakBase = a
            engine.skyBase = a
            first = engine.skyTexture(a)
        }
        engine.skyBase = nil
        XCTAssertNotNil(first)
        // Der Zwischenspeicher hält die Basis fest, die Adresse kann also nicht neu vergeben werden.
        XCTAssertNotNil(weakBase, "Cache muss die Basis-Textur stark halten")
    }
}
