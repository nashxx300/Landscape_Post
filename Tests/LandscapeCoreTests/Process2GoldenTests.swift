import CoreImage
import Metal
import XCTest
@testable import LandscapeCore

/// Rechenart 2 (seit 0.5.7 in Varianten der Nutzer) muss Bit für Bit so weiterrechnen.
/// Sollwerte: aufgenommen vor der Einführung von Rechenart 3 (`LP_RECORD=1` schreibt sie neu).
final class Process2GoldenTests: XCTestCase {
    let ctx = MetalContext.shared, dev = Developer()
    static let w = 192, h = 128

    /// Verlaufshimmel mit Wolkenbändern und übersteuerter Sonne (R läuft zuerst über), dunkler gemusterter Boden.
    private func scene() -> MTLTexture {
        texture { x, y in
            let t = Float(y) / Float(Self.h)
            guard t < 0.62 else {
                let k: Float = 0.02 + 0.015 * Float((x / 5 + y / 5) % 3)
                return SIMD3(k * 1.3, k, k * 0.7)
            }
            var c = SIMD3<Float>(0.10 + 0.9 * t, 0.18 + 0.45 * t, 0.55 - 0.3 * t)
            c *= 1 + 0.25 * max(0, sin(Float(x) / 11) * sin(Float(y) / 4))
            let d = hypot(Float(x - 130), Float(y - 58))
            // Einzelne „Sterne“, damit die Sternebenen etwas finden.
            if x % 17 == 5 && y % 13 == 3 && y < 40 { c += SIMD3(repeating: 0.8) }
            return c + SIMD3(3.2, 1.7, 0.4) * exp(-d * d / 160)
        }
    }

    /// Kräftige Scheibe vor ruhigem Grund: ein Motiv für die Motivmaske.
    private func subjectScene() -> MTLTexture {
        texture { x, y in
            let d = hypot(Float(x - 96), Float(y - 64))
            return d < 34 ? SIMD3(0.7, 0.18 + 0.004 * Float(x % 9), 0.03) : SIMD3(0.12, 0.16, 0.2 + Float(y) / 900)
        }
    }

    private func texture(_ f: (Int, Int) -> SIMD3<Float>) -> MTLTexture {
        let t = ctx.makeTexture(Self.w, Self.h, .rgba32Float, storage: .shared)
        var b: [SIMD4<Float>] = []
        for y in 0..<Self.h { for x in 0..<Self.w { b.append(SIMD4(f(x, y), 1)) } }
        t.replace(region: MTLRegionMake2D(0, 0, Self.w, Self.h), mipmapLevel: 0, withBytes: b, bytesPerRow: Self.w * 16)
        let half = ctx.makeTexture(Self.w, Self.h)
        let cb = ctx.queue.makeCommandBuffer()!
        copy(cb, t, half)
        cb.commit(); cb.waitUntilCompleted()
        return half
    }

    private func copy(_ cb: MTLCommandBuffer, _ a: MTLTexture, _ b: MTLTexture) {
        let m = Developer.ColorMatrixGPU(r: [1, 0, 0, 0], g: [0, 1, 0, 0], b: [0, 0, 1, 0])
        ctx.dispatch(cb, "colorMatrix", [a, b]) { $0.set(m, 0) }
    }

    /// Stichprobe auf einem Raster über das ganze Bild.
    private func read(_ t: MTLTexture) -> [Float] {
        let out = ctx.makeTexture(t.width, t.height, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        copy(cb, t, out)
        cb.commit(); cb.waitUntilCompleted()
        var b = [SIMD4<Float>](repeating: .zero, count: t.width * t.height)
        out.getBytes(&b, bytesPerRow: t.width * 16, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        var v: [Float] = []
        for j in 0..<12 {
            for i in 0..<16 {
                let p = b[(j * 2 + 1) * t.height / 24 * t.width + (i * 2 + 1) * t.width / 32]
                v += [p.x, p.y, p.z]
            }
        }
        return v
    }

    private func settings(_ kv: String, _ start: DevelopSettings = DevelopSettings()) -> DevelopSettings {
        var s = start
        for p in kv.split(separator: " ") { let q = p.split(separator: "="); try! s.set(String(q[0]), Double(q[1])!) }
        s.process = 2
        return s
    }

    private func develop(_ s: DevelopSettings, reserve: Bool = true, view: DevelopOutput = .image) -> MTLTexture {
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(scene(), scale: 1, reserve: reserve, process: 2, veil: true, cb)
        let out = dev.develop(img, s, FrameAdjust(), view: view, cb)
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    private func apply(_ layers: [Adjustment], to base: MTLTexture) throws -> [Float] {
        let e = LightEngine(developer: dev)
        return read(try e.apply(base, layers.stamped(process: 2, reserve: true)))
    }

    private func local(_ edit: (inout Adjustment) -> Void) -> Adjustment {
        var a = Adjustment.layer(filled: true, name: "Ebene")
        a.local.exposure = -0.4; a.local.highlights = -60; a.local.shadows = 30; a.local.clarity = 25
        a.local.dehaze = 20; a.local.contrast = 15; a.local.vibrance = 30; a.local.temperature = 25; a.local.tint = -10
        edit(&a)
        return a
    }

    private func developCases() -> [(String, [Float])] {
        var r: [(String, [Float])] = []
        for (n, kv) in [("neutral", ""), ("belichtung", "exposure=1 contrast=60"), ("minus", "exposure=-1.5 highlights=-100"),
                        ("lichter", "highlights=-60 shadows=60 whites=30 blacks=-30 clarity=50"),
                        ("dunst", "dehaze=50 clarity=-40"), ("schleier", "dehaze=-50"),
                        ("farbe", "vibrance=60 saturation=30 hsl.hue.1=40 hsl.sat.5=-50 hsl.lum.5=-80 hsl.lum.1=40"),
                        ("weiss", "temperature=4200 tint=20"), ("schaerfen", "sharpen.amount=90 sharpen.radius=2 vignette=-50")] {
            r.append((n, read(develop(settings(kv)))))
        }
        r.append(("standard", read(develop(settings("", .standard)))))
        r.append(("ohne-reserve", read(develop(settings("exposure=0.7 highlights=-40", .standard), reserve: false))))
        r.append(("maske", read(develop(settings("sharpen.amount=80 sharpen.masking=40"), view: .sharpenMask))))
        return r
    }

    private func layerCases() throws -> [(String, [Float])] {
        let base = develop(settings(""))
        var r: [(String, [Float])] = []
        r.append(("e-ebene", try apply([local { _ in }], to: base)))
        r.append(("e-himmel", try apply([local { $0.mask.skyEnabled = true }], to: base)))
        r.append(("e-motiv", try apply([local { $0.mask.subjectEnabled = true }], to: subjectScene())))
        r.append(("e-rauschen", try apply([local { $0.local = LocalSettings(); $0.local.noise = 60; $0.local.colorNoise = 40 }],
                                          to: base)))
        var repair = Adjustment(kind: .repair)
        var heal = RepairStroke(points: [[0.68, 0.45]], radius: 14)
        heal.offset = [-0.3, -0.05]
        var clone = RepairStroke(points: [[0.2, 0.3], [0.3, 0.32]], radius: 8)
        clone.offset = [0.15, 0]; clone.mode = .clone
        var erase = RepairStroke(points: [[0.5, 0.8]], radius: 10)
        erase.mode = .inpaint
        repair.repairs = [heal, clone, erase]
        r.append(("e-reparatur", try apply([repair], to: base)))
        for kind: AdjustmentKind in [.glow, .vignette, .skyGradient, .depthMask, .stars, .skyBackground, .starReduce,
                                     .solidColor, .gradientMap, .blackWhite, .hueSat] {
            var a = Adjustment(kind: kind)
            a.mask.depthAI = false
            if kind == .hueSat { a.hueSat.hue = 30; a.hueSat.saturation = 25 }
            // Gespeicherte Ebenen tragen die Vorgabe von damals (2,5 %) in der Datei; neue bekommen 1 %.
            if kind == .stars { a.stars.noise = 2.5 }
            r.append(("e-" + kind.rawValue, try apply([a], to: base)))
        }
        var tone = Adjustment.layer(filled: true, name: "Töne")
        tone.colorBalance = .complementary
        tone.curves.points[0] = [[0, 0], [0.4, 0.3], [1, 1]]
        tone.levels.gamma = 1.3
        var group = Adjustment(kind: .group)
        group.opacity = 0.6
        var inner = local { _ in }
        inner.parent = group.id
        r.append(("e-toene-gruppe", try apply([tone, inner, group], to: base)))
        for look in Look.builtIns.map(recorded) {
            var list: [Adjustment] = []
            list.applyLook(look)
            // Tier-Looks wirken nur auf ein Motiv.
            let subject = list.contains { $0.mask.subjectEnabled }
            r.append(((subject ? "tier-" : "look-") + look.id, try apply(list, to: subject ? subjectScene() : base)))
        }
        return r
    }

    /// Stand der Aufzeichnung für seither neu abgestimmte Looks: Gespeicherte Varianten tragen diese Ebenenwerte.
    private func recorded(_ look: Look) -> Look {
        func layer(_ edit: (inout Adjustment) -> Void) -> Adjustment {
            var a = Adjustment.layer(filled: true, name: "Ebene")
            edit(&a)
            return a
        }
        var old = look
        switch look.id {
        case "golden-light":
            old.layers = [
                layer {
                    $0.local.highlights = -18; $0.local.shadows = 35; $0.local.whites = 8
                    $0.local.clarity = -6; $0.local.vibrance = 16
                    $0.colorBalance.shadows = [-4, 0, 6]; $0.colorBalance.highlights = [12, 2, -16]
                },
                layer {
                    $0.mask.lumEnabled = true
                    $0.mask.lumLow = 55; $0.mask.lumHigh = 100; $0.mask.lumSmooth = 35
                    $0.local.temperature = 14
                },
                layer {
                    $0.mask.shape = .linear
                    $0.mask.startX = 0.5; $0.mask.startY = 1; $0.mask.endX = 0.5; $0.mask.endY = 0.5
                    $0.local.exposure = 0.4
                },
            ]
        case "dramatic-sky":
            old.layers = [
                layer {
                    $0.mask.skyEnabled = true
                    $0.local.exposure = -0.3; $0.local.contrast = 35; $0.local.whites = 12
                    $0.local.clarity = 38; $0.local.dehaze = 14
                },
                layer {
                    $0.mask.skyEnabled = true; $0.mask.skyInvert = true
                    $0.local.exposure = 0.4; $0.local.shadows = 22; $0.local.vibrance = 16
                },
            ]
        default: break
        }
        return old
    }

    /// Ganzer Weg einer gespeicherten Variante: Datei dekodieren, Composite, Ebenen, Export.
    private func projectCases() throws -> [(String, [Float])] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("golden2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("szene.png")
        try MetalContext.writePNG(ctx.previewImage(scene(), maxSide: Self.w), to: photo)
        var p = Project(series: Series(photos: [try XCTUnwrap(PhotoInfo.read(photo))], kind: .single, roles: [.base]))
        p.workflow = .single
        p.ensureSingleLayer()
        p.develop = settings("highlights=-50 shadows=40 clarity=20 dehaze=15 temperature=5200", .standard)
        p.adjustments = [local { $0.mask.skyEnabled = true }]
        let engine = CompositeEngine(workSide: nil)
        let base = try engine.render(p)
        let light = LightEngine()
        light.setSize(base.width, base.height)
        let out = try light.apply(base, p.stamped(p.adjustments))
        var options = ExportOptions()
        options.sharpening = .screen
        options.longSide = 160
        let file = folder.appendingPathComponent("export.tif")
        try ctx.export(out, crop: nil, options: options, to: file)
        let image = try XCTUnwrap(CIImage(contentsOf: file))
        let back = ctx.makeTexture(Int(image.extent.width), Int(image.extent.height))
        let cb = ctx.queue.makeCommandBuffer()!
        try ctx.render(image, into: back, cb)
        cb.commit(); cb.waitUntilCompleted()
        return [("p-bild", read(out)), ("p-export", read(back))]
    }

    func testProcess2MatchesRecording() throws {
        let cases = developCases() + (try layerCases()) + (try projectCases())
        if ProcessInfo.processInfo.environment["LP_RECORD"] != nil {
            var out = "// Erzeugt von Process2GoldenTests (LP_RECORD=1). Nicht von Hand ändern.\nlet process2Golden: [String: String] = [\n"
            for (n, v) in cases { out += "    \"\(n)\": \"\(v.withUnsafeBytes { Data($0) }.base64EncodedString())\",\n" }
            out += "]\n"
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Process2GoldenData.swift")
            try out.write(to: file, atomically: true, encoding: .utf8)
            return
        }
        // Schwarzweiß vergleicht in Rechenart 2 gerundete Summen (ab 3 behoben), Entfernen streut mit sin(x) · 43758.
        for (n, v) in cases { try checkGolden(v, process2Golden[n], n, gpuDependent: ["e-blackWhite", "e-reparatur"]) }
    }

    /// Die Sollwerte taugen nur, wenn jede Ebene im Testbild auch etwas tut.
    func testEveryLayerCaseChangesSomething() throws {
        let base = read(develop(settings(""))), plain = read(subjectScene())
        for (n, v) in try layerCases() {
            let d = zip(n == "e-motiv" || n.hasPrefix("tier-") ? plain : base, v).map { abs($0 - $1) }.max() ?? 0
            XCTAssertGreaterThan(d, 0.002, n)
        }
    }
}
