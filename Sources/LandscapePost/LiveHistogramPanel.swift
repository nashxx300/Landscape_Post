import Metal
import LandscapeEditor
import SwiftUI
import LandscapeCore

/// Live-RGB-Histogramm für das aktuell gerenderte Bild (Entwickeln & Licht/Farbe)
/// mit klickbaren Beschnitt-Indikatoren für Tiefen (links) und Lichter (rechts).
struct LiveHistogramPanel: View {
    @Bindable var light: LightModel
    var texture: MTLTexture?

    @State private var binsR = [Float](repeating: 0, count: 256)
    @State private var binsG = [Float](repeating: 0, count: 256)
    @State private var binsB = [Float](repeating: 0, count: 256)
    @State private var binsL = [Float](repeating: 0, count: 256)
    @State private var shadowClipped = false
    @State private var highlightClipped = false

    private var textureID: ObjectIdentifier? {
        texture.map(ObjectIdentifier.init)
    }

    var body: some View {
        Panel(tr("Histogramm"), icon: "chart.bar.xaxis", id: "tool.histogram", accessory: {
            IconToggle("exclamationmark.triangle", tr("Beschnittwarnung\(CommandID.toggleClipping.hint)"), isOn: $light.clipping)
        }) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.black.opacity(0.28))
                if texture != nil {
                    Canvas { ctx, size in
                        drawGrid(ctx, size)
                        drawChannel(ctx, size, bins: binsL, color: .white.opacity(0.16), stroke: nil)
                        drawChannel(ctx, size, bins: binsR, color: .red.opacity(0.32), stroke: .red.opacity(0.65))
                        drawChannel(ctx, size, bins: binsG, color: .green.opacity(0.30), stroke: .green.opacity(0.65))
                        drawChannel(ctx, size, bins: binsB, color: .blue.opacity(0.32), stroke: .blue.opacity(0.7))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                } else {
                    Text("Kein Bild")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                // Klickbare Beschnitt-Dreiecke oben links (Tiefen) und oben rechts (Lichter)
                HStack {
                    clippingTriangle(active: shadowClipped, color: .cyan,
                                     tip: shadowClipped ? tr("Tiefen beschnitten – Klick zeigt Beschnitt im Bild\(CommandID.toggleClipping.hint)")
                                                        : tr("Tiefen-Beschnittwarnung ein/aus\(CommandID.toggleClipping.hint)"))
                    Spacer()
                    clippingTriangle(active: highlightClipped, color: .red,
                                     tip: highlightClipped ? tr("Lichter beschnitten – Klick zeigt Beschnitt im Bild\(CommandID.toggleClipping.hint)")
                                                           : tr("Lichter-Beschnittwarnung ein/aus\(CommandID.toggleClipping.hint)"))
                }
                .padding(4)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(height: 82)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(light.clipping ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .task(id: textureID) {
            await computeHistogram()
        }
    }

    private func clippingTriangle(active: Bool, color: Color, tip: String) -> some View {
        Button {
            light.clipping.toggle()
        } label: {
            Image(systemName: "triangle.fill")
                .font(.system(size: 8))
                .foregroundStyle(active ? color : Color.secondary.opacity(light.clipping ? 0.65 : 0.3))
                .padding(3)
                .background(.ultraThinMaterial.opacity(active || light.clipping ? 0.7 : 0.25), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
        .tip(tip)
    }

    private func drawGrid(_ ctx: GraphicsContext, _ size: CGSize) {
        for frac in [0.25, 0.5, 0.75] {
            let x = size.width * frac
            var p = Path()
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(p, with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
        }
    }

    private func drawChannel(_ ctx: GraphicsContext, _ size: CGSize, bins: [Float], color: Color, stroke: Color?) {
        guard bins.count == 256 else { return }
        let w = size.width
        let h = size.height
        let step = w / 255.0

        var fillPath = Path()
        fillPath.move(to: CGPoint(x: 0, y: h))
        var linePath = Path()

        for i in 0..<256 {
            let x = CGFloat(i) * step
            let y = h - CGFloat(bins[i]) * (h - 4)
            let pt = CGPoint(x: x, y: y)
            fillPath.addLine(to: pt)
            if i == 0 { linePath.move(to: pt) } else { linePath.addLine(to: pt) }
        }
        fillPath.addLine(to: CGPoint(x: w, y: h))
        fillPath.closeSubpath()

        ctx.fill(fillPath, with: .color(color))
        if let stroke {
            ctx.stroke(linePath, with: .color(stroke), lineWidth: 0.9)
        }
    }

    private func computeHistogram() async {
        guard let tex = texture else {
            binsR = [Float](repeating: 0, count: 256)
            binsG = [Float](repeating: 0, count: 256)
            binsB = [Float](repeating: 0, count: 256)
            binsL = [Float](repeating: 0, count: 256)
            shadowClipped = false
            highlightClipped = false
            return
        }

        // Kurze Entprellung bei schnellem Reglerziehen, damit nur die neueste Textur gerechnet wird.
        try? await Task.sleep(for: .milliseconds(35))
        if Task.isCancelled { return }

        let result = await Task.detached(priority: .userInitiated) { () -> ([Float], [Float], [Float], [Float], Bool, Bool) in
            let pixels = MetalContext.shared.readSmallPublic(tex, maxSide: 180)
            var r = [Int](repeating: 0, count: 256)
            var g = [Int](repeating: 0, count: 256)
            var b = [Int](repeating: 0, count: 256)
            var l = [Int](repeating: 0, count: 256)
            var shadowCount = 0
            var highlightCount = 0

            let invGamma: Float = 1.0 / 2.2
            for p in pixels {
                if p.w <= 0.01 { continue }
                let lr = max(0, p.x)
                let lg = max(0, p.y)
                let lb = max(0, p.z)
                if lr < 0.002 && lg < 0.002 && lb < 0.002 { shadowCount += 1 }
                if lr >= 0.999 || lg >= 0.999 || lb >= 0.999 { highlightCount += 1 }

                let sr = powf(min(1, lr), invGamma)
                let sg = powf(min(1, lg), invGamma)
                let sb = powf(min(1, lb), invGamma)
                let sl = 0.2126 * sr + 0.7152 * sg + 0.0722 * sb

                r[min(255, max(0, Int(sr * 255)))] += 1
                g[min(255, max(0, Int(sg * 255)))] += 1
                b[min(255, max(0, Int(sb * 255)))] += 1
                l[min(255, max(0, Int(sl * 255)))] += 1
            }

            // Normierung auf das 99. Perzentil (ohne extreme Rand-Spikes bei 0/255), damit Kurven lesbar bleiben.
            let peak = max(1, (1..<255).reduce(1) { cur, i in
                max(cur, max(r[i], max(g[i], max(b[i], l[i]))))
            })
            let scale = 1.0 / sqrtf(Float(peak))

            func normalize(_ src: [Int]) -> [Float] {
                src.map { min(1, sqrtf(Float($0)) * scale) }
            }

            let total = max(1, pixels.count)
            let sClip = Float(shadowCount) / Float(total) > 0.001
            let hClip = Float(highlightCount) / Float(total) > 0.001
            return (normalize(r), normalize(g), normalize(b), normalize(l), sClip, hClip)
        }.value

        if Task.isCancelled { return }
        binsR = result.0
        binsG = result.1
        binsB = result.2
        binsL = result.3
        shadowClipped = result.4
        highlightClipped = result.5
    }
}
