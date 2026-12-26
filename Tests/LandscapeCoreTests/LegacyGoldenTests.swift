import Metal
import XCTest
@testable import LandscapeCore

/// Rechenart 1 muss Bit für Bit so rechnen wie vor der Einführung des Feld processs.
/// Sollwerte: aufgenommen mit dem Stand davor (`LP_RECORD=1 swift test --filter LegacyGolden` schreibt sie neu).
final class LegacyGoldenTests: XCTestCase {
    let ctx = MetalContext.shared, dev = Developer()
    static let w = 96, h = 64
    /// Verfahren beim Vorbereiten: ein mit den neuen Hilfsbildern dekodiertes Bild rechnet alt genauso.
    private var prepareProcess = 1

    private func source() -> MTLTexture {
        let w = Self.w, h = Self.h
        let t = ctx.makeTexture(w, h, .rgba32Float, storage: .shared)
        var b: [SIMD4<Float>] = []
        for y in 0..<h {
            for x in 0..<w {
                var c = SIMD3<Float>(repeating: 0.18)
                if y < 16 { c = SIMD3(repeating: 0.18 * exp2(Float(x) / Float(w) * 13 - 8)) }
                else if y < 32 {
                    let cols: [SIMD3<Float>] = [[0.6, 0.05, 0.03], [0.5, 0.25, 0.05], [0.6, 0.55, 0.05], [0.08, 0.3, 0.05],
                                                [0.05, 0.4, 0.4], [0.15, 0.3, 0.75], [0.25, 0.05, 0.4], [1.6, 1.2, 0.9]]
                    c = cols[x * 8 / w] * (y < 24 ? 1 : 0.15)
                } else if y < 48 { c = SIMD3(repeating: x < w / 2 ? 0.03 : 0.6) }
                else { c = SIMD3(0.2, 0.25, 0.35) * (1 + 0.3 * Float((x * 7 + y * 13) % 11 - 5) / 5) }
                b.append(SIMD4(c, 1))
            }
        }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: w * 16)
        return t
    }

    private func read(_ t: MTLTexture) -> [Float] {
        let out = ctx.makeTexture(t.width, t.height, .rgba32Float, storage: .shared)
        let cb = ctx.queue.makeCommandBuffer()!
        copy(cb, t, out)
        cb.commit(); cb.waitUntilCompleted()
        var b = [SIMD4<Float>](repeating: .zero, count: t.width * t.height)
        out.getBytes(&b, bytesPerRow: t.width * 16, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        var v: [Float] = []
        // Stichprobe über alle Bereiche, auch beidseits der harten Kante.
        for y in [3, 11, 19, 28, 36, 44, 52, 60] {
            for x in [1, 8, 15, 23, 31, 39, 46, 47, 48, 55, 63, 71, 79, 87, 94] {
                let p = b[y * t.width + x]
                v += [p.x, p.y, p.z]
            }
        }
        return v
    }

    private func copy(_ cb: MTLCommandBuffer, _ a: MTLTexture, _ b: MTLTexture) {
        let m = Developer.ColorMatrixGPU(r: [1, 0, 0, 0], g: [0, 1, 0, 0], b: [0, 0, 1, 0])
        ctx.dispatch(cb, "colorMatrix", [a, b]) { $0.set(m, 0) }
    }

    private func develop(_ s: DevelopSettings, _ a: FrameAdjust = FrameAdjust(), view: DevelopOutput = .image) -> [Float] {
        let cb = ctx.queue.makeCommandBuffer()!
        let img = dev.prepare(source(), scale: 1, reserve: prepareProcess == 2, process: prepareProcess, cb)
        let out = dev.develop(img, s, a, view: view, cb)
        cb.commit(); cb.waitUntilCompleted()
        return read(out)
    }

    private func cases(process: Int?) throws -> [(String, [Float])] {
        func s(_ kv: String, _ start: DevelopSettings = DevelopSettings()) -> DevelopSettings {
            var s = start
            for p in kv.split(separator: " ") { let q = p.split(separator: "="); try! s.set(String(q[0]), Double(q[1])!) }
            legacy(&s, process)
            return s
        }
        var r: [(String, [Float])] = []
        r.append(("neutral", develop(s(""))))
        r.append(("standard", develop(s("", .standard))))
        r.append(("belichtung", develop(s("exposure=1 contrast=100"))))
        r.append(("lichter", develop(s("highlights=-100 shadows=100 clarity=60"))))
        r.append(("dunst", develop(s("whites=-60 blacks=50 dehaze=40"))))
        r.append(("farbe", develop(s("vibrance=60 saturation=30 hsl.hue.5=40 hsl.sat.3=-50 hsl.lum.5=-60"))))
        r.append(("schaerfen", develop(s("sharpen.amount=80 sharpen.radius=2 sharpen.masking=30 vignette=-40"))))
        r.append(("maske", develop(s("sharpen.amount=80 sharpen.masking=30"), view: .sharpenMask)))
        var a = FrameAdjust(); a.highlights = -80; a.shadows = 70
        r.append(("serie+aufnahme", develop(s("highlights=-80 shadows=70"), a)))
        var l = Adjustment(kind: .local)
        l.mask.shape = .full
        l.local.temperature = 60; l.local.tint = -20; l.local.highlights = -50; l.local.exposure = -0.5
        l.local.clarity = 30; l.local.saturation = -100
        let e = LightEngine(developer: dev)
        let base = ctx.makeTexture(Self.w, Self.h)
        let cb = ctx.queue.makeCommandBuffer()!
        copy(cb, source(), base)
        cb.commit(); cb.waitUntilCompleted()
        r.append(("ebene", read(try e.apply(base, legacy([l], process)))))
        return r
    }

    private func legacy(_ s: inout DevelopSettings, _ process: Int?) { s.process = process }
    private func legacy(_ a: [Adjustment], _ process: Int?) -> [Adjustment] { a.stamped(process: process ?? 1, reserve: false) }

    func testLegacyMatchesRecording() throws {
        if ProcessInfo.processInfo.environment["LP_RECORD"] != nil {
            var out = "// Erzeugt von LegacyGoldenTests (LP_RECORD=1). Nicht von Hand ändern.\nlet legacyGolden: [String: String] = [\n"
            for (n, v) in try cases(process: 1) {
                out += "    \"\(n)\": \"\(v.withUnsafeBytes { Data($0) }.base64EncodedString())\",\n"
            }
            out += "]\n"
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("LegacyGoldenData.swift")
            try out.write(to: file, atomically: true, encoding: .utf8)
            return
        }
        for (process, prepared) in [(nil, 1), (1, 1), (1, 2)] as [(Int?, Int)] {
            prepareProcess = prepared
            for (n, v) in try cases(process: process) {
                try checkGolden(v, legacyGolden[n], "\(n), Verfahren \(process.map(String.init) ?? "nil")")
            }
        }
    }
}
