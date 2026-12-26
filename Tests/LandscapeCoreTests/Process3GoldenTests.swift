import CoreImage
import Metal
import XCTest
import simd
@testable import LandscapeCore

/// Rechenart 3 (ausgeliefert mit 0.5.8) muss Bit für Bit so weiterrechnen.
/// Sollwerte: aufgenommen mit dem Stand 65d0a85 (0.5.8), also vor Rechenart 4 (`LP_RECORD=1` schreibt sie neu).
final class Process3GoldenTests: XCTestCase {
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
        s.process = 3
        return s
    }

    private func develop(_ s: DevelopSettings, reserve: Bool = true) -> MTLTexture {
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(scene(), scale: 1, reserve: reserve, process: 3, veil: true, cb)
        let out = dev.develop(img, s, FrameAdjust(), cb)
        cb.commit(); cb.waitUntilCompleted()
        return out
    }

    private func apply(_ layers: [Adjustment], to base: MTLTexture) throws -> [Float] {
        let e = LightEngine(developer: dev)
        return read(try e.apply(base, layers.stamped(process: 3, reserve: true)))
    }

    private func local(_ edit: (inout Adjustment) -> Void) -> Adjustment {
        var a = Adjustment.layer(filled: true, name: "Ebene")
        a.local.exposure = -0.4; a.local.highlights = -60; a.local.shadows = 30; a.local.clarity = 25
        a.local.dehaze = 20; a.local.contrast = 15; a.local.vibrance = 30; a.local.temperature = 25; a.local.tint = -10
        edit(&a)
        return a
    }

    // ------------------------------------------------------------ (a) Himmelsmaske

    private typealias Paint = (_ u: Float, _ v: Float) -> SIMD3<Float>

    private func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        a + (b - a) * min(max(t, 0), 1)
    }

    /// Abendhimmel: oben blau, zum Horizont orange.
    private func dusk(_ v: Float) -> SIMD3<Float> { mix([0.22, 0.3, 0.5], [0.9, 0.6, 0.35], v / 0.65) }
    private let earth = SIMD3<Float>(0.07, 0.06, 0.05)

    /// Stamm mit drei Ästen um die Spalte `at`.
    private func tree(_ u: Float, _ v: Float, _ at: Float) -> Bool {
        let d = u - at
        if abs(d) < 0.012 && v > 0.15 { return true }
        for (k, y) in [Float(0.24), 0.36, 0.48].enumerated() {
            if d > -0.15 && d < (k == 1 ? 0.22 : 0.14) && abs(v - y - d * 0.15) < 0.007 { return true }
        }
        return false
    }

    private func leaves(_ u: Float, _ v: Float) -> Float {
        sin(u * 71 + sin(v * 37) * 2) * sin(v * 59 + sin(u * 29) * 2) + 0.4 * sin(u * 233) * sin(v * 197)
    }

    /// Gezeichnete Szenen (Gamma-Werte), Breite, Höhe.
    private func maskScenes() -> [(String, Int, Int, Paint)] {
        let clouds: Paint = { u, v in
            let crown = simd_length(SIMD2((u - 0.14) * 1.5, v - 0.45)) < 0.16 + 0.03 * self.leaves(u, v)
            if v > 0.68 + 0.02 * sin(u * 11) || crown || self.tree(u, v, 0.14) || self.tree(u, v, 0.82) {
                return self.earth * (1 + 0.3 * self.leaves(u, v))
            }
            let sky = self.mix([0.2, 0.38, 0.7], [0.62, 0.74, 0.88], v / 0.68)
            let n = sin(u * 13 + sin(v * 9) * 2) * sin(v * 23 + u * 5) + 0.3 * sin(u * 47) * sin(v * 61)
            return self.mix(sky, [0.94, 0.94, 0.96], (n - 0.1) * 1.4)
        }
        let sunset: Paint = { u, v in
            guard v < 0.6 else { return self.mix([0.3, 0.2, 0.18], [0.06, 0.05, 0.05], (v - 0.6) / 0.15) }
            let d = simd_length(SIMD2((u - 0.5) * 1.5, v - 0.52))
            let haze = self.mix([0.35, 0.38, 0.48], [0.85, 0.55, 0.35], v / 0.55)
            return d < 0.025 ? [1, 0.95, 0.8] : self.mix(haze, [1, 0.75, 0.45], 1 - d / 0.2)
        }
        let stars: Paint = { u, v in
            if v > 0.68 - 0.09 * sin(u * 5) - 0.02 * sin(u * 31) { return SIMD3(0.035, 0.032, 0.03) * (1 + 0.3 * self.leaves(u, v)) }
            let x = Int(u * 1200), y = Int(v * 800)
            if (x / 3 * 7919 + y / 3 * 104_729) % 331 == 0 { return [0.8, 0.82, 0.88] }
            let band = exp(-pow((v - 0.55 + 0.6 * (u - 0.4)) / 0.09, 2))
            return SIMD3(0.07, 0.09, 0.16) + SIMD3(0.09, 0.08, 0.07) * band * (1 + 0.3 * self.leaves(u, v))
        }
        let branches: Paint = { u, v in
            guard v < 0.62 && self.leaves(u * 0.5, v * 0.5) < 0 else {
                return SIMD3(0.09, 0.11, 0.06) * (1 + 0.15 * sin(u * 90) * sin(v * 70))
            }
            return [0.72, 0.8, 0.92]
        }
        let portrait: Paint = { u, v in
            let ridge = 0.66 - 0.14 * max(0, 1 - abs(u - 0.65) / 0.35) + 0.008 * sin(u * 53)
            if v > ridge || self.tree(u, v * 0.7 + 0.25, 0.22) { return self.earth * (1 + 0.3 * self.leaves(u, v)) }
            return self.mix(self.dusk(v), [0.95, 0.78, 0.7], 1.4 - abs(v - 0.3 - 0.02 * sin(u * 9)) / 0.04)
        }
        let green: Paint = { u, v in
            let fine: Float = sin(u * 310) * sin(v * 270), coarse: Float = sin(u * 97 + v * 61)
            return SIMD3<Float>(0.16, 0.26, 0.1) * (1 + 0.35 * (fine + coarse))
        }
        let lake: Paint = { u, v in
            if v < 0.55 { return self.dusk(v) }
            if v < 0.63 { return self.earth }
            return self.dusk(1.18 - v) * (0.85 + 0.05 * sin(v * 400 + u * 20))
        }
        return [("wolken-baeume", 1200, 800, clouds), ("sonne-dunst", 1200, 800, sunset), ("sterne-huegel", 1200, 800, stars),
                ("zwischen-aesten", 1200, 800, branches), ("hochformat", 800, 1200, portrait),
                ("ohne-himmel", 960, 640, green), ("spiegelung", 1200, 800, lake)]
    }

    private func image(_ w: Int, _ h: Int, _ paint: Paint) -> MTLTexture {
        var px = [Float16](repeating: 1, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = paint((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h))
                for k in 0..<3 { px[(y * w + x) * 4 + k] = Float16(pow(min(max(c[k], 0), 1), 2.2)) }
            }
        }
        let t = ctx.makeTexture(w, h, .rgba16Float, storage: .shared)
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 8)
        return t
    }

    private static var masks: [(String, [Float])]?

    /// Mittel der ganzen Maske, dann eine Rasterstichprobe (48 auf der langen, 32 auf der kurzen Seite).
    private func maskCases() -> [(String, [Float])] {
        if let c = Self.masks { return c }
        let cases = maskScenes().map { n, w, h, paint -> (String, [Float]) in
            let m = ctx.autoSkyMask(image(w, h, paint), process: 3)
            let v = ctx.readSmallPublic(m, maxSide: max(m.width, m.height)).map(\.x)
            let nx = w > h ? 48 : 32, ny = w > h ? 32 : 48
            var r = [v.reduce(0, +) / Float(v.count)]
            for j in 0..<ny {
                for i in 0..<nx { r.append(v[(j * 2 + 1) * m.height / (ny * 2) * m.width + (i * 2 + 1) * m.width / (nx * 2)]) }
            }
            return ("m-" + n, r)
        }
        Self.masks = cases
        return cases
    }

    // ------------------------------------------------------------ (b) Entwicklung

    private func developCases() -> [(String, [Float])] {
        var r: [(String, [Float])] = []
        for (n, kv) in [("neutral", ""), ("belichtung", "exposure=1 contrast=60"), ("minus", "exposure=-1.5 highlights=-100"),
                        ("lichter", "highlights=-60"), ("tiefen", "shadows=70"), ("weiss-schwarz", "whites=40 blacks=-40"),
                        ("toene", "highlights=-60 shadows=60 whites=30 blacks=-30 clarity=50"),
                        ("dunst", "dehaze=50 clarity=-40"), ("schleier", "dehaze=-50"),
                        ("farbe", "vibrance=60 saturation=30 hsl.hue.1=40 hsl.sat.5=-50 hsl.lum.5=-80 hsl.lum.1=40"),
                        ("klarheit", "clarity=70"), ("schaerfen", "sharpen.amount=90 sharpen.radius=2 vignette=-50")] {
            r.append((n, read(develop(settings(kv)))))
        }
        r.append(("standard", read(develop(settings("", .standard)))))
        r.append(("ohne-reserve", read(develop(settings("exposure=0.7 highlights=-40 shadows=50", .standard), reserve: false))))
        // Beim RAW-Dekodieren läuft ab Rechenart 3 die Farbe über Weiß warm aus.
        let faded = scene()
        let cb = ctx.queue.makeCommandBuffer()!
        dev.fadeHighlights(faded, baselineExposure: 0.2, cb)
        cb.commit(); cb.waitUntilCompleted()
        r.append(("ausbleichen", read(faded)))
        return r
    }

    /// Belichtungsreihe (+1, 0, −1 EV) der Szene auf Stativ; die helle Aufnahme zeigt Werte über Weiß zu gelb.
    private func merged(process: Int) throws -> [Float] {
        let frames = try [10, 11, 12].map { ev in
            let d: [String: Any] = ["url": "file:///hdr-\(ev).nef", "width": Self.w, "height": Self.h, "orientation": 1,
                                    "isVideo": false, "exposureTime": pow(2, -Double(ev)), "fNumber": 1, "iso": 100]
            let info = try JSONDecoder().decode(PhotoInfo.self, from: JSONSerialization.data(withJSONObject: d))
            return Frame(info: info, role: .stack)
        }
        var p = Project(name: "Reihe", frames: frames)
        p.develop = settings("highlights=-30")
        p.develop.process = process
        var layer = Layer(frameID: frames[0].id)
        var stack = LayerStack(members: frames.map { StackMember(frameID: $0.id) })
        stack.mode = .hdr
        layer.stack = stack
        let engine = CompositeEngine(workSide: nil)
        engine.setSize(Self.w, Self.h)
        let base = ctx.readSmall(scene(), maxSide: Self.w).data
        let out = try engine.hdrTexture(layer, stack.members, p, isBase: true) { f in
            let gain = Float(pow(2, 11 - f.info.exposureValue!))
            let px = base.map { v -> SIMD4<Float> in
                var c = SIMD3(v.x, v.y, v.z) * gain
                if c.x > 1.2 { c.y = max(c.y, 1.4) }
                return SIMD4(simd_min(c, SIMD3(repeating: 3.2)), 1)
            }
            // Halbe Genauigkeit wie nach dem Dekodieren.
            let t = texture { x, y in let c = px[y * Self.w + x]; return SIMD3(c.x, c.y, c.z) }
            let cb = ctx.queue.makeCommandBuffer()!
            let img = dev.prepare(t, scale: 1, reserve: true, process: process, cb)
            cb.commit(); cb.waitUntilCompleted()
            return img
        }
        return read(out)
    }

    // ------------------------------------------------------------ (c) Ebenen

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
            if kind == .blackWhite { a.blackWhite.weights = [80, 20, 60, 30, 90, 40] }
            r.append(("e-" + kind.rawValue, try apply([a], to: base)))
        }
        r.append(("e-himmel-umgekehrt", try apply([local { $0.mask.skyEnabled = true; $0.mask.skyInvert = true }], to: base)))
        var stars = Adjustment(kind: .stars)
        stars.mask.skyEnabled = true
        r.append(("e-sterne-himmel", try apply([stars], to: base)))
        var tone = Adjustment.layer(filled: true, name: "Töne")
        tone.colorBalance = .complementary
        tone.curves.points[0] = [[0, 0], [0.4, 0.3], [1, 1]]
        tone.levels.gamma = 1.3
        var group = Adjustment(kind: .group)
        group.opacity = 0.6
        var inner = local { _ in }
        inner.parent = group.id
        r.append(("e-toene-gruppe", try apply([tone, inner, group], to: base)))
        for look in Look.builtIns {
            var list: [Adjustment] = []
            list.applyLook(look)
            // Tier-Looks wirken nur auf ein Motiv.
            let subject = list.contains { $0.mask.subjectEnabled }
            r.append(((subject ? "tier-" : "look-") + look.id, try apply(list, to: subject ? subjectScene() : base)))
        }
        return r
    }

    /// Ganzer Weg einer gespeicherten Variante: Datei dekodieren, Composite, Ebenen, Export.
    private func projectCases() throws -> [(String, [Float])] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("golden3-\(UUID().uuidString)")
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

    func testProcess3MatchesRecording() throws {
        let cases = maskCases() + developCases() + [("hdr", try merged(process: 3))] + (try layerCases()) + (try projectCases())
        if ProcessInfo.processInfo.environment["LP_RECORD"] != nil {
            var out = "// Erzeugt von Process3GoldenTests (LP_RECORD=1) mit 65d0a85. Nicht von Hand ändern.\nlet process3Golden: [String: String] = [\n"
            for (n, v) in cases { out += "    \"\(n)\": \"\(v.withUnsafeBytes { Data($0) }.base64EncodedString())\",\n" }
            out += "]\n"
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Process3GoldenData.swift")
            try out.write(to: file, atomically: true, encoding: .utf8)
            return
        }
        XCTAssertEqual(Set(cases.map(\.0)), Set(process3Golden.keys))
        // Entfernen streut mit sin(x) · 43758; die letzte Stelle des Sinus ist je Grafikkarte verschieden.
        for (n, v) in cases { try checkGolden(v, process3Golden[n], n, gpuDependent: ["e-reparatur"]) }
    }

    private func difference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

    /// Die Sollwerte taugen nur, wenn jede Maske etwas findet (bzw. ohne Himmel leer bleibt) und jede Entwicklung wirkt.
    func testEveryMaskAndDevelopCaseChangesSomething() throws {
        for (n, v) in maskCases() {
            if n == "m-ohne-himmel" {
                XCTAssertLessThan(v[0], 0.02, n)
            } else {
                XCTAssertGreaterThan(v[0], 0.02, n)
                XCTAssertLessThan(v[0], 0.98, n)
            }
        }
        let neutral = read(develop(settings("")))
        for (n, v) in developCases() where n != "neutral" {
            XCTAssertGreaterThan(difference(n == "ausbleichen" ? read(scene()) : neutral, v), 0.002, n)
        }
        XCTAssertGreaterThan(difference(try merged(process: 2), try merged(process: 3)), 0.002, "hdr")
    }

    func testEveryLayerCaseChangesSomething() throws {
        let base = read(develop(settings(""))), plain = read(subjectScene())
        for (n, v) in try layerCases() {
            XCTAssertGreaterThan(difference(n == "e-motiv" || n.hasPrefix("tier-") ? plain : base, v), 0.002, n)
        }
    }
}
