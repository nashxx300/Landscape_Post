import Foundation
import Metal

/// Analysebilder von Rechenart 2: einmal je Dekodieren, unabhängig von den Reglern. Immer aus derselben Größe
/// (lange Seite 1024) gerechnet, damit Vorschau, Arbeitsgröße und Export dieselben Karten bekommen.
struct Analysis {
    /// Kantentreue Basis: aT, bT (Lichter/Tiefen, ≈ 1,5 % der Bildbreite), aC, bC (Klarheit, ≈ 0,4 %).
    let base: MTLTexture
    /// log2-Helligkeit relativ zu Mittelgrau, bandbegrenzt.
    let band: MTLTexture
    /// Hellste Fläche, Dunstboden und Schwarz für „Tiefen“ (1 × 1).
    let peak: MTLTexture
    /// Schleier für „Dunst entfernen“; nil, solange ihn niemand braucht.
    let veil: MTLTexture?
}

extension Developer {
    func analysis(_ tex: MTLTexture, veil: Bool, _ cb: MTLCommandBuffer) -> Analysis {
        func shrink(_ t: MTLTexture, _ w: Int, _ h: Int) -> MTLTexture {
            let out = ctx.makeTexture(w, h, t.pixelFormat)
            ctx.dispatch(cb, "analysisShrink", [t, out])
            return out
        }
        let long = max(tex.width, tex.height)
        let target = min(1024, long)
        var rgb = tex
        while max(rgb.width, rgb.height) / 2 >= target { rgb = shrink(rgb, max(1, rgb.width / 2), max(1, rgb.height / 2)) }
        let w = max(1, (tex.width * target + long / 2) / long), h = max(1, (tex.height * target + long / 2) / long)
        if rgb.width != w || rgb.height != h { rgb = shrink(rgb, w, h) }
        let band = ctx.makeTexture(w, h, .r16Float)
        ctx.dispatch(cb, "analysisLog", [rgb, band])

        struct Box { var step: SIMD2<Int32>; var radius: Int32; var pad: Int32 = 0 }
        let moments = ctx.makeTexture(w, h, .rgba32Float)
        ctx.dispatch(cb, "guidedMoments", [band, moments])
        func box(_ t: MTLTexture, _ r: Int32) -> MTLTexture {
            let a = ctx.makeTexture(w, h, .rgba32Float), b = ctx.makeTexture(w, h, .rgba32Float)
            ctx.dispatch(cb, "guidedBox", [t, a]) { $0.set(Box(step: SIMD2(1, 0), radius: r), 0) }
            ctx.dispatch(cb, "guidedBox", [a, b]) { $0.set(Box(step: SIMD2(0, 1), radius: r), 0) }
            return b
        }
        func coefficients(_ fraction: Double, eps: Float) -> MTLTexture {
            let r = Int32(max(1, (fraction * Double(target)).rounded()))
            let c = ctx.makeTexture(w, h, .rgba32Float)
            ctx.dispatch(cb, "guidedCoeffs", [box(moments, r), c]) { $0.set(eps, 0) }
            return box(c, r)
        }
        // Klarheit mit größerem eps: Sonst folgt ihre Basis schon Blättern und Ästen und der Regler bewirkt kaum etwas.
        let base = ctx.makeTexture(w, h)
        ctx.dispatch(cb, "guidedPack", [coefficients(0.015, eps: 0.16), coefficients(0.004, eps: 1), base])

        var small = band
        while max(small.width, small.height) > 64 { small = shrink(small, max(1, small.width / 2), max(1, small.height / 2)) }
        let peak = ctx.makeTexture(1, 1, .rgba32Float)
        ctx.dispatch(cb, "analysisPeak", [small, peak], grid: small)
        return Analysis(base: base, band: band, peak: peak, veil: veil ? veilTexture(rgb, cb) : nil)
    }

    /// Rechenart 2 kodieren: Tonwert-Tabellen (hängen an den Reglern), dann der Entwicklungs-Kernel.
    func encodeDevelop2(_ img: DecodedImage, _ p: DevParamsGPU, into dst: MTLTexture, _ cb: MTLCommandBuffer) {
        // Fehlt etwas (anders dekodiert, erst später gebraucht), in diesem Command Buffer nachrechnen.
        var a = img.analysis ?? analysis(img.texture, veil: false, cb)
        if p.dehaze != 0, a.veil == nil {
            a = analysis(img.texture, veil: true, cb)
        }
        let lut = ctx.makeTexture(1024, 3, .r32Float)
        ctx.dispatch(cb, "toneLUT", [a.peak, lut]) {
            $0.set(p, 0)
            $0.set(ShoulderGPU(reserve: img.reserve ? 1 : 0), 1)
        }
        // Ohne Dunst liest der Kernel die Schleierkarte nicht.
        ctx.dispatch(cb, "develop2", [img.texture, a.base, a.band, lut, a.veil ?? a.band, dst]) { $0.set(p, 0) }
    }
}
