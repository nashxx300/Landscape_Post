import Metal

/// Gewichtete Laplace-Pyramide, gemeinsam für Fokus-Stack und Panorama: Σ G(w)·L und Σ G(w) je Ebene werden
/// Bild für Bild aufsummiert und am Ende normiert.
final class WeightedPyramid {
    let ctx: MetalContext
    var gauss: [MTLTexture] = []    // Bildpyramide (Ebene 0 = Eingabe, wird gesetzt)
    var weights: [MTLTexture] = []  // Gewichtspyramide
    var acc: [MTLTexture] = []
    var wsum: [MTLTexture] = []

    /// `sizes`: Größe je Ebene, die feinste zuerst.
    init(ctx: MetalContext, sizes: [(Int, Int)]) {
        self.ctx = ctx
        for (k, s) in sizes.enumerated() {
            gauss.append(k == 0 ? ctx.makeTexture(1, 1) : ctx.makeTexture(s.0, s.1, .rgba16Float))
            weights.append(ctx.makeTexture(s.0, s.1, .r32Float))
            acc.append(ctx.makeTexture(s.0, s.1, .rgba32Float))
            wsum.append(ctx.makeTexture(s.0, s.1, .r32Float))
        }
    }

    /// Leert die Summen vor dem ersten Bild.
    func clear() {
        let cb = ctx.queue.makeCommandBuffer()!
        for t in acc + wsum { ctx.dispatch(cb, "clear", [t]) }
        cb.commit()
    }

    /// Nimmt das Bild in `gauss[0]` mit dem Gewicht in `weights[0]` in die Summen auf.
    func accumulate(_ cb: MTLCommandBuffer) {
        for k in 1..<gauss.count {
            ctx.dispatch(cb, "pyrDown", [gauss[k - 1], gauss[k]])
            ctx.dispatch(cb, "pyrDown", [weights[k - 1], weights[k]])
        }
        let top = gauss.count - 1
        for k in 0...top {
            let next = k < top ? gauss[k + 1] : gauss[k]
            ctx.dispatch(cb, "accumulateLevel", [gauss[k], next, weights[k], acc[k], wsum[k]], grid: acc[k]) {
                $0.set(Int32(k == top ? 1 : 0), 0)
            }
        }
    }

    /// Normiert die Summen und setzt die Ebenen von grob nach fein zusammen.
    func collapse(_ cb: MTLCommandBuffer) -> MTLTexture {
        let top = acc.count - 1
        var coarser = acc[top]
        for k in stride(from: top, through: 0, by: -1) {
            let out = ctx.makeTexture(acc[k].width, acc[k].height, .rgba16Float)
            ctx.dispatch(cb, "collapseLevel", [acc[k], wsum[k], coarser, out]) { $0.set(Int32(k == top ? 1 : 0), 0) }
            coarser = out
        }
        return coarser
    }
}
