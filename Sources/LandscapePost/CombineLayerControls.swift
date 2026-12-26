import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Werkzeug „Gewählte Ebene“: Deckkraft, Maske, Kurve und Ausrichtung; dazu Stapel, Panorama und Bildelement.
/// `project` und `index` kommen als Stand der Spalte herein, damit beide zusammenpassen.
struct CombineLayerControls: View {
    let app: AppModel
    @Bindable var model: CombineModel
    let project: Project
    let index: Int

    var body: some View {
        let p = project
        let i = index
        let l = p.layers[i]
        let role = p.frame(l.frameID)?.role
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CombineGuide.title(l, p)).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Hint(CombineGuide.purpose(l, index: i, p, model.maskStats[l.id]))
            }
            .padding(.vertical, 6)
            Divider()
            if let s = l.stack { stackControls(i, s, p) }
            if let pn = l.pano { panoControls(i, pn, p) }
            if i > 0 {
                layerPanel(i, l, role, p)
                maskPanel(i, l, role)
                maskRefine(i, l)
                curveSection(i, l)
                if l.element == true { elementControls(i, l) } else { alignPanel(i, l, p) }
            }
        }
    }

    private func layerPanel(_ i: Int, _ l: Layer, _ role: Role?, _ p: Project) -> some View {
        Panel(tr("Ebene"), icon: "square.3.layers.3d", id: "combine.layer", accessory: {
            IconButton("arrow.up", tr("Nach oben")) { model.move(app, by: 1) }
                .disabled(i == p.layers.count - 1)
            IconButton("arrow.down", tr("Nach unten")) { model.move(app, by: -1) }
                .disabled(i <= 1)
        }) {
            LabeledSlider(tr("Deckkraft"), value: Binding { app.project?.layers[safe: i]?.opacity ?? 1 }
                          set: { app.project?.layers[safe: i]?.opacity = $0 }, range: 0...1,
                          text: String(format: "%.0f %%", l.opacity * 100),
                          typed: { $0 / 100 }, reset: { app.project?.layers[safe: i]?.opacity = 1 },
                          onBegin: { app.checkpoint() })
            IconRow("theatermasks", tr("Rolle")) {
                CompactMenu(selection: Binding { role ?? .focus } set: { r in setRole(l, r) },
                            values: Self.layerRoles) { r in Label(loc(r.title), systemImage: r.symbol) }
                    .disabled(model.isBuilding || l.stack != nil)
            }
            IconRow("square.2.layers.3d", tr("Füllmethode")) {
                CompactMenu(selection: Binding { l.blend } set: { app.checkpoint(); app.project?.layers[safe: i]?.blend = $0 },
                            values: BlendMode.allCases) { Text($0.title) }
                Spacer(minLength: 0).layoutPriority(1)
                BlendIfButton(value: Binding { app.project?.layers[safe: i]?.blendIf ?? BlendIf() }
                              set: { app.project?.layers[safe: i]?.blendIf = $0.isDefault ? nil : $0 },
                              onBegin: { app.checkpoint() },
                              onReset: { app.checkpoint(); app.project?.layers[safe: i]?.blendIf = nil })
                    .id(l.id)
            }
            if role == .sunstar {
                Button { model.insertSunstar(app) } label: { Label("Sonnenstern einsetzen", systemImage: "sun.max.fill") }
                    .controlSize(.small)
                    .tip(tr("Sonnenstern einsetzen"))
            }
        }
    }

    private func maskPanel(_ i: Int, _ l: Layer, _ role: Role?) -> some View {
        Panel(tr("Maske"), icon: "theatermask.and.paintbrush", id: "combine.mask",
              help: (role?.isMoment == true || l.stack != nil)
                ? tr("Momentpinsel: Ebene in der Leiste unten wählen und mit weichem weißem Pinsel einmalen. Darüberliegende Ebenen weichen automatisch (Wellen-Symbol in der Symbolleiste).")
                : tr("Pinsel\(CommandID.toolBrush.hint): Weiß blendet ein, Schwarz blendet aus (\(CommandID.swapColor.keyText) tauscht). \(CommandID.toggleMask.keyText) wechselt die Maskenansicht.")) {
            HStack(spacing: 6) {
                IconButton("circle.fill", tr("Maske weiß füllen")) { maskOp(i) { app.engine.fillMask(l.id, white: true) } }
                IconButton("circle", tr("Maske schwarz füllen")) { maskOp(i) { app.engine.fillMask(l.id, white: false) } }
                IconButton("circle.righthalf.filled", tr("Maske umkehren")) { maskOp(i) { app.engine.invertMask(l.id) } }
                Spacer()
                IconButton("cloud.sun", tr("Himmel als Maske")) {
                    skyMask(i, foreground: false)
                }
                IconButton("mountain.2", tr("Vordergrund als Maske")) {
                    skyMask(i, foreground: true)
                }
            }
        }
    }

    private func alignPanel(_ i: Int, _ l: Layer, _ p: Project) -> some View {
        Panel(tr("Ausrichten") + (l.manual != nil ? tr(" · Manuell") : ""), icon: "scope", id: "combine.align",
              help: tr("\(CommandID.toggleAlign.keyText) prüft die Ausrichtung (Kanten, Lupen, Restfehler). Mit dem Verschieben-Werkzeug oder beim Ausrichten verschieben die Pfeiltasten die Ebene (⇧ = 10 px, ⌥ = ¼ px).")) {
            alignModePicker(l)
            ManualAlignControls(app: app, model: model, index: i)
            alignButtons(i, l, p)
            if model.canWarp(l, p), model.aligning && model.warping || l.meshWarp != nil {
                MeshControls(app: app, model: model, layer: l)
            }
        }
    }

    private func alignModePicker(_ l: Layer) -> some View {
        Picker("Ausrichtung", selection: Binding { l.manual != nil } set: { on in
            model.selectedLayer = l.id
            model.setManual(on, app)
        }) {
            Text("Automatik").tag(false)
            Text("Manuell").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .tip(SettingHelp.tooltip(tr("Ausrichtung"), tr("Automatik: die App berechnet die Lage. Manuell: von Hand nachjustieren; Neu aufbauen lässt die Ebene dann in Ruhe.")))
    }

    private func alignButtons(_ i: Int, _ l: Layer, _ p: Project) -> some View {
        HStack(spacing: 6) {
            IconButton("scope", tr("Fein ausrichten")) {
                model.refine(app)
            }
            IconButton("rectangle.and.pencil.and.ellipsis", tr("Lokal ausrichten")) {
                model.localAlign(app)
            }
            if model.canWarp(l, p) {
                IconToggle("squareshape.split.3x3", tr("Verformen"), isOn: Binding { model.aligning && model.warping } set: { on in
                    model.selectedLayer = l.id
                    model.setWarping(on, app)
                })
            }
            Spacer()
            if l.nudge != [0, 0] {
                Text(String(format: "%+.2f / %+.2f px", l.nudge[0], l.nudge[1]))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                IconButton("arrow.uturn.backward", tr("Verschiebung zurücknehmen")) { app.checkpoint(); app.project?.layers[safe: i]?.nudge = [0, 0] }
            }
            if l.localWarp != nil {
                Image(systemName: "rectangle.and.pencil.and.ellipsis").foregroundStyle(.orange).tip(tr("Von der Automatik lokal verformt"))
                IconButton("xmark", tr("Automatische Verformung entfernen")) { app.checkpoint(); app.project?.layers[safe: i]?.localWarp = nil }
            }
        }
    }

    /// Rollen, die eine obere Ebene haben kann (Basis, Stapel und Panorama entstehen beim Aufbau).
    static let layerRoles: [Role] = [.focus, .exposure, .water, .wave, .sunstar, .stars, .element, .unused]

    /// Rolle der Aufnahme einer Ebene ändern und neu aufbauen; gemalte Masken der übrigen Ebenen bleiben.
    private func setRole(_ l: Layer, _ r: Role) {
        guard let k = app.project?.frames.firstIndex(where: { $0.id == l.frameID }), app.project?.frames[k].role != r else { return }
        app.checkpoint()
        if r == .unused { app.project?.setUsed(l.frameID, false) } else { app.project?.frames[k].role = r }
        model.build(app, keepPainted: true)
    }

    /// Bildelement einer Montage: platzieren (Verschieben-Werkzeug oder Regler) und Motiv freistellen.
    private func elementControls(_ i: Int, _ l: Layer) -> some View {
        Panel(tr("Bildelement"), icon: "scissors", id: "combine.element",
              help: tr("Verschieben-Werkzeug: im Bild innen ziehen = verschieben, an einer Ecke = skalieren, außen = drehen. Was vor dem Element stehen soll (z. B. ein Palmenstamm), mit schwarzem Pinsel in der Maske ausmalen.")) {
            HStack(spacing: 6) {
                Button { model.tool = .move } label: {
                    Label("Platzieren", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                }
                .controlSize(.small)
                .disabled(model.tool == .move)
                .tip(tr("Verschieben-Werkzeug wählen und das Element im Bild ziehen"))
                Spacer()
                Toggle("Motiv freistellen", isOn: Binding { l.cutout != false } set: { on in setCutout(i, on) })
                    .toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11.5))
                    .disabled(model.isBuilding)
                    .tip(tr("Nur das erkannte Motiv zeigen (Vision); aus = die ganze Aufnahme"))
                IconButton("arrow.clockwise", tr("Neu freistellen")) { setCutout(i, true, force: true) }
                    .disabled(model.isBuilding || l.cutout == false)
            }
            ManualAlignControls(app: app, model: model, index: i)
        }
    }

    /// Freistellung ein- oder ausschalten; beim Einschalten wird das Motiv (neu) gesucht, wenn noch keins da ist.
    private func setCutout(_ i: Int, _ on: Bool, force: Bool = false) {
        guard let p = app.project, let l = p.layers[safe: i] else { return }
        app.checkpoint()
        app.project?.layers[safe: i]?.cutout = on
        let has = app.engine.withLock { app.engine.cutouts[l.id] != nil }
        guard on, force || !has else { return }
        let engine = app.engine
        model.isBuilding = true
        model.message = tr("Stelle das Motiv frei …")
        Task.detached(priority: .userInitiated) {
            let found = (try? engine.setCutout(p, layer: l.id, true)) ?? false
            await MainActor.run {
                model.isBuilding = false
                model.message = found ? tr("Motiv freigestellt") : tr("Kein Motiv erkannt – die ganze Aufnahme bleibt sichtbar, mit der Maske freilegen")
                if !found { app.project?.layers[safe: i]?.cutout = false }
                app.maskRevision += 1
                model.render(app)
            }
        }
    }

    // MARK: Maske verfeinern, Ebenenkurve

    @ViewBuilder
    private func maskRefine(_ i: Int, _ l: Layer) -> some View {
        let a = l.maskAdjust ?? MaskAdjust()
        let bind = { (kp: WritableKeyPath<MaskAdjust, Double>) -> Binding<Double> in maskBinding(i, kp) }
        Panel(tr("Maske verfeinern") + (a.isIdentity ? "" : " ●"), icon: "wand.and.rays", id: "combine.refine",
              help: tr("Verkleinern / Erweitern ins Plus = Maske kleiner (gegen helle Säume)."), expanded: false, accessory: {
            if !a.isIdentity {
                IconButton("arrow.counterclockwise", tr("Zurücksetzen")) { app.checkpoint(); app.project?.layers[safe: i]?.maskAdjust = nil }
            }
        }) {
            LabeledSlider(tr("Schwarzpunkt"), value: bind(\.black), range: 0...254, text: String(format: "%.0f", a.black),
                          typed: { $0 }, reset: { app.project?.layers[safe: i]?.maskAdjust?.black = 0 }, onBegin: { app.checkpoint() })
            LabeledSlider(tr("Weißpunkt"), value: bind(\.white), range: 1...255, text: String(format: "%.0f", a.white),
                          typed: { $0 }, reset: { app.project?.layers[safe: i]?.maskAdjust?.white = 255 }, onBegin: { app.checkpoint() })
            LabeledSlider(tr("Dichte"), value: bind(\.density), range: 0...100, text: String(format: "%.0f %%", a.density),
                          typed: { $0 }, reset: { app.project?.layers[safe: i]?.maskAdjust?.density = 100 }, onBegin: { app.checkpoint() })
            LabeledSlider(tr("Verkleinern"), value: bind(\.choke), range: -50...50, text: String(format: "%+.0f px", a.choke),
                          typed: { $0 }, reset: { app.project?.layers[safe: i]?.maskAdjust?.choke = 0 }, onBegin: { app.checkpoint() })
            LabeledSlider(tr("Weiche Kante"), value: bind(\.feather), range: 0...100, text: String(format: "%.0f px", a.feather),
                          typed: { $0 }, reset: { app.project?.layers[safe: i]?.maskAdjust?.feather = 0 }, onBegin: { app.checkpoint() })
        }
    }

    private func maskBinding(_ i: Int, _ kp: WritableKeyPath<MaskAdjust, Double>) -> Binding<Double> {
        Binding { app.project?.layers[safe: i]?.maskAdjust?[keyPath: kp] ?? MaskAdjust()[keyPath: kp] }
            set: { v in
                var m = app.project?.layers[safe: i]?.maskAdjust ?? MaskAdjust()
                m[keyPath: kp] = v
                app.project?.layers[safe: i]?.maskAdjust = m.isIdentity ? nil : m
            }
    }

    @ViewBuilder
    private func curveSection(_ i: Int, _ l: Layer) -> some View {
        let changed = l.curves.map { !$0.isIdentity } ?? false
        Panel(tr("Kurve") + (changed ? " ●" : ""), icon: "point.topleft.down.to.point.bottomright.curvepath",
              id: "combine.curve",
              help: tr("Nur diese Ebene (Schnittmaske): Saumton mit der Pipette greifen und anheben, bis kein Übergang mehr zu sehen ist. Diese und alle darunter: wirkt auf das Bild bis zu dieser Ebene, z. B. um den Fokusstapel an den Himmel darüber anzugleichen. Der Tonbereich beschränkt die Kurve auf bestimmte Helligkeiten."),
              expanded: false, accessory: {
            IconToggle("eyedropper", tr("Pipette"), isOn: $model.pickCurve)
            if l.curves != nil || l.curveRange != nil {
                IconButton("arrow.counterclockwise", tr("Kurve zurücksetzen")) {
                    app.checkpoint()
                    app.project?.layers[safe: i]?.curves = nil
                    app.project?.layers[safe: i]?.curveRange = nil
                }
            }
        }) {
            IconRow("square.3.layers.3d.down.right", tr("Wirkt auf")) {
                CompactMenu(selection: Binding { l.curveBelow == true }
                            set: { app.checkpoint(); app.project?.layers[safe: i]?.curveBelow = $0 ? true : nil },
                            values: [false, true]) { Text($0 ? tr("Diese und alle darunter") : tr("Nur diese Ebene")) }
            }
            Picker("", selection: $model.curveChannel) {
                ForEach(0..<4, id: \.self) { Text(Curves.channels[$0]).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            CurveEditor(points: Binding { app.project?.layers[safe: i]?.curves?.points[model.curveChannel] ?? [[0, 0], [1, 1]] }
                        set: { v in
                            var c = app.project?.layers[safe: i]?.curves ?? Curves()
                            c.points[model.curveChannel] = v
                            app.project?.layers[safe: i]?.curves = c
                        },
                        selected: $model.curvePoint,
                        color: [Color.primary, .red, .green, .blue][model.curveChannel], onBegin: { app.checkpoint() })
                .frame(height: 200)
            BlendIfBar(title: tr("Tonbereich"),
                       values: Binding { app.project?.layers[safe: i]?.curveRange ?? BlendIf.open }
                       set: { app.project?.layers[safe: i]?.curveRange = $0 == BlendIf.open ? nil : $0 },
                       onBegin: { app.checkpoint() })
        }
    }

    private func panoControls(_ i: Int, _ pn: LayerPano, _ p: Project) -> some View {
        Panel(tr("Panorama"), icon: "pano", id: "combine.pano",
              help: tr("Nähte werden automatisch gelegt (jedes Pixel aus der mittigsten Aufnahme, mehrbandig überblendet). Zuschnitt in „Export“: automatisch auf den gültigen Bereich, Seitenverhältnis frei.")) {
            HStack(spacing: 6) {
                IconPicker(selection: Binding { pn.projection } set: { v in
                    let f = p.frame(pn.members.first?.frameID ?? p.layers[i].frameID)
                    let aspect = f.map { Double($0.info.height) / Double(max($0.info.width, 1)) } ?? 1.5
                    app.project?.layers[safe: i]?.pano?.setProjection(v, imageAspect: aspect)
                }, items: [(.spherical, "globe", tr("Kugelförmig")),
                           (.cylindrical, "cylinder", tr("Zylindrisch"))],
                           onChange: { app.checkpoint() })
                Spacer()
                Text(String(format: "%d · %.0f° × %.0f°", pn.members.count,
                            (pn.maxX - pn.minX) * 180 / .pi,
                            (pn.projection == .cylindrical ? 2 * atan((pn.maxY - pn.minY) / 2) : pn.maxY - pn.minY) * 180 / .pi))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    .tip(tr("Aufnahmen · Bildwinkel"))
            }
        }
    }

    private func stackControls(_ i: Int, _ s: LayerStack, _ p: Project) -> some View {
        Panel(tr("Stapel · \(s.mode.title)"), icon: "square.stack.3d.up", id: "combine.stack",
              help: {
                  switch s.mode {
                  case .mean: tr("Mittelwert: simulierte Langzeitbelichtung, Wasser wird weich.")
                  case .median: tr("Median: wie Mittelwert, aber Ausreißer (Möwen, Menschen, einzelne Gischt) verschwinden.")
                  case .maximum: tr("Maximum: hellster Wert je Pixel, Schaumspuren und Gischt sammeln sich.")
                  case .hdr: tr("HDR: Belichtungsreihe zu einem Bild mit großem Umfang (vor der Entwicklung). Danach in „Entwickeln“ Lichter runter, Tiefen hoch. Am besten mit RAW-Dateien.")
                  case .clipped: tr("Ohne Ausreißer: Mittelwert, bei dem Satelliten, Flugzeuge und Meteore herausfallen – für den Sternenhimmel.")
                  }
              }()) {
            IconPicker(selection: Binding { s.mode } set: { app.project?.layers[safe: i]?.stack?.mode = $0 },
                       items: [(.mean, "water.waves", tr("Mittelwert")),
                               (.median, "person.slash", tr("Median")),
                               (.maximum, "sparkle", tr("Maximum")),
                               (.hdr, "camera.aperture", "HDR"),
                               (.clipped, "sparkles", tr("Ohne Ausreißer"))],
                       onChange: { app.checkpoint() })
                .padding(.bottom, 2)
            ForEach(Array(s.members.enumerated()), id: \.offset) { k, m in
                Toggle(isOn: Binding { m.included } set: { v in
                    app.checkpoint()
                    // Mindestens eine Aufnahme bleibt im Stapel.
                    if v || s.includedCount > 1 { app.project?.layers[safe: i]?.stack?.members[k].included = v }
                }) {
                    HStack(spacing: 6) {
                        if let f = p.frame(m.frameID) {
                            ThumbnailImage(url: f.url, size: 160).frame(width: 36, height: 24)
                            Text(f.info.fileName).lineLimit(1).truncationMode(.middle)
                            Text(f.info.exposureText).foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 11))
                }
                .controlSize(.small)
            }
        }
    }

    private func skyMask(_ i: Int, foreground: Bool) {
        guard let p = app.project else { return }
        let l = p.layers[i]
        app.checkpointMask(l.id)
        do {
            try app.engine.applySkyMask(p, layer: l.id, foreground: foreground)
            app.project?.layers[safe: i]?.hasMask = true
            app.maskRevision += 1
            model.message = (foreground ? tr("Vordergrund") : tr("Himmel")) + tr(" als Maske – Kanten mit „Maske verfeinern“ (verkleinern/erweitern) anpassen")
        } catch {
            model.message = error.localizedDescription
        }
    }

    private func maskOp(_ i: Int, _ op: () -> Void) {
        guard let l = app.project?.layers[safe: i] else { return }
        app.checkpointMask(l.id)
        op()
        app.project?.layers[safe: i]?.hasMask = true
        app.maskRevision += 1
    }
}
