import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Schnelle Bulk-Bearbeitung direkt aus Sichten (Radiant- & ON1-Prinzip):
/// Inhaltsanalyse pro Bild, Presets (inkl. Ausgleich für flache Kameraprofile & eigene Presets), 5 Master-Regler,
/// Raster + Vorher/Nachher-Schieber, non-destruktives Speichern als `.landscape`-Varianten.
struct BulkEditView: View {
    @Bindable var app: AppModel
    let photos: [PhotoInfo]
    @Environment(\.dismiss) private var dismiss
    @State private var editor = BulkEditor()
    @State private var splitPos: CGFloat = 0.5
    @State private var showNewPresetField = false
    @State private var newPresetName = ""
    @State private var showBaseTuning = false
    @State private var savedBanner: String?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                mainArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                inspector
                    .frame(width: 295)
            }
        }
        .frame(minWidth: 1080, idealWidth: 1240, minHeight: 700, idealHeight: 800)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            let existing = app.existingSingleVariantPhotoURLs()
            editor.start(photos: photos, existingVariants: existing)
        }
        .onDisappear { editor.cancel() }
    }

    // MARK: Kopfleiste

    private var topBar: some View {
        HStack(spacing: 12) {
            Label("Schnellbearbeitung (Bulk)", systemImage: "wand.and.stars")
                .font(.headline)
            Text("\(editor.includedCount) von \(editor.items.count) Bildern")
                .font(.callout)
                .foregroundStyle(.secondary)

            if editor.isAnalyzing {
                ProgressView(value: editor.progress)
                    .frame(width: 140)
                Text(editor.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let msg = savedBanner ?? (editor.status.isEmpty ? nil : editor.status) {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("", selection: Binding(
                get: { editor.focusedURL != nil },
                set: { single in
                    if single {
                        editor.focusedURL = editor.focusedURL ?? editor.items.first?.id
                    } else {
                        editor.focusedURL = nil
                    }
                }
            )) {
                Label("Raster", systemImage: "square.grid.2x2").tag(false)
                Label("Vorher / Nachher", systemImage: "rectangle.split.2x1").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)

            Button("Schließen") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Hauptbereich (Raster oder Vorher/Nachher)

    @ViewBuilder
    private var mainArea: some View {
        if let item = editor.focusedItem {
            singleCompareView(item)
        } else {
            gridView
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 10)], spacing: 10) {
                ForEach(editor.items) { item in
                    gridCard(item)
                }
            }
            .padding(12)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func gridCard(_ item: BulkItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.black.opacity(0.25))
                if let cg = editor.previews[item.id] {
                    Image(decorative: cg, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    ProgressView().controlSize(.small)
                }

                // Oben links: Auswahl-Haken; oben rechts: Szenen-Badge
                VStack {
                    HStack {
                        Button {
                            editor.setIncluded(item.id, !item.included)
                        } label: {
                            Image(systemName: item.included ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(item.included ? Color.accentColor : Color.white.opacity(0.8))
                                .shadow(radius: 2)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if let scene = item.effectiveScene {
                            Label(scene.title, systemImage: scene.symbol)
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    Spacer()
                }
                .padding(6)
            }
            .frame(height: 155)
            .opacity(item.included ? 1 : 0.45)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(item.included ? Color.clear : Color.secondary.opacity(0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture { editor.focusedURL = item.id }

            HStack(spacing: 4) {
                Text(item.photo.fileName)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if item.hasExistingVariant {
                    Text("Variante")
                        .font(.system(size: 9))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
            }
        }
        .padding(6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private func singleCompareView(_ item: BulkItem) -> some View {
        VStack(spacing: 0) {
            // Großer Vorher/Nachher-Vergleich
            GeometryReader { geo in
                ZStack {
                    Color.black.opacity(0.92)
                    if let after = editor.previews[item.id] {
                        let before = editor.beforePreviews[item.id] ?? after
                        SplitCompareImage(before: before, after: after, split: $splitPos)
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        ProgressView("Analysiere …")
                            .foregroundStyle(.white)
                    }

                    // Labels Vorher / Nachher
                    VStack {
                        HStack {
                            Text("Vorher (RAW neutral)")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                            Spacer()
                            Text("Nachher (\(editor.activePreset.name))")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .padding(12)
                        Spacer()
                    }
                }
            }

            Divider()

            // Einzelbild-Leiste: Navigation + individuelle Überschreibungen
            HStack(spacing: 12) {
                Button { stepFocused(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(editor.items.count <= 1)

                Text(item.photo.fileName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button { stepFocused(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(editor.items.count <= 1)

                Spacer()

                Toggle("Im Stapel", isOn: Binding(
                    get: { item.included },
                    set: { editor.setIncluded(item.id, $0) }
                ))
                .controlSize(.small)

                Picker("Szene", selection: Binding<SceneKind?>(
                    get: { item.sceneOverride },
                    set: { editor.setSceneOverride(item.id, $0) }
                )) {
                    Text("Auto (\(item.analysis?.scene.title ?? "…"))").tag(SceneKind?.none)
                    Divider()
                    ForEach(SceneKind.allCases) { s in
                        Text(s.title).tag(SceneKind?.some(s))
                    }
                }
                .controlSize(.small)
                .frame(width: 175)

                if item.strengthOverride != nil {
                    Button("Stärke global") { editor.setStrengthOverride(item.id, nil) }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private func stepFocused(_ delta: Int) {
        guard let cur = editor.focusedURL,
              let idx = editor.items.firstIndex(where: { $0.id == cur }),
              !editor.items.isEmpty else { return }
        let next = (idx + delta + editor.items.count) % editor.items.count
        editor.focusedURL = editor.items[next].id
    }

    // MARK: Rechter Inspektor (Presets & Master-Regler)

    private var inspector: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    presetsSection
                    Divider()
                    masterSlidersSection
                    Divider()
                    baseTuningSection
                }
                .padding(12)
            }
            Divider()
            footerActions
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Presets")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Toggle("Adaptiv", isOn: Binding(
                    get: { editor.activePreset.adaptive },
                    set: { editor.activePreset.adaptive = $0; editor.refreshPreviews() }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tip(tr("Inhaltsanalyse pro Bild (Radiant / ON1 Brilliance AI). Aus = feste Preset-Werte."))
            }

            VStack(spacing: 3) {
                ForEach(editor.presets) { preset in
                    let selected = preset.id == editor.selectedPresetID
                    Button {
                        editor.selectPreset(preset.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: preset.builtIn ? "sparkles" : "star.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                            Text(preset.name)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Preset erstellen / anpassen / löschen
            if showNewPresetField {
                HStack(spacing: 6) {
                    TextField("Preset-Name", text: $newPresetName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .onSubmit { commitNewPreset() }
                    Button("Speichern") { commitNewPreset() }
                        .controlSize(.small)
                        .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { showNewPresetField = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 6) {
                    Button {
                        newPresetName = editor.activePreset.name + tr(" (Eigen)")
                        showNewPresetField = true
                    } label: {
                        Label("Neu speichern", systemImage: "plus")
                    }
                    .controlSize(.small)

                    let isCustom = !(editor.presets.first(where: { $0.id == editor.selectedPresetID })?.builtIn ?? true)
                    if isCustom {
                        Button("Aktualisieren") { editor.updateCurrentPreset() }
                            .controlSize(.small)
                        Button(role: .destructive) { editor.deleteCurrentPreset() } label: {
                            Image(systemName: "trash")
                        }
                        .controlSize(.small)
                        .tip(tr("Eigenes Preset löschen"))
                    }
                }
            }
        }
    }

    private func commitNewPreset() {
        editor.saveAsNewPreset(name: newPresetName)
        newPresetName = ""
        showNewPresetField = false
    }

    private var masterSlidersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Master-Regler")
                .font(.system(size: 12, weight: .semibold))

            ProSlider(
                title: tr("Stärke"),
                value: Binding(
                    get: { editor.activePreset.strength * 100 },
                    set: { editor.activePreset.strength = $0 / 100; editor.refreshPreviews() }
                ),
                range: 0...150, step: 1,
                text: String(format: "%.0f %%", editor.activePreset.strength * 100),
                reset: { editor.activePreset.strength = 0.75; editor.refreshPreviews() },
                help: tr("Skaliert die gesamte Automatik bzw. das Preset.")
            )

            ProSlider(
                title: tr("Licht & Dynamik"),
                value: Binding(
                    get: { editor.activePreset.tone },
                    set: { editor.activePreset.tone = $0; editor.refreshPreviews() }
                ),
                range: -50...50, step: 1,
                text: String(format: "%+.0f", editor.activePreset.tone),
                reset: { editor.activePreset.tone = 0; editor.refreshPreviews() },
                help: tr("Steuert Zielhelligkeit sowie Lichter- und Tiefenausgleich.")
            )

            ProSlider(
                title: tr("Farbe"),
                value: Binding(
                    get: { editor.activePreset.color },
                    set: { editor.activePreset.color = $0; editor.refreshPreviews() }
                ),
                range: -50...50, step: 1,
                text: String(format: "%+.0f", editor.activePreset.color),
                reset: { editor.activePreset.color = 0; editor.refreshPreviews() },
                help: tr("Verstärkt oder dämpft die Farbdynamik mit Schutz vor Übersättigung.")
            )

            ProSlider(
                title: tr("Struktur & Dunst"),
                value: Binding(
                    get: { editor.activePreset.structure },
                    set: { editor.activePreset.structure = $0; editor.refreshPreviews() }
                ),
                range: -50...50, step: 1,
                text: String(format: "%+.0f", editor.activePreset.structure),
                reset: { editor.activePreset.structure = 0; editor.refreshPreviews() },
                help: tr("Skaliert Klarheit, Kontrast und Dunstentfernung.")
            )

            HStack {
                Text("Weißabgleich")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { editor.activePreset.wbMode },
                    set: { editor.activePreset.wbMode = $0; editor.refreshPreviews() }
                )) {
                    ForEach(BulkWBMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 170)
            }
            .padding(.top, 2)

            Toggle("Himmel separat optimieren", isOn: Binding(
                get: { editor.activePreset.optimizeSky },
                set: { editor.activePreset.optimizeSky = $0 }
            ))
            .font(.system(size: 11.5))
            .padding(.top, 4)
            .tip(tr("Legt beim Speichern der Varianten für Landschafts-/Gegenlichtbilder eine dezente Himmels-Ebene an."))
        }
    }

    private var baseTuningSection: some View {
        DisclosureGroup("Basis-Profil anpassen (z. B. flaches Kameraprofil)", isExpanded: $showBaseTuning) {
            VStack(spacing: 4) {
                baseSlider(tr("Kontrast"), \.contrast, -100...100)
                baseSlider(tr("Lichter"), \.highlights, -100...100)
                baseSlider(tr("Tiefen"), \.shadows, -100...100)
                baseSlider(tr("Weiß"), \.whites, -100...100)
                baseSlider(tr("Schwarz"), \.blacks, -100...100)
                baseSlider(tr("Klarheit"), \.clarity, -100...100)
                baseSlider(tr("Dunst"), \.dehaze, -100...100)
                baseSlider(tr("Dynamik"), \.vibrance, -100...100)
                baseSlider(tr("Sättigung"), \.saturation, -100...100)
            }
            .padding(.top, 6)
        }
        .font(.system(size: 11.5, weight: .medium))
    }

    private func baseSlider(_ title: String, _ kp: WritableKeyPath<DevelopSettings, Double>, _ range: ClosedRange<Double>) -> some View {
        let v = editor.activePreset.baseDevelop[keyPath: kp]
        return ProSlider(
            title: title,
            value: Binding(
                get: { editor.activePreset.baseDevelop[keyPath: kp] },
                set: { editor.activePreset.baseDevelop[keyPath: kp] = $0; editor.refreshPreviews() }
            ),
            range: range, step: 1,
            text: String(format: "%+.0f", v),
            reset: { editor.activePreset.baseDevelop[keyPath: kp] = 0; editor.refreshPreviews() }
        )
    }

    private var footerActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if app.session == nil {
                Text("Hinweis: Zum Speichern von Varianten bitte zuerst eine Session öffnen.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                if let focused = editor.focusedItem, app.session != nil {
                    Button("In Entwickeln öffnen") {
                        if let url = app.saveBulkVariant(for: focused, editor: editor) {
                            dismiss()
                            app.load(url)
                            app.station = .develop
                        }
                    }
                    .controlSize(.regular)
                }
                Spacer()
                Button("Varianten speichern (\(editor.includedCount))") {
                    let count = app.applyBulkVariants(editor: editor)
                    savedBanner = count == 1 ? tr("1 Variante gespeichert") : tr("\(count) Varianten gespeichert")
                    if count > 0 { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(app.session == nil || editor.includedCount == 0 || editor.isAnalyzing)
            }
        }
        .padding(12)
        .background(.bar)
    }
}

/// Interaktiver Vorher/Nachher-Bildvergleich mit ziehbarem Schieber.
private struct SplitCompareImage: View {
    let before: CGImage
    let after: CGImage
    @Binding var split: CGFloat

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let x = max(0, min(w, w * split))
            ZStack {
                Image(decorative: after, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: w, height: h)

                Image(decorative: before, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: w, height: h)
                    .mask(
                        HStack(spacing: 0) {
                            Rectangle().frame(width: x)
                            Spacer(minLength: 0)
                        }
                    )

                Rectangle()
                    .fill(Color.white.opacity(0.9))
                    .frame(width: 2, height: h)
                    .position(x: x, y: h / 2)
                    .shadow(radius: 2)

                Circle()
                    .fill(Color.white)
                    .frame(width: 24, height: 24)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.black))
                    .shadow(radius: 3)
                    .position(x: x, y: h / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        split = max(0.02, min(0.98, val.location.x / max(w, 1)))
                    }
            )
        }
    }
}
