import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Pinselgröße, Härte und Deckkraft – im Aufklappfenster der Werkzeugleiste und per Rechtsklick ins Bild.
struct BrushSettings: View {
    @Binding var brush: Brush
    /// Schnellwahl: Titel, Härte, Deckkraft.
    let presets: [(String, Double, Double)]
    let hint: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pinsel").font(.headline)
            LabeledSlider(tr("Größe"), value: Binding { log(brush.radius * 2) } set: { brush.radius = exp($0) / 2 },
                          range: log(10)...log(8000), text: String(format: "%.0f px", brush.radius * 2))
            LabeledSlider(tr("Härte"), value: $brush.hardness, range: 0...1,
                          text: String(format: "%.0f %%", brush.hardness * 100))
            LabeledSlider(tr("Deckkraft"), value: $brush.opacity, range: 0.01...1,
                          text: String(format: "%.0f %%", brush.opacity * 100), help: SettingHelp.brushOpacity)
            HStack {
                ForEach(presets, id: \.0) { p in
                    Button(p.0) { brush.hardness = p.1; brush.opacity = p.2 }
                }
            }
            .controlSize(.small)
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 330)
    }
}

extension LightModel {
    var brushPresets: [(String, Double, Double)] { [(tr("Weich 100 %"), 0, 1), (tr("Weich 10 % (D&B)"), 0, 0.1), (tr("Hart"), 1, 1)] }
    var brushHint: String { tr("Rechtsklick ins Bild · rechts ziehen: ↔ Größe, ↕ Härte · \(CommandID.brushSmaller.keyText) \(CommandID.brushLarger.keyText) Größe · \(CommandID.swapColor.keyText) Malen/Radieren · Leertaste halten = verschieben") }
}
