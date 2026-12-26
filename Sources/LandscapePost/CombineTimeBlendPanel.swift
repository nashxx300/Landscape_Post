import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Regler für den Übergang oder das Streifenmuster zwischen den Zeitetappen.
struct CombineTimeBlendPanel: View {
    let app: AppModel
    let model: CombineModel

    var body: some View {
        Panel(tr("Time-Blend & Zeitscheiben"), icon: "clock.arrow.circlepath", id: "combine.timeblend",
              help: tr("Regelt den fließenden Übergang oder das Streifenmuster zwischen den Zeitetappen.")) {
            VStack(alignment: .leading, spacing: 7) {
                stylePicker

                sliders

                Toggle("Richtung umkehren (Nacht nach Tag)", isOn: Binding {
                    app.project?.timeBlend.reverseOrder ?? false
                } set: { b in
                    app.checkpoint()
                    app.project?.timeBlend.reverseOrder = b
                    model.build(app)
                })
                .font(.system(size: 11))

                HStack {
                    Spacer()
                    Button("Masken aktualisieren") {
                        model.updateTimeBlend(app)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var stylePicker: some View {
        Picker("Stil", selection: Binding {
            app.project?.timeBlend.style ?? .smoothGradient
        } set: { s in
            app.checkpoint()
            app.project?.timeBlend.style = s
            model.updateTimeBlend(app)
        }) {
            ForEach(TimeBlendConfig.Style.allCases) { style in
                Label(style.title, systemImage: style.symbol).tag(style)
            }
        }
        .labelsHidden()
        .controlSize(.small)
    }

    @ViewBuilder private var sliders: some View {
        let style = app.project?.timeBlend.style ?? .smoothGradient
        if style == .smoothGradient || style == .diagonalSlices { angleSlider }
        featherSlider
        if style != .smoothGradient { gapSlider }
    }

    private var angleSlider: some View {
        LabeledSlider(tr("Verlaufswinkel"), value: Binding {
            app.project?.timeBlend.angleDegrees ?? 0.0
        } set: { v in
            app.project?.timeBlend.angleDegrees = v
            model.updateTimeBlend(app)
        }, range: 0...360, text: String(format: "%.0f°", app.project?.timeBlend.angleDegrees ?? 0.0),
        typed: { $0 }, reset: {
            app.project?.timeBlend.angleDegrees = 0.0
            model.updateTimeBlend(app)
        }, onBegin: { app.checkpoint() })
    }

    private var featherSlider: some View {
        LabeledSlider(tr("Weichheit"), value: Binding {
            app.project?.timeBlend.feather ?? 60.0
        } set: { v in
            app.project?.timeBlend.feather = v
            model.updateTimeBlend(app)
        }, range: 0...100, text: String(format: "%.0f %%", app.project?.timeBlend.feather ?? 60.0),
        typed: { $0 }, reset: {
            app.project?.timeBlend.feather = 60.0
            model.updateTimeBlend(app)
        }, onBegin: { app.checkpoint() })
    }

    private var gapSlider: some View {
        LabeledSlider(tr("Spaltbreite"), value: Binding {
            app.project?.timeBlend.gapWidth ?? 0.0
        } set: { v in
            app.project?.timeBlend.gapWidth = v
            model.updateTimeBlend(app)
        }, range: 0...30, text: String(format: "%.0f px", app.project?.timeBlend.gapWidth ?? 0.0),
        typed: { $0 }, reset: {
            app.project?.timeBlend.gapWidth = 0.0
            model.updateTimeBlend(app)
        }, onBegin: { app.checkpoint() })
    }
}
