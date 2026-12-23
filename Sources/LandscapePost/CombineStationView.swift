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

    /// Ansichten, die eine Ebene mit Maske brauchen.
    var needsUpperLayer: Bool { self == .overlay || self == .mask || self == .overlap || self == .edges || self == .difference }
}

enum CombineTool: String, CaseIterable, Identifiable {
    case hand, brush, move
    var id: String { rawValue }
}

@MainActor @Observable
final class CombineModel {
    var selectedLayer: UUID?
    var output: MTLTexture?
    var display = CombineDisplay.image
    var brush = Brush()
    var tool = CombineTool.brush
    var brushActive: Bool {
        get { tool == .brush }
        set { tool = newValue ? .brush : .hand }
    }
    /// Momentpinsel: beim Einblenden die Ebenen darüber an derselben Stelle ausblenden.
    var clearAbove = true
    var isBuilding = false
    /// Pipette für die Ebenenkurve: nächster Klick ins Bild setzt einen Kurvenpunkt beim gemessenen Ton.
    var pickCurve = false
    var curveChannel = 0
    var curvePoint: Int?
    var message = ""
    var renderMillis = 0.0
    /// Maskenvorschau und sichtbarer Anteil je Ebene (für Liste, Momentleiste und Aufgaben).
    var maskStats: [UUID: MaskStat] = [:]
    /// Meldungen des letzten Aufbaus.
    var buildLog: [String] = []
    /// Anteil der Fläche, die alle sichtbaren Ebenen abdecken (der Rest ist abgedunkelt und fällt beim Export weg).
    var covered = 1.0
    private var statsTask: Task<Void, Never>?
    /// Nicht „Panorama“ gewählt, die Aufnahmen zeigen aber verschiedene Ausschnitte.
    var panoSuspect = false
    private var panoCheckedFor: [UUID] = []
    private var lastPoint: CGPoint?
    private var strokeLayers: [UUID] = []

    // MARK: Ausrichten prüfen (Taste A, docs/Ausrichten.md)
    /// Startparameter `--align`: beim ersten Öffnen von Kombinieren gleich prüfen (UI-Tests).
    static var launchAlign: AlignMode?
    static var launchResidual = false
    static var launchDrags: [[Double]] = []
    static var launchManual = false
    static var launchPoints = false
    /// Nach „Kombinieren“ per Rechtsklick in Sichten: beim Öffnen gleich die Ebenen aufbauen.
    static var buildOnAppear = false
    var aligning = false
    var alignMode = AlignMode.edges
    /// Überblenden: 0 = Basis, 1 = Ebene.
    var alignMix = 0.5
    /// Blinken: true = Basis zeigen.
    var blinkBase = false
    /// Geteilte Ansicht: Basis links vom Schieber.
    var alignCompareTexture: MTLTexture?
    /// Bewertung je Ebene und der Stand, zu dem sie gerechnet wurde.
    var residuals: [UUID: AlignResidual] = [:]
    @ObservationIgnored var residualKeys: [UUID: AlignKey] = [:]
    @ObservationIgnored var residualTask: Task<Void, Never>?
    /// Lupen (Bild 1:1) an festen Prüfpunkten und dem zuletzt angeklickten.
    var loupes: [CGImage?] = []
    var checkPoint: CGPoint?
    /// Restfehler-Karte über dem Vergleich.
    var showResidual = false
    /// Laufender Zug beim manuellen Ausrichten.
    @ObservationIgnored var alignDrag: AlignDrag?
    /// Passpunkte setzen: Klick in die Basis, dann derselbe Punkt in der Ebene.
    var pickingPoints = false
    /// Gesetzter Basispunkt, der auf seinen Partner in der Ebene wartet (Pixel der vollen Auflösung).
    var pendingBase: SIMD2<Double>?
    /// Beschriftung der Lupen (wechselt beim Setzen von Passpunkten).
    var loupeNames: [String] = []

    /// Rendern anfordern; mehrere Anforderungen hintereinander ergeben ein Rendern, gerechnet wird im Hintergrund
    /// (RenderScheduler).
    func render(_ app: AppModel) {
        renderApp = app
        scheduler.request()
    }

    @ObservationIgnored private weak var renderApp: AppModel?
    @ObservationIgnored private lazy var scheduler = RenderScheduler("Kombinieren") { [weak self] in
        guard let self, let app = self.renderApp else { return nil }
        return self.prepareRender(app)
    }

    /// Hauptthread: Eingaben einsammeln; die Arbeit rendert im Hintergrund, der Abschluss setzt die Ausgabe.
    private func prepareRender(_ app: AppModel) -> RenderScheduler.Work? {
        guard !isBuilding, var p = app.project, !p.layers.isEmpty else { output = nil; return nil }
        if aligning, p.layers.count > 1 { return prepareAlignRender(app, p) }
        var view = CompositeView.composite
        if display == .before {
            p.layers = [p.layers[0]]
        } else if let id = selectedLayer {
            let isBase = id == p.layers.first?.id
            switch display {
            case .image, .before: break
            case .overlay: if !isBase { view = .maskOverlay(id) }
            case .mask: if !isBase { view = .maskOnly(id) }
            case .overlap: if !isBase { view = .align(id, .blend(0.5)) }
            case .edges: if !isBase { view = .align(id, .edges) }
            case .difference: if !isBase { view = .difference(id) }
            case .source: view = .source(id)
            }
        }
        let engine = app.engine, dim = view == .composite && display == .image
        // Beim Malen nur die gewählte Ebene neu mischen (darunter und darüber zwischengespeichert).
        let editing = view == .composite ? selectedLayer : nil
        return { [weak self] in
            let t0 = Date()
            var result: (MTLTexture, Double?)?, failure: String?
            do {
                let out = try engine.render(p, view: view, editing: editing)
                if dim {
                    let (o, c) = engine.dimUncovered(out, p)
                    result = (o, c)
                } else {
                    result = (out, nil)
                }
            } catch {
                failure = "\(error)"
            }
            let millis = Date().timeIntervalSince(t0) * 1000
            return {
                guard let self else { return }
                if let failure { self.message = failure }
                if let (out, c) = result {
                    self.output = out
                    if let c { self.covered = c }
                }
                self.renderMillis = millis
            }
        }
    }

    func build(_ app: AppModel, keepPainted: Bool = false) {
        guard let p = app.project, !isBuilding else { return }
        isBuilding = true
        message = tr("Baue Ebenen auf …")
        buildLog = []
        let engine = app.engine
        // Der Aufbau hält die Sperre der Engine nicht: ein laufendes Rendern erst fertig werden lassen.
        scheduler.waitUntilIdle()
        Task.detached(priority: .userInitiated) {
            do {
                let built = try engine.build(p, keepPainted: keepPainted) { line in Task { @MainActor in self.message = line; self.buildLog.append(line) } }
                await MainActor.run {
                    app.checkpointRebuild(p.layers.map(\.id))
                    app.project = built
                    app.maskRevision += 1      // neue Masken → automatisch mitspeichern
                    if let f = self.selectAfterBuild, let l = built.layers.last(where: { $0.frameID == f }) {
                        self.selectedLayer = l.id
                    } else if !keepPainted || !built.layers.contains(where: { $0.id == self.selectedLayer }) {
                        self.selectedLayer = Self.defaultLayer(built)
                    }
                    self.selectAfterBuild = nil
                    if !self.aligning { self.display = .image }
                    self.isBuilding = false
                    self.message = ""
                    self.render(app)
                    self.refreshStats(app, now: true)
                }
            } catch {
                await MainActor.run {
                    self.message = tr("Aufbau fehlgeschlagen: \(error)")
                    self.isBuilding = false
                }
            }
        }
    }

    /// Aufnahme, deren Ebene nach dem laufenden Aufbau gewählt wird (eben hinzugefügt).
    @ObservationIgnored var selectAfterBuild: UUID?

    /// Aufnahmen hinzufügen (Knopf in Ausrichten, aus dem Session-Streifen oder dem Finder ins Ebenen-Panel gezogen)
    /// und neu aufbauen. Neue Aufnahmen bekommen die Rolle der gewählten Verrechnung, gemalte Masken bleiben.
    func addFrames(_ urls: [URL], _ app: AppModel) {
        guard !isBuilding, let p = app.project else { return }
        let infos = Library.scan(urls).filter { !$0.isVideo }
        guard !infos.isEmpty else { message = tr("Keine lesbaren Bilder"); return }
        let role = CombineMethod.current(p).addedRole
        let before = Set(p.frames.map(\.id))
        app.checkpoint()
        guard app.project?.addFrames(infos) ?? 0 > 0 else { message = tr("Diese Aufnahmen sind schon in der Variante"); return }
        if let role, let frames = app.project?.frames {
            for i in frames.indices where !before.contains(frames[i].id) { app.project?.frames[i].role = role }
        }
        selectAfterBuild = app.project?.frames.last?.id
        build(app, keepPainted: true)
    }

    /// Ebene, die nach dem Öffnen gewählt ist: die erste, an der etwas zu tun ist (Moment, Fokus, Himmel), sonst
    /// die oberste.
    static func defaultLayer(_ p: Project) -> UUID? {
        let upper = p.layers.dropFirst()
        let order: [Role] = [.wave, .water, .focus, .sunstar, .exposure, .stars]
        for r in order {
            if let l = upper.first(where: { $0.stack == nil && p.frame($0.frameID)?.role == r }) { return l.id }
        }
        return upper.last?.id ?? p.layers.first?.id
    }

    /// Prüft einmal je Aufnahmenauswahl, ob die Aufnahmen verschiedene Ausschnitte zeigen, obwohl nicht „Panorama“
    /// gewählt ist (Vorschaubilder, ≈ 0,5 s). Dann schlägt die Verrechnung „Panorama“ vor.
    func checkPanorama(_ app: AppModel) {
        guard let p = app.project, CombineMethod.current(p) != .panorama else { panoSuspect = false; return }
        let ids = p.frames.filter { $0.role != .unused }.map(\.id)
        guard ids != panoCheckedFor else { return }
        panoCheckedFor = ids
        panoSuspect = false
        Task.detached(priority: .utility) {
            var q = p
            let hit = PanoramaCheck.fixRoles(&q) != nil
            await MainActor.run { if self.panoCheckedFor == ids { self.panoSuspect = hit } }
        }
    }

    /// Maskenstand neu lesen; beim Malen gebündelt (höchstens alle 0,3 s).
    func refreshStats(_ app: AppModel, now: Bool = false) {
        statsTask?.cancel()
        statsTask = Task { @MainActor in
            if !now { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled, let p = app.project else { return }
            var s: [UUID: MaskStat] = [:]
            for l in p.layers.dropFirst() {
                if let m = app.engine.maskSummary(l) { s[l.id] = MaskStat(image: m.image, coverage: m.coverage) }
            }
            maskStats = s
        }
    }

    /// Berechnet die Masken des Time-Blends live neu und aktualisiert die Vorschau.
    func updateTimeBlend(_ app: AppModel) {
        guard var p = app.project, !p.layers.isEmpty else { return }
        app.engine.generateTimeBlendMasks(&p)
        app.project = p
        refreshStats(app, now: true)
        render(app)
    }

    // MARK: Malen

    func stroke(_ phase: StrokePhase, _ pt: CGPoint, _ app: AppModel) {
        if pickCurve {
            if phase == .began { pick(pt, app) }
            return
        }
        guard let id = selectedLayer, let p = app.project, let li = p.layers.firstIndex(where: { $0.id == id }), li > 0 else {
            if phase == .began { message = tr("Die unterste Ebene hat keine Maske – eine andere Ebene wählen.") }
            return
        }
        // Bildelement: wie beim manuellen Ausrichten innen verschieben, an einer Ecke skalieren, außen drehen.
        if tool == .move, p.layers[li].element == true, p.layers[li].manual != nil {
            alignStroke(phase, pt, app)
            return
        }
        if tool == .move {
            switch phase {
            case .began:
                message = ""
                app.checkpoint()
                lastPoint = pt
            case .moved, .ended:
                guard let last = lastPoint else { return }
                let s = app.engine.fullScale
                let dx = Double(pt.x - last.x) * s, dy = Double(pt.y - last.y) * s
                if app.project?.layers[safe: li]?.manual != nil {
                    app.project?.layers[safe: li]?.manual?.dx += dx
                    app.project?.layers[safe: li]?.manual?.dy += dy
                } else {
                    app.project?.layers[safe: li]?.nudge[0] += dx
                    app.project?.layers[safe: li]?.nudge[1] += dy
                }
                lastPoint = phase == .ended ? nil : pt
            }
            return
        }
        let engine = app.engine
        let r = brush.radius / engine.fullScale
        let moment = clearAbove && brush.white
        func paint(_ pts: [CGPoint]) {
            if moment {
                engine.paintMoment(p, layer: id, points: pts, brush: brush, clearAbove: true)
            } else {
                engine.paint(id, points: pts, brush: brush)
            }
        }
        switch phase {
        case .began:
            message = strokeHint(p.layers[li])
            if display == .before { display = .image }   // „Vorher“ zeigt nur die Basis
            // Momentpinsel: alle sichtbaren Ebenen darüber bekommen an dieser Stelle Schwarz.
            strokeLayers = [id] + (moment ? p.layers[(li + 1)...].filter(\.visible).map(\.id) : [])
            if strokeLayers.count > 1 { app.checkpointMasks(strokeLayers) } else { app.checkpointMask(id) }
            for k in p.layers.indices where strokeLayers.contains(p.layers[k].id) && !p.layers[k].hasMask {
                app.project?.layers[k].hasMask = true
            }
            paint([pt])
            lastPoint = pt
        case .moved, .ended:
            guard let last = lastPoint else { return }
            // Tupfer im Abstand von 15 % des Radius, damit der Strich geschlossen ist.
            let d = hypot(pt.x - last.x, pt.y - last.y)
            let step = max(1, 0.15 * r)
            let n = Int(d / step)
            guard n > 0 || phase == .ended else { return }
            let pts = (0..<max(n, 1)).map { k -> CGPoint in
                let t = CGFloat(k + 1) / CGFloat(max(n, 1))
                return CGPoint(x: last.x + (pt.x - last.x) * t, y: last.y + (pt.y - last.y) * t)
            }
            paint(pts)
            lastPoint = pts.last
            if phase == .ended { lastPoint = nil }
        }
        app.maskRevision += 1
    }

    /// Warum der Strich nichts ändern wird, sonst leer.
    private func strokeHint(_ l: Layer) -> String {
        if !l.visible { return tr("Diese Ebene ist ausgeblendet – erst ihr Häkchen setzen, sonst ändert sich am Bild nichts") }
        if brush.white, !l.hasMask, !clearAbove { return tr("Die Ebene ist hier schon ganz sichtbar – \(CommandID.swapColor.keyText) wechselt auf „Ausblenden“") }
        return ""
    }

    /// Momentleiste: Ebene als Quelle wählen, weicher weißer Pinsel (klassisch: „weicher, weißer Pinsel“).
    func chooseMoment(_ id: UUID) {
        selectedLayer = id
        brushActive = true
        brush.white = true
        brush.hardness = 0
        if display != .image && display != .source { display = .image }
    }

    // MARK: Ebenenkurve, lokale Verformung

    /// Pipette: Ton im angezeigten Bild messen und als Punkt auf die Kurve der Ebene setzen (klassisch: Saumton greifen).
    func pick(_ pt: CGPoint, _ app: AppModel) {
        pickCurve = false
        guard let out = output, let id = selectedLayer, let i = app.project?.layers.firstIndex(where: { $0.id == id }) else { return }
        let c = app.light.pixel(out, pt)
        let g: [Double] = [c.x, c.y, c.z].map { pow(min(max(Double($0), 0), 1), 1 / 2.2) }
        let lum: Double = 0.2126 * g[0] + 0.7152 * g[1] + 0.0722 * g[2]
        let x: Double = curveChannel == 0 ? lum : g[curveChannel - 1]
        app.checkpoint()
        var cv = app.project?.layers[safe: i]?.curves ?? Curves()
        var pts = cv.points[curveChannel]
        if let k = pts.firstIndex(where: { abs($0[0] - x) < 0.02 }) {
            curvePoint = k
        } else {
            pts.append([x, Curves.evaluate(pts, at: x)])
            pts.sort { $0[0] < $1[0] }
            curvePoint = pts.firstIndex { $0[0] == x }
            cv.points[curveChannel] = pts
        }
        app.project?.layers[safe: i]?.curves = cv
        message = String(format: tr("Punkt bei %.0f gesetzt – in der Kurve nach oben ziehen, bis der Saum verschwindet"), x * 255)
    }

    func localAlign(_ app: AppModel) {
        guard let id = selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        do {
            let t0 = Date()
            var q = p
            q.layers[i].localWarp = nil
            let before = try app.engine.alignResidual(q, layer: id)
            let w = try app.engine.localAlign(p, layer: id)
            q.layers[i].localWarp = w
            let after = try app.engine.alignResidual(q, layer: id)
            app.checkpoint()
            app.project?.layers[safe: i]?.localWarp = w
            let e = app.engine
            let px = w.maxShift(width: e.fullBaseWidth, height: e.fullBaseWidth * Double(e.height) / Double(max(e.width, 1)))
            // Restversatz (90-%-Wert) statt Helligkeitsabweichung: vergleichbar auch bei Belichtungsreihen.
            message = String(format: tr("Lokal ausgerichtet: bis %.0f px verformt, Restversatz bis %.1f → %.1f px (%.1f s)"),
                             px, before.p90, after.p90, Date().timeIntervalSince(t0)) + tr(" – \(CommandID.toggleAlign.keyText) prüft")
        } catch {
            message = "\(error)"
        }
    }

    // MARK: Ausrichten, Sonnenstern

    func refine(_ app: AppModel, around: CGPoint? = nil) {
        guard let id = selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        do {
            let t0 = Date()
            let r = try app.engine.refineAlignment(p, layer: id, around: around)
            let old = p.layers[i].nudge
            app.checkpoint()
            app.project?.layers[safe: i]?.nudge = r.nudge
            message = String(format: tr("Fein ausgerichtet: %+.1f / %+.1f px (Korrelation %.3f, %.0f ms)"),
                             r.nudge[0] - old[0], r.nudge[1] - old[1], r.score, Date().timeIntervalSince(t0) * 1000)
        } catch {
            message = "\(error)"
        }
    }

    func insertSunstar(_ app: AppModel) {
        guard let id = selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        do {
            app.checkpointMask(id)
            let pt = try app.engine.insertSunstar(p, layer: id)
            app.project?.layers[safe: i]?.hasMask = true
            app.maskRevision += 1
            refine(app, around: pt)
            message = tr("Sonnenstern eingesetzt · ") + message + tr(" · mit dem Pinsel nacharbeiten, Differenz\(CommandID.toggleDifference.hint) prüfen")
        } catch {
            message = "\(error)"
        }
    }

    /// Ebene im Stapel verschieben (die Basis bleibt unten).
    func move(_ app: AppModel, by d: Int) {
        guard let id = selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard i > 0, j > 0, j < p.layers.count else { return }
        app.checkpoint()
        app.project?.layers.swapAt(i, j)
    }

    /// Befehle, die in Kombinieren etwas bedeuten; false = gehört nicht hierher.
    func perform(_ c: CommandID) -> Bool {
        switch c {
        case .brushSmaller: brush.radius = max(5, brush.radius / 1.15)
        case .brushLarger: brush.radius = min(5000, brush.radius * 1.15)
        case .swapColor: brush.white.toggle()
        case .toolBrush: brushActive = true
        case .toolErase: brushActive = true; brush.white = false
        case .toolHand: brushActive = false
        case .toggleMaskOverlay: display = display == .overlay ? .image : .overlay
        case .toggleBefore:
            if aligning { alignMode = .blink; blinkBase.toggle() } else { display = display == .before ? .image : .before }
        case .toggleAlign: aligning.toggle()
        // M schaltet die Maske ein und aus, ⌥M in Schwarz-Weiß (der Backslash ist auf deutschen Tastaturen umständlich).
        case .toggleMask: display = display == .overlay || display == .mask ? .image : .overlay
        case .toggleMaskBlackWhite: display = display == .mask ? .image : .mask
        case .toggleDifference: display = display == .difference ? .image : .difference
        case .toggleSource: display = display == .source ? .image : .source
        default: return false
        }
        return true
    }

    func handleKey(_ e: NSEvent, _ app: AppModel) -> Bool {
        if e.keyCode == 53, aligning, pickingPoints {   // Esc: Passpunkt abbrechen bzw. Modus beenden
            if pendingBase != nil { pendingBase = nil } else { pickingPoints = false }
            render(app)
            return true
        }
        // Einzelne Tasten über den Befehlskatalog (⌘-Kürzel erledigt die Menüleiste).
        if !e.modifierFlags.contains(.command), CommandID.matching(e, in: .combine).contains(where: perform) { return true }
        // Pfeiltasten: Ebene fein verschieben (⇧ = 10 px, ⌥ = ¼ px).
        guard let id = selectedLayer, let i = app.project?.layers.firstIndex(where: { $0.id == id }), i > 0 else {
            return false
        }
        let step = e.modifierFlags.contains(.shift) ? 10.0 : e.modifierFlags.contains(.option) ? 0.25 : 1.0
        var d = (0.0, 0.0)
        switch e.keyCode {
        case 123: d = (-step, 0)
        case 124: d = (step, 0)
        case 125: d = (0, step)
        case 126: d = (0, -step)
        default: return false
        }
        app.checkpoint()
        if app.project?.layers[safe: i]?.manual != nil {
            app.project?.layers[safe: i]?.manual?.dx += d.0
            app.project?.layers[safe: i]?.manual?.dy += d.1
        } else {
            app.project?.layers[safe: i]?.nudge[0] += d.0
            app.project?.layers[safe: i]?.nudge[1] += d.1
        }
        return true
    }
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

    /// Abgelegte Dateien; ist ein im Streifen markiertes Bild dabei, kommen alle markierten mit.
    private func droppedFiles(_ urls: [URL]) -> [URL] {
        let files = urls.filter(\.isFileURL)
        guard files.contains(where: { app.stripMarked.contains(SessionStrip.key($0)) }) else { return files }
        let marked = app.library.filteredPhotos.map(\.url).filter { app.stripMarked.contains(SessionStrip.key($0)) }
        return files + marked.filter { u in !files.contains { SessionStrip.key($0) == SessionStrip.key(u) } }
    }

    var body: some View {
        let docks = DockVisibility.shared
        let context = ToolContext(onLayer: false, specialLayer: false)
        return HSplitView {
            if let left = docks.dock(.left, of: .combine, context: context) { column(left, .left, context) }
            WithSessionStrip(app: app) { canvas }
            if let right = docks.dock(.right, of: .combine, context: context) { column(right, .right, context) }
        }
        .dockDropZones(.combine, context: context)
        .onAppear {
            if CombineModel.buildOnAppear {
                CombineModel.buildOnAppear = false
                if app.project?.layers.isEmpty == true { model.build(app) }
            }
            if let m = CombineModel.launchAlign {
                CombineModel.launchAlign = nil
                model.alignMode = m
                model.showResidual = CombineModel.launchResidual
                model.aligning = true
                if CombineModel.launchManual { model.setManual(true, app) }
                if CombineModel.launchPoints { model.pickingPoints = true }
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
            if let p = app.project, !p.layers.contains(where: { $0.id == model.selectedLayer }) {
                model.selectedLayer = CombineModel.defaultLayer(p)
            }
            model.render(app)
            model.refreshStats(app, now: true)
            model.checkPanorama(app)
        }
        .onChange(of: app.project) {
            model.render(app); model.refreshStats(app); model.checkPanorama(app)
            if model.aligning { model.updateResiduals(app) }
        }
        .onChange(of: model.aligning) { model.render(app); if model.aligning { model.updateResiduals(app) } }
        .onChange(of: model.alignMode) { model.render(app) }
        .onChange(of: model.alignMix) { model.render(app) }
        .onChange(of: model.blinkBase) { model.render(app) }
        .onChange(of: model.showResidual) { model.render(app) }
        .onChange(of: model.pickingPoints) { model.pendingBase = nil; model.render(app) }
        .onChange(of: model.residuals) { if model.showResidual { model.render(app) } }
        .onChange(of: app.maskRevision) { model.render(app); model.refreshStats(app) }
        .onChange(of: model.display) { model.render(app) }
        .onChange(of: model.selectedLayer) { model.render(app) }
        .alert("Verrechnung ändern?", isPresented: Binding { pendingMethod != nil } set: { if !$0 { pendingMethod = nil } },
               presenting: pendingMethod) { m in
            Button("Abbrechen", role: .cancel) { pendingMethod = nil }
            Button("„\(m.title)“ und neu aufbauen", role: .destructive) {
                pendingMethod = nil
                setMethod(m, build: true)
            }
        } message: { m in
            Text("Die Rollen aller Aufnahmen werden auf „\(m.title)“ gesetzt und die Ebenen neu aufgebaut. Gemalte Masken gehen verloren; ⌘Z stellt die Rollen wieder her.")
        }
        .confirmationDialog("Ebenen neu aufbauen?", isPresented: $confirmRebuild) {
            Button("Neu aufbauen", role: .destructive) { model.build(app) }
        } message: {
            Text("Ausrichtung und Masken werden neu berechnet; manuell ausgerichtete Ebenen behalten ihre Lage. Vorherige Ebenen und gemalte Masken lassen sich mit ⌘Z wiederherstellen.")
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
                                   marks: model.alignMarks(app))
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
                                   marks: model.tool == .move ? model.elementMarks(app) : nil)
                    if let p = app.project, p.layers.isEmpty { emptyState(p) }
                }
                viewBar
                if showMomentStrip { momentStrip }
            }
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
            Hint(tr("Passt die Verrechnung nicht, links unter „Verrechnung“ eine andere wählen. Einzelne Rollen lassen sich in „Entwickeln“\(CommandID.station2.hint) ändern."))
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
        return layerTitle(l, p)
    }

    /// Pinsel nur, wenn eine Ebene über der Basis gewählt ist (die Basis hat keine Maske).
    private var canPaint: Bool { !(app.project?.layers.isEmpty ?? true) && !selectedIsBase }

    private var selectedIsBase: Bool { model.selectedLayer == nil || model.selectedLayer == app.project?.layers.first?.id }

    /// Was die aktuelle Ansicht zeigt, in einem Satz.
    private var legend: String {
        let name = "„\(selectedName)“"
        switch model.display {
        case .image:
            return model.covered < 0.999
                ? String(format: tr("Abgedunkelter Rand: nicht von allen Ebenen abgedeckt, fällt beim Export weg (%.0f %% bleiben)"), model.covered * 100)
                : tr("Alle sichtbaren Ebenen zusammen")
        case .before: return tr("Nur die Basis, ohne die Ebenen darüber")
        case .overlay: return selectedIsBase ? tr("Die Basis hat keine Maske – links eine andere Ebene wählen") : tr("Rot = hier wirkt \(name) nicht")
        case .mask: return selectedIsBase ? tr("Die Basis hat keine Maske – links eine andere Ebene wählen") : tr("Maske von \(name): weiß = sichtbar, schwarz = ausgeblendet")
        case .overlap: return selectedIsBase ? tr("Für die Basis gibt es keine Überlagerung – andere Ebene wählen") : tr("50 % Überlagerung von \(name) und Basis (Helligkeit angeglichen)")
        case .edges: return selectedIsBase ? tr("Für die Basis gibt es keine Kantenansicht – andere Ebene wählen") : tr("Kanten: Basis grün, \(name) magenta – deckungsgleich = weiß")
        case .difference: return selectedIsBase ? tr("Für die Basis gibt es keine Differenz – andere Ebene wählen") : tr("Differenz \(name) zur Ebene darunter: schwarz = deckungsgleich, helle Kanten = Versatz")
        case .source: return tr("\(name) allein, ohne Maske")
        }
    }

    private var viewBar: some View {
        HStack(spacing: 10) {
            Picker("Ansicht", selection: $model.display) {
                ForEach(CombineDisplay.allCases) { Text(loc($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            Text(legend)
                .font(.system(size: 11))
                .foregroundStyle(model.display.needsUpperLayer && selectedIsBase ? Color.orange : Color.secondary)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if model.isBuilding { ProgressView().controlSize(.mini) }
            Text(status).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var status: String {
        var s = ""
        if !model.message.isEmpty { s = model.message + "  ·  " }
        s += String(format: "%.0f ms", model.renderMillis)
        if let o = model.output { s += "  \(o.width) × \(o.height)" }
        return s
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
        case .undo: IconButton(item.icon, CommandID.undo.tooltip) { app.undo() }.disabled(!app.canUndo)
        case .redo: IconButton(item.icon, CommandID.redo.tooltip) { app.redo() }.disabled(!app.canRedo)
        case .build:
            Button {
                if empty { model.build(app) } else { confirmRebuild = true }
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
            Label(String(format: tr("%.0f px · %.0f %%"), model.brush.radius * 2, model.brush.hardness * 100),
                  systemImage: "slider.horizontal.3")
                .font(.caption.monospacedDigit())
        }
        .controlSize(.small)
        .tip(tr("Pinsel einstellen"))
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
                    if CombineMethod.current(p) == .timeBlend && !p.layers.isEmpty { timeBlendPanel(p) }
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
                    layerList(p)
                }
            case .combineLayer:
                selectedLayer.frame(maxHeight: .infinity)
            default:
                EmptyView()
            }
        }
    }

    private func layerList(_ p: Project) -> some View {
        List(selection: $model.selectedLayer) {
            Section {
                ForEach(Array(p.layers.enumerated().reversed()), id: \.element.id) { i, l in
                    layerRow(l, index: i, p).tag(l.id)
                }
            } header: {
                // Kopf des Werkzeugs: verschieben, ausblenden.
                Text("Ebenen – oben liegt vorne").frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).toolHeader()
            } footer: {
                Text("Bilder aus dem Streifen oder dem Finder hierher ziehen = als Ebene hinzufügen")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(height: min(max(60 + CGFloat(p.layers.count) * 58, 110), 320))
    }

    @ViewBuilder
    private var selectedLayer: some View {
        if let id = model.selectedLayer, let i = app.project?.layers.firstIndex(where: { $0.id == id }) {
            ScrollView {
                layerControls(i)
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

    private func timeBlendPanel(_ p: Project) -> some View {
        Panel(tr("Time-Blend & Zeitscheiben"), icon: "clock.arrow.circlepath", id: "combine.timeblend",
              help: tr("Regelt den fließenden Übergang oder das Streifenmuster zwischen den Zeitetappen.")) {
            VStack(alignment: .leading, spacing: 7) {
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

                if (app.project?.timeBlend.style ?? .smoothGradient) == .smoothGradient || (app.project?.timeBlend.style ?? .smoothGradient) == .diagonalSlices {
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

                if (app.project?.timeBlend.style ?? .smoothGradient) != .smoothGradient {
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

    private func setMethod(_ m: CombineMethod, build: Bool) {
        guard var p = app.project else { return }
        app.checkpoint()
        model.selectedLayer = nil
        m.apply(&p)
        app.project = p
        model.buildLog = []
        if build { model.build(app) }
    }

    /// Überblick nach dem Aufbauen: Aufgaben mit Häkchen, darunter das Protokoll.
    private func overview(_ p: Project) -> some View {
        Panel(tr("Nächste Schritte"), icon: "checklist", id: "combine.guide",
              help: tr("Was nach dem Aufbauen noch zu tun ist. Ein Klick auf eine Zeile wählt die passende Ebene.")) {
            GuideList(items: CombineGuide.tasks(p, model.maskStats)) { id in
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

    private func layerTitle(_ l: Layer, _ p: Project) -> String {
        l.pano.map { tr("Panorama · \($0.members.count) Aufnahmen") }
            ?? l.stack.map { s in
                if s.skyOnly == true { return tr("Himmel · \(s.includedCount) Aufnahmen") }
                if p.frames.contains(where: { $0.role == .stars }), l.id == p.layers.first?.id { return tr("Vordergrund · \(s.includedCount) Aufnahmen") }
                return tr("Stapel · \(s.includedCount) Aufnahmen")
            } ?? p.frame(l.frameID)?.info.fileName ?? "?"
    }

    private func layerRow(_ l: Layer, index: Int, _ p: Project) -> some View {
        let f = p.frame(l.frameID)
        let stat = model.maskStats[l.id]
        let st = CombineGuide.state(l, index: index, stat)
        return HStack(spacing: 6) {
            Button {
                app.checkpoint()
                app.project?.layers[safe: index]?.visible.toggle()
            } label: {
                Image(systemName: l.visible || index == 0 ? "eye" : "eye.slash")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .tip(index == 0 ? "" : tr("Ein-/ausblenden"))
            if let f { ThumbnailImage(url: f.url, size: 200).frame(width: 48, height: 34) }
            // Maskenvorschau: weiß = sichtbar.
            Group {
                if let img = stat?.image {
                    Image(decorative: img, scale: 1).resizable().interpolation(.medium)
                } else {
                    Color.white.opacity(index == 0 ? 0 : 0.9)
                }
            }
            .frame(width: 34, height: 34)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(index == 0 ? 0 : 0.5), lineWidth: 0.5))
            .tip(index == 0 ? "" : tr("Maske"))
            VStack(alignment: .leading, spacing: 1) {
                Text(layerTitle(l, p)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if let pn = l.pano {
                        Image(systemName: "pano")
                        Text(pn.projection.title)
                    } else if let s = l.stack {
                        Image(systemName: "square.stack.3d.up")
                        Text(s.mode.title)
                    } else if let f {
                        Image(systemName: f.role.symbol)
                        Text(index == 0 ? tr("Basis") : loc(f.role.title))
                    }
                    if l.blend != .normal { Text("· " + l.blend.title).foregroundStyle(.orange) }
                    if l.opacity < 1 { Text(String(format: "· %.0f %%", l.opacity * 100)) }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(st.text)
                    .font(.caption2)
                    .foregroundStyle(st.warn ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func layerControls(_ i: Int) -> some View {
        let p = app.project!
        let l = p.layers[i]
        let role = p.frame(l.frameID)?.role
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(layerTitle(l, p)).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Hint(CombineGuide.purpose(l, index: i, p))
            }
            .padding(.vertical, 6)
            Divider()
            if let s = l.stack { stackControls(i, s, p) }
            if let pn = l.pano { panoControls(i, pn, p) }
            if i > 0 {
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
                    }
                    if role == .sunstar {
                        Button { model.insertSunstar(app) } label: { Label("Sonnenstern einsetzen", systemImage: "sun.max.fill") }
                            .controlSize(.small)
                            .tip(tr("Sonnenstern einsetzen"))
                    }
                }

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

                maskRefine(i, l)
                curveSection(i, l)

                if l.element == true { elementControls(i, l) } else {
                Panel(tr("Ausrichten") + (l.manual != nil ? tr(" · Manuell") : ""), icon: "scope", id: "combine.align",
                      help: tr("\(CommandID.toggleAlign.keyText) prüft die Ausrichtung (Kanten, Lupen, Restfehler). Pfeiltasten verschieben die Ebene (⇧ = 10 px, ⌥ = ¼ px).")) {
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
                    ManualAlignControls(app: app, model: model, index: i)
                    HStack(spacing: 6) {
                        IconButton("scope", tr("Fein ausrichten")) {
                            model.refine(app)
                        }
                        IconButton("rectangle.and.pencil.and.ellipsis", tr("Lokal ausrichten")) {
                            model.localAlign(app)
                        }
                        Spacer()
                        if l.nudge != [0, 0] {
                            Text(String(format: "%+.2f / %+.2f px", l.nudge[0], l.nudge[1]))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                            IconButton("arrow.uturn.backward", tr("Verschiebung zurücknehmen")) { app.checkpoint(); app.project?.layers[safe: i]?.nudge = [0, 0] }
                        }
                        if l.localWarp != nil {
                            Image(systemName: "rectangle.and.pencil.and.ellipsis").foregroundStyle(.orange).tip(tr("Lokal verformt"))
                            IconButton("xmark", tr("Lokale Verformung entfernen")) { app.checkpoint(); app.project?.layers[safe: i]?.localWarp = nil }
                        }
                    }
                }
                }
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
        Panel(tr("Kurve dieser Ebene") + (changed ? " ●" : ""), icon: "point.topleft.down.to.point.bottomright.curvepath",
              id: "combine.curve",
              help: tr("Wirkt nur auf diese Ebene (Schnittmaske). Klassisch: Saumton mit der Pipette greifen und anheben, bis kein Übergang mehr zu sehen ist."),
              expanded: false, accessory: {
            IconToggle("eyedropper", tr("Pipette"), isOn: $model.pickCurve)
            if l.curves != nil {
                IconButton("arrow.counterclockwise", tr("Kurve zurücksetzen")) { app.checkpoint(); app.project?.layers[safe: i]?.curves = nil }
            }
        }) {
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
            model.message = "\(error)"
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

/// Regler mit fertig formatiertem Wert (Prozent, Pixel, logarithmische Größe …), siehe `ProSlider`.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String
    var gradient: [Color]?
    var typed: ((Double) -> Double)?
    var reset: (() -> Void)?
    var onBegin: (() -> Void)?
    var help: String?

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String, gradient: [Color]? = nil,
         typed: ((Double) -> Double)? = nil, reset: (() -> Void)? = nil, onBegin: (() -> Void)? = nil, help: String? = nil) {
        self.title = title; self._value = value; self.range = range; self.text = text; self.gradient = gradient
        self.typed = typed; self.reset = reset; self.onBegin = onBegin; self.help = help
    }

    var body: some View {
        ProSlider(title: title, value: $value, range: range, text: text, gradient: gradient,
                  typed: typed, reset: reset, autoReset: false, onEditing: { if $0 { onBegin?() } }, help: help)
    }
}
