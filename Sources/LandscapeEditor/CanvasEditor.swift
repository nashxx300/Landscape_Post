import CoreGraphics
import Foundation
import LandscapeCore
import Metal
import Observation

/// Werkzeuge im Bild bei Ebenen & Masken.
public enum LightTool: String, CaseIterable, Identifiable, Sendable {
    case hand, brush, erase, linear, radial, pipette, select, repair
    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .hand: "hand.raised"
        case .brush: "paintbrush.pointed"
        case .erase: "eraser"
        case .linear: "square.tophalf.filled"
        case .radial: "circle.dashed"
        case .pipette: "eyedropper"
        case .select: "wand.and.sparkles"
        case .repair: "bandage"
        }
    }
    public var help: String {
        switch self {
        case .hand: tr("Hand")
        case .brush: tr("Maske malen")
        case .erase: tr("Maske radieren")
        case .linear: tr("Verlauf")
        case .radial: tr("Radial")
        case .pipette: tr("Farbbereich")
        case .select: tr("Objekt auswählen")
        case .repair: tr("Reparieren")
        }
    }
}

/// Farbe für Dodge & Burn.
public enum PaintTone: String, CaseIterable, Identifiable, Sendable {
    case white = "Weiß", warm = "Warmweiß", black = "Schwarz"
    public var id: String { rawValue }
    public var linear: SIMD3<Float> {
        switch self {
        case .white: SIMD3(1, 1, 1)
        case .warm: SIMD3(1, 0.90, 0.74)
        case .black: SIMD3(0, 0, 0)
        }
    }
    public var linearDoubles: [Double] { [linear.x, linear.y, linear.z].map(Double.init) }
}

/// Modus der Pipette im Bild.
public enum PipetteMode: Sendable { case hue, curve, whiteBalance }

/// Werkzeuge und Interaktionen im Bild (Ebenen & Masken): Formen ziehen, Masken und Farbe malen, reparieren,
/// Farbbereich, Kurvenpunkt und Weißabgleich per Pipette. Bekommt neutrale Zeigerereignisse; was es zum Rechnen braucht
/// (Bildgröße, Bild vor der Ebene) und wann neu gerendert werden soll, liefert die Oberfläche über Rückrufe.
@MainActor @Observable
public final class CanvasEditor {
    public let layers: LayerEditor
    private var doc: Document { layers.doc }

    public var tool = LightTool.hand {
        didSet {
            guard tool != oldValue else { return }
            selection = nil
            // Reparieren hat eine eigene Pinselgröße: Weder schrumpft der Malpinsel noch vergisst Reparieren seine.
            if oldValue == .repair { repairBrush = brush; brush = paintBrush ?? brush }
            if tool == .repair { paintBrush = brush; brush = repairBrush }
            // Modelle schon laden, damit der erste Klick nicht wartet.
            if (tool == .select || (tool == .repair && repairByObject)), Segmenter.shared.isInstalled {
                Task.detached(priority: .userInitiated) { Segmenter.shared.prepare() }
            }
        }
    }
    public var brush: Brush = { var b = Brush(); b.radius = 300; b.hardness = 0; b.opacity = 1; return b }()
    public var tone = PaintTone.white
    /// Farbe von „Warm aufhellen“ (linear), wählbar; die App merkt sie sich.
    public var warmColor = PaintTone.warm.linear
    /// Farbe, mit der „Dodge & Burn“ gerade malt.
    public var paintTint: SIMD3<Float> { tone == .warm ? warmColor : tone.linear }
    /// Modus der Pipette (Farbbereich der Maske, Kurvenpunkt oder Weißabgleich).
    public var pipetteMode = PipetteMode.hue
    /// Pipette setzt einen Kurvenpunkt statt des Farbbereichs der Maske.
    public var pickCurve: Bool {
        get { pipetteMode == .curve }
        set { pipetteMode = newValue ? .curve : .hue }
    }
    /// Kanal der Kurve (0 RGB, 1–3 R, G, B) und gewählter Punkt.
    public var curveChannel = 0
    public var curvePoint: Int?
    /// Reparatur: Modus für neue Striche; ⌥-Klick setzt eine eigene Quelle (Versatz bleibt wie beim Stempel).
    public var repairMode = RepairMode.inpaint
    /// Reparatur: Objekt per Klick/Rahmen (SAM2) statt Pinsel entfernen.
    public var repairByObject = false {
        didSet {
            if repairByObject, Segmenter.shared.isInstalled {
                Task.detached(priority: .userInitiated) { Segmenter.shared.prepare() }
            }
        }
    }
    @ObservationIgnored private var repairBrush: Brush = {
        var b = Brush()
        b.radius = 80; b.hardness = 0.8; b.opacity = 1
        return b
    }()
    @ObservationIgnored private var paintBrush: Brush?
    public var sourcePoint: CGPoint?
    public var manualOffset: [Double]?
    /// Anfasser, den die Ansicht unter dem Zeiger gefunden hat (nil = neue Form aufziehen).
    public var grabbed: ShapeHandle?
    /// Rückmeldung für die Statuszeile.
    public var message = ""
    /// Ein Strich oder Formziehen läuft (dann ist ein Rückgängig-Punkt kein „Regler bedient“).
    @ObservationIgnored public private(set) var isStroking = false
    /// Ebene, die gerade gezogen wird (Radial, Verlauf, Drehen): erst beim Loslassen ins Projekt geschrieben,
    /// damit nicht bei jeder Bewegung alles neu aufgebaut und gespeichert wird. Der Renderer nimmt sie statt
    /// der gespeicherten.
    @ObservationIgnored public private(set) var live: Adjustment?

    /// Größe der Arbeitsfläche (Pixel), nil = noch kein Bild.
    @ObservationIgnored public var imageSize: () -> (width: Int, height: Int)? = { nil }
    /// Bild, das bei der gewählten Ebene ankommt (Pipette, Reparaturquelle).
    @ObservationIgnored public var belowImage: () -> MTLTexture? = { nil }
    /// Weißabgleich „wie aufgenommen“ (RAW), wenn im Projekt noch kein eigener Wert steht.
    @ObservationIgnored public var asShotWhiteBalance: () -> (temperature: Double, tint: Double)? = { nil }
    /// Neu rendern (die gezogene Ebene hat sich geändert).
    @ObservationIgnored public var requestRender: () -> Void = {}
    /// Eine Maske wird gerade bearbeitet (die Oberfläche blendet z. B. das Masken-Overlay ein).
    @ObservationIgnored public var onMaskEdited: () -> Void = {}

    public init(_ layers: LayerEditor) { self.layers = layers }

    private var scope: EditScope { layers.scope }

    /// Ebene im aktuellen Zustand (beim Ziehen die gezogene).
    public func adjustment(at i: Int) -> Adjustment? {
        guard let a = doc.project?[edits: scope][i] else { return nil }
        return live?.id == a.id ? live : a
    }

    /// Ebenen wie im Projekt, die gerade gezogene im aktuellen Zustand.
    public func withLive(_ list: [Adjustment]) -> [Adjustment] {
        guard let live else { return list }
        return list.map { $0.id == live.id ? live : $0 }
    }

    /// Form der gewählten Ebene ist mit dem aktuellen Werkzeug bearbeitbar (Anfasser zeigen).
    public var shapeEditable: Bool {
        guard tool == .linear || tool == .radial, let i = layers.index, let a = adjustment(at: i) else { return false }
        return a.kind == .glow || a.mask.shape == (tool == .linear ? .linear : .radial)
    }

    // MARK: Ebenen mit passendem Werkzeug

    /// Neue Anpassungsebene; eine leere will gleich bemalt werden.
    public func addLayer(filled: Bool) {
        layers.addLayer(filled: filled)
        if !filled && tool != .brush { tool = .brush }
    }

    /// Spezialebene einfügen und das passende Werkzeug wählen.
    public func addSpecial(_ kind: AdjustmentKind, brightest: CGPoint? = nil) {
        layers.addSpecial(kind, brightest: brightest)
        switch kind {
        case .dodgeBurn:
            tool = .brush; brush.hardness = 0; brush.opacity = 0.1; tone = .white
        case .repair:
            tool = .repair
        case .vignette, .glow:
            tool = .radial
        case .skyGradient:
            tool = .linear
        default: break
        }
    }

    /// Werkzeug- und Pinselbefehle; false = gehört nicht hierher.
    public func perform(_ c: CommandID) -> Bool {
        switch c {
        case .toolHand: tool = .hand
        case .toolBrush: tool = .brush
        case .toolErase: tool = .erase
        case .toolLinear: tool = .linear
        case .toolRadial: tool = .radial
        case .toolPipette: tool = .pipette; pipetteMode = .hue
        case .toolWhiteBalancePipette: tool = .pipette; pipetteMode = .whiteBalance
        case .toolRepair: tool = .repair
        case .toolSelect: tool = .select
        case .brushSmaller: brush.radius = max(5, brush.radius / 1.15)
        case .brushLarger: brush.radius = min(5000, brush.radius * 1.15)
        case .swapColor:
            if layers.current?.kind == .dodgeBurn, tool == .brush { tone = tone == .black ? .white : .black }
            else { tool = tool == .erase ? .brush : .erase }
        case .newEmptyLayer: addLayer(filled: false)
        case .newFilledLayer: addLayer(filled: true)
        case .newRepairLayer: addSpecial(.repair)
        default: return false
        }
        return true
    }

    // MARK: Ziehen und Malen

    private var activeIndex: Int?
    /// Ebene, die der laufende Zug angelegt hat (wird bei bloßem Klick wieder entfernt).
    private var createdLayer: UUID?
    private var lastPoint: CGPoint?
    private var strokePoints: [CGPoint] = []
    private var dragMode: DragMode?

    enum DragMode {
        case newShape(CGPoint, Adjustment), moveCenter(CGPoint, Adjustment), resize(ShapeHandle), moveStart, moveEnd, moveLine(CGPoint, Adjustment)
        /// Radial drehen bzw. Übergang ändern: Ausgangswert (Mauswinkel bzw. Ellipsenabstand) und Ebene beim Greifen.
        case rotate(Double, Adjustment), feather(Double, Adjustment)
    }

    /// Warum das gewählte Werkzeug auf der gewählten Ebene nichts bewirkt; nil = es wirkt. Die Werkzeugoptionen zeigen
    /// es, bevor man vergeblich malt.
    public var toolHint: String? {
        guard let a = layers.current else {
            return tool == .erase ? tr("Radieren wirkt nur auf Ebenen. Etwas aus dem Foto entfernen: Reparieren\(CommandID.toolRepair.hint)") : nil
        }
        switch tool {
        case .hand: return nil
        case .brush where a.kind == .repair: return tr("Reparaturebene: mit \(CommandID.toolRepair.keyText) reparieren")
        case .erase where a.kind == .repair: return tr("Reparaturebene: letzten Strich im Panel entfernen")
        case .select where a.kind == .repair || a.kind.hasPaint: return tr("Objekt auswählen: erst eine Anpassungsebene wählen")
        case .linear where a.kind == .glow: return tr("Glow hat keinen Verlauf – mit Radial\(CommandID.toolRadial.hint) Mitte und Größe setzen")
        case .linear, .radial, .repair:
            // Diese Werkzeuge legen auf einer unpassenden Ebene selbst eine neue an.
            if (a.kind == .repair) != (tool == .repair) { return nil }
        case .pipette where pipetteMode != .hue && a.kind.isSpecial: return ToolAvailability.notOnSpecialLayer.lockedHint
        default: break
        }
        if layers.isOff(a) { return tr("Diese Ebene oder ihre Gruppe ist ausgeschaltet: erst in der Liste das Häkchen setzen") }
        if tool == .brush, a.paintingAddsNothing {
            return tr("Malen holt hier nur Wegradiertes zurück. Frei malen: Maske → „Nur gemalt“ oder eine neue leere Ebene")
        }
        return nil
    }

    /// Ebene, auf die das Werkzeug wirkt; auf dem Hintergrund wird sie angelegt.
    /// −1 = Kurvenpunkt auf dem Hintergrund.
    private func target(_ pt: CGPoint) -> Int? {
        let cur = layers.current
        switch tool {
        case .hand:
            return nil
        case .repair:
            if cur?.kind != .repair { addSpecial(.repair) }
        case .brush:
            if cur == nil { layers.insert(.layer(filled: false, name: layers.nextName())) }
            else if cur?.kind == .repair { message = toolHint ?? ""; return nil }
        case .erase:
            if cur == nil || cur?.kind == .repair { message = toolHint ?? ""; return nil }
        case .linear, .radial:
            if tool == .linear, cur?.kind == .glow { message = toolHint ?? ""; return nil }
            if cur == nil || cur?.kind == .repair {
                let a = Adjustment.layer(filled: true, name: layers.nextName())
                layers.insert(a)
                createdLayer = a.id
            }
        case .pipette:
            if pipetteMode != .hue {
                if cur?.kind.isSpecial == true { message = toolHint ?? ""; return nil }
                return layers.index ?? -1
            }
            if let src = belowImage(), Self.isGrey(gammaColor(src, pt)) {
                message = tr("Hier ist kaum Farbe – auf eine farbige Stelle klicken")
                return nil
            }
            if cur == nil { layers.insert(.layer(filled: true, name: layers.nextName())) }
        case .select:
            if cur == nil { layers.insert(.layer(filled: false, name: layers.nextName())) }
            else if cur?.kind == .repair || cur?.kind.hasPaint == true { message = toolHint ?? ""; return nil }
        }
        return layers.index
    }

    /// Ein Zeigerereignis im Bild.
    public func stroke(_ e: PointerEvent) {
        guard let size = imageSize() else { return }
        if e.phase == .began {
            message = ""
            isStroking = true
            activeIndex = target(e.point)
            if activeIndex.map({ $0 >= 0 }) == true, [.brush, .erase, .linear, .radial, .pipette, .select].contains(tool),
               tool != .pipette || pipetteMode == .hue, activeIndex.flatMap({ doc.project?[edits: scope][$0].kind }) != .dodgeBurn {
                onMaskEdited()
            }
        }
        defer { if e.phase == .ended { isStroking = false } }
        guard let i = activeIndex else { return }
        if i < 0 {   // Kurvenpunkt oder Weißabgleich auf dem Hintergrund
            if e.phase == .began {
                if pipetteMode == .whiteBalance { pickWhiteBalancePoint(e.point) }
                else { pickCurvePoint(e.point) }
            }
            return
        }
        guard let n = doc.project?[edits: scope].count, i < n else { return }
        switch tool {
        case .hand: break
        case .linear, .radial: dragShape(e, i, Double(size.width), Double(size.height))
        case .brush, .erase: paint(e, i, size)
        case .repair:
            if repairByObject { selectObject(e, i, size) } else { paint(e, i, size) }
        case .pipette:
            if e.phase == .began {
                switch pipetteMode {
                case .hue: pickRange(e.point, i)
                case .curve: pickCurvePoint(e.point)
                case .whiteBalance: pickWhiteBalancePoint(e.point)
                }
            }
        case .select: selectObject(e, i, size)
        }
        if e.phase == .ended { activeIndex = nil }
    }

    /// Radial: Lage eines Bildpunkts (uv) relativ zur Ellipse – Winkel in Bildpixeln (Bild-y nach unten)
    /// und Abstand in Ellipsenradien (1 = Rand).
    private func ellipsePolar(_ u: CGPoint, _ m: AdjustMask, _ W: Double, _ H: Double) -> (angle: Double, k: Double) {
        let dx = u.x - m.centerX, dy = (u.y - m.centerY) * H / W   // in Bildbreiten
        let t = m.angle * .pi / 180
        let ex = (cos(t) * dx + sin(t) * dy) / max(m.radiusX, 1e-4), ey = (-sin(t) * dx + cos(t) * dy) / max(m.radiusY, 1e-4)
        return (atan2(dy, dx), hypot(ex, ey))
    }

    /// Winkel auf -180…180° (wie der Regler).
    private static func wrap(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d <= -180 { d += 360 }
        return d
    }

    private func dragShape(_ e: PointerEvent, _ i: Int, _ W: Double, _ H: Double) {
        guard var a = adjustment(at: i) else { return }
        let phase = e.phase, shift = e.modifiers.contains(.shift)
        let u = CGPoint(x: e.point.x / W, y: e.point.y / H)
        if phase == .began {
            beginShapeDrag(&a, at: u, W, H)
            live = a
            requestRender()
            return
        }
        guard let mode = dragMode else { return }
        // Nur geklickt, nicht gezogen: Form bleibt, wie sie war.
        if case .newShape(let s, let orig) = mode, phase == .ended, hypot((u.x - s.x) * W, (u.y - s.y) * H) < max(6, W * 0.003) {
            discardClick(on: a.id, at: i, restoring: orig)
            return
        }
        applyDrag(mode, to: &a, u, shift: shift, W, H)
        if phase == .ended {
            dragMode = nil
            live = nil
            grabbed = nil
            createdLayer = nil
            doc.project?[edits: scope][i] = a   // rendert über die Beobachtung des Projekts
        } else {
            live = a
            requestRender()
        }
    }

    /// Entscheidet beim Aufsetzen anhand des gegriffenen Anfassers, was das Ziehen bewirkt.
    private func beginShapeDrag(_ a: inout Adjustment, at u: CGPoint, _ W: Double, _ H: Double) {
        let want: MaskShape = tool == .linear ? .linear : .radial
        doc.checkpoint()
        let handle = grabbed
        let orig = a
        if a.kind == .glow {
            switch handle {
            case .center: dragMode = .moveCenter(u, a)
            case .radiusX, .radiusY: dragMode = .resize(.radiusX)
            default: dragMode = .newShape(u, orig); a.glow.centerX = u.x; a.glow.centerY = u.y
            }
        } else if a.mask.shape != want || handle == nil {
            a.mask.shape = want
            dragMode = .newShape(u, orig)
            if want == .linear { a.mask.startX = u.x; a.mask.startY = u.y; a.mask.endX = u.x; a.mask.endY = u.y }
            else {
                // Neu aufgezogen wird achsparallel, sonst passt die Ellipse nicht zur Mausbewegung.
                a.mask.centerX = u.x; a.mask.centerY = u.y; a.mask.radiusX = 0.01; a.mask.radiusY = 0.01; a.mask.angle = 0
            }
        } else {
            switch handle! {
            case .center: dragMode = .moveCenter(u, a)
            case .radiusX, .radiusY: dragMode = .resize(handle!)
            case .start: dragMode = .moveStart
            case .end: dragMode = .moveEnd
            case .line: dragMode = .moveLine(u, a)
            case .rotate: dragMode = .rotate(ellipsePolar(u, a.mask, W, H).angle, a)
            case .feather: dragMode = .feather(ellipsePolar(u, a.mask, W, H).k, a)
            }
        }
    }

    /// Ein Klick ohne Ziehen nimmt zurück, was das Aufsetzen verändert hat.
    private func discardClick(on layer: UUID, at i: Int, restoring orig: Adjustment) {
        dragMode = nil; live = nil; grabbed = nil
        if createdLayer == layer {
            // Ebene entstand erst durch diesen Klick: wieder weg.
            doc.project?[edits: scope].remove(at: i)
            layers.selected = nil
        } else if orig != doc.project?[edits: scope][i] {
            doc.project?[edits: scope][i] = orig
        } else {
            requestRender()
        }
        createdLayer = nil
    }

    private func applyDrag(_ mode: DragMode, to a: inout Adjustment, _ u: CGPoint, shift: Bool, _ W: Double, _ H: Double) {
        switch mode {
        case .moveCenter(let start, let orig):
            let dx = u.x - start.x, dy = u.y - start.y
            if a.kind == .glow { a.glow.centerX = orig.glow.centerX + dx; a.glow.centerY = orig.glow.centerY + dy }
            else { a.mask.centerX = orig.mask.centerX + dx; a.mask.centerY = orig.mask.centerY + dy }
        case .resize(let h):
            resize(&a, h, to: u, shift: shift, W, H)
        case .newShape(let s, _):
            drawNewShape(&a, from: s, to: u, shift: shift, W, H)
        case .rotate(let start, let orig):
            var deg = orig.mask.angle + (ellipsePolar(u, orig.mask, W, H).angle - start) * 180 / .pi
            if shift { deg = (deg / 15).rounded() * 15 }
            a.mask.angle = Self.wrap(deg)
        case .feather(let start, let orig):
            // Innere Ellipse folgt der Maus: innen = volle Wirkung, dazwischen der Übergang.
            let inner = 1 - min(max(orig.mask.feather / 100, 0), 1)
            let k = min(max(inner + ellipsePolar(u, orig.mask, W, H).k - start, 0), 1)
            a.mask.feather = ((1 - k) * 100).rounded()
        case .moveStart: a.mask.startX = u.x; a.mask.startY = u.y
        case .moveEnd: a.mask.endX = u.x; a.mask.endY = u.y
        case .moveLine(let start, let orig):
            let dx = u.x - start.x, dy = u.y - start.y
            a.mask.startX = orig.mask.startX + dx; a.mask.startY = orig.mask.startY + dy
            a.mask.endX = orig.mask.endX + dx; a.mask.endY = orig.mask.endY + dy
        }
    }

    /// Radius am Anfasser: Abstand zur Mitte entlang der gedrehten Achse, in Bildbreiten.
    private func resize(_ a: inout Adjustment, _ h: ShapeHandle, to u: CGPoint, shift: Bool, _ W: Double, _ H: Double) {
        let cx = a.kind == .glow ? a.glow.centerX : a.mask.centerX, cy = a.kind == .glow ? a.glow.centerY : a.mask.centerY
        let dx = u.x - cx, dy = (u.y - cy) * H / W
        if a.kind == .glow {
            a.glow.size = max(hypot(dx, dy), 0.005)
        } else {
            let ang = a.mask.angle * .pi / 180
            let ex = abs(cos(ang) * dx + sin(ang) * dy), ey = abs(-sin(ang) * dx + cos(ang) * dy)
            if shift {
                let r = max(h == .radiusX ? ex : ey, 0.01); a.mask.radiusX = r; a.mask.radiusY = r
            } else if h == .radiusX { a.mask.radiusX = max(ex, 0.01) } else { a.mask.radiusY = max(ey, 0.01) }
        }
    }

    /// Neu aufziehen: vom Aufsetzpunkt `s` bis zur Maus.
    private func drawNewShape(_ a: inout Adjustment, from s: CGPoint, to u: CGPoint, shift: Bool, _ W: Double, _ H: Double) {
        let dxw = abs(u.x - s.x), dyw = abs(u.y - s.y) * H / W   // in Bildbreiten
        if a.kind == .glow {
            let r = hypot(dxw, dyw)
            if r > 0.005 { a.glow.size = r }
        } else if a.mask.shape == .radial {
            a.mask.centerX = s.x; a.mask.centerY = s.y
            if shift {
                let r = max(hypot(dxw, dyw), 0.01); a.mask.radiusX = r; a.mask.radiusY = r
            } else {
                a.mask.radiusX = max(dxw, 0.01); a.mask.radiusY = max(dyw, 0.01)
            }
        } else {
            a.mask.endX = u.x; a.mask.endY = u.y
        }
    }

    /// Trackpad-Drehung: während der Geste nur live rendern, beim Ende einmal ins Projekt schreiben.
    public func rotate(by deg: Double, ended: Bool) {
        guard let i = layers.index, var a = adjustment(at: i), a.kind != .glow, a.mask.shape == .radial else { return }
        if live == nil {
            doc.checkpoint()
            onMaskEdited()
        }
        a.mask.angle = Self.wrap(a.mask.angle - deg)
        if ended {
            live = nil
            doc.project?[edits: scope][i] = a
        } else {
            live = a
            requestRender()
        }
    }

    private func paint(_ e: PointerEvent, _ i: Int, _ size: (width: Int, height: Int)) {
        guard let a = doc.project?[edits: scope][i] else { return }
        let pt = e.point
        let r = brush.radius / doc.light.fullScale
        if e.phase == .began {
            strokePoints = [pt]
            lastPoint = pt
            if a.kind == .repair {
                if e.modifiers.contains(.option) {
                    sourcePoint = CGPoint(x: pt.x / Double(size.width), y: pt.y / Double(size.height))
                    manualOffset = nil
                    lastPoint = nil
                    strokePoints = []
                    message = tr("Quelle gesetzt – jetzt über den Fehler malen")
                }
                return
            }
            layers.beginPainting(i)
            dab([pt], doc.project![edits: scope][i])
            return
        }
        guard let last = lastPoint else { return }
        let d = hypot(pt.x - last.x, pt.y - last.y)
        let step = max(1, 0.15 * r)
        let n = Int(d / step)
        guard n > 0 || e.phase == .ended else { return }
        let pts = (0..<max(n, 1)).map { k -> CGPoint in
            let t = CGFloat(k + 1) / CGFloat(max(n, 1))
            return CGPoint(x: last.x + (pt.x - last.x) * t, y: last.y + (pt.y - last.y) * t)
        }
        lastPoint = pts.last
        if a.kind == .repair {
            strokePoints += pts
            if e.phase == .ended { finishRepair(i, size) }
            return
        }
        dab(pts, doc.project![edits: scope][i])
        if e.phase == .ended { lastPoint = nil }
    }

    private func dab(_ pts: [CGPoint], _ a: Adjustment) {
        if a.kind.hasPaint {
            doc.light.paintColor(a.id, points: pts, brush: brush, color: paintTint, erase: tool == .erase)
        } else {
            var b = brush
            b.white = (tool != .erase) != a.paintMaskFlipped
            doc.light.paintMask(a, points: pts, brush: b)
        }
        doc.lightRevision += 1
    }

    private func finishRepair(_ i: Int, _ size: (width: Int, height: Int)) {
        guard let src = belowImage(), !strokePoints.isEmpty else { return }
        let W = Double(size.width), H = Double(size.height)
        var s = RepairStroke(points: strokePoints.map { [Double($0.x) / W, Double($0.y) / H] }, radius: brush.radius)
        if let sp = sourcePoint, manualOffset == nil {
            manualOffset = [Double(sp.x) - s.points[0][0], Double(sp.y) - s.points[0][1]]
        }
        s.mode = repairMode
        if repairMode == .inpaint { s.fill = .pending } else { s.offset = manualOffset ?? doc.light.findSource(for: s, in: src) }
        doc.checkpoint()
        doc.project?[edits: scope][i].repairs.append(s)
        strokePoints = []
        lastPoint = nil
        refreshFills()
    }

    // MARK: Entfernen (Inhalt)

    @ObservationIgnored private var fillTask: Task<Void, Never>?

    /// Rechnet fehlende oder überholte Füllpläne der gewählten Reparaturebene im Hintergrund, einen nach dem anderen.
    /// Überholt sind sie nach „Anderer Versuch“ oder mit einem neuen Rand; bis dahin gilt der alte Plan.
    public func refreshFills() {
        guard fillTask == nil, let a = layers.current, a.kind == .repair,
              let n = a.repairs.firstIndex(where: \.needsFill), let src = belowImage() else { return }
        let stroke = a.repairs[n], earlier = Array(a.repairs[..<n]), id = a.id, light = doc.light
        let isNew = stroke.fill?.isPending == true
        if isNew { message = tr("Passende Stücke der Umgebung werden gesucht …") }
        fillTask = Task { [weak self] in
            // Am Regler „Rand“ nicht jede Zwischenstellung rechnen.
            if !isNew { try? await Task.sleep(for: .milliseconds(150)) }
            let fill = await Task.detached(priority: .userInitiated) { light.contentFill(for: stroke, in: src, after: earlier) }.value
            guard let self else { return }
            self.fillTask = nil
            self.attach(fill, to: stroke, layer: id, isNew: isNew)
            self.refreshFills()
        }
    }

    /// Fertigen Plan eintragen, ohne eigenen Rückgängig-Schritt. Wurde der Strich inzwischen geändert oder
    /// zurückgenommen, verfällt der Plan. Ohne Plan (rundherum zu wenig Bild) wird weich gefüllt wie früher.
    private func attach(_ fill: RepairFill?, to stroke: RepairStroke, layer id: UUID, isNew: Bool) {
        let key = stroke.fillKey
        guard let i = doc.project?[edits: scope].firstIndex(where: { $0.id == id }),
              let n = doc.project?[edits: scope][i].repairs.firstIndex(where: { $0.needsFill && $0.fillKey == key }) else { return }
        doc.project?[edits: scope][i].repairs[n].fill = fill
        if isNew { message = tr("Entfernt. Noch nicht gut? „Anderer Versuch“ im Panel „Reparatur“, oder ⌘Z") }
    }

    /// Wartet, bis alle Pläne gerechnet sind (Tests).
    public func waitForFills() async { while let t = fillTask { await t.value } }

    // MARK: Objekt auswählen

    /// Laufende Auswahl: Ebene, Klickpunkte und Rahmen (neue Ebene oder anderes Werkzeug = neue Auswahl).
    public struct Selection: Equatable {
        public var layer: UUID
        public var points: [SelectPoint] = []
        public var box: SelectBox?
    }
    public private(set) var selection: Selection?
    /// Rahmen, der gerade aufgezogen wird (normiert).
    public private(set) var dragBox: SelectBox?
    @ObservationIgnored private var selectStart: (point: CGPoint, mods: KeyShortcut.Modifiers)?

    /// Klick = Objekt dazu, ⌥-Klick = gehört nicht dazu, ⇧-Klick = neue Auswahl, Ziehen = Rahmen ums Objekt (neue
    /// Auswahl, Klicks verfeinern ihn danach). Die Maske ersetzt die gemalte Maske der Ebene und lässt sich danach
    /// mit dem Pinsel nacharbeiten.
    private func selectObject(_ e: PointerEvent, _ i: Int, _ size: (width: Int, height: Int)) {
        let W = Double(size.width), H = Double(size.height)
        switch e.phase {
        case .began:
            selectStart = (e.point, e.modifiers)
            dragBox = nil
        case .moved:
            guard let s = selectStart else { return }
            if dragBox != nil || hypot(e.point.x - s.point.x, e.point.y - s.point.y) >= max(6, W * 0.003) {
                dragBox = SelectBox(x0: s.point.x / W, y0: s.point.y / H, x1: e.point.x / W, y1: e.point.y / H)
            }
        case .ended:
            guard let s = selectStart, let a = doc.project?[edits: scope][i] else { return }
            selectStart = nil
            if tool == .repair {
                if let b = dragBox {
                    dragBox = nil
                    runRepairObject(points: [], box: b, i)
                } else {
                    runRepairObject(points: [SelectPoint(x: s.point.x / W, y: s.point.y / H, positive: true)], box: nil, i)
                }
                return
            }
            if let b = dragBox {
                dragBox = nil
                runSelection(Selection(layer: a.id, box: b), i)
            } else {
                var sel = selection?.layer == a.id && !s.mods.contains(.shift) ? selection! : Selection(layer: a.id)
                sel.points.append(SelectPoint(x: s.point.x / W, y: s.point.y / H, positive: !s.mods.contains(.option)))
                runSelection(sel, i)
            }
        }
    }

    private func runRepairObject(points: [SelectPoint], box: SelectBox?, _ i: Int) {
        guard let a = doc.project?[edits: scope][i], let size = imageSize() else { return }
        guard Segmenter.shared.isInstalled else { message = tr("Objekt entfernen: erst das KI-Modell laden (Panel Ebenen & Masken)"); return }
        guard let src = belowImage() else { return }
        message = tr("Objekt wird erkannt und entfernt …")
        let id = a.id, light = doc.light
        let mode = manualOffset != nil ? repairMode : .inpaint
        let manual = manualOffset
        Task.detached(priority: .userInitiated) {
            let png: Data?
            var failure: String?
            var offset = manual ?? [0, 0]
            do {
                if let m = try Segmenter.shared.mask(src, points: points, box: box, width: size.width, height: size.height) {
                    png = light.maskPNGData(from: m)
                    if manual == nil, mode != .inpaint, let png {
                        var probe = RepairStroke(points: [], radius: 0, maskData: png)
                        probe.mode = mode
                        offset = light.findSource(for: probe, in: src)
                    }
                } else {
                    png = nil
                }
            } catch {
                png = nil
                failure = CanvasEditor.selectionFailure(error, tr("Objekt entfernen"))
            }
            let resolvedOffset = offset, failureText = failure
            await MainActor.run {
                guard let png, let idx = self.doc.project?[edits: self.scope].firstIndex(where: { $0.id == id }) else {
                    self.message = failureText ?? tr("Objekt entfernen fehlgeschlagen"); return
                }
                var s = RepairStroke(points: [], radius: 0, maskData: png)
                s.mode = mode
                s.offset = resolvedOffset
                if mode == .inpaint { s.fill = .pending }
                self.doc.checkpoint()
                self.doc.project?[edits: self.scope][idx].repairs.append(s)
                self.message = tr("Objekt entfernt – mit ⌘Z rückgängig, weitere anklicken oder Rahmen ziehen")
                self.refreshFills()
            }
        }
    }

    /// Meldet einen Fehler der Objekt-Auswahl; fehlt das KI-Modell, mit Hinweis wo man es lädt.
    nonisolated private static func selectionFailure(_ error: Error, _ what: String) -> String {
        if !Segmenter.shared.isInstalled {
            ErrorReporter.logger("Canvas").error("\(what, privacy: .public): Modell fehlt (\(String(describing: error), privacy: .public))")
            let text = tr("\(what) ging nicht: KI-Modell fehlt – unter Einstellungen laden")
            ErrorReporter.show(text)
            return text
        }
        return ErrorReporter.report(error, what, category: "Canvas")
    }

    private func runSelection(_ sel: Selection, _ i: Int) {
        guard let a = doc.project?[edits: scope][i], let size = imageSize() else { return }
        guard Segmenter.shared.isInstalled else { message = tr("Objekt auswählen: erst das KI-Modell laden (Panel Ebenen & Masken)"); return }
        guard let src = belowImage() else { return }
        selection = sel
        layers.beginPainting(i)
        message = tr("Objekt wird ausgewählt …")
        let id = a.id, light = doc.light
        Task.detached(priority: .userInitiated) {
            let m: MTLTexture?
            var failure: String?
            do { m = try Segmenter.shared.mask(src, points: sel.points, box: sel.box, width: size.width, height: size.height) }
            catch { m = nil; failure = CanvasEditor.selectionFailure(error, tr("Objekt auswählen")) }
            let failureText = failure
            await MainActor.run {
                guard let m, let a = self.doc.project?[edits: self.scope].first(where: { $0.id == id }) else {
                    self.message = failureText ?? tr("Objekt auswählen fehlgeschlagen"); return
                }
                light.setPaintMask(a, m)
                self.doc.lightRevision += 1
                let n = sel.points.filter(\.positive).count, k = sel.points.count - n
                var parts: [String] = []
                if sel.box != nil { parts.append(tr("Rahmen")) }
                if n > 0 { parts.append(n == 1 ? tr("1 Punkt") : tr("\(n) Punkte")) }
                if k > 0 { parts.append(tr("\(k) ausgeschlossen")) }
                self.message = tr("Objekt: ") + parts.joined(separator: ", ")
                    + tr(" – Klick fügt hinzu, ⌥-Klick schließt aus, ⇧-Klick oder Rahmen neu")
            }
        }
    }

    /// Klickpunkte und Rahmen der Auswahl für die gewählte Ebene (zum Einzeichnen), in Pixeln der Arbeitsfläche.
    public var selectionMarks: SelectionMarks? {
        guard tool == .select || (tool == .repair && repairByObject), let size = imageSize() else { return nil }
        let W = Double(size.width), H = Double(size.height)
        func rect(_ b: SelectBox) -> CGRect { CGRect(x: b.x0 * W, y: b.y0 * H, width: (b.x1 - b.x0) * W, height: (b.y1 - b.y0) * H) }
        if let b = dragBox { return SelectionMarks(points: [], box: rect(b)) }
        guard let s = selection, s.layer == layers.current?.id else { return nil }
        return SelectionMarks(points: s.points.map { (CGPoint(x: $0.x * W, y: $0.y * H), $0.positive) }, box: s.box.map(rect))
    }

    // MARK: Pipette

    private func gammaColor(_ src: MTLTexture, _ pt: CGPoint) -> SIMD3<Double> {
        let c = doc.light.pixel(src, pt)
        let l = SIMD3<Double>(Double(c.x), Double(c.y), Double(c.z)).clamped(lowerBound: .zero, upperBound: .one)
        return SIMD3(pow(l.x, 1 / 2.2), pow(l.y, 1 / 2.2), pow(l.z, 1 / 2.2))
    }

    /// Pipette in der Kurve: Punkt beim gemessenen Ton (Ebene oder Hintergrund).
    private func pickCurvePoint(_ pt: CGPoint) {
        guard let src = belowImage() else { return }
        let g = gammaColor(src, pt)
        let i = layers.index
        var curves = i.map { doc.project![edits: scope][$0].curves } ?? doc.project?.backgroundLook.curves ?? Curves()
        doc.checkpoint()
        let x: Double = curveChannel == 0 ? 0.2126 * g.x + 0.7152 * g.y + 0.0722 * g.z : [g.x, g.y, g.z][curveChannel - 1]
        var pts = curves.points[curveChannel]
        if let k = pts.firstIndex(where: { abs($0[0] - x) < 0.02 }) {
            curvePoint = k
        } else {
            pts.append([x, Curves.evaluate(pts, at: x)])
            pts.sort { $0[0] < $1[0] }
            curvePoint = pts.firstIndex { $0[0] == x }
            curves.points[curveChannel] = pts
        }
        if let i { doc.project?[edits: scope][i].curves = curves } else { doc.project?.backgroundLook.curves = curves }
        message = String(format: tr("Punkt bei %.0f gesetzt – in der Kurve ziehen"), x * 255)
    }

    /// Pipette: Farbbereich der Maske.
    private func pickRange(_ pt: CGPoint, _ i: Int) {
        guard let src = belowImage() else { return }
        let h = Self.hue(gammaColor(src, pt))
        doc.checkpoint()
        let old = doc.project![edits: scope][i].mask
        doc.project?[edits: scope][i].mask.hueEnabled = true
        doc.project?[edits: scope][i].dropEmptyInvert(before: old)
        doc.project?[edits: scope][i].mask.hue = h
        message = String(format: tr("Farbbereich: %.0f°"), h)
    }

    /// Pipette im Weißabgleich: gemessenen Bildpunkt als neutrales Grau festlegen (Hintergrund oder Ebene).
    private func pickWhiteBalancePoint(_ pt: CGPoint) {
        guard let src = belowImage() else { return }
        let c = doc.light.pixel(src, pt)
        guard max(c.x, max(c.y, c.z)) > 1e-4 else {
            message = tr("Punkt zu dunkel für Weißabgleich")
            return
        }
        let target = layers.paramTarget
        switch target {
        case .background:
            let fallback = asShotWhiteBalance()
            let curTemp = doc.project?.develop.temperature ?? fallback?.temperature ?? 6500
            let curTint = doc.project?.develop.tint ?? fallback?.tint ?? 0
            guard let wb = Developer.whiteBalance(for: c, current: (curTemp, curTint)) else {
                message = tr("Weißabgleich an dieser Stelle nicht möglich – eine hellere, neutrale Stelle anklicken")
                return
            }
            let temp = wb.temperature.rounded(), tint = wb.tint.rounded()
            doc.checkpoint()
            doc.project?.setValue(.temperature, temp, on: .background, scope: scope)
            doc.project?.setValue(.tint, tint, on: .background, scope: scope)
            message = String(format: tr("Weißabgleich: %.0f K, %+.0f"), temp, tint)
        case .layer(let id):
            let r = max(Double(c.x), 1e-5), g = max(Double(c.y), 1e-5), b = max(Double(c.z), 1e-5)
            let temp = (log2(b / r) / 0.70 * 100).rounded()
            let tint = (log2(g / sqrt(r * b)) / 0.30 * 100).rounded()
            doc.checkpoint()
            doc.project?.setValue(.temperature, temp, on: .layer(id), scope: scope)
            doc.project?.setValue(.tint, tint, on: .layer(id), scope: scope)
            message = String(format: tr("Weißabgleich (Ebene): %+.0f / %+.0f"), temp, tint)
        case .frame:
            break
        }
    }

    /// Zu wenig Farbe für einen Farbbereich (die Maske nimmt solche Stellen auch nicht auf).
    static func isGrey(_ c: SIMD3<Double>) -> Bool { c.max() - c.min() < 0.06 * max(c.max(), 1e-6) }

    /// Farbton (Grad) einer Farbe im Gamma-Raum.
    public static func hue(_ c: SIMD3<Double>) -> Double {
        let mx = c.max(), mn = c.min(), d = mx - mn
        guard d > 1e-6 else { return 0 }
        var h: Double
        if mx == c.x { h = ((c.y - c.z) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == c.y { h = (c.z - c.x) / d + 2 }
        else { h = (c.x - c.y) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }
}
