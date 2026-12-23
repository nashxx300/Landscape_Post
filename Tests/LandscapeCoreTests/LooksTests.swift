import Metal
import XCTest
@testable import LandscapeCore

/// Looks: anwenden, tauschen, entfernen, aus Ebenen bilden und ablegen.
final class LooksTests: XCTestCase {
    private func own(_ name: String) -> Adjustment { .layer(filled: true, name: name) }

    func testApplyReplaceRemoveKeepsOwnLayers() {
        var list = [own("A")]
        let before = list
        list.applyLook(Look.builtIns[0])
        list.append(own("B"))
        XCTAssertEqual(list.lookGroup?.opacity, Look.builtIns[0].strength)
        list.applyLook(Look.builtIns[1], strength: 0.4)
        XCTAssertEqual(list.filter { $0.lookID != nil }.count, 1)
        XCTAssertEqual(list.lookGroup?.lookID, Look.builtIns[1].id)
        XCTAssertEqual(list.lookGroup?.opacity, 0.4)
        XCTAssertEqual(list.tree.map(\.adjustment.name), ["A", "Look: " + Look.builtIns[1].name, "B"])
        XCTAssertEqual(list.descendants(of: list.lookGroup!.id).count, Look.builtIns[1].layers.count)
        list.removeLook()
        XCTAssertEqual(list.map(\.name), ["A", "B"])
        XCTAssertEqual(list[0], before[0])
    }

    func testApplyTwiceGivesFreshIDs() {
        var a: [Adjustment] = [], b: [Adjustment] = []
        a.applyLook(Look.builtIns[0]); b.applyLook(Look.builtIns[0])
        XCTAssertTrue(Set(a.map(\.id)).isDisjoint(with: b.map(\.id)))
    }

    func testFromLayersSkipsPaintedContent() throws {
        var painted = own("Gemalt"); painted.hasPaintMask = true
        var g = Adjustment(kind: .group); g.name = "Gruppe"; g.hasPaintMask = true
        var child = own("In der Gruppe"); child.parent = g.id
        var sky = own("Himmel"); sky.mask.skyEnabled = true
        let list = [painted, child, g, sky, Adjustment(kind: .dodgeBurn), Adjustment(kind: .repair)]
        let made = try XCTUnwrap(Look.from(list, name: "X"))
        XCTAssertEqual(made.look.layers, [sky])
        XCTAssertEqual(Set(made.skipped), ["Gemalt", "Gruppe", "In der Gruppe", "Dodge & Burn", "Reparatur"])
        XCTAssertNil(Look.from([painted], name: "X"))
        XCTAssertNil(Look.from([], background: .backgroundLook(), name: "X"))
    }

    func testSavedLookKeepsNestingAndBackground() throws {
        var g = Adjustment(kind: .group); g.name = "Gruppe"
        var child = own("Kind"); child.parent = g.id; child.local.exposure = 0.3
        var bg = Adjustment.backgroundLook(); bg.colorBalance = .complementary
        let made = try XCTUnwrap(Look.from([child, g], background: bg, name: "X"))
        var list: [Adjustment] = []
        let root = list.applyLook(made.look)
        XCTAssertEqual(made.look.layers.first?.colorBalance, .complementary)
        let inner = try XCTUnwrap(list.first { $0.name == "Gruppe" }), kid = try XCTUnwrap(list.first { $0.name == "Kind" })
        XCTAssertEqual(inner.parent, root.id)
        XCTAssertEqual(kid.parent, inner.id)
    }

    func testLibraryRoundTripAndBrokenFile() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lp-looks-\(UUID().uuidString)/Looks.json")
        defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        XCTAssertEqual(try LookLibrary.load(from: u), LookLibrary())
        var lib = LookLibrary()
        lib.add(Look(name: "Abend", layers: [own("A")]))
        lib.add(Look(name: "Abend", layers: [own("B")]))
        XCTAssertEqual(lib.own.map(\.name), ["Abend", "Abend 2"])
        try lib.save(to: u)
        XCTAssertEqual(try LookLibrary.load(from: u), lib)
        try Data("kaputt".utf8).write(to: u)
        XCTAssertThrowsError(try LookLibrary.load(from: u))
    }

    func testBuiltInsAreUniqueAndUnpainted() {
        XCTAssertEqual(Set(Look.builtIns.map(\.id)).count, Look.builtIns.count)
        for l in Look.builtIns {
            XCTAssertFalse(l.layers.isEmpty)
            XCTAssertFalse(l.layers.contains { $0.hasPaintMask || $0.kind.hasPaint })
        }
    }

    /// Motivmaske: im Motiv nur die Motiv-Ebene, außerhalb nur der Hintergrund, ohne Motiv keine von beiden.
    func testSubjectMaskActsOnlyWhereItShould() throws {
        let ctx = MetalContext.shared, engine = LightEngine(context: MetalContext.shared)
        let base = ctx.makeTexture(32, 32, .rgba16Float, storage: .shared)
        base.replace(region: MTLRegionMake2D(0, 0, 32, 32), mipmapLevel: 0,
                     withBytes: [Float16](repeating: 0.2, count: 32 * 32 * 4), bytesPerRow: 32 * 8)
        let left = (0..<32 * 32).map { UInt8($0 % 32 < 16 ? 255 : 0) }
        func brightness(_ invert: Bool, found: Bool) throws -> (l: Float, r: Float) {
            engine.subjectCache = (base, found ? ctx.mask8Texture(left, 32, 32) : nil)
            var a = own("Motiv")
            a.mask.subjectEnabled = true; a.mask.subjectInvert = invert; a.local.exposure = 1
            let s = ctx.readSmall(try engine.apply(base, [a]), maxSide: 32)
            return (s.data[16 * s.w + 4].x, s.data[16 * s.w + 27].x)
        }
        let subject = try brightness(false, found: true), back = try brightness(true, found: true)
        XCTAssertGreaterThan(subject.l, 0.25); XCTAssertEqual(subject.r, 0.2, accuracy: 0.005)
        XCTAssertGreaterThan(back.r, 0.25); XCTAssertEqual(back.l, 0.2, accuracy: 0.005)
        for invert in [false, true] {
            let none = try brightness(invert, found: false)
            XCTAssertEqual(none.l, 0.2, accuracy: 0.005); XCTAssertEqual(none.r, 0.2, accuracy: 0.005)
        }
        XCTAssertEqual(engine.subjectFound, false)
    }

    /// Entrauschen glättet Flächen und lässt Kanten stehen; Schärfen erhöht den Kontrast an der Kante.
    func testLayerDenoiseAndSharpen() throws {
        let ctx = MetalContext.shared, engine = LightEngine(context: MetalContext.shared)
        let n = 128
        var rng: UInt64 = 7
        var px = [Float16](repeating: 1, count: n * n * 4)
        for i in 0..<n * n {
            for c in 0..<3 {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let r = Float(rng >> 40) / Float(1 << 24) - 0.5
                px[i * 4 + c] = Float16((i % n < n / 2 ? 0.1 : 0.5) + r * 0.03)
            }
        }
        let base = ctx.makeTexture(n, n, .rgba16Float, storage: .shared)
        base.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: px, bytesPerRow: n * 8)
        func stats(_ change: (inout LocalSettings) -> Void) throws -> (noise: Float, step: Float) {
            var a = own("E"); change(&a.local)
            let s = ctx.readSmall(try engine.apply(base, [a]), maxSide: n)
            func column(_ xs: Range<Int>) -> [Float] { (16..<112).flatMap { y in xs.map { s.data[y * s.w + $0].x } } }
            func mean(_ v: [Float]) -> Float { v.reduce(0, +) / Float(v.count) }
            let flat = column(84..<112), m = mean(flat)
            return (mean(flat.map { ($0 - m) * ($0 - m) }).squareRoot(), mean(column(64..<66)) - mean(column(62..<64)))
        }
        let raw = try stats { _ in }
        let smooth = try stats { $0.noise = 60; $0.colorNoise = 60 }
        XCTAssertLessThan(smooth.noise, raw.noise * 0.35, "Fläche nicht geglättet")
        XCTAssertEqual(smooth.step, raw.step, accuracy: raw.step * 0.08, "Kante verwaschen")
        XCTAssertGreaterThan(try stats { $0.sharpen.amount = 100 }.step, raw.step * 1.02, "Kante nicht geschärft")
    }

    /// Ebenen aus älteren Projekten: ohne Schärfen und Entrauschen.
    func testOldLocalSettingsLoadNeutral() throws {
        let l = try JSONDecoder().decode(LocalSettings.self, from: Data(#"{"exposure":0.5}"#.utf8))
        XCTAssertEqual([l.exposure, l.noise, l.colorNoise, l.sharpen.amount], [0.5, 0, 0, 0])
    }

    /// Ältere Varianten ohne `lookID` laden weiter.
    func testLookIDOptionalInFile() throws {
        let data = Data(#"{"kind":"group"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(Adjustment.self, from: data).lookID)
    }
}
