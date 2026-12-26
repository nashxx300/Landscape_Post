import AppKit
import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI

/// Ebenen & Masken: `selected` = gewählte Ebene, nil = Hintergrund. Alle Regler
/// wirken auf die gewählte Ebene; wer auf dem Hintergrund eine Maske malt, bekommt eine neue Ebene.
@MainActor @Observable
final class LightModel {
    /// Auswahl, Bereich und Ebenen-Befehle (LandscapeEditor).
    let layers: LayerEditor
    /// Gewählte Ebene, nil = Hintergrund.
    var selected: UUID? {
        get { layers.selected }
        set { layers.selected = newValue }
    }
    /// Worauf die Ebenen wirken: Composite (Licht & Farbe) oder die gewählte Aufnahme (Entwickeln).
    var scope: EditScope {
        get { layers.scope }
        set { layers.scope = newValue }
    }

    /// Werkzeuge und Interaktionen im Bild (LandscapeEditor).
    let canvas: CanvasEditor
    /// Zuletzt gerenderte Variante (für die Rückrufe des CanvasEditor).
    @ObservationIgnored private weak var app: AppModel?

    init(layers: LayerEditor) {
        self.layers = layers
        canvas = CanvasEditor(layers)
        if let c = UserDefaults.standard.array(forKey: Self.warmColorKey) as? [Double], c.count == 3,
           c.allSatisfy({ (0...1).contains($0) }) {
            canvas.warmColor = SIMD3(Float(c[0]), Float(c[1]), Float(c[2]))
        }
        layers.onSelect = { [weak self] sel in
            guard let self else { return }
            maskVisibility.selected(layer: sel != nil, repair: onRepairLayer)
            if message == Self.noMaskHint { message = "" }
        }
        canvas.imageSize = { [weak self] in self?.output.map { ($0.width, $0.height) } }
        canvas.belowImage = { [weak self] in self?.app.flatMap { self?.below($0) } }
        canvas.requestRender = { [weak self] in if let self, let app = self.app { self.render(app) } }
        canvas.onMaskEdited = { [weak self] in self?.maskEdited() }
    }

    private var onRepairLayer: Bool { layers.current?.kind == .repair }

    // Werkzeugzustand liegt im CanvasEditor; die Views binden weiter an diese Namen.
    var tool: LightTool { get { canvas.tool } set { canvas.tool = newValue } }
    var brush: Brush { get { canvas.brush } set { canvas.brush = newValue } }
    var tone: PaintTone { get { canvas.tone } set { canvas.tone = newValue } }
    /// Farbe von „Warm aufhellen“ (linear); bleibt über Neustarts erhalten.
    var warmColor: [Double] {
        get { [canvas.warmColor.x, canvas.warmColor.y, canvas.warmColor.z].map(Double.init) }
        set {
            canvas.warmColor = SIMD3(Float(newValue[0]), Float(newValue[1]), Float(newValue[2]))
            UserDefaults.standard.set(newValue, forKey: Self.warmColorKey)
        }
    }
    private static let warmColorKey = "dodgeBurnWarmColor"
    /// Vorgabe wieder gelten lassen (auch nach späteren Änderungen der Vorgabe).
    func resetWarmColor() {
        canvas.warmColor = PaintTone.warm.linear
        UserDefaults.standard.removeObject(forKey: Self.warmColorKey)
    }
    var pipetteMode: PipetteMode { get { canvas.pipetteMode } set { canvas.pipetteMode = newValue } }
    var pickCurve: Bool { get { canvas.pickCurve } set { canvas.pickCurve = newValue } }
    var curveChannel: Int { get { canvas.curveChannel } set { canvas.curveChannel = newValue } }
    var curvePoint: Int? { get { canvas.curvePoint } set { canvas.curvePoint = newValue } }
    var repairMode: RepairMode { get { canvas.repairMode } set { canvas.repairMode = newValue } }
    var repairByObject: Bool { get { canvas.repairByObject } set { canvas.repairByObject = newValue } }
    var sourcePoint: CGPoint? { get { canvas.sourcePoint } set { canvas.sourcePoint = newValue } }
    var manualOffset: [Double]? { get { canvas.manualOffset } set { canvas.manualOffset = newValue } }
    var grabbed: ShapeHandle? { get { canvas.grabbed } set { canvas.grabbed = newValue } }
    var message: String { get { canvas.message } set { canvas.message = newValue } }
    var isStroking: Bool { canvas.isStroking }

    var output: MTLTexture?
    /// Wann die Maske von selbst erscheint; bleibt über Neustarts erhalten.
    var maskAuto: MaskAutoDisplay {
        get { maskVisibility.auto }
        set {
            maskVisibility.setAuto(newValue, layer: layers.current != nil, repair: onRepairLayer)
            UserDefaults.standard.set(newValue.rawValue, forKey: "maskAutoDisplay")
        }
    }
    private var maskVisibility = MaskVisibility(
        auto: MaskAutoDisplay(rawValue: UserDefaults.standard.string(forKey: "maskAutoDisplay") ?? "") ?? .whileMasking)
    /// Gezeigte Ansicht; setzen = von Hand gewählt.
    var display: MaskDisplay { get { maskVisibility.display } set { maskVisibility.choose(newValue) } }
    /// Was das Bild gerade zeigt: wie `display`, beim Bedienen eines Reglers aber das Bild ohne Maske.
    var shownMask: MaskDisplay { maskVisibility.shown }
    @ObservationIgnored private var maskReturn: Task<Void, Never>?
    private static let noMaskHint = tr("Der Hintergrund hat keine Maske – erst eine Ebene wählen.")
    /// Vorher: Composite ohne Ebenen.
    var before = false { didSet { if before { split = false } } }
    /// Vorher/Nachher nebeneinander, getrennt durch einen verschiebbaren Schieber (links vorher).
    var split = false { didSet { if split { before = false } } }
    /// Vorher-Bild für den Schieber (nur solange `split` an ist).
    var compare: MTLTexture?
    var renderMillis = 0.0
    /// Farbwert (R, G, B, Luminanz) unter dem Mauszeiger im Bild.
    var hoverRGB: PixelReadout?
    /// Lichter rot, Tiefen blau (J).
    var clipping = false
    /// Eine Ebene wirkt auf das Motiv, im Bild wurde aber keins erkannt.
    private(set) var subjectMissing = false
    /// Dasselbe für den Himmel.
    private(set) var skyMissing = false
    /// Form der gewählten Ebene mit Anfassern (Radial, Verlauf, Glow), in Pixeln der Arbeitsfläche.
    var overlay: ShapeOverlay?
    /// Entwickelte Aufnahme in Entwickeln (Grundlage statt des Composites), ihr dekodiertes Bild
    /// (für die Himmelsmaske) und volle / Arbeitsauflösung.
    @ObservationIgnored var frameBase: MTLTexture?
    @ObservationIgnored var frameSky: MTLTexture?
    /// Vorher in Entwickeln: die Aufnahme unbearbeitet (fehlt sie noch, die entwickelte ohne Ebenen).
    @ObservationIgnored var frameBefore: MTLTexture?
    @ObservationIgnored var frameScale = 1.0

    private var base: MTLTexture?

    /// Trackpad-Drehung des Radialfilters.
    func rotateGesture(_ deg: Double, ended: Bool, _ app: AppModel) {
        self.app = app
        canvas.rotate(by: deg, ended: ended)
    }

    func index(_ app: AppModel) -> Int? { layers.index }

    // MARK: Rendern

    /// Woraus das Composite entsteht; nur wenn sich davon etwas ändert, wird es neu gerechnet.
    private struct CompositeInputs: Equatable {
        var layers: [Layer]
        var develop: DevelopSettings
        var frames: [Frame]
        var frameLayers: [Int]
        var maskRevision: Int
        var engine: ObjectIdentifier
    }
    private var baseInputs: CompositeInputs?


    /// Bausteine wie im Projekt, die gerade gezogene Ebene im aktuellen Zustand. Auf einer Aufnahme
    /// kommt der Hintergrund-Look (Farbbalance, Kurve, Tonwerte) obendrauf – wie später im Composite.
    private func stack(_ p: Project) -> [Adjustment] {
        let list: [Adjustment]
        switch scope {
        case .composite: list = p.lightStack
        case .frame: list = p[edits: scope] + (p.backgroundLook.isNeutral ? [] : [p.backgroundLook])
        }
        // Gerade gezogene Ebenen kommen ungestempelt dazu: erst danach stempeln.
        return p.stamped(canvas.withLive(list))
    }

    /// Rendern anfordern; mehrere Anforderungen hintereinander ergeben ein Rendern, gerechnet wird im Hintergrund
    /// (RenderScheduler).
    func render(_ app: AppModel) {
        self.app = app
        scheduler.request()
        canvas.refreshFills()
    }

    @ObservationIgnored private lazy var scheduler = RenderScheduler("Ebenen & Masken") { [weak self] in
        guard let self, let app = self.app else { return nil }
        return self.prepareRender(app)
    }

    /// Hauptthread: Eingaben einsammeln. Die gelieferte Arbeit rendert im Hintergrund und greift dabei nur auf die
    /// Engines und das hier Eingesammelte zu; ihr Abschluss setzt die Ausgabe wieder im Hauptthread.
    private func prepareRender(_ app: AppModel) -> RenderScheduler.Work? {
        guard let p = app.project else { output = nil; overlay = nil; return nil }
        let engine = app.engine, light = app.light
        let scope = scope
        var inputs: CompositeInputs?
        var cachedBase = base
        var sky: MTLTexture?, frameScale = 1.0, beforeTexture: MTLTexture?
        switch scope {
        case .composite:
            guard !p.layers.isEmpty else { output = nil; overlay = nil; return nil }
            let i = CompositeInputs(layers: p.layers, develop: p.develop, frames: p.frames,
                                    frameLayers: p.frames.flatMap(\.adjustments).map { light.revision($0.id) },
                                    maskRevision: app.maskRevision, engine: ObjectIdentifier(engine))
            if i != baseInputs { cachedBase = nil }
            inputs = i
        case .frame:
            guard let fb = frameBase else { output = nil; overlay = nil; return nil }
            cachedBase = fb
            beforeTexture = frameBefore
            sky = frameSky
            frameScale = self.frameScale
        }
        let before = before, split = split, clipping = clipping
        var view = LightView.result
        if let id = selected, index(app) != nil {
            switch shownMask {
            case .image: break
            case .overlay: view = .maskOverlay(id)
            case .mask: view = .maskOnly(id)
            }
        }
        let adjs = stack(p), editing = selected
        // Form der gewählten Ebene (Anfasser): Stand jetzt, Größe aus dem fertigen Bild.
        let shape = !before && shownMask != .mask && canvas.shapeEditable ? index(app).flatMap { canvas.adjustment(at: $0) } : nil
        return { [weak self] in
            let t0 = Date()
            var base = cachedBase, out: MTLTexture?, failure: String?
            do {
                if scope == .composite {
                    // Erst die CompositeEngine, dann die LightEngine (Reihenfolge der Sperren).
                    if base == nil { base = try engine.render(p) }
                    let full = engine.fullScale, mask = engine.compositeSkyMask(p)
                    light.withLock { light.fullScale = full; light.skyMaskOverride = mask }
                } else {
                    light.withLock { light.skyMaskOverride = nil; light.fullScale = frameScale }
                }
                if let base {
                    light.setSize(base.width, base.height)
                    if before {
                        out = beforeTexture ?? base
                    } else {
                        out = try light.apply(base, adjs, view: view, editing: editing, skySource: sky)
                        if clipping, let o = out { out = MetalContext.shared.clipWarning(o) }
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            let missing = !before && adjs.contains { $0.visible && $0.mask.subjectEnabled } && light.subjectFound == false
            let noSky = !before && adjs.contains { $0.visible && $0.mask.skyEnabled } && light.skyFound == false
            let millis = Date().timeIntervalSince(t0) * 1000
            return {
                guard let self else { return }
                if let failure { self.message = failure }
                guard let base else { return }
                self.base = base
                self.baseInputs = inputs
                if failure == nil {
                    self.output = out
                    self.compare = split && !before ? beforeTexture ?? base : nil
                    self.overlay = shape.flatMap { ShapeOverlay($0, width: base.width, height: base.height) }
                }
                self.renderMillis = millis
                if self.subjectMissing != missing { self.subjectMissing = missing }
                if self.skyMissing != noSky { self.skyMissing = noSky }
            }
        }
    }

    /// Bild unter der gewählten Ebene (für die Pipette); auf dem Hintergrund das Composite. In einer Gruppe
    /// das Bild, das innerhalb der Gruppe bei der Ebene ankommt.
    private func below(_ app: AppModel) -> MTLTexture? {
        guard let p = app.project, let base, let i = index(app) else { return base }
        let id = p[edits: scope][i].id
        return try? app.light.apply(base, stack(p), view: .below(id), skySource: scope == .composite ? nil : frameSky)
    }

    // MARK: Maske automatisch zeigen

    /// Maske wird gerade erstellt oder geändert: Overlay einblenden (außer bei „Nie“ oder s/w-Ansicht).
    func maskEdited() {
        if layers.current != nil { maskVisibility.edited(repair: onRepairLayer) }
    }

    /// Ein Regler oder Knopf wurde bedient: Overlay ausblenden, damit man das Bild beurteilen kann.
    func controlUsed() {
        guard !isStroking else { return }
        maskVisibility.controlUsed()
        maskReturn?.cancel()
        guard maskVisibility.suspended else { return }
        // Zurück, sobald die Maustaste los ist und kurz nichts mehr bedient wurde (Klicks und Eingaben zählen auch).
        maskReturn = Task { [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(100)) }
            while !Task.isCancelled && NSEvent.pressedMouseButtons & 1 != 0
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.maskVisibility.controlReleased()
        }
    }

    /// M und ⌥M: Maske der gewählten Ebene zeigen, bis sie wieder ausgeschaltet wird.
    private func toggleMask(blackWhite: Bool) {
        guard selected != nil else { message = Self.noMaskHint; return }
        if before { before = false }   // „Vorher“ zeigt keine Ebenen, also auch keine Maske
        if blackWhite { maskVisibility.toggleBlackWhite() } else { maskVisibility.toggle() }
    }

    // MARK: Ebenen

    func insert(_ a: Adjustment, _ app: AppModel) { layers.insert(a) }
    private func nextName(_ app: AppModel) -> String { layers.nextName() }

    func groupSelected(_ app: AppModel) { layers.groupSelected() }
    func addGroup(_ app: AppModel) { layers.addGroup() }
    func ungroupSelected(_ app: AppModel) { layers.ungroupSelected() }
    func moveIntoGroup(_ app: AppModel, group gid: UUID) { layers.moveIntoGroup(gid) }
    func toggleCollapsed(_ id: UUID, _ app: AppModel) { layers.toggleCollapsed(id) }

    /// Neue Anpassungsebene: leer (erst malen) oder gefüllt (wirkt aufs ganze Bild).
    func addLayer(filled: Bool, _ app: AppModel) { canvas.addLayer(filled: filled) }

    /// Neue gefüllte Ebene mit Himmelsmaske.
    func addSkyLayer(invert: Bool, _ app: AppModel) {
        layers.addSkyLayer(invert: invert)
        maskEdited()
    }

    /// Neue gefüllte Ebene auf dem erkannten Tier oder auf allem außer ihm.
    func addSubjectLayer(invert: Bool, _ app: AppModel) {
        layers.addSubjectLayer(invert: invert)
        maskEdited()
    }

    /// Spezialebene einfügen und das passende Werkzeug wählen.
    func addSpecial(_ kind: AdjustmentKind, _ app: AppModel) {
        canvas.addSpecial(kind, brightest: kind == .glow ? base.map { app.light.brightestPoint($0) } : nil)
    }

    func duplicate(_ app: AppModel, invert: Bool) { layers.duplicate(invert: invert) }
    func delete(_ app: AppModel) { layers.delete() }
    func move(_ app: AppModel, by d: Int) { layers.move(by: d) }
    func fillPaintMask(_ app: AppModel, white: Bool) { layers.fillPaintMask(white: white) }

    // MARK: Ziehen und Malen

    /// Zug im Bild (Maus/Trackpad, später Stift) → CanvasEditor.
    func stroke(_ e: PointerEvent, _ app: AppModel) {
        guard output != nil else { return }
        if before { before = false }   // „Vorher“ zeigt keine Ebenen: Der Strich bliebe unsichtbar
        self.app = app
        canvas.stroke(e)
    }

    /// Taste im Bild: über den Befehlskatalog (⌘-Kürzel erledigt die Menüleiste).
    func handleKey(_ e: NSEvent, _ app: AppModel) -> Bool {
        guard !e.modifierFlags.contains(.command) else { return false }
        // Zuschnitt beenden: Return oder Escape.
        if app.cropUI.active, e.keyCode == 36 || e.keyCode == 76 || e.keyCode == 53 {
            app.cropUI.finish()
            return true
        }
        // Zuschnitt: Pfeiltasten verschieben den Rahmen (Schritte wie in Kombinieren), statt zu blättern.
        let directions: [UInt16: (x: Double, y: Double)] = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)]
        if app.cropUI.active, let dir = directions[e.keyCode], e.modifierFlags.isDisjoint(with: [.command, .control]) {
            app.cropUI.nudge(app, x: dir.x, y: dir.y,
                             step: e.modifierFlags.contains(.shift) ? 10 : e.modifierFlags.contains(.option) ? 0.25 : 1)
            return true
        }
        if app.stepSessionStrip(e) { return true }
        return CommandID.matching(e, in: app.station.stationID).contains { perform($0, app) }
    }

    /// Führt einen Befehl aus: Werkzeuge und Ansicht hier, Ebenen im LayerEditor (mit passendem Werkzeug danach).
    /// Liefert false, wenn der Befehl in Ebenen & Masken nichts bedeutet.
    func perform(_ c: CommandID, _ app: AppModel) -> Bool {
        if app.cropUI.perform(c, app) { return true }
        if canvas.perform(c) { return true }
        switch c {
        case .toggleBefore: before.toggle()
        case .toggleSplit: split.toggle()
        case .toggleClipping: clipping.toggle()
        case .toggleMask: toggleMask(blackWhite: false)
        case .toggleMaskBlackWhite: toggleMask(blackWhite: true)
        case .newSkyLayer: addSkyLayer(invert: false, app)
        case .newNonSkyLayer: addSkyLayer(invert: true, app)
        case .newSubjectLayer: addSubjectLayer(invert: false, app)
        case .newBackgroundLayer: addSubjectLayer(invert: true, app)
        case .statusDone, .statusInProgress, .statusRejected: app.setEditLabel(c.statusLabel!)
        case .toggleGallery: SessionStripSettings.shared.gallery.toggle()
        default: return layers.perform(c)
        }
        return true
    }
}


/// Station 4: Ebenen über dem Composite.
/// Rechts dieselbe Werkzeugliste wie in Entwickeln; die gewählte Ebene bestimmt, worauf die Regler wirken.
struct LightStationView: View {
    @Bindable var app: AppModel
    @State private var develop = DevelopModel()
    @State private var category: InspectorCategory = .all

    var body: some View {
        let docks = DockVisibility.shared
        let context = EditTool.context(app, app.lightUI)
        // Histogramm und Kategorien stehen über der Spalte mit den Reglern (Standard rechts, gespiegelt links).
        let tools: DockID = ToolLayout.shared.station(.light).toolsOnLeft ? .left : .right
        return HSplitView {
            if let left = docks.dock(.left, of: .light, context: context) { column(left, .left, tools == .left, context) }
            WithToolbar { EditToolbar(app: app, station: .light) } content: {
                ToolOptionsBar(app: app, light: app.lightUI)
                WithSessionStrip(app: app) { LightCanvas(app: app, model: app.lightUI) }
            }
            .frame(minWidth: 500)
                .onAppear {
                    if app.lightUI.scope != .composite {
                        app.lightUI.scope = .composite
                        if app.lightUI.index(app) == nil { app.lightUI.selected = nil }
                        app.lightUI.render(app)
                    }
                }
            if let right = docks.dock(.right, of: .light, context: context) { column(right, .right, tools == .right, context) }
        }
        .dockDropZones(.light, context: context)
        // Nur für den Weißabgleich „wie aufgenommen“; gerendert wird hier das Composite.
        .onAppear { develop.latestProject = app.project; develop.refresh(app.project) }
    }

    @ViewBuilder
    private func column(_ dock: Dock, _ side: DockID, _ inspector: Bool, _ context: ToolContext) -> some View {
        if inspector {
            VStack(spacing: 0) {
                ScopeLine(app: app)
                if ViewElements.shared.histogram {
                    LiveHistogramPanel(light: app.lightUI, texture: app.lightUI.output)
                        .padding(.horizontal, 10)
                        .background(.bar)
                }
                // Eigene Reiter gliedern die Spalte schon; der Filter darüber ließe sie leer erscheinen.
                if dock.tabs.count == 1 { InspectorCategoryBar(selection: $category) }
                Divider()
                DockColumn(station: .light, side: side, dock: dock, context: context, 
                           filter: dock.tabs.count == 1 ? category.includes : { _ in true }, content: tool)
            }
            .locked(noLayers)
            .dockWidth(dock)
        } else {
            DockColumn(station: .light, side: side, dock: dock, context: context, content: tool).locked(noLayers).dockWidth(dock)
        }
    }

    /// Ohne Ebenen gibt es kein Bild: Die Werkzeuge bleiben an ihrem Platz, aber gesperrt.
    private var noLayers: Bool { app.project?.layers.isEmpty ?? true }

    private func tool(_ t: ToolID) -> some View {
        EditTool(app: app, develop: develop, light: app.lightUI, frameView: false, tool: t)
    }
}

/// Composite mit Ebenen, Werkzeugen und Pinsel (Station 4, und Station 2, sobald eine Ebene gewählt ist).
struct LightCanvas: View {
    @Bindable var app: AppModel
    @Bindable var model: LightModel
    @State private var zoom = CanvasZoom()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                MetalImageView(texture: model.output, compare: model.compare, tool: imageTool,
                               onStroke: stroke,
                               shape: app.cropUI.active ? nil : model.overlay,
                               onGrab: { model.grabbed = $0 },
                               onKey: { model.handleKey($0, app) },
                               onRotate: rotate,
                               crop: app.cropUI.editor(app),
                               cropped: app.cropUI.shown(app),
                               brushSettings: {
                                   AnyView(BrushSettings(brush: $model.brush, presets: model.brushPresets, hint: model.brushHint))
                               },
                               brush: $model.brush,
                               marks: app.cropUI.active ? nil : model.canvas.selectionMarks,
                               zoomController: zoom,
                               onHoverRGB: { model.hoverRGB = $0 })
                if model.scope == .composite, app.project?.layers.isEmpty ?? true {
                    StationEmptyState(title: tr("Noch keine Ebenen"),
                                      text: tr("Erst in „Kombinieren“ die Ebenen aufbauen.")) {
                        Button("Ebenen jetzt aufbauen") { app.buildLayersNow() }.buttonStyle(.borderedProminent)
                        Button("Zu Kombinieren") { app.station = .combine }
                    }
                }
            }
            Divider()
            statusBar
        }
        .onAppear { model.render(app) }
        .onDisappear { model.hoverRGB = nil; app.cropUI.finish() }
        .onChange(of: app.project) { model.render(app) }
        .onChange(of: app.maskRevision) { model.render(app) }
        .onChange(of: app.lightRevision) { model.render(app) }
        .onChange(of: model.shownMask) { model.render(app) }
        .onChange(of: model.clipping) { model.render(app) }
        .onChange(of: model.selected) { model.curvePoint = nil; model.render(app) }
        .onChange(of: model.before) { model.render(app) }
        .onChange(of: model.split) { model.render(app) }
        .onChange(of: model.tool) {
            if model.tool != .hand { app.cropUI.finish() }
            model.render(app)
        }
    }

    private var imageTool: ImageTool {
        if app.cropUI.active { return app.cropUI.straighten ? .drag : .pan }
        return switch model.tool {
        case .hand: .pan
        case .brush, .erase, .repair: .brush(radius: model.brush.radius / app.light.fullScale)
        case .linear, .radial, .pipette, .select: .drag
        }
    }

    /// Maus/Trackpad → neutrales Zeigerereignis (mit den gerade gedrückten Sondertasten).
    private func stroke(_ phase: StrokePhase, _ pt: CGPoint) {
        if app.cropUI.active { app.cropUI.line(phase, pt, app); return }
        let mods = KeyShortcut.Modifiers(NSEvent.modifierFlags)
        model.stroke(PointerEvent(phase, pt, modifiers: mods), app)
    }

    private func rotate(_ deg: Double, ended: Bool) {
        model.rotateGesture(deg, ended: ended, app)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            ZoomControls(zoom: zoom)
            Divider().frame(height: 12)
            if model.before {
                Text("VORHER")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.orange)
            }
            if !model.message.isEmpty {
                Text(model.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if let rgb = model.hoverRGB {
                HStack(spacing: 6) {
                    Text("\(rgb.r)").foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36)).frame(width: 24, alignment: .trailing)
                    Text("\(rgb.g)").foregroundStyle(Color(red: 0.38, green: 0.88, blue: 0.44)).frame(width: 24, alignment: .trailing)
                    Text("\(rgb.b)").foregroundStyle(Color(red: 0.44, green: 0.64, blue: 0.98)).frame(width: 24, alignment: .trailing)
                    Text("\(rgb.l)").foregroundStyle(Color.primary.opacity(0.85)).frame(width: 24, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .help("RGB- und Luminanzwert (L) unter dem Mauszeiger")
                Divider().frame(height: 12)
            }
            Text(model.output.map { "\($0.width) × \($0.height)" } ?? "")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .tip(tr("Rechenzeit \(String(format: "%.0f", model.renderMillis)) ms"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.bar)
    }

}

// MARK: - Kurven-Editor

struct CurveEditor: View {
    @Binding var points: [[Double]]
    @Binding var selected: Int?
    let color: Color
    var onBegin: () -> Void
    @State private var dragging: Int?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Canvas { ctx, sz in
                let r = CGRect(origin: .zero, size: sz)
                ctx.fill(Path(r), with: .color(.black.opacity(0.25)))
                for k in 1..<4 {
                    let x = sz.width * CGFloat(k) / 4, y = sz.height * CGFloat(k) / 4
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: sz.height)) },
                               with: .color(.gray.opacity(0.3)))
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: sz.width, y: y)) },
                               with: .color(.gray.opacity(0.3)))
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: sz.height)); $0.addLine(to: CGPoint(x: sz.width, y: 0)) },
                           with: .color(.gray.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                var curve = Path()
                for k in 0...128 {
                    let x = Double(k) / 128
                    let y = min(max(Curves.evaluate(points, at: x), 0), 1)
                    let p = CGPoint(x: x * sz.width, y: (1 - y) * sz.height)
                    if k == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                }
                ctx.stroke(curve, with: .color(color), lineWidth: 2)
                for (k, p) in points.enumerated() {
                    let c = CGPoint(x: p[0] * sz.width, y: (1 - p[1]) * sz.height)
                    let rr: CGFloat = k == selected ? 6 : 4.5
                    let e = Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
                    ctx.fill(e, with: .color(k == selected ? color : .white))
                    ctx.stroke(e, with: .color(.black), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in drag(v, size) }
                .onEnded { v in end(v, size) })
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func value(_ p: CGPoint, _ s: CGSize) -> (Double, Double) {
        (min(max(Double(p.x / s.width), 0), 1), min(max(1 - Double(p.y / s.height), 0), 1))
    }

    private func drag(_ v: DragGesture.Value, _ s: CGSize) {
        if dragging == nil {
            onBegin()
            // Nächster Punkt im Umkreis von 10 pt, sonst neuer Punkt auf der Kurve.
            let near = points.enumerated().min {
                hypot($0.element[0] * s.width - v.startLocation.x, (1 - $0.element[1]) * s.height - v.startLocation.y)
                    < hypot($1.element[0] * s.width - v.startLocation.x, (1 - $1.element[1]) * s.height - v.startLocation.y)
            }
            if let n = near, hypot(n.element[0] * s.width - v.startLocation.x,
                                   (1 - n.element[1]) * s.height - v.startLocation.y) < 10 {
                dragging = n.offset
            } else {
                let (x, y) = value(v.startLocation, s)
                points.append([x, y])
                points.sort { $0[0] < $1[0] }
                dragging = points.firstIndex { $0[0] == x && $0[1] == y }
            }
            selected = dragging
        }
        guard let k = dragging, k < points.count else { return }
        var (x, y) = value(v.location, s)
        // Endpunkte bleiben am Rand verschiebbar, Punkte überholen sich nicht.
        if k == 0 { x = min(x, points.count > 1 ? points[1][0] - 0.01 : 1) }
        else if k == points.count - 1 { x = max(x, points[k - 1][0] + 0.01) }
        else { x = min(max(x, points[k - 1][0] + 0.01), points[k + 1][0] - 0.01) }
        points[k] = [x, y]
    }

    private func end(_ v: DragGesture.Value, _ s: CGSize) {
        defer { dragging = nil }
        guard let k = dragging, k > 0, k < points.count - 1 else { return }
        // Weit aus dem Feld gezogen = Punkt löschen.
        if v.location.y < -20 || v.location.y > s.height + 20 || v.location.x < -20 || v.location.x > s.width + 20 {
            points.remove(at: k)
            selected = nil
        }
    }
}

// MARK: - Blend If

/// Grauverlauf mit vier Reglern (Schwarz links/rechts, Weiß links/rechts). Liegen zwei Regler aufeinander,
/// bewegt Ziehen nach innen den inneren – so wird der Regler geteilt (Alt-Ziehen).
struct BlendIfBar: View {
    let title: String
    @Binding var values: [Double]
    var onBegin: () -> Void
    @State private var active: Int?
    @State private var candidates: [Int] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing)
                        .frame(height: 10)
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                    ForEach(0..<4, id: \.self) { k in
                        Triangle()
                            .fill(k < 2 ? Color.black : Color.white)
                            .overlay(Triangle().stroke(Color.gray, lineWidth: 1))
                            .frame(width: 10, height: 9)
                            .offset(x: values[k] / 255 * w - 5, y: 11)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in drag(v, w) }
                    .onEnded { _ in active = nil; candidates = [] })
            }
            .frame(height: 22)
        }
    }

    private var label: String {
        func pair(_ a: Double, _ b: Double) -> String { a == b ? String(format: "%.0f", a) : String(format: "%.0f/%.0f", a, b) }
        return pair(values[0], values[1]) + "  ·  " + pair(values[2], values[3])
    }

    private func drag(_ v: DragGesture.Value, _ w: CGFloat) {
        if active == nil && candidates.isEmpty {
            onBegin()
            let x = v.startLocation.x / w * 255
            let d = values.map { abs($0 - x) }
            let m = d.min() ?? 0
            candidates = d.indices.filter { d[$0] <= m + 0.5 && d[$0] < 20 }
            if candidates.isEmpty { return }
            if candidates.count == 1 { active = candidates[0] }
        }
        if active == nil {
            let dx = v.location.x - v.startLocation.x
            guard abs(dx) > 1 else { return }
            active = dx > 0 ? candidates.max() : candidates.min()
        }
        guard let k = active else { return }
        var x = min(max(Double(v.location.x / w * 255), 0), 255).rounded()
        if k > 0 { x = max(x, values[k - 1]) }
        if k < 3 { x = min(x, values[k + 1]) }
        values[k] = x
    }
}

/// Knopf „Blend If“ mit Popover (Ebenen in Licht & Farbe und in Kombinieren); eingefärbt, wenn verstellt.
struct BlendIfButton: View {
    @Binding var value: BlendIf
    var onOpen: () -> Void = {}
    /// Vor dem Ziehen eines Reglers (Rückgängig-Punkt).
    var onBegin: () -> Void
    var onReset: () -> Void
    @State private var shown = false
    /// Kanal im Fenster: 0 = Grau, 1…3 = Rot, Grün, Blau.
    @State private var channel = 0

    var body: some View {
        Button { shown.toggle(); if shown { onOpen() } } label: {
            Image(systemName: "circle.lefthalf.striped.horizontal")
                .foregroundStyle(value.isDefault ? Color.primary : Color.accentColor)
        }
        .controlSize(.small)
        .tip(tr("Blend If"))
        .accessibilityLabel(tr("Blend If"))
        .popover(isPresented: $shown, arrowEdge: .leading) { content.padding(14).frame(width: 320) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Blend If").font(.headline)
                Spacer()
                IconButton("arrow.counterclockwise", tr("Zurücksetzen"), action: onReset)
            }
            // Kanal; Punkt = Kanal verstellt.
            Picker("", selection: $channel) {
                ForEach(0..<4, id: \.self) { c in
                    Text(BlendIf.channels[c] + (value.isSet(c) ? " •" : "")).tag(c)
                }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            .tip(SettingHelp.tooltip(tr("Kanal")))
            let ch = channel
            BlendIfBar(title: tr("Diese Ebene"), values: Binding { value[this: ch] } set: { value[this: ch] = $0 }, onBegin: onBegin)
            BlendIfBar(title: tr("Darunter liegende Ebene"), values: Binding { value[under: ch] } set: { value[under: ch] = $0 }, onBegin: onBegin)
        }
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}
