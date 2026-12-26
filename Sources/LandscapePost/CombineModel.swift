import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI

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
    @ObservationIgnored private var flashTask: Task<Void, Never>?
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
    static var launchWarp = false
    static var launchDensity = MeshDensity.medium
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
    var pickingPoints = false { didSet { if pickingPoints { warping = false } } }
    /// Verformen: Gitter im Bild ziehen (schließt sich mit Passpunkten aus).
    var warping = false {
        didSet {
            if warping { pickingPoints = false; pendingBase = nil; message = "" } else { warpNode = nil; warpDrag = nil }
        }
    }
    /// Gewählter Knoten (Pfeiltasten), Dichte eines neuen Gitters.
    var warpNode: Int?
    var warpDensity = MeshDensity.medium
    /// Knoten unter der Maus beim Drücken und der laufende Zug.
    @ObservationIgnored var warpGrab: Int?
    @ObservationIgnored var warpDrag: WarpDrag?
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
                failure = error.localizedDescription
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

    /// Kurze Meldung in der Statuszeile, verschwindet nach ein paar Sekunden.
    func flash(_ text: String) {
        flashTask?.cancel()
        message = text
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, message == text { message = "" }
        }
    }

    /// `undoable`: false, wenn der Aufrufer den Rückgängig-Punkt schon mit `checkpointRebuild` gesetzt hat.
    func build(_ app: AppModel, keepPainted: Bool = false, undoable: Bool = true) {
        guard let p = app.project, !isBuilding else { return }
        isBuilding = true
        message = tr("Baue Ebenen auf …")
        buildLog = []
        let engine = app.engine
        // Der Aufbau hält die Sperre der Engine nicht: ein laufendes Rendern erst fertig werden lassen.
        scheduler.waitUntilIdle()
        // Vor dem Aufbau merken: Er ersetzt die Masken der Engine, danach gäbe es für ⌘Z nichts mehr zu sichern.
        if undoable { app.checkpointRebuild(p.layers.map(\.id)) }
        Task.detached(priority: .userInitiated) {
            do {
                let built = try engine.build(p, keepPainted: keepPainted) { line in Task { @MainActor in self.message = line; self.buildLog.append(line) } }
                await MainActor.run {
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
                    self.message = tr("Aufbau fehlgeschlagen: \(error.localizedDescription)")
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
            message = String(format: tr("Lokal ausgerichtet: bis %.0f px verformt, Restversatz bis %.1f → %.1f px"),
                             px, before.p90, after.p90) + tr(" – \(CommandID.toggleAlign.keyText) prüft")
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Ausrichten, Sonnenstern

    func refine(_ app: AppModel, around: CGPoint? = nil) {
        guard let id = selectedLayer, let p = app.project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        do {
            let r = try app.engine.refineAlignment(p, layer: id, around: around)
            let old = p.layers[i].nudge
            app.checkpoint()
            app.project?.layers[safe: i]?.nudge = r.nudge
            message = String(format: tr("Fein ausgerichtet: %+.1f / %+.1f px (Korrelation %.3f)"),
                             r.nudge[0] - old[0], r.nudge[1] - old[1], r.score)
        } catch {
            message = error.localizedDescription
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
            message = error.localizedDescription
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
        if e.keyCode == 53, aligning, warping {   // Esc beendet Verformen
            warping = false
            return true
        }
        if e.keyCode == 53, aligning, pickingPoints {   // Esc: Passpunkt abbrechen bzw. Modus beenden
            if pendingBase != nil { pendingBase = nil } else { pickingPoints = false }
            render(app)
            return true
        }
        // Einzelne Tasten über den Befehlskatalog (⌘-Kürzel erledigt die Menüleiste).
        if app.performStatusKey(e) { return true }
        if !e.modifierFlags.contains(.command), CommandID.matching(e, in: .combine).contains(where: perform) { return true }
        // Pfeiltasten: nur mit dem Verschieben-Werkzeug oder beim Ausrichten die Ebene fein verschieben
        // (⇧ = 10 px, ⌥ = ¼ px), sonst blättern wie in den anderen Stationen.
        let directions: [UInt16: (x: Double, y: Double)] = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)]
        guard let dir = directions[e.keyCode], e.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        let step = e.modifierFlags.contains(.shift) ? 10.0 : e.modifierFlags.contains(.option) ? 0.25 : 1.0
        if aligning, warping, let k = warpNode { nudgeNode(k, dir, step: step, app); return true }
        guard tool == .move || aligning else { return app.stepSessionStrip(e) }
        nudge(dir, step: step, app)
        return true
    }

    /// Gewählte Ebene (beim Ausrichten die verglichene) um `step` Pixel verschieben und sagen, was sich bewegt hat.
    private func nudge(_ dir: (x: Double, y: Double), step: Double, _ app: AppModel) {
        guard let p = app.project,
              let id = aligning ? alignLayer(p)?.id : selectedLayer,
              let i = p.layers.firstIndex(where: { $0.id == id }), i > 0 else {
            flash(tr("Die unterste Ebene lässt sich nicht verschieben – eine andere Ebene wählen."))
            return
        }
        app.checkpoint()
        if app.project?.layers[safe: i]?.manual != nil {
            app.project?.layers[safe: i]?.manual?.dx += dir.x * step
            app.project?.layers[safe: i]?.manual?.dy += dir.y * step
        } else {
            app.project?.layers[safe: i]?.nudge[0] += dir.x * step
            app.project?.layers[safe: i]?.nudge[1] += dir.y * step
        }
        let direction = dir.x < 0 ? tr("nach links") : dir.x > 0 ? tr("nach rechts") : dir.y > 0 ? tr("nach unten") : tr("nach oben")
        flash(tr("\(CombineGuide.name(p.layers[i], p)): \(step.formatted()) px \(direction)"))
    }
}
