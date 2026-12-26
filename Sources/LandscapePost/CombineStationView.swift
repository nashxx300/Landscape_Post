import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI

/// Ansichten in Station 3: Ergebnis, Vorher (nur die Basis), Maske, Differenz (Ausrichtung prüfen) und die
/// Ebene allein (Quelle).
enum CombineDisplay: String, CaseIterable, Identifiable {
    case image = "Ergebnis"
    case before = "Vorher"
    case overlay = "Maske rot"
    case mask = "Maske s/w"
    case overlap = "Überlagern"
    case edges = "Kanten"
    case difference = "Differenz"
    case source = "Ebene allein"
    var id: String { rawValue }

    /// Vorn in der Ansichtsleiste; die übrigen stehen unter „Weitere“.
    static let primary: [CombineDisplay] = [.image, .before, .overlay, .source]
    static let more: [CombineDisplay] = allCases.filter { !primary.contains($0) }

    /// Name in der Ansichtsleiste.
    var title: String {
        switch self {
        case .overlay: tr("Maske")
        case .source: tr("Ebene")
        default: loc(rawValue)
        }
    }

    /// Taste, die die Ansicht schaltet.
    var command: CommandID? {
        switch self {
        case .mask: .toggleMaskBlackWhite
        case .difference: .toggleDifference
        default: nil
        }
    }

    /// Ansichten, die eine Ebene mit Maske brauchen.
    var needsUpperLayer: Bool { self == .overlay || self == .mask || self == .overlap || self == .edges || self == .difference }
}

/// Station 3: Ebenen, Ausrichtung, Fokus-Stack als Masken, Belichtungsreihe, Momentpinsel, Stapel.
struct CombineStationView: View {
    @Bindable var app: AppModel
    @State private var model = CombineModel()
    @State private var confirmRebuild = false
    /// Gewählte Verrechnung, die erst nach Rückfrage gilt (vorhandene Ebenen und Masken gehen verloren).
    @State private var pendingMethod: CombineMethod?
    /// Bilder werden über das Ebenen-Panel gezogen.
    @State private var dropTargeted = false
    @State private var zoom = CanvasZoom()

    /// Abgelegte Dateien; ist ein im Streifen markiertes Bild dabei, kommen alle markierten mit.
    private func droppedFiles(_ urls: [URL]) -> [URL] {
        let files = urls.filter(\.isFileURL)
        guard files.contains(where: { app.stripMarked.contains(SessionStrip.key($0)) }) else { return files }
        let marked = app.library.filteredPhotos.map(\.url).filter { app.stripMarked.contains(SessionStrip.key($0)) }
        return files + marked.filter { u in !files.contains { SessionStrip.key($0) == SessionStrip.key(u) } }
    }

    // In Abschnitten: Eine einzige lange Kette überfordert die Typprüfung von Xcode 26.
    var body: some View {
        station
            .alert("Verrechnung ändern?", isPresented: Binding { pendingMethod != nil } set: { if !$0 { pendingMethod = nil } },
                   presenting: pendingMethod) { m in
                Button("Abbrechen", role: .cancel) { pendingMethod = nil }
                Button("„\(m.title)“ und neu aufbauen", role: .destructive) {
                    pendingMethod = nil
                    setMethod(m, build: true)
                }
            } message: { m in
                Text("Die Rollen aller Aufnahmen werden auf „\(m.title)“ gesetzt und die Ebenen neu aufgebaut. Gemalte Masken werden dabei ersetzt – ⌘Z holt die bisherigen Ebenen samt Masken zurück.")
            }
            .confirmationDialog("Ebenen neu aufbauen?", isPresented: $confirmRebuild) {
                Button("Neu aufbauen", role: .destructive) { model.build(app) }
            } message: {
                Text("Ausrichtung und Masken werden neu berechnet; manuell ausgerichtete Ebenen behalten ihre Lage. Gemalte Masken werden dabei ersetzt – ⌘Z holt die bisherigen Ebenen samt Masken zurück.")
            }
    }

    /// Rechnet neu, sobald sich Variante, Ausrichten, Masken, Ansicht oder gewählte Ebene ändern.
    private var station: some View {
        panes
            .onChange(of: app.project) {
                model.endWarpingIfImpossible(app)
                model.render(app); model.refreshStats(app); model.checkPanorama(app)
                if model.aligning { model.updateResiduals(app) }
            }
            .onChange(of: model.aligning) {
                zoom.pending = nil   // die neue Bildfläche beginnt eingepasst
                if !model.aligning { model.warping = false }
                model.render(app); if model.aligning { model.updateResiduals(app) }
            }
            .onChange(of: model.alignMode) { model.render(app) }
            .onChange(of: model.alignMix) { model.render(app) }
            .onChange(of: model.blinkBase) { model.render(app) }
            .onChange(of: model.showResidual) { model.render(app) }
            .onChange(of: model.pickingPoints) { model.pendingBase = nil; model.render(app) }
            .onChange(of: model.residuals) { if model.showResidual { model.render(app) } }
            .onChange(of: app.maskRevision) { model.render(app); model.refreshStats(app) }
            .onChange(of: model.display) { model.render(app) }
            .onChange(of: model.selectedLayer, initial: true) {
                // Andere Ebene: das Gitter wechselt mit, Auswahl und Zug gehören zur alten.
                model.warpNode = nil; model.warpDrag = nil
                model.endWarpingIfImpossible(app)
                model.render(app)
                // Der Streifen markiert die Aufnahme der gewählten Ebene.
                if let p = app.project, let l = p.layers.first(where: { $0.id == model.selectedLayer }),
                   let f = p.frame(l.frameID) { app.currentFrame = f.url }
            }
    }

    /// Werkzeugspalten und Bild; reagiert auf Wünsche der App und auf das Verformen.
    private var panes: some View {
        let docks = DockVisibility.shared
        let context = ToolContext(onLayer: false, specialLayer: false)
        return HSplitView {
            if let left = docks.dock(.left, of: .combine, context: context) { column(left, .left, context) }
            WithSessionStrip(app: app) { canvas }
            if let right = docks.dock(.right, of: .combine, context: context) { column(right, .right, context) }
        }
        .dockDropZones(.combine, context: context)
        .onAppear { appear() }
        .onChange(of: app.frameRequest) { showRequestedFrame() }
        .onChange(of: app.buildRequest) { old, new in if new > old { requestBuild() } }
        .onChange(of: app.projectURL) { model.warping = false }
        .onDisappear { model.warping = false }
        .onChange(of: model.warping) { model.render(app) }
        .onChange(of: model.warpNode) { model.render(app) }
    }

    /// Beim Öffnen der Station: Startwünsche erfüllen, eine Ebene wählen und rechnen.
    private func appear() {
        if CombineModel.buildOnAppear {
            CombineModel.buildOnAppear = false
            if app.project?.layers.isEmpty == true { model.build(app) }
        }
        applyLaunchAlign()
        if let p = app.project, !p.layers.contains(where: { $0.id == model.selectedLayer }) {
            model.selectedLayer = CombineModel.defaultLayer(p)
        }
        showRequestedFrame()
        model.render(app)
        model.refreshStats(app, now: true)
        model.checkPanorama(app)
    }

    /// Startparameter `--align` samt Zusätzen (UI-Tests), nur beim ersten Öffnen.
    private func applyLaunchAlign() {
        guard let m = CombineModel.launchAlign else { return }
        CombineModel.launchAlign = nil
        model.alignMode = m
        model.showResidual = CombineModel.launchResidual
        model.aligning = true
        if CombineModel.launchManual { model.setManual(true, app) }
        if CombineModel.launchPoints { model.pickingPoints = true }
        if CombineModel.launchWarp {
            // Die Ebene steht erst gleich fest (Auswahl unten).
            model.warpDensity = CombineModel.launchDensity
            DispatchQueue.main.async { model.setWarping(true, app) }
        }
        for (k, d) in CombineModel.launchDrags.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(k)) {
                guard let o = model.output else { return }
                let W = Double(o.width), H = Double(o.height)
                model.alignStroke(.began, CGPoint(x: d[0] * W, y: d[1] * H), app)
                model.alignStroke(.moved, CGPoint(x: (d[0] + d[2]) / 2 * W, y: (d[1] + d[3]) / 2 * H), app)
                model.alignStroke(.ended, CGPoint(x: d[2] * W, y: d[3] * H), app)
            }
        }
    }

    /// „Ebenen aufbauen“ aus Werkzeugleiste oder Titelleiste; vorhandene Ebenen erst nach Rückfrage ersetzen.
    private func requestBuild() {
        guard let p = app.project, !model.isBuilding else { return }
        if p.layers.isEmpty { model.build(app) } else { confirmRebuild = true }
    }

    /// Klick im Streifen auf eine Aufnahme der offenen Serie: deren Ebene wählen.
    private func showRequestedFrame() {
        guard let u = app.frameRequest else { return }
        app.frameRequest = nil
        let key = SessionStrip.key(u)
        guard let p = app.project, let f = p.frames.first(where: { SessionStrip.key($0.url) == key }) else { return }
        let layer = p.layers.first { $0.frameID == f.id && $0.stack == nil && $0.pano == nil }
            ?? p.layers.first { l in
                l.stack?.members.contains { $0.frameID == f.id } == true || l.pano?.members.contains { $0.frameID == f.id } == true
            }
        if let layer {
            model.selectedLayer = layer.id
        } else {
            model.flash(p.layers.isEmpty ? tr("Noch keine Ebenen – erst aufbauen.") : tr("\(f.info.fileName) hat keine eigene Ebene."))
        }
    }

    /// Bildfläche rechts (beim Ausrichten mit Vergleich und Lupen).
    private var canvas: some View {
        WithToolbar { toolbar } content: {
            if model.aligning && !(app.project?.layers.isEmpty ?? true) {
                AlignStrip(app: app, model: model)
                HStack(spacing: 0) {
                    // Klick setzt einen Prüfpunkt; Leertaste halten = verschieben.
                    MetalImageView(texture: model.output,
                                   compare: model.alignMode == .split ? model.alignCompareTexture : nil,
                                   tool: .drag,
                                   onStroke: { phase, pt in model.alignStroke(phase, pt, app) },
                                   onKey: { model.handleKey($0, app) },
                                   marks: model.alignMarks(app), zoomController: zoom)
                        .meshHandles(grab: { model.warpGrab = $0 }, reset: { model.resetNode($0, app) })
                        .compareLabels(tr("Basis"), tr("Ebene"))
                    AlignLoupes(model: model)
                }
                AlignBar(app: app, model: model)
            } else {
                ZStack {
                    MetalImageView(texture: model.output,
                                   tool: model.tool == .move && canPaint ? .drag : (model.tool == .brush && canPaint ? .brush(radius: model.brush.radius / app.engine.fullScale) : .pan),
                                   onStroke: { phase, pt in model.stroke(phase, pt, app) },
                                   onKey: { model.handleKey($0, app) },
                                   brushSettings: { AnyView(brushSettings) }, brush: $model.brush,
                                   marks: model.tool == .move ? model.elementMarks(app) : nil, zoomController: zoom)
                    if let p = app.project, p.layers.isEmpty { emptyState(p) }
                }
                viewBar
                if showMomentStrip { momentStrip }
            }
            Divider()
            statusBar
        }
        .frame(minWidth: 500)
    }

    // MARK: Leerer Zustand: was „Aufbauen“ tun wird

    private func emptyState(_ p: Project) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(CombineMethod.current(p).title, systemImage: CombineMethod.current(p).symbol).font(.title2.bold())
            Text("Aus den \(p.frames.count) Aufnahmen entsteht ein Bild. Dabei passiert Folgendes:")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GuideList(items: CombineGuide.plan(p))
            Hint(tr("Passt die Verrechnung nicht, im Werkzeug „Verrechnung“ eine andere wählen. Einzelne Rollen lassen sich in „Entwickeln“\(CommandID.station2.hint) ändern."))
            HStack {
                Spacer()
                if model.isBuilding {
                    ProgressView().controlSize(.small)
                    Text(model.message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Button(CombineMethod.current(p) == .panorama ? "Panorama zusammensetzen" : "Ebenen aufbauen") { model.build(app) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isBuilding)
            }
        }
        .frame(maxWidth: 460)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Ansichtsleiste unter dem Bild

    private var selectedName: String {
        guard let p = app.project, let id = model.selectedLayer, let l = p.layers.first(where: { $0.id == id }) else { return "–" }
        return CombineGuide.title(l, p)
    }

    /// Pinsel nur, wenn eine Ebene über der Basis gewählt ist (die Basis hat keine Maske).
    private var canPaint: Bool { !(app.project?.layers.isEmpty ?? true) && !selectedIsBase }

    private var selectedIsBase: Bool { model.selectedLayer == nil || model.selectedLayer == app.project?.layers.first?.id }

    /// Was die aktuelle Ansicht zeigt, kurz (passt neben die Ansichtswahl).
    private var legend: String {
        let name = "„\(selectedName)“"
        let noMask = tr("Die Basis hat keine Maske – im Werkzeug „Ebenen“ eine andere Ebene wählen")
        switch model.display {
        case .image:
            return model.covered < 0.999 ? tr("Dunkler Rand fällt beim Export weg") : tr("Alle sichtbaren Ebenen zusammen")
        case .before: return tr("Nur die Basis, ohne die Ebenen darüber")
        case .overlay: return selectedIsBase ? noMask : tr("Rot = hier wirkt \(name) nicht")
        case .mask: return selectedIsBase ? noMask : tr("Maske von \(name): weiß = sichtbar, schwarz = ausgeblendet")
        case .overlap: return selectedIsBase ? tr("Für die Basis gibt es keine Überlagerung – andere Ebene wählen") : tr("50 % Überlagerung von \(name) und Basis (Helligkeit angeglichen)")
        case .edges: return selectedIsBase ? tr("Für die Basis gibt es keine Kantenansicht – andere Ebene wählen") : tr("Kanten: Basis grün, \(name) magenta – deckungsgleich = weiß")
        case .difference: return selectedIsBase ? tr("Für die Basis gibt es keine Differenz – andere Ebene wählen") : tr("Differenz \(name) zur Ebene darunter: schwarz = deckungsgleich, helle Kanten = Versatz")
        case .source: return tr("\(name) allein, ohne Maske")
        }
    }

    /// Tooltip der Legende: die Einzelheiten.
    private var legendDetail: String {
        if model.display == .image, model.covered < 0.999 {
            return String(format: tr("Abgedunkelt ist, was nicht alle Ebenen abdecken. Dieser Rand fällt beim Export weg, %.0f %% des Bildes bleiben."), model.covered * 100)
        }
        if model.display == .overlay, !selectedIsBase {
            return tr("Rot: Hier ist die Ebene ausgeblendet. Ohne Rot wirkt sie. In „Licht & Farbe“ ist es umgekehrt, dort markiert Rot, wo eine Anpassung wirkt.")
        }
        return legend
    }

    private var viewBar: some View {
        HStack(spacing: 10) {
            Picker("Ansicht", selection: $model.display) {
                ForEach(CombineDisplay.primary) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Menu {
                Picker("Ansicht", selection: $model.display) {
                    ForEach(CombineDisplay.more) { d in Text(d.title + (d.command?.hint ?? "")).tag(d) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(CombineDisplay.more.contains(model.display) ? model.display.title : tr("Weitere"))
                    .font(.system(size: 11))
            }
            .controlSize(.small)
            .fixedSize()
            Text(legend)
                .font(.system(size: 11))
                .foregroundStyle(model.display.needsUpperLayer && selectedIsBase ? Color.orange : Color.secondary)
                .lineLimit(1).truncationMode(.tail)
                .tip(legendDetail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }

    /// Unterste Zeile wie in Licht & Farbe: Zoom, Meldung, Bildgröße.
    private var statusBar: some View {
        HStack(spacing: 8) {
            ZoomControls(zoom: zoom)
            Divider().frame(height: 12)
            // Beim Ausrichten zeigt dessen Leiste die Meldung.
            if !model.message.isEmpty, !model.aligning {
                Text(model.message).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .tip(model.message)
            }
            Spacer(minLength: 4)
            if model.isBuilding { ProgressView().controlSize(.mini) }
            if let o = model.output {
                Text("\(String(o.width)) × \(String(o.height))")
                    .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    .tip(String(format: tr("Rechenzeit %.0f ms"), model.renderMillis))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.bar)
    }

    /// Leiste über dem Bild wie in den anderen Stationen: Werkzeuge im Bild und Pinsel links, Ausrichten, Verlauf
    /// und Aufbauen rechts. Reihenfolge und Auswahl gehören zum Arbeitsbereich.
    private var toolbar: some View {
        ItemBar(station: .combine, hidden: showMomentStrip ? [] : [.momentBrush], view: toolbarItem)
    }

    @ViewBuilder
    private func toolbarItem(_ item: ToolbarItemID) -> some View {
        let empty = app.project?.layers.isEmpty ?? true
        switch item {
        case .hand: toolToggle(.hand, item, tr("Hand\(CommandID.toolHand.hint)"))
        case .brush: toolToggle(.brush, item, tr("Maske malen\(CommandID.toolBrush.hint)"))
        case .moveLayer: toolToggle(.move, item, item.title)
        case .maskColor:
            Button { model.brush.white.toggle() } label: {
                Label(model.brush.white ? "Einblenden" : "Ausblenden", systemImage: model.brush.white ? "circle.fill" : "circle")
                    .font(.caption)
            }
            .controlSize(.small)
            .tip(tr("Malfarbe tauschen\(CommandID.swapColor.hint)"))
        case .momentBrush:
            IconToggle(item.icon, tr("Momentpinsel: Ebenen darüber weichen"), isOn: $model.clearAbove)
        case .brushSettings: brushPopover
        case .align:
            IconToggle(item.icon, CommandID.toggleAlign.tooltip, isOn: $model.aligning)
                .disabled((app.project?.frames.count ?? 0) < 2 || empty)
        case .before: displayToggle(.before, item, empty)
        case .maskOverlay: displayToggle(.overlay, item, empty)
        case .difference: displayToggle(.difference, item, empty)
        case .source: displayToggle(.source, item, empty)
        case .status: StatusButtons(app: app)
        case .undo: IconButton(item.icon, CommandID.undo.tooltip) { app.undo() }.disabled(!app.canUndo)
        case .redo: IconButton(item.icon, CommandID.redo.tooltip) { app.redo() }.disabled(!app.canRedo)
        case .build:
            Button {
                requestBuild()
            } label: {
                Label(empty ? "Aufbauen" : "Neu aufbauen", systemImage: item.icon).font(.caption)
            }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
            .disabled(model.isBuilding)
            .tip(empty ? tr("Ebenen aufbauen") : tr("Ebenen neu aufbauen"))
        default: EmptyView()
        }
    }

    private func toolToggle(_ t: CombineTool, _ item: ToolbarItemID, _ help: String) -> some View {
        IconToggle(item.icon, help, isOn: Binding { model.tool == t } set: { _ in model.tool = t })
    }

    /// Ansicht an, noch ein Klick zurück zum Ergebnis; beim Ausrichten gelten dessen eigene Ansichten.
    private func displayToggle(_ d: CombineDisplay, _ item: ToolbarItemID, _ empty: Bool) -> some View {
        IconToggle(item.icon, item.command?.tooltip ?? item.title,
                   isOn: Binding { model.display == d } set: { model.display = $0 ? d : .image })
            .disabled(empty || model.aligning)
    }

    @State private var showBrush = false
    private var brushSettings: BrushSettings {
        BrushSettings(brush: $model.brush,
                      presets: [(tr("Hart (Fokus)"), 1, 1), (tr("Weich (Himmel)"), 0, 1), (tr("Weich 30 %"), 0, 0.3)],
                      hint: tr("Rechtsklick ins Bild · rechts ziehen: ↔ Größe, ↕ Härte · \(CommandID.brushSmaller.keyText) \(CommandID.brushLarger.keyText) Größe · \(CommandID.swapColor.keyText) Farbe tauschen · Leertaste halten = verschieben"))
    }
    private var brushPopover: some View {
        Button {
            showBrush.toggle()
        } label: {
            BrushButtonLabel(brush: model.brush)
        }
        .controlSize(.small)
        .tip(BrushButtonLabel.tooltip(model.brush))
        .popover(isPresented: $showBrush) { brushSettings.labelStyle(.automatic) }
    }

    // MARK: Momentleiste

    /// Nur bei Seascapes: Aufnahmen mit Rolle Welle oder Wasser (dazu ein Stapel als weiterer Moment).
    private var showMomentStrip: Bool {
        guard let p = app.project, p.layers.count > 1 else { return false }
        return p.layers.dropFirst().contains { $0.stack == nil && [.wave, .water].contains(p.frame($0.frameID)?.role) }
    }

    private func isMomentLayer(_ l: Layer, _ p: Project) -> Bool {
        l.stack != nil || [.wave, .water].contains(p.frame(l.frameID)?.role)
    }

    /// Momente als Karten: Klick = daraus malen.
    private var momentStrip: some View {
        let p = app.project!
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Momente einmalen").font(.caption.bold())
                Text("1. Moment anklicken  2. mit dem weichen Pinsel über die Stelle malen, an der diese Welle erscheinen soll  ·  \(CommandID.toggleSource.keyText) = Moment allein ansehen")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(p.layers.dropFirst().filter { isMomentLayer($0, p) }, id: \.id) { l in
                        momentCard(l, p)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .background(.bar)
    }

    private func momentCard(_ l: Layer, _ p: Project) -> some View {
        let f = p.frame(l.frameID)
        let selected = model.selectedLayer == l.id
        let c = model.maskStats[l.id]?.coverage ?? 0
        return Button {
            model.chooseMoment(l.id)
        } label: {
            VStack(spacing: 2) {
                if let f { ThumbnailImage(url: f.url, size: 300).frame(width: 120, height: 80) }
                HStack(spacing: 3) {
                    Image(systemName: l.stack != nil ? "square.stack.3d.up" : (f?.role.symbol ?? "photo"))
                    Text(l.stack.map { tr("Stapel \($0.includedCount)") } ?? f?.info.exposureText ?? "")
                        .lineLimit(1)
                }
                .font(.caption2)
                Text(c < 0.003 ? tr("nicht eingemalt") : String(format: tr("eingemalt · %.0f %%"), max(1, c * 100)))
                    .font(.caption2)
                    .foregroundStyle(c < 0.003 ? Color.secondary : Color.green)
            }
            .padding(4)
            .background(selected ? Color.accentColor.opacity(0.35) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
            .opacity(l.visible ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .tip(tr("Moment wählen"))
    }

    // MARK: Werkzeugspalte: Verrechnung, Überblick, Ebenen, gewählte Ebene

    /// Spalte aus dem Arbeitsbereich (Standard rechts wie in den anderen Stationen); Bilder darauf gezogen werden
    /// Ebenen.
    private func column(_ dock: Dock, _ side: DockID, _ context: ToolContext) -> some View {
        DockColumn(station: .combine, side: side, dock: dock, context: context, content: tool)
            .dockWidth(dock)
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 3).padding(2) } }
            .dropDestination(for: URL.self) { urls, _ in
                let files = droppedFiles(urls)
                guard !files.isEmpty, app.project != nil, !model.isBuilding else { return false }
                model.addFrames(files, app)
                return true
            } isTargeted: { dropTargeted = $0 }
    }

    /// Inhalt eines Werkzeugs aus dem Layout. Alle vier bringen ihre Höhe selbst mit: Verrechnung und Überblick so
    /// hoch wie nötig, die Ebenenliste nach Zahl der Ebenen, die gewählte Ebene den Rest.
    @ViewBuilder
    private func tool(_ t: ToolID) -> some View {
        if let p = app.project {
            switch t {
            case .combineMethod:
                VStack(alignment: .leading, spacing: 0) {
                    methodPanel(p)
                    if CombineMethod.current(p) == .timeBlend && !p.layers.isEmpty { CombineTimeBlendPanel(app: app, model: model) }
                }
                .padding(.horizontal, 12)
                .fixedSize(horizontal: false, vertical: true)
            case .combineOverview:
                if !p.layers.isEmpty {
                    ScrollView { overview(p).padding(.horizontal, 12) }
                        .frame(maxHeight: 230)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .combineLayers:
                if p.layers.isEmpty {
                    Hint(tr("Noch keine Ebenen: „Ebenen aufbauen“ oder Bilder aus dem Streifen hierher ziehen."))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    CombineLayerList(app: app, model: model, project: p)
                }
            case .combineLayer:
                selectedLayer.frame(maxHeight: .infinity)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var selectedLayer: some View {
        if let id = model.selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) {
            ScrollView {
                CombineLayerControls(app: app, model: model, project: p, index: i)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
        } else if !(app.project?.layers.isEmpty ?? true) {
            Hint(tr("Ebene wählen, um Deckkraft, Maske, Kurve und Ausrichtung einzustellen."))
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Color.clear
        }
    }

    // MARK: Verrechnung

    /// Wahl der Verrechnung, immer sichtbar: Panorama, Fokus-Stacking, Belichtungsreihe, Stapel, Momente.
    private func methodPanel(_ p: Project) -> some View {
        let current = CombineMethod.current(p)
        let choices = CombineMethod.allCases.filter { $0 != .mixed || current == .mixed }
        return Panel(tr("Verrechnung"), icon: "square.stack.3d.down.right", id: "combine.method",
                     help: tr("Wie die Aufnahmen zu einem Bild werden. Die Wahl setzt die Rollen aller Aufnahmen.")) {
            Picker("", selection: Binding { current } set: { chooseMethod($0) }) {
                ForEach(choices) { m in Label(m.title, systemImage: m.symbol).tag(m) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .disabled(model.isBuilding)
            .tip(tr("Verrechnung"))
            Hint(current.explanation)
            if model.panoSuspect, current != .panorama {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Die Aufnahmen zeigen verschiedene Ausschnitte – das sieht nach einem Panorama aus.")
                        .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                }
                Button("Panorama wählen") { chooseMethod(.panorama) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func chooseMethod(_ m: CombineMethod) {
        guard let p = app.project, m != CombineMethod.current(p), m != .mixed else { return }
        if p.layers.isEmpty {
            setMethod(m, build: false)
        } else if p.layers.count == 1 && p.layers[0].stack != nil {
            setMethod(m, build: true)
        } else {
            DispatchQueue.main.async { pendingMethod = m }
        }
    }

    private func setMethod(_ m: CombineMethod, build: Bool) {
        guard var p = app.project else { return }
        app.checkpointRebuild(p.layers.map(\.id))
        model.selectedLayer = nil
        m.apply(&p)
        app.project = p
        model.buildLog = []
        if build { model.build(app, undoable: false) }
    }

    /// Überblick nach dem Aufbauen: Aufgaben mit Häkchen, darunter das Protokoll.
    private func overview(_ p: Project) -> some View {
        Panel(tr("Nächste Schritte"), icon: "checklist", id: "combine.guide",
              help: tr("Was nach dem Aufbauen noch zu tun ist. Ein Klick auf eine Zeile wählt die passende Ebene.")) {
            let variant = app.projectURL?.standardizedFileURL.path ?? ""
            GuideList(items: CombineGuide.tasks(p, model.maskStats), checked: CombineChecks.shared.checked(variant),
                      toggle: { CombineChecks.shared.toggle($0, variant) }, go: { app.station = $0 }) { id in
                model.selectedLayer = id
                if model.display == .before { model.display = .image }
            }
            if let pano = p.layers.first(where: { $0.pano != nil })?.pano,
               let inliers = pano.pairInliers, pano.members.count >= 2 {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Panorama-Übergänge")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(0..<min(inliers.count, pano.members.count - 1), id: \.self) { i in
                        let a = p.frame(pano.members[i].frameID)?.info.fileName ?? "#\(i + 1)"
                        let b = p.frame(pano.members[i + 1].frameID)?.info.fileName ?? "#\(i + 2)"
                        let count = inliers[i]
                        let ok = count >= 15
                        HStack(spacing: 5) {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? .green : .orange)
                                .font(.system(size: 10))
                            Text("\(a) ↔ \(b)")
                                .lineLimit(1)
                                .truncationMode(.head)
                            Spacer()
                            Text("\(count) Pkt.")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 10.5))
                    }
                }
                .padding(.top, 6)
            }
            if !model.buildLog.isEmpty {
                DisclosureGroup("Protokoll des Aufbaus") {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(model.buildLog.indices, id: \.self) { Text(model.buildLog[$0]) }
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                }
                .font(.system(size: 11))
                .padding(.top, 4)
            }
        }
    }
}
