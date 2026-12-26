import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Werkzeuge in Entwickeln und Licht & Farbe: oben „Ebenen & Masken“,
/// darunter immer dieselben Werkzeuge an derselben Stelle (welche wo, sagt das `WorkspaceLayout`). Sie wirken auf
/// die gewählte Ebene – auf dem Hintergrund auf die Entwicklung der Serie, auf einer Ebene nur innerhalb ihrer Maske.
struct EditTool: View {
    @Bindable var app: AppModel
    @Bindable var develop: DevelopModel
    @Bindable var light: LightModel
    /// Die Mitte zeigt eine einzelne Aufnahme (Station 2, Hintergrund gewählt).
    var frameView: Bool
    let tool: ToolID

    /// Lage für den Werkzeug-Katalog: Ebene gewählt, Spezialebene.
    static func context(_ app: AppModel, _ light: LightModel) -> ToolContext {
        let a = light.index(app).flatMap { app.project?[edits: app.lightUI.scope][$0] }
        return ToolContext(onLayer: a != nil, specialLayer: a?.kind.isSpecial ?? false,
                           series: (app.project?.frames.count ?? 0) > 1)
    }

    var body: some View {
        switch tool {
        case .layers:
            LayersPanel(app: app, model: light)
        case .looks:
            LooksPanel(app: app, light: light)
        case .crop:
            CropPanel(app: app, crop: app.cropUI)
        case .specialLayer:
            if let i = light.index(app), let a = app.project?[edits: app.lightUI.scope][i], a.kind.isSpecial {
                SpecialLayerPanel(app: app, model: light, layer: LayerBinder(app: app, id: a.id), a: a)
            }
        default:
            ToolPanels(app: app, develop: develop, model: light, frameView: frameView, tool: tool)
        }
    }
}

// MARK: - Bindungen an eine Ebene

/// Liest und schreibt Werte einer Ebene über ihre ID (bleibt richtig, wenn sich die Reihenfolge ändert).
@MainActor
struct LayerBinder {
    let app: AppModel
    let id: UUID
    /// Bedienelemente der Maske (Maske-Menü, Verfeinern, Blend If): zeigen das Overlay statt es auszublenden.
    var mask = false

    /// Rückgängig-Punkt; bei Maskenelementen danach die Maske einblenden.
    private func touch() {
        app.checkpoint()
        if mask { app.lightUI.maskEdited() }
    }

    /// Dieselbe Ebene, aber als Maskenelement.
    var forMask: LayerBinder { var b = self; b.mask = true; return b }

    var index: Int? { app.project?[edits: app.lightUI.scope].firstIndex { $0.id == id } }
    var value: Adjustment? { index.flatMap { app.project?[edits: app.lightUI.scope][$0] } }

    func bind<T>(_ kp: WritableKeyPath<Adjustment, T>, checkpoint: Bool = false) -> Binding<T> {
        let fallback = (value ?? .backgroundLook())[keyPath: kp]
        return Binding {
            value?[keyPath: kp] ?? fallback
        } set: { v in
            guard let i = index else { return }
            if checkpoint { touch() }
            guard var a = app.project?[edits: app.lightUI.scope][i] else { return }
            let old = a.mask
            a[keyPath: kp] = v
            a.dropEmptyInvert(before: old)
            app.project?[edits: app.lightUI.scope][i] = a
        }
    }

    func update(_ change: (inout Adjustment) -> Void) {
        guard let i = index else { return }
        touch()
        guard var a = app.project?[edits: app.lightUI.scope][i] else { return }
        let old = a.mask
        change(&a)
        a.dropEmptyInvert(before: old)
        app.project?[edits: app.lightUI.scope][i] = a
    }

    func slider(_ title: String, _ kp: WritableKeyPath<Adjustment, Double>, _ range: ClosedRange<Double>,
                format: String = "%+.0f", help: String? = nil) -> some View {
        let v = value?[keyPath: kp] ?? 0
        let kind = value?.kind ?? .local
        return LabeledSlider(title, value: bind(kp), range: range, text: String(format: format, v), typed: { $0 },
                             reset: { if let i = index { app.project?[edits: app.lightUI.scope][i][keyPath: kp] = Adjustment(kind: kind)[keyPath: kp] } },
                             onBegin: { touch() }, help: help)
    }
}

extension View {
    /// Werkzeug, das die gewählte Ebene nicht kann: bleibt an seinem Platz, aber gedämpft und gesperrt.
    func locked(_ on: Bool) -> some View {
        disabled(on).opacity(on ? 0.4 : 1)
    }
}

// MARK: - Wirkt auf

/// Ganz oben im Inspektor: worauf die Regler gerade wirken. Auf dem Hintergrund ändern sie die Entwicklung der ganzen
/// Serie, auf einer Ebene nur diese – in Entwickeln gehört sie zur gewählten Aufnahme, in Licht & Farbe zum Composite.
struct ScopeLine: View {
    @Bindable var app: AppModel

    /// Dateiname der gewählten Aufnahme (nur Entwickeln).
    private var frameName: String? {
        guard case .frame(let id) = app.lightUI.scope else { return nil }
        return app.project?.frame(id)?.info.fileName
    }

    var body: some View {
        if let p = app.project {
            let light = app.lightUI
            let series = p.frames.count > 1
            let name = frameName
            let onLayer = light.index(app) != nil
            let single = p.frames.first?.info.fileName ?? p.name
            let text = !series ? tr("Wirkt auf: \(single)")
                : onLayer && name != nil ? tr("Wirkt auf: nur \(name ?? "")")
                : tr("Wirkt auf: ganze Serie (\(p.frames.count))")
            VStack(alignment: .leading, spacing: 1) {
                Label(text, systemImage: series && !(onLayer && name != nil) ? "square.stack.3d.up" : "photo")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if series, !onLayer, let name {
                    Text("Neue Ebenen und Looks: nur \(name)")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(.bar)
            .tip(name != nil
                 ? tr("Regler auf dem Hintergrund entwickeln die ganze Serie. Ebenen, Looks und „Nur diese Aufnahme“ gelten nur für die gewählte Aufnahme.")
                 : tr("Regler auf dem Hintergrund entwickeln die ganze Serie, Ebenen und Looks liegen über dem fertigen Gesamtbild."))
        }
    }
}

// MARK: - Ebenen & Masken

struct LayersPanel: View {
    @Bindable var app: AppModel
    @Bindable var model: LightModel
    @State private var renaming: UUID?
    @State private var showRefine = false

    /// In Entwickeln gibt es Ebenen immer (auf der Aufnahme), in Licht & Farbe erst mit dem Composite.
    private var hasComposite: Bool { model.scope != .composite || !(app.project?.layers.isEmpty ?? true) }
    private var current: Adjustment? { model.index(app).flatMap { app.project?[edits: app.lightUI.scope][$0] } }

    var body: some View {
        Panel(tr("Ebenen & Masken"), icon: "square.3.layers.3d", id: "tool.layers",
              help: tr("Die Regler darunter wirken auf die gewählte Ebene. Auf dem Hintergrund malen\(CommandID.toolBrush.hint), Verlauf\(CommandID.toolLinear.hint) oder Radial\(CommandID.toolRadial.hint) ziehen legt eine neue Ebene an. \(CommandID.toolErase.keyText) radiert, \(CommandID.toggleMask.keyText) zeigt die Maske. In Entwickeln gehören die Ebenen zur gewählten Aufnahme und wirken vor dem Kombinieren, in Licht & Farbe auf das fertige Composite."),
              accessory: {
            HStack(spacing: 2) {
                IconToggle("theatermasks", CommandID.toggleMask.tooltip, isOn: Binding { model.display != .image }
                           set: { model.display = $0 ? .overlay : .image })
                    .disabled(current == nil)
                Menu {
                    Picker("Maske automatisch anzeigen", selection: $model.maskAuto) {
                        ForEach(MaskAutoDisplay.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tip(tr("Maske automatisch anzeigen"))
                .accessibilityLabel(tr("Maske automatisch anzeigen"))
            }
        }) {
            if hasComposite {
                if !missingTools.isEmpty { toolRow }
                if model.tool == .select { AIModelInstallRow(model: .segment) }
                header
                list
                if let a = current { layerControls(a) }
                if let a = current { layerHints(a) }
            } else {
                list
                Hint(tr("Ebenen gibt es, sobald in „Kombinieren“ das Composite aufgebaut ist."))
            }
        }
    }

    /// Warum die gewählte Ebene gerade nichts oder überall bewirkt.
    @ViewBuilder
    private func layerHints(_ a: Adjustment) -> some View {
        if model.layers.isOff(a) {
            Hint(tr("Diese Ebene oder ihre Gruppe ist ausgeschaltet; Regler ändern am Bild nichts."))
        } else {
            if a.mask.subjectEnabled, model.subjectMissing {
                Hint(tr("In diesem Bild wurde kein Tier oder Motiv erkannt; die Ebene wirkt nicht."))
            }
            if a.mask.skyEnabled, model.skyMissing {
                Hint(a.mask.skyInvert ? tr("In diesem Bild wurde kein Himmel erkannt; „Alles außer Himmel“ ist das ganze Bild.")
                                      : tr("In diesem Bild wurde kein Himmel erkannt; die Ebene wirkt nicht."))
            }
            if a.mask.depthEnabled, a.mask.depthAI, !ModelStore.shared.isInstalled(.depth) {
                Hint(tr("Die KI-Tiefe braucht ein Modell, das noch fehlt; bis dahin wirkt die Ebene ohne Tiefe."))
                AIModelInstallRow(model: .depth) { app.lightUI.render(app) }
            }
        }
    }

    /// Werkzeuge, die die Leiste über dem Bild gerade nicht zeigt (ausgeblendet oder selbst angepasst): Nur diese
    /// stehen hier noch, sonst gäbe es jedes zweimal.
    private var missingTools: [LightTool] {
        guard ViewElements.shared.toolbar else { return LightTool.allCases }
        let shown = ToolLayout.shared.station(app.station).toolbarItems(app.station.stationID)
            .compactMap { LightTool(rawValue: $0.rawValue) }
        return LightTool.allCases.filter { !shown.contains($0) }
    }

    private var toolRow: some View {
        HStack(spacing: 6) {
            IconPicker(selection: $model.tool, items: missingTools.map { ($0, $0.symbol, $0.help) },
                       onChange: { model.pickCurve = false })
            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }

    /// Ebene auf Himmel oder Tier.
    private var skyMenu: some View {
        Menu {
            CommandMenuItem(.newSkyLayer, app)
            CommandMenuItem(.newNonSkyLayer, app)
            Divider()
            CommandMenuItem(.newSubjectLayer, app)
            CommandMenuItem(.newBackgroundLayer, app)
        } label: { Image(systemName: "cloud.sun") }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .tip(tr("Ebene auf Himmel oder Tier"))
        .accessibilityLabel(tr("Ebene auf Himmel oder Tier"))
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Ebenen").font(.system(size: 11.5)).foregroundStyle(.secondary)
            addMenu
            skyMenu
            Spacer()
            CommandIconButton(.layerUp, app)
            CommandIconButton(.layerDown, app)
            CommandIconButton(.groupLayer, app)
            CommandIconButton(.duplicateLayer, app)
            CommandIconButton(.deleteLayer, app, role: .destructive)
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(CommandID.layerMenu[0], id: \.self) { CommandMenuItem($0, app) }
            Section("Einstellungs- und Füllebenen") {
                ForEach(AdjustmentKind.creative) { k in
                    Button { model.addSpecial(k, app) } label: { Label(k.title, systemImage: k.symbol) }
                }
            }
            Section("Landschaft") {
                ForEach(AdjustmentKind.specials) { k in
                    Button { model.addSpecial(k, app) } label: { Label(k.title, systemImage: k.symbol) }
                }
            }
        } label: { Image(systemName: "plus") }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .tip(tr("Ebene hinzufügen"))
        .accessibilityLabel(tr("Ebene hinzufügen"))
    }

    private var list: some View {
        VStack(spacing: 1) {
            if let p = app.project {
                // Oben = vorne; Ebenen einer Gruppe eingerückt unter ihr.
                let list = p[edits: model.scope]
                ForEach(list.displayOrder.filter { !list.isHidden($0) }, id: \.id) { a in
                    if let i = list.firstIndex(where: { $0.id == a.id }) { row(a, i, depth: list.depth(of: a.id), list: list) }
                }
            }
            backgroundRow
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.18)))
    }

    private func maskSymbol(_ a: Adjustment) -> String {
        if a.kind.isSpecial && a.kind != .group { return a.kind.symbol }
        if a.mask.subjectEnabled { return a.mask.subjectInvert ? "bird.circle" : "bird" }
        if a.mask.skyEnabled { return a.mask.skyInvert ? "mountain.2" : "cloud.sun" }
        switch a.mask.shape {
        case .full: return a.hasPaintMask ? "paintbrush.pointed.fill" : "rectangle.fill"
        case .radial: return "circle.dashed"
        case .linear: return "square.tophalf.filled"
        case .brush: return "paintbrush.pointed"
        }
    }

    private func row(_ a: Adjustment, _ i: Int, depth: Int, list: [Adjustment]) -> some View {
        let on = a.id == model.selected
        let isGroup = a.kind == .group
        return HStack(spacing: 6) {
            Button {
                app.checkpoint()
                app.project?[edits: app.lightUI.scope][i].visible.toggle()
            } label: { Image(systemName: a.visible ? "checkmark.square.fill" : "square") }
            .buttonStyle(.borderless)
            .foregroundStyle(on ? Color.white : Color.accentColor)
            .tip("Ein/aus")
            .accessibilityLabel(tr("Ein/aus"))
            if depth > 0 { Spacer().frame(width: CGFloat(depth) * 12) }
            if isGroup {
                Button { model.toggleCollapsed(a.id, app) } label: {
                    Image(systemName: a.collapsed ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                        .frame(width: 10)
                }
                .buttonStyle(.borderless)
                .tip(a.collapsed ? tr("Aufklappen") : tr("Zuklappen"))
                .accessibilityLabel(a.collapsed ? tr("Aufklappen") : tr("Zuklappen"))
                Image(systemName: a.collapsed ? "folder.fill" : "folder")
            }
            Image(systemName: maskSymbol(a))
                .frame(width: 22, height: 18)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.35)))
                .foregroundStyle(a.mask.isInverted ? Color.orange : Color.white.opacity(0.85))
                .tip(a.kind.isSpecial ? a.kind.title : tr("Maske"))
            if renaming == a.id {
                TextField("Name", text: LayerBinder(app: app, id: a.id).bind(\.name, checkpoint: true))
                    .textFieldStyle(.plain)
                    .onSubmit { renaming = nil }
            } else {
                Text(Adjustment.shownName(a.name)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if a.blend != .normal && a.blend != Adjustment(kind: a.kind).blend {
                Text(a.blend.title).font(.system(size: 10)).lineLimit(1).opacity(0.7)
            }
            if a.opacity < 1 { Text(String(format: "%.0f %%", a.opacity * 100)).font(.system(size: 10)).opacity(0.7) }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.horizontal, 5)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 4).fill(on ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture {
            // Doppelklick benennt um, ohne den Einzelklick zu verzögern.
            if NSApp.currentEvent?.clickCount == 2 { renaming = a.id } else if renaming != a.id { renaming = nil }
            model.selected = a.id
        }
        .contextMenu {
            Button("Umbenennen") { renaming = a.id; model.selected = a.id }
            LayerCommandItem(.duplicateLayer, app, layer: a.id)
            LayerCommandItem(.duplicateLayerInverted, app, layer: a.id)
            Divider()
            LayerCommandItem(.groupLayer, app, layer: a.id)
            if isGroup {
                LayerCommandItem(.ungroupLayer, app, layer: a.id)
            } else if list.parentOf(a) != nil {
                LayerCommandItem(.ungroupLayer, app, layer: a.id, title: tr("Aus Gruppe nehmen"))
            }
            let targets = list.filter { $0.kind == .group && $0.id != a.id && $0.id != list.parentOf(a)
                && !list.descendants(of: a.id).contains($0.id) }
            if !targets.isEmpty {
                Menu("In Gruppe verschieben") {
                    ForEach(targets, id: \.id) { g in
                        Button(g.name) { model.selected = a.id; model.moveIntoGroup(app, group: g.id) }
                    }
                }
            }
            Divider()
            LayerCommandItem(.deleteLayer, app, layer: a.id, title: isGroup ? tr("Gruppe mit Inhalt löschen") : tr("Löschen"))
        }
    }

    private var backgroundRow: some View {
        let on = model.index(app) == nil
        return HStack(spacing: 6) {
            Image(systemName: "photo").frame(width: 18)
            Text("Hintergrund")
            Spacer(minLength: 0)
            if !(app.project?.backgroundLook.isNeutral ?? true) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 10)).opacity(0.7)
                    .tip(tr("Farbbalance, Kurve oder Tonwerte"))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.horizontal, 5)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 4).fill(on ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { renaming = nil; model.selected = nil }
    }

    // Deckkraft, Füllmethode, Maske – nur für die gewählte Ebene.
    @ViewBuilder
    private func layerControls(_ a: Adjustment) -> some View {
        let L = LayerBinder(app: app, id: a.id)
        LabeledSlider(tr("Deckkraft"), value: L.bind(\.opacity), range: 0...1,
                      text: String(format: "%.0f %%", a.opacity * 100), typed: { $0 / 100 },
                      reset: { L.bind(\.opacity).wrappedValue = 1 }, onBegin: { app.checkpoint() })
            .padding(.top, 4)
        HStack(spacing: 6) {
            blendMenu(a, L)
            Spacer(minLength: 0)
            if a.kind != .repair {
                maskMenu(a, L.forMask)
                Button("Verfeinern …") { showRefine.toggle(); if showRefine { model.maskEdited() } }
                    .controlSize(.small)
                    .popover(isPresented: $showRefine, arrowEdge: .leading) { MaskRefine(app: app, layer: L.forMask).padding(14).frame(width: 320) }
            }
            BlendIfButton(value: L.forMask.bind(\.blendIf), onOpen: { model.maskEdited() },
                          onBegin: { app.checkpoint(); model.maskEdited() },
                          onReset: { L.forMask.update { $0.blendIf = BlendIf() } })
        }
    }

    /// Füllmethoden in Abschnitten.
    private func blendMenu(_ a: Adjustment, _ L: LayerBinder) -> some View {
        Menu {
            ForEach(Array(LayerBlend.sections.enumerated()), id: \.offset) { k, section in
                if k > 0 { Divider() }
                ForEach(section) { m in
                    Toggle(m.title, isOn: Binding { a.blend == m } set: { if $0 { L.update { $0.blend = m } } })
                }
            }
        } label: { Text(a.blend.title) }
        .controlSize(.small)
        .fixedSize()
        .tip(SettingHelp.tooltip(tr("Füllmethode")))
    }

    private func maskMenu(_ a: Adjustment, _ L: LayerBinder) -> some View {
        Menu("Maske") {
            Toggle("Umkehren", isOn: Binding { a.mask.isInverted } set: { on in L.update { $0.setInverted(on) } })
            Divider()
            Button("Ganzes Bild") { L.update { $0.mask.shape = .full } }
            Button("Nur gemalt") { L.update { $0.usePaintedShape() } }
            if !a.kind.hasPaint {
                Button("Gemalte Maske mit Weiß füllen") { model.fillPaintMask(app, white: true); model.maskEdited() }
                Button("Gemalte Maske leeren") { model.fillPaintMask(app, white: false); model.maskEdited() }
                if a.hasPaintMask { Button("Gemalte Maske entfernen") { L.update { $0.removePaintMask() } } }
            }
            Divider()
            Button("Nur Himmel") { L.update { $0.mask.skyEnabled = true; $0.mask.skyInvert = false } }
            Button("Alles außer Himmel") { L.update { $0.mask.skyEnabled = true; $0.mask.skyInvert = true } }
            if a.mask.skyEnabled { Button("Himmel aus") { L.update { $0.mask.skyEnabled = false } } }
            Divider()
            Button("Nur Tier / Motiv") { L.update { $0.mask.subjectEnabled = true; $0.mask.subjectInvert = false } }
            Button("Alles außer Motiv") { L.update { $0.mask.subjectEnabled = true; $0.mask.subjectInvert = true } }
            if a.mask.subjectEnabled { Button("Motiv aus") { L.update { $0.mask.subjectEnabled = false } } }
            Divider()
            Button("Nur Vordergrund (KI-Tiefe)") { L.update { $0.mask.useAIDepth(near: true) } }
            Button("Nur Hintergrund (KI-Tiefe)") { L.update { $0.mask.useAIDepth(near: false) } }
            if a.mask.depthEnabled { Button("Tiefe aus") { L.update { $0.mask.depthEnabled = false } } }
            Divider()
            Button("Duplizieren und umkehren") { model.duplicate(app, invert: true) }
        }
        .controlSize(.small)
        .fixedSize()
    }
}

/// Maske verfeinern: Form, Himmel, Luminanz-, Tiefen- und Farbbereich (lassen sich kombinieren).
struct MaskRefine: View {
    @Bindable var app: AppModel
    let layer: LayerBinder

    var body: some View {
        if let a = layer.value {
            VStack(alignment: .leading, spacing: 4) {
                Text("Maske verfeinern").font(.headline).padding(.bottom, 4)
                layer.slider(tr("Dichte"), \.mask.density, 0...100, format: "%.0f %%")
                if a.mask.shape == .radial {
                    layer.slider(tr("Weiche Kante"), \.mask.feather, 0...100, format: "%.0f")
                    layer.slider(tr("Drehung"), \.mask.angle, -180...180, format: "%.0f°")
                }
                block("sun.max", tr("Luminanzbereich"), \.mask.lumEnabled) {
                    cut(\.mask.lumSubtract)
                    layer.slider(tr("Von"), \.mask.lumLow, 0...100, format: "%.0f")
                    layer.slider(tr("Bis"), \.mask.lumHigh, 0...100, format: "%.0f")
                    layer.slider(tr("Glättung"), \.mask.lumSmooth, 0...50, format: "%.0f")
                }
                block("mountain.2", tr("Tiefenmaske"), \.mask.depthEnabled) {
                    HStack(spacing: 8) {
                        IconPicker(selection: Binding { a.mask.depthAI } set: { ai in
                            layer.update {
                                if ai { $0.mask.useAIDepth(near: true) } else {
                                    $0.mask.depthAI = false; $0.mask.depthShadows = true
                                    $0.mask.depthBlack = 165; $0.mask.depthWhite = 225
                                }
                            }
                        }, items: [(false, "circle.lefthalf.filled", tr("Aus Helligkeit")), (true, "cube.transparent", tr("KI-Tiefe"))])
                        IconPicker(selection: layer.bind(\.mask.depthShadows),
                                   items: a.mask.depthAI ? [(true, "tree", tr("Nähe")), (false, "mountain.2.fill", tr("Ferne"))]
                                                         : [(true, "moon.fill", tr("Tiefen")), (false, "sun.max.fill", tr("Lichter"))],
                                   onChange: { app.checkpoint(); app.lightUI.maskEdited() })
                    }
                    if a.mask.depthAI { AIModelInstallRow(model: .depth) { app.lightUI.render(app) } }
                    layer.slider(tr("Schwarzpunkt"), \.mask.depthBlack, 0...254, format: "%.0f")
                    layer.slider(tr("Weißpunkt"), \.mask.depthWhite, 1...255, format: "%.0f")
                }
                block("eyedropper.halffull", tr("Farbbereich"), \.mask.hueEnabled) {
                    cut(\.mask.hueSubtract)
                    layer.slider(tr("Farbton"), \.mask.hue, 0...360, format: "%.0f°")
                    layer.slider(tr("Breite"), \.mask.hueWidth, 10...180, format: "%.0f°")
                }
            }
        }
    }

    private func block<C: View>(_ symbol: String, _ title: String, _ kp: WritableKeyPath<Adjustment, Bool>,
                                @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: layer.bind(kp, checkpoint: true)) { Label(title, systemImage: symbol) }
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5, weight: .medium))
            if layer.value?[keyPath: kp] == true { content() }
        }
        .padding(.top, 6)
    }

    private func cut(_ kp: WritableKeyPath<Adjustment, Bool>) -> some View {
        IconPicker(selection: layer.bind(kp), items: [(false, "scissors", tr("Schneiden")), (true, "minus.circle", tr("Abziehen"))],
                   onChange: { app.checkpoint(); app.lightUI.maskEdited() })
    }
}

// MARK: - Spezialebenen

/// Inhalt einer Spezialebene (Dodge & Burn, Glow, Vignette …), direkt unter den Ebenen.
struct SpecialLayerPanel: View {
    @Bindable var app: AppModel
    @Bindable var model: LightModel
    let layer: LayerBinder
    let a: Adjustment

    var body: some View {
        switch a.kind {
        case .dodgeBurn: dodgeBurnPanel
        case .glow: glowPanel
        case .vignette, .skyGradient, .depthMask: fillPanel
        case .stars: starsPanel
        case .skyBackground: skyBackgroundPanel
        case .starReduce: starReducePanel
        case .group: groupPanel
        case .hueSat: hueSatPanel
        case .blackWhite: blackWhitePanel
        case .gradientMap: gradientMapPanel
        case .solidColor: solidColorPanel
        case .repair: repairPanel
        default: EmptyView()
        }
    }

    private var dodgeBurnPanel: some View {
        Panel(tr("Dodge & Burn"), icon: "paintbrush", id: "tool.special.dodge",
              help: tr("Ineinanderkopieren, weicher Pinsel mit 8–11 %, mehrfach überstreichen. Weiß/Warmweiß hellt auf (die warme Farbe ist wählbar), Schwarz dunkelt ab (\(CommandID.swapColor.keyText) tauscht). Nur dort, wo Licht ist, und entlang der Führungslinien.")) {
            HStack(spacing: 6) {
                IconPicker(selection: $model.tone, items: [(.white, "sun.max", tr("Aufhellen")),
                                                          (.warm, "sun.max.fill", tr("Warm aufhellen")),
                                                          (.black, "moon.fill", tr("Abdunkeln"))])
                IconToggle("eraser", tr("Radiergummi"), isOn: Binding { model.tool == .erase } set: { model.tool = $0 ? .erase : .brush })
                Spacer()
                IconButton("paintbrush.pointed", tr("Weicher Pinsel 10 %")) {
                    model.tool = .brush; model.brush.hardness = 0; model.brush.opacity = 0.1
                }
            }
            if model.tone == .warm {
                IconRow("paintpalette", tr("Farbe")) {
                    ColorPicker("", selection: warmColor, supportsOpacity: false).labelsHidden()
                        .tip(tr("Farbe"))
                    Spacer(minLength: 0).layoutPriority(1)
                    if model.warmColor != PaintTone.warm.linearDoubles {
                        IconButton("arrow.counterclockwise", tr("Farbe zurücksetzen")) { model.resetWarmColor() }
                    }
                }
            }
        }
    }

    private var glowPanel: some View {
        Panel(tr("Glow"), icon: "sun.max", id: "tool.special.glow",
              help: tr("Radial\(CommandID.toolRadial.hint): Mitte setzen und ziehen = Größe. Ersetzt die klassischen vier „Weiches Licht“-Ebenen mit wachsendem Pinsel."),
              accessory: {
            IconButton("scope", tr("Auf hellsten Punkt setzen")) {
                guard let base = model.output else { return }
                let c = app.light.brightestPoint(base)
                layer.update { $0.glow.centerX = c.x; $0.glow.centerY = c.y }
            }
        }) {
            LabeledSlider(tr("Größe"), value: Binding { log(a.glow.size) } set: { v in layer.bind(\.glow.size).wrappedValue = exp(v) },
                          range: log(0.005)...log(1), text: String(format: "%.0f %%", a.glow.size * 100), onBegin: { app.checkpoint() },
                          help: SettingHelp.glowSize)
            layer.slider(tr("Wachstum"), \.glow.spread, 1.2...5, format: "× %.1f")
            IconRow("circle.circle", tr("Anzahl Kreise")) {
                Stepper("\(a.glow.count)", value: layer.bind(\.glow.count, checkpoint: true), in: 1...6).monospacedDigit()
                Spacer()
                ColorPicker("", selection: linearColor(\.glow.color), supportsOpacity: false).labelsHidden()
                    .tip(tr("Farbe"))
            }
        }
    }

    private var fillPanel: some View {
        Panel(a.kind.title, icon: a.kind.symbol, id: "tool.special.fill",
              help: a.kind == .vignette
                ? tr("Radialer Verlauf auf „Weiches Licht“. Radial\(CommandID.toolRadial.hint): Ellipse ziehen, mit dem Knopf am Stiel oder dem Trackpad drehen. Blend If schützt die dunklen Bereiche.")
                : a.kind == .skyGradient ? tr("Verlauf auf „Weiches Licht“ von oben. Verlauf\(CommandID.toolLinear.hint): Linie ziehen.")
                : tr("Hellt die dunklen Felsen auf, ohne Himmel und Wasser zu verändern. Unter „Verfeinern …“ Schwarz- und Weißpunkt zusammenziehen, bis in der Maskenansicht\(CommandID.toggleMask.hint) nur die Felsen weiß sind.")) {
            IconRow("paintpalette", tr("Farbe")) {
                ColorPicker("", selection: linearColor(\.fillColor), supportsOpacity: false).labelsHidden()
            }
        }
    }

    private var starsPanel: some View {
        Panel(tr("Sterne entrauschen"), icon: "sparkles", id: "tool.special.stars",
              help: tr("Klassisch: Himmel weichzeichnen, bis kein Rauschen mehr zu sehen ist, ≈ 2,5 % monochromes Rauschen dazu, dann nur die Sterne per „Aufhellen“ zurück. Die Maske steht auf „Himmel“; Ränder an Felsen mit dem Radierer\(CommandID.toolErase.hint) nacharbeiten.")) {
            layer.slider(tr("Weichzeichnen"), \.stars.blur, 5...150, format: "%.0f px")
            layer.slider(tr("Rauschen"), \.stars.noise, 0...8, format: "%.1f %%")
            layer.slider(tr("Sterne ab"), \.stars.threshold, 1...30, format: "%.0f")
            layer.slider(tr("Aufhellen"), \.stars.boost, 0...100, format: "%.0f")
        }
    }

    private var skyBackgroundPanel: some View {
        Panel(tr("Lichtverschmutzung"), icon: "lightbulb.slash", id: "tool.special.skybg",
              help: tr("Schätzt den Himmelshintergrund als glatte Fläche (Sterne und die hellen Teile der Milchstraße zählen nicht) und zieht ihn ab: Lichtglocken von Orten und Farbverläufe verschwinden. Am besten als erste Ebene; die Maske steht auf „Himmel“.")) {
            layer.slider(tr("Verlauf entfernen"), \.skyBackground.strength, 0...100, format: "%.0f %%")
            layer.slider(tr("Farbstich entfernen"), \.skyBackground.neutral, 0...100, format: "%.0f %%")
            IconRow("waveform.path", tr("Feinheit")) {
                Picker("", selection: Binding { Int(a.skyBackground.degree) } set: { v in
                    app.checkpoint(); layer.update { $0.skyBackground.degree = Double(v) }
                }) {
                    Text("Ebene").tag(1); Text("Gewölbt").tag(2); Text("Frei").tag(3)
                }
                .pickerStyle(.segmented).labelsHidden()
                .tip(SettingHelp.tooltip(tr("Feinheit")))
            }
        }
    }

    private var starReducePanel: some View {
        Panel(tr("Sterne verkleinern"), icon: "smallcircle.filled.circle", id: "tool.special.starreduce",
              help: tr("Minimumfilter durch eine Sternmaske: Sterne werden kleiner und treten zurück, die Milchstraße kommt besser heraus. Die Maske steht auf „Himmel“.")) {
            layer.slider(tr("Wirkung"), \.starReduce.amount, 0...100, format: "%.0f %%")
            layer.slider(tr("Sterngröße"), \.starReduce.size, 1...6, format: "%.1f px")
            layer.slider(tr("Empfindlichkeit"), \.starReduce.threshold, 1...30, format: "%.0f")
        }
    }

    private var groupPanel: some View {
        let list = app.project?[edits: app.lightUI.scope] ?? []
        let n = list.descendants(of: a.id).count
        return Panel(tr("Gruppe"), icon: "folder", id: "tool.special.group",
              help: tr("Die Ebenen darin wirken zusammen, und Maske, Deckkraft, Füllmethode und Blend If der Gruppe gelten für ihr gemeinsames Ergebnis. So steuert eine Maske (Radial, Verlauf, Pinsel, Himmel …) mehrere Ebenen.")) {
            HStack(spacing: 6) {
                Label(n == 1 ? "1 Ebene" : "\(n) Ebenen", systemImage: "square.3.layers.3d")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Neue Ebene darin") { model.addLayer(filled: true, app) }.controlSize(.small)
                IconButton("folder.badge.minus", tr("Gruppe auflösen")) { model.ungroupSelected(app) }
            }
        }
    }

    private var hueSatPanel: some View {
        Panel(tr("Farbton/Sättigung"), icon: "drop.halffull", id: "tool.special.huesat",
              help: tr("„Färben“ tönt das Bild einfarbig, z. B. für warme Sepia- oder kühle Nachtstimmung.")) {
            Toggle(isOn: Binding { a.hueSat.colorize } set: { v in
                layer.update { $0.hueSat.colorize = v; if v && $0.hueSat.saturation <= 0 { $0.hueSat.saturation = 25; $0.hueSat.hue = 35 } }
            }) { Text("Färben") }
            .toggleStyle(.checkbox)
            .tip(SettingHelp.tooltip(tr("Färben")))
            if a.hueSat.colorize {
                layer.slider(tr("Farbton"), \.hueSat.hue, 0...360, format: "%.0f°", help: SettingHelp.tintHue)
                layer.slider(tr("Sättigung"), \.hueSat.saturation, 0...100, format: "%.0f", help: SettingHelp.tintSaturation)
            } else {
                layer.slider(tr("Farbton"), \.hueSat.hue, -180...180, format: "%+.0f°", help: SettingHelp.hueShift)
                layer.slider(tr("Sättigung"), \.hueSat.saturation, -100...100)
            }
            layer.slider(tr("Helligkeit"), \.hueSat.lightness, -100...100)
        }
    }

    private var blackWhitePanel: some View {
        Panel(tr("Schwarzweiß"), icon: "circle.righthalf.filled", id: "tool.special.bw",
              help: tr("Jede Farbe bekommt ihre eigene Helligkeit. Blautöne dunkler machen den Himmel dramatisch; mit „Luminanz“ oder geringer Deckkraft bleibt Farbe erhalten."),
              accessory: {
            Menu {
                ForEach(BlackWhite.presets, id: \.0) { p in
                    Button(p.0) { layer.update { $0.blackWhite.weights = p.1 } }
                }
            } label: { Image(systemName: "slider.horizontal.below.square.and.square.filled") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .tip(tr("Vorgabe"))
            .accessibilityLabel(tr("Vorgabe"))
        }) {
            ForEach(0..<6, id: \.self) { k in
                layer.slider(BlackWhite.names[k], (\Adjustment.blackWhite.weights).appending(path: \.[k]), -200...300,
                             format: "%.0f %%", help: SettingHelp.blackWhite(BlackWhite.names[k]))
            }
        }
    }

    private var gradientMapPanel: some View {
        Panel(tr("Verlaufsumsetzung"), icon: "rectangle.lefthalf.inset.filled", id: "tool.special.gradient",
              help: tr("Die Helligkeit wird auf einen Farbverlauf umgesetzt. Auf „Weiches Licht“ oder „Farbe“ mit geringer Deckkraft eine feine Farbtönung (Split Toning), auf „Normal“ eine Duplex-Optik."),
              accessory: {
            Menu {
                ForEach(GradientMap.presets, id: \.0) { p in
                    Button(p.0) { layer.update { $0.gradientMap.colors = p.1 } }
                }
            } label: { Image(systemName: "slider.horizontal.below.square.and.square.filled") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .tip(tr("Vorgabe"))
            .accessibilityLabel(tr("Vorgabe"))
        }) {
            IconRow("paintpalette", tr("Farben")) {
                ForEach(0..<3, id: \.self) { k in
                    ColorPicker("", selection: linearColor((\Adjustment.gradientMap.colors).appending(path: \.[k])),
                                supportsOpacity: false).labelsHidden()
                        .tip([tr("Tiefen"), tr("Mitten"), tr("Lichter")][k])
                }
                Spacer()
                IconToggle("arrow.left.arrow.right", loc("Umkehren", context: "Verlauf"), isOn: layer.bind(\.gradientMap.reverse, checkpoint: true))
            }
            layer.slider(tr("Mitte"), \.gradientMap.midpoint, 5...95, format: "%.0f %%")
        }
    }

    private var solidColorPanel: some View {
        Panel(tr("Farbfläche"), icon: "square.fill", id: "tool.special.solid",
              help: tr("Volltonfarbe. Mit Füllmethode und Maske z. B. warmes Licht auf „Weiches Licht“, ein Farbfilter auf „Farbe“ oder Abdunkeln auf „Multiplizieren“.")) {
            IconRow("paintpalette", tr("Farbe")) {
                ColorPicker("", selection: linearColor(\.fillColor), supportsOpacity: false).labelsHidden()
                Spacer()
            }
        }
    }

    private var repairPanel: some View {
        Panel(tr("Reparatur"), icon: "bandage", id: "tool.special.repair",
              help: tr("„Entfernen (Inhalt)“ füllt Personen/Objekte nahtlos aus der Umgebung. Mit „Objekt“ (KI) lassen sich Personen per Klick oder Rahmen entfernen; mit „Pinsel“ über Flares, Äste oder Säume malen. ⌥-Klick setzt beim Stempeln/Reparieren eine eigene Quelle.")) {
            Picker("", selection: $model.repairByObject) {
                Label("Pinsel", systemImage: "paintbrush.pointed").tag(false)
                Label("Objekt", systemImage: "wand.and.sparkles").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            repairModeRow
            if let last = a.repairs.last { lastStrokeControls(last) }
            repairSourceRow
        }
    }

    private var repairModeRow: some View {
        HStack(spacing: 6) {
            IconPicker(selection: $model.repairMode, items: [(.inpaint, "sparkles", tr("Entfernen (Inhalt)")),
                                                            (.heal, "bandage", tr("Reparieren")),
                                                            (.clone, "square.on.square", tr("Stempel")),
                                                            (.darken, "moon", tr("Stempel abdunkeln")),
                                                            (.lighten, "sun.min", tr("Stempel aufhellen"))])
            Spacer()
            IconButton("arrow.uturn.backward", tr("Letzten Strich entfernen")) {
                layer.update { _ = $0.repairs.popLast() }
            }
            .disabled(a.repairs.isEmpty)
        }
    }

    /// Nachstellen des letzten Strichs: anderer Versuch (nur „Entfernen“) und Rand (nur mit Maske).
    @ViewBuilder
    private func lastStrokeControls(_ last: RepairStroke) -> some View {
        if (last.mode ?? .heal) == .inpaint { variantRow(last) }
        if last.maskData != nil {
            LabeledSlider(tr("Rand"), value: Binding { last.expand ?? 0 } set: { val in updateLastStroke { $0.expand = val } },
                          range: -5...10, text: String(format: "%+.0f px", last.expand ?? 0),
                          reset: { updateLastStroke { $0.expand = 0 } })
        }
    }

    private func variantRow(_ last: RepairStroke) -> some View {
        HStack(spacing: 6) {
            let v = last.variant ?? 0
            Button {
                updateLastStroke { $0.tryVariant((v + 1) % 8) }
            } label: {
                Label("Anderer Versuch (\(v + 1)/8)", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.bordered).controlSize(.small)
            Spacer()
            if v > 0 {
                IconButton("1.circle", tr("Zurück zu Versuch 1")) { updateLastStroke { $0.tryVariant(0) } }
            }
        }
    }

    private func updateLastStroke(_ change: (inout RepairStroke) -> Void) {
        layer.update {
            guard !$0.repairs.isEmpty else { return }
            change(&$0.repairs[$0.repairs.count - 1])
        }
    }

    private var repairSourceRow: some View {
        HStack(spacing: 6) {
            let manual = model.manualOffset != nil || model.sourcePoint != nil
            Label(manual ? "Quelle von Hand" : "Quelle automatisch", systemImage: manual ? "hand.point.up.left" : "wand.and.stars")
            if model.sourcePoint != nil {
                IconButton("wand.and.stars", tr("Quelle automatisch suchen")) { model.sourcePoint = nil; model.manualOffset = nil }
            }
            Spacer()
            Text("\(a.repairs.count) Striche")
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private func linearColor(_ kp: WritableKeyPath<Adjustment, [Double]>) -> Binding<Color> {
        linearColor(get: { layer.value?[keyPath: kp] ?? [0, 0, 0] }, set: { v in layer.update { $0[keyPath: kp] = v } })
    }

    /// Farbe des warmen Pinsels (Einstellung des Werkzeugs, nicht Teil der Ebene).
    private var warmColor: Binding<Color> {
        linearColor(get: { model.warmColor }, set: { model.warmColor = $0 })
    }

    private func linearColor(get: @escaping () -> [Double], set: @escaping ([Double]) -> Void) -> Binding<Color> {
        Binding {
            let c = get()
            return Color(.sRGB, red: pow(c[0], 1 / 2.2), green: pow(c[1], 1 / 2.2), blue: pow(c[2], 1 / 2.2))
        } set: { col in
            guard let ns = NSColor(col).usingColorSpace(.sRGB) else { return }
            set([ns.redComponent, ns.greenComponent, ns.blueComponent].map { pow(min(max(Double($0), 0), 1), 2.2) })
        }
    }
}

// MARK: - Regler aus dem Parameter-Katalog

/// Regler aus dem Parameter-Katalog (LandscapeEditor): Titel, Bereich, Format, Tooltip und Zurücksetzen
/// kommen von dort; die Oberfläche bestimmt nur Ort und Farbverlauf.
struct ParamRow: View {
    let id: ParamID
    let app: AppModel
    /// nil = gewählte Ebene bzw. Hintergrund.
    var target: ParamTarget?
    /// Angezeigter Wert, solange nichts gesetzt ist (Weißabgleich wie aufgenommen).
    var fallback: Double?
    var gradient: [Color]?
    var onEditing: ((Bool) -> Void)?

    init(_ id: ParamID, app: AppModel, target: ParamTarget? = nil, fallback: Double? = nil,
         gradient: [Color]? = nil, onEditing: ((Bool) -> Void)? = nil) {
        self.id = id; self.app = app; self.target = target; self.fallback = fallback
        self.gradient = gradient; self.onEditing = onEditing
    }

    var body: some View {
        let ed = app.lightUI.layers
        let t = target ?? ed.paramTarget
        let d = id.descriptor(on: t)
        let fb = fallback
        func current() -> Double { ed.value(id, on: t) ?? fb ?? d.defaultValue }
        let v = current()
        let toTrack: (Double) -> Double = d.logarithmic ? { log($0) } : { $0 }
        // Logarithmisch: Die Schrittweite gilt für den Wert, nicht für die Spur.
        let fromTrack: (Double) -> Double = d.logarithmic
            ? { d.step > 0 ? (exp($0) / d.step).rounded() * d.step : exp($0) } : { $0 }
        let range = d.logarithmic ? log(d.range.lowerBound)...log(d.range.upperBound) : d.range
        let format = d.range.lowerBound >= 0 && d.format == "%+.0f" ? "%.0f" : d.format
        return ProSlider(title: d.title, value: Binding { toTrack(current()) } set: { ed.set(id, fromTrack($0), on: t) },
                         range: range, step: d.logarithmic ? 0 : d.step, text: String(format: format, v), gradient: gradient,
                         typed: toTrack, reset: { ed.clear(id, on: t) },
                         onEditing: { editing in
                             if editing { ed.beginEdit() }
                             onEditing?(editing)
                         }, help: d.help)
    }
}

// MARK: - Werkzeuge

/// Alle Regler, immer in derselben Reihenfolge. Auf dem Hintergrund ändern sie die Entwicklung der Serie
/// (Farbbalance, Kurve und Tonwerte wirken auf das Composite), auf einer Anpassungsebene deren Einstellungen.
struct ToolPanels: View {
    @Bindable var app: AppModel
    @Bindable var develop: DevelopModel
    @Bindable var model: LightModel
    var frameView: Bool
    let tool: ToolID
    @State private var hslTab = 2
    @State private var balanceRange = 0

    private var layerID: UUID? { model.index(app).flatMap { app.project?[edits: app.lightUI.scope][$0].id } }
    private var layer: Adjustment? { model.index(app).flatMap { app.project?[edits: app.lightUI.scope][$0] } }
    private var onLayer: Bool { layer != nil }
    /// Ebene oder Hintergrund-Look (Farbbalance, Kurve, Tonwerte).
    private var look: Adjustment { layer ?? app.project?.backgroundLook ?? .backgroundLook() }

    private var d: Binding<DevelopSettings> {
        Binding { app.project?.develop ?? DevelopSettings() } set: { app.project?.develop = $0 }
    }

    private func lookBind<T>(_ kp: WritableKeyPath<Adjustment, T>) -> Binding<T> {
        if let id = layerID { return LayerBinder(app: app, id: id).bind(kp) }
        return Binding { (app.project?.backgroundLook ?? .backgroundLook())[keyPath: kp] }
            set: { app.project?.backgroundLook[keyPath: kp] = $0 }
    }

    private func changeLook(_ change: @escaping (inout Adjustment) -> Void) {
        app.checkpoint()
        if let i = model.index(app) { change(&app.project![edits: app.lightUI.scope][i]) } else if app.project != nil { change(&app.project!.backgroundLook) }
    }

    private func changeDevelop(_ change: (inout DevelopSettings) -> Void) {
        app.checkpoint()
        var n = d.wrappedValue
        change(&n)
        d.wrappedValue = n
    }

    private func reset(_ help: String = tr("Zurücksetzen"), _ action: @escaping () -> Void) -> some View {
        IconButton("arrow.counterclockwise", help, action: action)
    }

    private func isModified(_ ps: [ParamID], target: ParamTarget? = nil) -> Bool {
        let t = target ?? model.layers.paramTarget
        return ps.contains { p in
            guard let v = model.layers.value(p, on: t) else { return false }
            let def = p.descriptor(on: t).defaultValue
            return abs(v - def) > 1e-4
        }
    }

    var body: some View {
        switch tool {
        case .whiteBalance: whiteBalance
        case .exposure:
            // Der Hinweis steht über dem Panel, damit er auch bei zugeklapptem Panel sichtbar bleibt.
            VStack(alignment: .leading, spacing: 0) {
                ProcessNotice(app: app)
                exposure
            }
        case .presence: presence
        case .colorMixer: colorMixer
        case .colorBalance: colorBalance
        case .curve: curve
        case .levels: levels
        case .sharpen: sharpen
        case .optics: optics
        case .frameAdjust:
            if let p = app.project, let i = p.frames.firstIndex(where: { $0.id == develop.selectedID }) {
                frameSection(i, p)
            }
        default: EmptyView()
        }
    }

    // MARK: Panels

    private var whiteBalance: some View {
        Panel(tr("Weißabgleich"), icon: "thermometer.medium", id: "tool.wb",
              modified: isModified([.temperature, .tint]),
              reset: { model.layers.reset([.temperature, .tint]) }) {
            HStack(spacing: 6) {
                Text("Pipette")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                IconToggle(ToolbarItemID.whiteBalancePipette.icon, tr("Weißabgleich-Pipette (neutrales Grau im Bild wählen)"),
                           isOn: Binding { model.tool == .pipette && model.pipetteMode == .whiteBalance }
                           set: { on in
                               model.pipetteMode = on ? .whiteBalance : .hue
                               model.tool = on ? .pipette : .hand
                           })
            }
            ParamRow(.temperature, app: app, fallback: onLayer ? nil : develop.asShot?.temperature, gradient: SliderGradient.temperature)
            ParamRow(.tint, app: app, fallback: onLayer ? nil : develop.asShot?.tint, gradient: SliderGradient.tint)
        }
    }

    private var exposure: some View {
        Panel(tr("Belichtung"), icon: "sun.max", id: "tool.exposure",
              modified: isModified(ParamID.exposureGroup),
              reset: { model.layers.reset(ParamID.exposureGroup) },
              accessory: {
            if !onLayer {
                Menu {
                    Button("Standard") { applyPreset(.standard) }
                    Button("Knackige Mitteltöne") { applyPreset(.crispContrast) }
                        .tip(tr("Knackiger Mitteltonkontrast und saubere HDR-Lichter-/Tiefenzeichnung."))
                    Button("Offene Tiefen") { applyPreset(.openShadows) }
                        .tip(tr("Starke Lichterrettung, offene Tiefen, Dunstentfernung und Mikrokontrast."))
                    Divider()
                    Button("Milchstraße") { applyPreset(.milkyWay) }
                        .tip(tr("Startwerte für Nachtaufnahmen: kühler Weißabgleich, aufgehellt, Lichter geschützt, mehr Klarheit und Dunst."))
                    Button("Neutral (alles 0)") { applyPreset(DevelopSettings()) }
                } label: { Image(systemName: "slider.horizontal.below.square.and.square.filled") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .tip(tr("Vorgabe"))
                .accessibilityLabel(tr("Vorgabe"))
            }
        }) {
            ForEach(ParamID.exposureGroup, id: \.self) { ParamRow($0, app: app) }
        }
    }

    private var presence: some View {
        Panel(tr("Präsenz"), icon: "sparkles", id: "tool.presence",
              help: tr("Klassisch: Klarheit ≈ 10, Dunst ≈ 5, Dynamik wenig, Sättigung nicht."),
              modified: isModified(ParamID.presenceGroup),
              reset: {
            if onLayer { model.layers.reset(ParamID.presenceGroup) }
            else { changeDevelop { n in let f = DevelopSettings.standard
                n.clarity = f.clarity; n.dehaze = f.dehaze; n.vibrance = f.vibrance; n.saturation = f.saturation } }
        }) {
            ParamRow(.clarity, app: app)
            ParamRow(.dehaze, app: app)
            ParamRow(.vibrance, app: app, gradient: SliderGradient.vibrance)
            ParamRow(.saturation, app: app, gradient: SliderGradient.saturation)
        }
    }

    private var colorMixer: some View {
        Panel(tr("Farbmischer"), icon: "paintpalette", id: "tool.hsl",
              modified: isModified((0..<3).flatMap(ParamID.hslGroup)),
              reset: {
            if onLayer { model.layers.reset((0..<3).flatMap(ParamID.hslGroup)) }
            else { changeDevelop { $0.hsl = DevelopSettings.standard.hsl } }
        }) {
            IconPicker(selection: $hslTab, items: [(0, "circle.hexagongrid", tr("Farbton")),
                                                   (1, "drop.halffull", tr("Sättigung")),
                                                   (2, "sun.max", tr("Luminanz"))])
                .padding(.bottom, 2)
            ForEach(0..<8, id: \.self) { i in
                ParamRow(.hsl(mode: hslTab, band: i), app: app,
                         gradient: SliderGradient.hsl(band: i, mode: hslTab))
            }
        }
    }

    private var colorBalance: some View {
        let balanceIDs = (0..<3).flatMap { r in (0..<3).map { ParamID.balance(range: r, channel: $0) } }
        let modified = isModified(balanceIDs) || look.colorBalance.preserveLuminosity != ColorBalance().preserveLuminosity
        return Panel(tr("Farbbalance"), icon: "circle.lefthalf.filled", id: "tool.balance",
              modified: modified,
              reset: { changeLook { $0.colorBalance = ColorBalance() } },
              accessory: {
            IconButton("circle.lefthalf.filled", tr("Komplementär")) { changeLook { $0.colorBalance = .complementary } }
        }) {
            HStack(spacing: 6) {
                IconPicker(selection: $balanceRange, items: [(0, "moon.fill", tr("Tiefen")),
                                                             (1, "circle.lefthalf.filled", tr("Mitteltöne")),
                                                             (2, "sun.max.fill", tr("Lichter"))])
                Spacer()
                IconToggle("equal.circle", tr("Luminanz erhalten"), isOn: lookBind(\.colorBalance.preserveLuminosity),
                           onChange: { app.checkpoint() })
            }
            .padding(.bottom, 2)
            ForEach(0..<3, id: \.self) { c in
                let colors = [(Color.cyan, Color.red), (Color(red: 0.85, green: 0.3, blue: 0.8), Color.green), (Color.yellow, Color.blue)][c]
                ParamRow(.balance(range: balanceRange, channel: c), app: app, gradient: SliderGradient.pair(colors.0, colors.1))
            }
        }
    }

    private var curve: some View {
        let curveModified = look.curves.points != [[[0, 0], [1, 1]], [[0, 0], [1, 1]], [[0, 0], [1, 1]], [[0, 0], [1, 1]]]
        return Panel(tr("Kurve"), icon: "point.topleft.down.to.point.bottomright.curvepath", id: "tool.curve",
              help: tr("Klick = Punkt · ziehen · Punkt aus dem Feld ziehen = löschen · Pipette im Bild setzt einen Punkt beim gemessenen Ton"),
              modified: curveModified,
              accessory: {
            if !frameView {
                IconToggle("eyedropper", tr("Punkt aus dem Bild"), isOn: Binding { model.tool == .pipette && model.pickCurve }
                           set: { on in model.pickCurve = on; model.tool = on ? .pipette : .hand })
            }
            IconButton("moon.stars", tr("Mystisch")) {
                changeLook { $0.curves.points = [[[0, 0.03], [0.5, 0.42], [1, 1]],
                                                 [[0, 0], [0.25, 0.22], [0.75, 0.78], [1, 1]],
                                                 [[0, 0], [1, 1]],
                                                 [[0, 0], [0.25, 0.28], [0.75, 0.72], [1, 1]]] }
            }
            reset(tr("Kanal zurücksetzen")) { let c = model.curveChannel; changeLook { $0.curves.points[c] = [[0, 0], [1, 1]] } }
        }) {
            Picker("", selection: $model.curveChannel) {
                ForEach(0..<4, id: \.self) { Text(Curves.channels[$0]).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            CurveEditor(points: lookBind(\.curves.points[model.curveChannel]), selected: $model.curvePoint,
                        color: [Color.primary, .red, .green, .blue][model.curveChannel], onBegin: { app.checkpoint() })
                .frame(height: 230)
        }
    }

    private var levels: some View {
        Panel(tr("Tonwerte"), icon: "chart.bar", id: "tool.levels", expanded: false,
              modified: isModified(ParamID.levelsGroup),
              reset: { changeLook { $0.levels = Levels() } }) {
            ForEach(ParamID.levelsGroup, id: \.self) { ParamRow($0, app: app) }
        }
    }

    /// Schärfen des Hintergrunds (ganze Serie) oder der gewählten Ebene (zusätzlich, nur in ihrer Maske).
    private var sharpen: some View {
        let showsMask = frameView && !onLayer
        return Panel(tr("Schärfen"), icon: "scope", id: "tool.sharpen",
              help: onLayer ? tr("Schärft zusätzlich zum Hintergrund und nur in der Maske der Ebene, z. B. nur das Tier. Bei 100 % beurteilen.")
                  : tr("Schärfe bei 100 % beurteilen (Lupe in der Symbolleiste). Beim Ziehen von „Maskieren“ erscheint die Maske: Weiß wird geschärft, der Himmel soll schwarz sein."),
              modified: isModified(ParamID.sharpenGroup),
              reset: {
            if onLayer { model.layers.reset(ParamID.sharpenGroup) } else { changeDevelop { $0.sharpen = DevelopSettings.standard.sharpen } }
        },
              accessory: {
            if showsMask {
                IconToggle("theatermasks", tr("Maske anzeigen"), isOn: Binding { develop.outputMode == .sharpenMask }
                           set: { develop.outputMode = $0 ? .sharpenMask : .image })
            }
        }) {
            ParamRow(.sharpenAmount, app: app)
            ParamRow(.sharpenRadius, app: app)
            ParamRow(.sharpenDetail, app: app)
            ParamRow(.sharpenMasking, app: app, onEditing: { editing in
                // Beim Ziehen die Maske zeigen.
                if showsMask { develop.outputMode = editing ? .sharpenMask : .image }
            })
        }
    }

    @ViewBuilder
    private var optics: some View {
        if onLayer { layerNoise } else { backgroundOptics }
    }

    /// Auf einer Ebene gibt es keine Optik, dafür Entrauschen in ihrer Maske.
    private var layerNoise: some View {
        let ids: [ParamID] = [.noiseReduction, .colorNoise]
        return Panel(tr("Optik und Rauschen"), icon: "camera.aperture", id: "tool.optics",
              help: tr("Entrauscht nur in der Maske der Ebene, z. B. nur den Hintergrund. Bei 100 % beurteilen; verkleinert ist Rauschen kaum zu sehen. Objektivkorrektur und Vignette stehen auf dem Hintergrund."),
              modified: isModified(ids),
              reset: { model.layers.reset(ids) }) {
            ForEach(ids, id: \.self) { ParamRow($0, app: app) }
        }
    }

    private var backgroundOptics: some View {
        let opticsModified = isModified([.vignette, .noiseReduction], target: .background) || d.wrappedValue.lensCorrection != DevelopSettings.standard.lensCorrection
        return Panel(tr("Optik und Rauschen"), icon: "camera.aperture", id: "tool.optics",
              modified: opticsModified,
              reset: {
            changeDevelop {
                let f = DevelopSettings.standard
                $0.vignette = f.vignette
                $0.noiseReduction = f.noiseReduction
                $0.lensCorrection = f.lensCorrection
            }
        },
              accessory: {
            IconToggle("camera.metering.center.weighted", tr("Objektivkorrektur"),
                       isOn: Binding { d.wrappedValue.lensCorrection } set: { d.wrappedValue.lensCorrection = $0 },
                       onChange: { app.checkpoint() })
        }) {
            ParamRow(.vignette, app: app, target: .background)
            ParamRow(.noiseReduction, app: app, target: .background)
        }
    }

    @ViewBuilder
    private func frameSection(_ i: Int, _ p: Project) -> some View {
        let f = p.frames[i]
        Panel(tr("Nur \(f.info.fileName)"), icon: "photo", id: "dev.frame",
              help: tr("Abweichung nur für diese Aufnahme. Klarheit, Dunst, Schärfe und Optik sind für die ganze Serie gekoppelt, damit beim Überblenden keine Sprünge entstehen."),
              modified: isModified(ParamID.frameGroup, target: .frame(f.id)),
              reset: { app.checkpoint(); app.project?.frames[i].adjust = FrameAdjust() }) {
            ForEach(ParamID.frameGroup, id: \.self) { ParamRow($0, app: app, target: .frame(f.id)) }
        }
    }

    // MARK: Hilfen

    private func applyPreset(_ preset: DevelopSettings) {
        changeDevelop { $0 = $0.applying(preset: preset) }
    }
}
