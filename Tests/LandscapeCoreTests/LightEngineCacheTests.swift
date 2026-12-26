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

    /// Beim Bedienen der obersten Ebene bleibt alles darunter gespeichert. Der Schlüssel darf dafür nicht von der
    /// (zufälligen) Reihenfolge im JSON abhängen: Sonst wurde bei etwa jedem zweiten Schritt alles neu gerechnet.
    func testLayersBelowStayCachedWhileEditing() throws {
        let ctx = MetalContext.shared
        let engine = LightEngine(context: ctx)
        let base = texture(ctx, value: 0.4)
        var below = Adjustment(kind: .local)
        below.local.contrast = 20
        below.levels.gamma = 1.2
        var top = Adjustment(kind: .local)
        top.local.exposure = 0.3
        _ = try engine.apply(base, [below, top], editing: top.id)
        let cached = try XCTUnwrap(engine.prefix?.tex)
        for k in 1...60 {
            top.local.exposure = 0.3 + Double(k) * 0.01
            _ = try engine.apply(base, [below, top], editing: top.id)
            XCTAssertTrue(engine.prefix?.tex === cached, "Schritt \(k): Ebenen darunter unverändert, trotzdem neu gerechnet")
        }
        below.local.contrast = 30
        _ = try engine.apply(base, [below, top], editing: top.id)
        XCTAssertFalse(engine.prefix?.tex === cached, "geänderte Ebene darunter muss neu gerechnet werden")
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
