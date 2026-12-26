import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Kontext-Leiste direkt unter der `EditToolbar` für das aktuell aktive Werkzeug
/// (Zuschnitt, Pinsel/Radierer, Verlauf/Radial, Objektauswahl, Reparieren, Pipette).
struct ToolOptionsBar: View {
    @Bindable var app: AppModel
    @Bindable var light: LightModel
    private var crop: CropModel { app.cropUI }

    private var isVisible: Bool {
        crop.active || light.tool != .hand
    }

    var body: some View {
        if isVisible {
            VStack(spacing: 0) {
                OverflowScroller {
                    HStack(spacing: 10) {
                        if crop.active {
                            CropControls(app: app, crop: crop)
                        } else {
                            if let hint = light.canvas.toolHint {
                                Label(hint, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .fixedSize()
                            }
                            toolContent
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                }
                .background(.bar.opacity(0.85))
                Divider()
            }
        }
    }

    @ViewBuilder
    private var toolContent: some View {
        switch light.tool {
        case .brush, .erase:
            brushControls
        case .linear, .radial:
            gradientControls
        case .select:
            selectControls
        case .repair:
            repairControls
        case .pipette:
            pipetteControls
        case .hand:
            EmptyView()
        }
    }

    private var brushControls: some View {
        HStack(spacing: 10) {
            Picker("", selection: $light.tool) {
                Label("Malen", systemImage: "paintbrush.pointed").tag(LightTool.brush)
                Label("Radieren", systemImage: "eraser").tag(LightTool.erase)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            Divider().frame(height: 16)

            compactSlider(tr("Größe"),
                          value: Binding { log(light.brush.radius * 2) } set: { light.brush.radius = exp($0) / 2 },
                          range: log(10)...log(8000),
                          text: String(format: "%.0f px", light.brush.radius * 2),
                          width: 90)
            compactSlider(tr("Härte"),
                          value: $light.brush.hardness,
                          range: 0...1,
                          text: String(format: "%.0f %%", light.brush.hardness * 100),
                          width: 72)
            compactSlider(tr("Deckkraft"),
                          value: $light.brush.opacity,
                          range: 0.01...1,
                          text: String(format: "%.0f %%", light.brush.opacity * 100),
                          width: 72)

            Divider().frame(height: 16)

            ForEach(light.brushPresets, id: \.0) { preset in
                Button(preset.0) {
                    light.brush.hardness = preset.1
                    light.brush.opacity = preset.2
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Spacer(minLength: 4)
            doneButton
        }
    }

    private var gradientControls: some View {
        HStack(spacing: 10) {
            Label(light.tool == .linear ? "Linearer Verlauf" : "Radialverlauf", systemImage: light.tool.symbol)
                .font(.caption.weight(.medium))
            Text("Im Bild aufziehen · Endpunkt ziehen = weicher Übergang · ⇧ = 15°-Raster")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider().frame(height: 16)
            Toggle("Maske", isOn: Binding { light.display == .overlay } set: { light.display = $0 ? .overlay : .image })
                .toggleStyle(.button)
                .controlSize(.small)
            doneButton
        }
    }

    private var selectControls: some View {
        HStack(spacing: 10) {
            Label("Objekt auswählen", systemImage: LightTool.select.symbol)
                .font(.caption.weight(.medium))
            Text("Auf Objekt klicken oder darüber malen · ⌥ = abziehen")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider().frame(height: 16)
            Button("Himmel-Ebene") { light.addSkyLayer(invert: false, app) }
                .controlSize(.small)
            Button("Vordergrund-Ebene") { light.addSkyLayer(invert: true, app) }
                .controlSize(.small)
            Button("Tier-Ebene") { light.addSubjectLayer(invert: false, app) }
                .controlSize(.small)
            Button("Hintergrund-Ebene") { light.addSubjectLayer(invert: true, app) }
                .controlSize(.small)
            doneButton
        }
    }

    private var repairControls: some View {
        HStack(spacing: 10) {
            Label("Reparieren", systemImage: LightTool.repair.symbol)
                .font(.caption.weight(.medium))
            Picker("", selection: $light.repairByObject) {
                Label("Pinsel", systemImage: "paintbrush.pointed").tag(false)
                Label("Objekt", systemImage: "wand.and.sparkles").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Picker("", selection: $light.repairMode) {
                ForEach(RepairMode.allCases) { m in Text(m.title).tag(m) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 150)
            if !light.repairByObject {
                compactSlider(tr("Größe"),
                              value: Binding { log(light.brush.radius * 2) } set: { light.brush.radius = exp($0) / 2 },
                              range: log(10)...log(8000),
                              text: String(format: "%.0f px", light.brush.radius * 2),
                              width: 96)
            }
            if let ri = app.project?[edits: light.scope].firstIndex(where: { $0.id == light.selected && !$0.repairs.isEmpty }),
               let last = app.project?[edits: light.scope][ri].repairs.last,
               (last.mode ?? .heal) == .inpaint {
                let v = last.variant ?? 0
                Button {
                    app.checkpoint()
                    app.project?[edits: light.scope][ri].repairs.indices.last.map {
                        app.project?[edits: light.scope][ri].repairs[$0].tryVariant((v + 1) % 8)
                    }
                } label: {
                    Label("Versuch \(v + 1)", systemImage: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .help("Anderen Füll-Versuch für die letzte Entfernung ausprobieren")
            }
            Text(light.repairByObject ? "Auf Person/Objekt klicken oder Rahmen aufziehen" : "Störstelle übermalen")
                .font(.caption)
                .foregroundStyle(.secondary)
            doneButton
        }
    }

    private var pipetteControls: some View {
        let title: String
        let hint: String
        switch light.pipetteMode {
        case .hue:
            title = tr("Pipette")
            hint = tr("Ins Bild klicken, um den Farbbereich der Maske zu wählen")
        case .curve:
            title = tr("Kurven-Pipette")
            hint = tr("Ins Bild klicken, um einen Tonwertpunkt auf der Kurve zu setzen")
        case .whiteBalance:
            title = tr("Weißabgleich-Pipette")
            hint = tr("Auf eine neutralgraue Stelle im Bild klicken")
        }
        return HStack(spacing: 10) {
            Label(title, systemImage: light.pipetteMode == .whiteBalance ? ToolbarItemID.whiteBalancePipette.icon
                  : LightTool.pipette.symbol)
                .font(.caption.weight(.medium))
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
            doneButton
        }
    }

    private var doneButton: some View {
        Button("Fertig") { light.tool = .hand }
            .controlSize(.small)
    }

    private func compactSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                               text: String, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: value, in: range)
                .accessibilityLabel(label)
                .controlSize(.mini)
                .frame(width: width)
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 42, alignment: .trailing)
        }
    }
}

/// Kategorie-Filter für die rechte Werkzeugspalte, um langes Scrollen zu vermeiden.
enum InspectorCategory: String, CaseIterable, Identifiable {
    case all = "Alle"
    case basic = "Basis"
    case color = "Farbe"
    case detail = "Detail"

    var id: String { rawValue }

    func includes(_ tool: ToolID) -> Bool {
        // Was sonst nirgends hingehört, bleibt immer sichtbar: Serie und die Einstellungen der gewählten Spezialebene.
        if [.filmstrip, .specialLayer].contains(tool) { return true }
        return switch self {
        case .all:
            true
        case .basic:
            switch tool {
            case .layers, .looks, .whiteBalance, .exposure, .presence, .frameAdjust: true
            default: false
            }
        case .color:
            switch tool {
            case .colorMixer, .colorBalance, .curve, .levels: true
            default: false
            }
        case .detail:
            switch tool {
            case .sharpen, .optics, .crop, .photoInfo: true
            default: false
            }
        }
    }
}

struct InspectorCategoryBar: View {
    @Binding var selection: InspectorCategory

    var body: some View {
        Picker("Kategorie", selection: $selection) {
            ForEach(InspectorCategory.allCases) { cat in
                Text(loc(cat.rawValue, context: "Regler")).tag(cat)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
