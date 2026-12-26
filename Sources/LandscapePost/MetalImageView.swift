import LandscapeCore
import LandscapeEditor
import MetalKit
import os
import SwiftUI

/// sRGB-8-Bit-Farbwerte (R, G, B, Luminanz) unter dem Mauszeiger.
struct PixelReadout: Equatable {
    let r: Int
    let g: Int
    let b: Int
    let l: Int
}

/// Zoom-Zustand für die Canvas-Statusleiste (live Prozentanzeige + gezielte Zoom-Befehle).
@MainActor @Observable
final class CanvasZoom {
    enum Action: Equatable { case fit, percent(Double), step(Double) }
    var percent: Int = 100
    var isFitted: Bool = true
    var pending: (id: Int, kind: Action)?
    @ObservationIgnored private var nextID = 0

    func set(_ kind: Action) {
        nextID += 1
        pending = (nextID, kind)
    }
}

/// Zoomknöpfe der Leiste unter dem Bild (Licht & Farbe und Kombinieren).
struct ZoomControls: View {
    let zoom: CanvasZoom

    var body: some View {
        HStack(spacing: 8) {
            Button { zoom.set(.step(1 / 1.25)) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.borderless)
                .disabled(zoom.isFitted)
                .tip(tr("Herauszoomen"))
                .accessibilityLabel(tr("Herauszoomen"))
            Menu {
                Button("Einpassen") { zoom.set(.fit) }
                Divider()
                ForEach([50, 100, 200], id: \.self) { p in
                    Button("\(p) %") { zoom.set(.percent(Double(p))) }
                }
            } label: {
                Text(zoom.isFitted ? "Einpassen (\(zoom.percent) %)" : "\(zoom.percent) %")
                    .font(.system(size: 11).monospacedDigit())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .tip(tr("Zoomstufe wählen (Doppelklick ins Bild: Einpassen ↔ 100 %)"))
            Button { zoom.set(.step(1.25)) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.borderless)
                .tip(tr("Hineinzoomen"))
                .accessibilityLabel(tr("Hineinzoomen"))
        }
    }
}

enum ImageTool: Equatable {
    case pan
    /// Pinsel mit Radius in Pixeln der angezeigten Textur.
    case brush(radius: Double)
    /// Ziehen liefert Striche ohne Pinselcursor (z. B. Zuschnitt verschieben).
    case drag
}

/// Zeigt eine lineare rgba16Float-Textur an: einpassen, Scrollrad/Pinch = Zoom, Ziehen = Verschieben,
/// Doppelklick = einpassen/100 %. Mit Pinsel: Ziehen malt, Leertaste gedrückt = Verschieben.
struct MetalImageView: NSViewRepresentable {
    let texture: MTLTexture?
    /// Vorher-Bild gleicher Größe: links vom verschiebbaren Schieber gezeigt, rechts `texture`.
    var compare: MTLTexture?
    /// Beschriftung links und rechts vom Schieber.
    var compareLabels = (tr("Vorher"), tr("Nachher"))
    var tool: ImageTool = .pan
    /// Punkte in Pixeln der Textur (Ursprung oben links).
    var onStroke: ((StrokePhase, CGPoint) -> Void)?
    /// Tastendruck, den die Ansicht nicht selbst braucht; true = verarbeitet.
    var onKey: ((NSEvent) -> Bool)?
    /// Trackpad-Drehung in Grad (z. B. Radialfilter drehen); `true` = Geste beendet.
    var onRotate: ((Double, Bool) -> Void)?
    /// Zuschnitt bearbeiten (mit `tool: .pan`); die Ansicht zeigt das Bild dann gedreht.
    var crop: CropEditor?
    /// Nur diesen Ausschnitt zeigen (gedreht und zugeschnitten), solange kein Zuschnitt bearbeitet wird.
    var cropped: CropRect?
    /// Form mit Anfassern (Radial, Verlauf); `onGrab` meldet vor `.began`, welcher Anfasser getroffen wurde.
    var shape: ShapeOverlay?
    var onGrab: ((ShapeHandle?) -> Void)?
    /// Klickpunkte und Rahmen von „Objekt auswählen“.
    var marks: SelectionMarks?
    /// Pinseleinstellungen, die ein Rechtsklick ins Bild am Mauszeiger öffnet (nur mit Pinsel).
    var brushSettings: (() -> AnyView)?
    /// Pinsel, den Ziehen mit gedrückter rechter Maustaste verstellt (waagrecht Größe, senkrecht Härte).
    var brush: Binding<Brush>?
    var zoomController: CanvasZoom?
    /// Farbwert (sRGB 0…255 + Luminanz) unter dem Mauszeiger; `nil`, wenn außerhalb des Bildes.
    var onHoverRGB: ((PixelReadout?) -> Void)?
    /// Verformungsgitter (`marks.mesh`): meldet vor `.began` den getroffenen Knoten, bzw. den Doppelklick darauf.
    var onKnot: ((Int?) -> Void)?
    var onKnotReset: ((Int) -> Void)?

    func meshHandles(grab: @escaping (Int?) -> Void, reset: @escaping (Int) -> Void) -> MetalImageView {
        var v = self
        v.onKnot = grab
        v.onKnotReset = reset
        return v
    }

    init(texture: MTLTexture?, compare: MTLTexture? = nil, tool: ImageTool = .pan, onStroke: ((StrokePhase, CGPoint) -> Void)? = nil,
         shape: ShapeOverlay? = nil, onGrab: ((ShapeHandle?) -> Void)? = nil,
         onKey: ((NSEvent) -> Bool)? = nil, onRotate: ((Double, Bool) -> Void)? = nil, crop: CropEditor? = nil,
         cropped: CropRect? = nil, brushSettings: (() -> AnyView)? = nil, brush: Binding<Brush>? = nil,
         marks: SelectionMarks? = nil, zoomController: CanvasZoom? = nil, onHoverRGB: ((PixelReadout?) -> Void)? = nil) {
        self.texture = texture; self.compare = compare; self.tool = tool; self.onStroke = onStroke; self.shape = shape; self.onGrab = onGrab
        self.onKey = onKey; self.onRotate = onRotate; self.crop = crop; self.cropped = cropped
        self.brushSettings = brushSettings; self.brush = brush; self.marks = marks; self.zoomController = zoomController
        self.onHoverRGB = onHoverRGB
    }

    func makeNSView(context: Context) -> ImageMTKView { ImageMTKView() }

    func updateNSView(_ view: ImageMTKView, context: Context) {
        view.tool = tool
        view.onStroke = onStroke
        view.onKey = onKey
        view.onRotate = onRotate
        view.onGrab = onGrab
        view.onKnot = onKnot
        view.onKnotReset = onKnotReset
        view.brushSettings = brushSettings
        view.brush = brush
        view.zoomController = zoomController
        view.onHoverRGB = onHoverRGB
        view.setImage(texture)
        view.setCompare(compare, labels: compareLabels)
        view.setCrop(crop, shown: cropped)
        view.setShape(shape)
        view.setMarks(marks)
        view.applyPendingZoom()
    }
}

final class ImageMTKView: MTKView, MTKViewDelegate {
    private let ctx = MetalContext.shared
    private let pipeline: MTLRenderPipelineState
    private var source: MTLTexture?
    private var display: MTLTexture?
    private var zoom: CGFloat = 1      // 1 = eingepasst
    private var offset = CGPoint.zero  // in Punkten
    private var spaceDown = false
    private var painting = false
    private let cursorLayer = CAShapeLayer()
    private var mouseInside = false
    private var lastMouse = CGPoint.zero
    private let cropUI = CropInteraction()
    private var doubleClickAt: CGPoint?

    var tool: ImageTool = .pan { didSet { if tool != oldValue { updateCursor() } } }
    var onStroke: ((StrokePhase, CGPoint) -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onRotate: ((Double, Bool) -> Void)?
    var onGrab: ((ShapeHandle?) -> Void)?
    var onKnot: ((Int?) -> Void)?
    var onKnotReset: ((Int) -> Void)?
    var brushSettings: (() -> AnyView)?
    var brush: Binding<Brush>?
    weak var zoomController: CanvasZoom?
    var onHoverRGB: ((PixelReadout?) -> Void)?
    private lazy var probeTexture: MTLTexture = ctx.makeTexture(1, 1, .rgba16Float, storage: .shared)
    private var lastZoomActionID = 0
    /// Rechte Maustaste gedrückt: Startpunkt und Pinsel beim Drücken; `dragged` = schon verstellt.
    private var resize: (start: CGPoint, brush: Brush, dragged: Bool)?
    private let hardnessLayer = CAShapeLayer()
    private let shapeUI = ShapeOverlayLayers()
    private let marksUI = SelectionMarkLayers()
    /// Vorher/Nachher-Schieber: Vorher-Bild, Lage des Schiebers (Anteil der Breite) und ob er gerade gezogen wird.
    private var compareSource: MTLTexture?
    private var compareDisplay: MTLTexture?
    private var splitX: CGFloat = 0.5
    private var draggingSplit = false
    private let splitUI = SplitLayers()

    init() {
        let d = MTLRenderPipelineDescriptor()
        let log = Logger(subsystem: "LandscapePost", category: "Metal")
        guard let vf = ctx.library.makeFunction(name: "viewVertex"),
              let ff = ctx.library.makeFunction(name: "viewFragment") else {
            let msg = tr("Metal-Funktion „viewVertex“ oder „viewFragment“ fehlt in der Shader-Bibliothek")
            log.fault("\(msg, privacy: .public)")
            fatalError(msg)
        }
        d.vertexFunction = vf
        d.fragmentFunction = ff
        d.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
        do { pipeline = try ctx.device.makeRenderPipelineState(descriptor: d) } catch {
            let msg = tr("Render-Pipeline „viewVertex/viewFragment“ konnte nicht erstellt werden: \(error)")
            log.fault("\(msg, privacy: .public)")
            fatalError(msg)
        }
        super.init(frame: .zero, device: ctx.device)
        colorPixelFormat = .bgra8Unorm_srgb
        clearColor = MTLClearColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        enableSetNeedsDisplay = true
        isPaused = true
        delegate = self
        wantsLayer = true
        cursorLayer.fillColor = nil
        cursorLayer.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        cursorLayer.lineWidth = 1
        cursorLayer.shadowColor = NSColor.black.cgColor
        cursorLayer.shadowOpacity = 0.8
        cursorLayer.shadowRadius = 1
        cursorLayer.shadowOffset = .zero
        cursorLayer.isHidden = true
        cropUI.layers.forEach { layer?.addSublayer($0) }
        shapeUI.layers.forEach { layer?.addSublayer($0) }
        marksUI.layers.forEach { layer?.addSublayer($0) }
        layer?.addSublayer(cursorLayer)
        hardnessLayer.fillColor = nil
        hardnessLayer.strokeColor = NSColor.white.withAlphaComponent(0.6).cgColor
        hardnessLayer.lineWidth = 1
        hardnessLayer.lineDashPattern = [3, 3]
        hardnessLayer.isHidden = true
        layer?.addSublayer(hardnessLayer)
        splitUI.layers.forEach { layer?.addSublayer($0) }
    }

    func setCompare(_ tex: MTLTexture?, labels: (String, String) = (tr("Vorher"), tr("Nachher"))) {
        if splitUI.left.string as? String != labels.0 || splitUI.right.string as? String != labels.1 {
            splitUI.left.string = labels.0
            splitUI.right.string = labels.1
        }
        // Nur ein Vorher-Bild in der Größe des gezeigten Bildes passt unter den Schieber.
        let t = tex.flatMap { $0.width == source?.width && $0.height == source?.height ? $0 : nil }
        guard t !== compareSource else { return }
        compareSource = t
        compareDisplay = t.map { mipmappedCopy($0, reuse: compareDisplay) }
        if t == nil { draggingSplit = false }
        needsDisplay = true
        layoutSplit()
        updateCursor()
    }

    /// Ansichtspunkt des Schiebers (x) und senkrechter Bereich des Bildes darin.
    private var splitLine: (x: CGFloat, y0: CGFloat, y1: CGFloat)? {
        guard compareDisplay != nil, bounds.width > 0 else { return nil }
        let f = focus
        let a = viewPoint(CGPoint(x: f.minX, y: f.minY)), b = viewPoint(CGPoint(x: f.maxX, y: f.maxY))
        let y0 = max(bounds.minY, min(a.y, b.y)), y1 = min(bounds.maxY, max(a.y, b.y))
        guard y1 > y0 else { return nil }
        return (splitX * bounds.width, y0, y1)
    }

    private func layoutSplit() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        splitUI.layout(splitLine)
        CATransaction.commit()
    }

    private func overSplit(_ p: CGPoint) -> Bool {
        guard let l = splitLine else { return false }
        return abs(p.x - l.x) <= 6 && p.y >= l.y0 - 6 && p.y <= l.y1 + 6
    }

    func setShape(_ s: ShapeOverlay?) {
        guard s != shapeUI.shape else { return }
        shapeUI.shape = s
        if s == nil { shapeUI.hovered = nil; shapeUI.active = nil }
        layoutShape()
    }

    private func layoutShape() {
        shapeUI.layout(bounds: bounds) { viewPoint(fromTexture: $0) }
    }

    func setMarks(_ m: SelectionMarks?) {
        guard m != marksUI.marks else { return }
        let hadMesh = marksUI.marks?.mesh != nil
        marksUI.marks = m
        if m?.mesh == nil {
            marksUI.hoveredKnot = nil
            if hadMesh, mouseInside { NSCursor.arrow.set() }
        }
        marksUI.layout { viewPoint(fromTexture: $0) }
    }

    /// Gezeigter Zuschnitt, solange keiner bearbeitet wird.
    private var shownCrop: CropRect?

    func setCrop(_ e: CropEditor?, shown: CropRect?) {
        let before = (angle, focus)
        cropUI.editor = e
        shownCrop = e == nil ? shown : nil
        if (angle, focus) != before {
            // Anderer Ausschnitt: wieder einpassen.
            if focus != before.1 { zoom = 1; offset = .zero }
            needsDisplay = true
            layoutShape()
        }
        layoutCrop()
    }

    /// Drehung der Anzeige in Grad: beim Bearbeiten die gerade gezogene, sonst die des gezeigten Zuschnitts.
    private var angle: Double { cropUI.editor != nil ? cropUI.angle : shownCrop?.rotation ?? 0 }

    /// Bereich der gedrehten Anzeige (Pixel, y nach unten), der eingepasst wird: der gezeigte Zuschnitt, sonst das
    /// ganze Bild. Die Anzeige dreht das Bild um seine Mitte.
    private var focus: CGRect {
        guard let t = display else { return .zero }
        if let c = shownCrop { return CropInteraction.frameRect(c, size: CGSize(width: t.width, height: t.height)) }
        return CGRect(x: 0, y: 0, width: t.width, height: t.height)
    }

    /// Zuschnitt aktiv und nicht von Pinsel/Leertaste überlagert.
    private var cropActive: Bool { cropUI.editor != nil && tool == .pan && !spaceDown }

    private func layoutCrop() {
        if shapeUI.shape != nil { layoutShape() }
        if marksUI.marks != nil { marksUI.layout { viewPoint(fromTexture: $0) } }
        if compareDisplay != nil || !splitUI.hidden { layoutSplit() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let t = display { cropUI.size = CGSize(width: t.width, height: t.height) }
        cropUI.layout(bounds: bounds) { viewPoint($0) }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        layoutCrop()
        layoutShape()
        reportZoom()
    }

    required init(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    private var maskKeyMonitor: Any?

    /// Tasten sollen auch ohne vorherigen Klick ins Bild ankommen: Hat im Fenster sonst nichts den Fokus (nach dem Start
    /// oder wenn die Bildfläche beim Wechsel der Ebene neu entsteht), bekommt ihn das Bild. M wirkt darüber hinaus auch,
    /// wenn gerade Streifen oder Regler den Fokus haben, nur nicht beim Tippen in einem Textfeld.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let maskKeyMonitor { NSEvent.removeMonitor(maskKeyMonitor) }
        maskKeyMonitor = nil
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, onKey != nil, window.firstResponder === window else { return }
            window.makeFirstResponder(self)
        }
        maskKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let window, e.window === window, window.firstResponder !== self, !ShortcutPanel.shared.isRecording,
                  !(window.firstResponder is NSText), !SessionStripSettings.shared.gallery,
                  CommandID.matching(e).contains(where: { $0 == .toggleMask || $0 == .toggleMaskBlackWhite }),
                  onKey?(e) == true else { return e }
            return nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    func setImage(_ tex: MTLTexture?) {
        guard tex !== source else { return }
        let sameSize = tex?.width == source?.width && tex?.height == source?.height
        source = tex
        display = tex.map { mipmappedCopy($0, reuse: display) }
        if !sameSize { zoom = 1; offset = .zero }
        needsDisplay = true
        updateCursor()
        layoutCrop()
        if mouseInside, onHoverRGB != nil {
            DispatchQueue.main.async { [weak self] in self?.reportHoverRGB() }
        }
    }

    /// Kopie mit Mipmaps, damit das verkleinerte 45-MP-Bild nicht flimmert. `reuse` (die bisherige Kopie) wird bei
    /// gleicher Größe überschrieben: Beim Ziehen eines Reglers kommt mit jedem Rendern ein neues Bild, und eine
    /// neue Textur je Bild wären bei 4096 px jedes Mal rund 120 MB. Zeichnen und Kopieren laufen über dieselbe
    /// Queue, also in der Reihenfolge, in der sie abgeschickt wurden.
    private func mipmappedCopy(_ t: MTLTexture, reuse: MTLTexture?) -> MTLTexture {
        let m = reuse.flatMap { $0.width == t.width && $0.height == t.height ? $0 : nil }
            ?? ctx.makeTexture(t.width, t.height, .rgba16Float, mipmapped: true)
        let cb = ctx.queue.makeCommandBuffer()!
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: t, sourceSlice: 0, sourceLevel: 0, to: m, destinationSlice: 0, destinationLevel: 0,
               sliceCount: 1, levelCount: 1)
        b.generateMipmaps(for: m)
        b.endEncoding()
        cb.commit()
        return m
    }

    /// Inhalt als Bild (für Fenster-Schnappschüsse).
    func snapshotImage() -> CGImage? { source.flatMap { ctx.previewImage($0, crop: shownCrop, maxSide: 1600) } }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDisplay = true; layoutCrop() }

    /// Punkte der Ansicht pro Texturpixel.
    private var pointsPerPixel: CGFloat {
        let f = focus
        guard display != nil, bounds.width > 0, f.width > 0, f.height > 0 else { return 1 }
        return min(bounds.width / f.width, bounds.height / f.height) * zoom
    }

    /// Ansichtspunkt (AppKit, y nach oben) → Pixel der gedrehten Anzeige (oben links). Ohne Drehung = Texturpixel.
    private func imagePoint(_ p: CGPoint) -> CGPoint {
        guard display != nil else { return .zero }
        let s = pointsPerPixel, f = focus
        return CGPoint(x: (p.x - (bounds.midX + offset.x)) / s + f.midX,
                       y: ((bounds.midY + offset.y) - p.y) / s + f.midY)
    }

    /// Pixel der gedrehten Anzeige → Ansichtspunkt.
    private func viewPoint(_ q: CGPoint) -> CGPoint {
        guard display != nil else { return .zero }
        let s = pointsPerPixel, f = focus
        return CGPoint(x: (q.x - f.midX) * s + bounds.midX + offset.x,
                       y: bounds.midY + offset.y - (q.y - f.midY) * s)
    }

    /// Drehung um die Bildmitte (Pixel, y nach unten; positiv = im Uhrzeigersinn).
    private func rotated(_ p: CGPoint, by deg: Double) -> CGPoint {
        guard deg != 0, let t = display else { return p }
        let a = deg * .pi / 180, cx = CGFloat(t.width) / 2, cy = CGFloat(t.height) / 2
        let dx = p.x - cx, dy = p.y - cy
        return CGPoint(x: cx + cos(a) * dx - sin(a) * dy, y: cy + sin(a) * dx + cos(a) * dy)
    }

    /// Ansichtspunkt → Texturpixel (für Pinsel und Formen).
    private func texturePoint(_ p: CGPoint) -> CGPoint { rotated(imagePoint(p), by: -angle) }

    /// Texturpixel → Ansichtspunkt.
    private func viewPoint(fromTexture q: CGPoint) -> CGPoint { viewPoint(rotated(q, by: angle)) }

    func draw(in view: MTKView) {
        guard let rpd = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cb = ctx.queue.makeCommandBuffer() else { return }
        let enc = cb.makeRenderCommandEncoder(descriptor: rpd)!
        if let tex = display, bounds.width > 0 {
            let dsize = CGSize(width: drawable.texture.width, height: drawable.texture.height)
            let s = pointsPerPixel
            // Bildmitte in der Ansicht (relativ zur Mitte der Ansicht, y nach oben).
            let c = viewPoint(CGPoint(x: CGFloat(tex.width) / 2, y: CGFloat(tex.height) / 2))
            var xf = SIMD4<Float>(Float(CGFloat(tex.width) * s / bounds.width),
                                  Float(CGFloat(tex.height) * s / bounds.height),
                                  Float(2 * (c.x - bounds.midX) / bounds.width), Float(2 * (c.y - bounds.midY) / bounds.height))
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(&xf, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            let a = angle * .pi / 180
            var rot = SIMD4<Float>(Float(cos(a)), Float(sin(a)), Float(tex.width), Float(tex.height))
            enc.setVertexBytes(&rot, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            let all = MTLScissorRect(x: 0, y: 0, width: Int(dsize.width), height: Int(dsize.height))
            let shown = shownCrop != nil ? scissor(drawable: dsize) ?? all : all
            if let before = compareDisplay {
                // Links vom Schieber vorher, rechts nachher.
                let cut = min(max(Int((splitX * dsize.width).rounded()), 0), Int(dsize.width))
                for (t, x0, x1) in [(before, 0, cut), (tex, cut, Int(dsize.width))] {
                    let lo = max(shown.x, x0), hi = min(shown.x + shown.width, x1)
                    guard hi > lo else { continue }
                    enc.setScissorRect(MTLScissorRect(x: lo, y: shown.y, width: hi - lo, height: shown.height))
                    enc.setFragmentTexture(t, index: 0)
                    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                }
            } else {
                enc.setScissorRect(shown)
                enc.setFragmentTexture(tex, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    /// Gezeigter Zuschnitt in Pixeln des Drawables (nur er wird gezeichnet); nil = nichts sichtbar.
    private func scissor(drawable d: CGSize) -> MTLScissorRect? {
        let f = focus
        let a = viewPoint(CGPoint(x: f.minX, y: f.minY)), b = viewPoint(CGPoint(x: f.maxX, y: f.maxY))
        let sx = d.width / bounds.width, sy = d.height / bounds.height
        // Ansicht: y nach oben, Drawable: y nach unten.
        let x0 = max(0, (min(a.x, b.x) * sx).rounded()), x1 = min(d.width, (max(a.x, b.x) * sx).rounded())
        let y0 = max(0, ((bounds.height - max(a.y, b.y)) * sy).rounded()), y1 = min(d.height, ((bounds.height - min(a.y, b.y)) * sy).rounded())
        guard x1 > x0, y1 > y0 else { return MTLScissorRect(x: 0, y: 0, width: 1, height: 1) }
        return MTLScissorRect(x: Int(x0), y: Int(y0), width: Int(x1 - x0), height: Int(y1 - y0))
    }

    // MARK: Pinselcursor

    private func updateCursor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Beim Verstellen bleibt der Kreis am Startpunkt stehen und zeigt innen gestrichelt die Härte.
        let at = resize?.dragged == true ? resize!.start : lastMouse
        hardnessLayer.isHidden = true
        if mouseInside, !spaceDown, draggingSplit || (!painting && overSplit(lastMouse)) {
            cursorLayer.isHidden = true
            NSCursor.resizeLeftRight.set()
            CATransaction.commit()
            return
        }
        if case .brush(let r) = tool, mouseInside || resize != nil, !spaceDown, overImage(at, margin: r * pointsPerPixel) {
            let rr = max(2, r * pointsPerPixel)
            cursorLayer.path = CGPath(ellipseIn: CGRect(x: at.x - rr, y: at.y - rr, width: 2 * rr, height: 2 * rr),
                                      transform: nil)
            cursorLayer.isHidden = false
            if resize?.dragged == true, let h = brush?.wrappedValue.hardness, h > 0.01 {
                let hr = rr * h
                hardnessLayer.path = CGPath(ellipseIn: CGRect(x: at.x - hr, y: at.y - hr, width: 2 * hr, height: 2 * hr),
                                            transform: nil)
                hardnessLayer.isHidden = false
            }
            NSCursor.crosshair.set()
        } else {
            cursorLayer.isHidden = true
            if mouseInside, !spaceDown, case .brush = tool { NSCursor.arrow.set() }
            if mouseInside, !spaceDown, tool == .drag, shapeUI.shape != nil {
                let h = painting ? shapeUI.active : shapeUI.hit(lastMouse) { viewPoint(fromTexture: $0) }
                if h != shapeUI.hovered { shapeUI.hovered = h; layoutShape() }
                shapeUI.cursor(for: h, toView: { viewPoint(fromTexture: $0) }, dragging: painting).set()
            }
            if marksUI.marks?.mesh != nil {
                // Gitter: Knoten unter der Maus hervorheben; gezogen wird auch dazwischen, daher überall die Hand.
                let active = mouseInside && !spaceDown && tool == .drag
                let k = active && !painting ? marksUI.hitKnot(lastMouse) { viewPoint(fromTexture: $0) } : nil
                if !painting, k != marksUI.hoveredKnot { marksUI.hoveredKnot = k; marksUI.layout { viewPoint(fromTexture: $0) } }
                if active { (painting ? NSCursor.closedHand : NSCursor.openHand).set() }
            }
            if mouseInside, cropActive {
                let h = cropUI.hit(imagePoint(lastMouse), tol: cropTolerance, flags: NSEvent.modifierFlags)
                cropUI.cursor(h).set()
            }
        }
        CATransaction.commit()
    }

    /// Liegt der Punkt über dem Bild (oder höchstens `margin` Punkte daneben)? Außerhalb malt der Pinsel nichts,
    /// also zeigt die Ansicht dort auch keinen Pinselkreis.
    private func overImage(_ p: CGPoint, margin: CGFloat) -> Bool {
        guard let t = display else { return false }
        let q = texturePoint(p), m = margin / max(pointsPerPixel, 1e-6)
        return q.x >= -m && q.y >= -m && q.x <= CGFloat(t.width) + m && q.y <= CGFloat(t.height) + m
    }

    /// Greifweite für Ecken und Kanten: 10 Punkte, in Texturpixeln.
    private var cropTolerance: Double { 10 / max(pointsPerPixel, 1e-6) }

    override func flagsChanged(with e: NSEvent) {
        super.flagsChanged(with: e)
        if !cropUI.isDragging { updateCursor() }
    }

    override func mouseMoved(with e: NSEvent) {
        lastMouse = convert(e.locationInWindow, from: nil)
        updateCursor()
        reportHoverRGB()
    }
    override func mouseEntered(with e: NSEvent) {
        // Position gleich übernehmen, sonst steht der Pinselkreis bis zur ersten Bewegung unten links.
        lastMouse = convert(e.locationInWindow, from: nil)
        mouseInside = true
        updateCursor()
        reportHoverRGB()
    }
    override func mouseExited(with e: NSEvent) {
        mouseInside = false
        updateCursor()
        NSCursor.arrow.set()
        onHoverRGB?(nil)
    }

    private func reportHoverRGB() {
        guard let cb = onHoverRGB else { return }
        cb(mouseInside ? sampleReadout(at: lastMouse) : nil)
    }

    private func sampleReadout(at p: CGPoint) -> PixelReadout? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let useCompare = compareSource != nil && (p.x / bounds.width) < splitX
        guard let tex = useCompare ? compareSource : source else { return nil }
        if shownCrop != nil, !focus.contains(imagePoint(p)) { return nil }
        let tp = texturePoint(p)
        let ix = Int(floor(tp.x)), iy = Int(floor(tp.y))
        guard ix >= 0, iy >= 0, ix < tex.width, iy < tex.height else { return nil }
        guard let cb = ctx.queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: ix, y: iy, z: 0),
                  sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                  to: probeTexture, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin())
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        var px = [Float16](repeating: 0, count: 4)
        probeTexture.getBytes(&px, bytesPerRow: 8, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0)
        let r = Self.toSRGB8(Float(px[0]))
        let g = Self.toSRGB8(Float(px[1]))
        let b = Self.toSRGB8(Float(px[2]))
        let l = Int((0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)).rounded())
        return PixelReadout(r: r, g: g, b: b, l: l)
    }

    private static func toSRGB8(_ linear: Float) -> Int {
        let c = min(max(linear, 0), 1)
        let s = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1.0 / 2.4) - 0.055
        return Int((s * 255).rounded())
    }

    // MARK: Zoom, Verschieben, Malen

    private func zoom(by factor: CGFloat, at p: CGPoint) {
        let newZoom = min(max(zoom * factor, 1), 64)
        let f = newZoom / zoom
        // Punkt unter dem Mauszeiger bleibt stehen (Koordinaten relativ zur Mitte).
        let c = CGPoint(x: p.x - bounds.midX, y: p.y - bounds.midY)
        offset = CGPoint(x: c.x - (c.x - offset.x) * f, y: c.y - (c.y - offset.y) * f)
        zoom = newZoom
        if zoom == 1 { offset = .zero }
        needsDisplay = true
        updateCursor()
        layoutCrop()
        reportZoom()
        reportHoverRGB()
    }

    func applyPendingZoom() {
        guard let zc = zoomController, let p = zc.pending, p.id != lastZoomActionID else { return }
        lastZoomActionID = p.id
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        switch p.kind {
        case .fit:
            zoom = 1; offset = .zero
            needsDisplay = true; updateCursor(); layoutCrop(); reportZoom()
        case .percent(let pct):
            guard display != nil, focus.width > 0, bounds.width > 0, bounds.height > 0 else { return }
            let fit = min(bounds.width / focus.width, bounds.height / focus.height)
            let scale = window?.backingScaleFactor ?? 2
            let targetZoom = min(max((pct / 100.0) / max(fit * scale, 1e-6), 1), 64)
            zoom(by: targetZoom / zoom, at: center)
        case .step(let factor):
            zoom(by: factor, at: center)
        }
    }

    private func reportZoom() {
        guard let zc = zoomController, display != nil, focus.width > 0, bounds.width > 0, bounds.height > 0 else { return }
        let fit = min(bounds.width / focus.width, bounds.height / focus.height)
        let scale = window?.backingScaleFactor ?? 2
        let pct = max(1, Int((zoom * fit * scale * 100).rounded()))
        let fitted = zoom <= 1.005 && offset == .zero
        if zc.percent != pct || zc.isFitted != fitted {
            DispatchQueue.main.async {
                zc.percent = pct
                zc.isFitted = fitted
            }
        }
    }

    override func scrollWheel(with e: NSEvent) {
        zoom(by: exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: convert(e.locationInWindow, from: nil))
    }

    override func rotate(with e: NSEvent) {
        guard let r = onRotate else { super.rotate(with: e); return }
        r(Double(e.rotation), e.phase == .ended || e.phase == .cancelled)
    }

    override func magnify(with e: NSEvent) {
        zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil))
    }

    private var isBrush: Bool { tool != .pan && !spaceDown }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil)
        if overSplit(p) { draggingSplit = true; return }
        if e.modifierFlags.contains(.control), case .brush = tool, brushSettings != nil { showBrushSettings(at: p); return }
        if isBrush, onStroke != nil {
            if tool == .drag, marksUI.marks?.mesh != nil {
                let k = marksUI.hitKnot(p) { viewPoint(fromTexture: $0) }
                if e.clickCount == 2, let k { onKnotReset?(k); return }
                onKnot?(k)
            }
            painting = true
            if tool == .drag {
                let h = shapeUI.hit(p) { viewPoint(fromTexture: $0) }
                shapeUI.active = h
                onGrab?(h)
            }
            onStroke?(.began, texturePoint(p))
            updateCursor()
            return
        }
        // Doppelklick erst beim Loslassen auswerten: Auf dem Trackpad ist „Tippen, dann drücken und ziehen“
        // ebenfalls ein Doppelklick, und das soll ziehen, nicht zoomen.
        doubleClickAt = e.clickCount == 2 ? p : nil
        if cropActive {
            cropUI.begin(imagePoint(p), view: p, tol: cropTolerance, flags: e.modifierFlags)
            layoutCrop()
            updateCursor()
        }
    }

    override func mouseDragged(with e: NSEvent) {
        lastMouse = convert(e.locationInWindow, from: nil)
        if let d = doubleClickAt, hypot(lastMouse.x - d.x, lastMouse.y - d.y) > 4 { doubleClickAt = nil }
        if draggingSplit {
            splitX = min(max(lastMouse.x / max(bounds.width, 1), 0), 1)
            needsDisplay = true
            layoutSplit()
            reportHoverRGB()
            return
        }
        if painting {
            onStroke?(.moved, texturePoint(lastMouse))
            updateCursor()
            return
        }
        if cropUI.isDragging {
            let shift = cropUI.move(imagePoint(lastMouse), view: lastMouse, frameCenterInView: { viewPoint($0) },
                                    flags: e.modifierFlags)
            offset.x += shift.x
            offset.y += shift.y
            needsDisplay = true
            layoutCrop()
            return
        }
        offset.x += e.deltaX
        offset.y -= e.deltaY
        needsDisplay = true
        updateCursor()
        layoutCrop()
        if mouseInside, onHoverRGB != nil {
            DispatchQueue.main.async { [weak self] in self?.reportHoverRGB() }
        }
    }

    /// Doppelklick: zwischen Einpassen und 100 % umschalten.
    private func toggleZoom(at p: CGPoint) {
        if zoom > 1 || offset != .zero { zoom = 1; offset = .zero; needsDisplay = true; updateCursor(); layoutCrop(); reportZoom() }
        else if display != nil, focus.width > 0 {
            let fit = min(bounds.width / focus.width, bounds.height / focus.height)
            zoom(by: 1 / (fit * (window?.backingScaleFactor ?? 2)), at: p)
        }
    }

    override func mouseUp(with e: NSEvent) {
        if draggingSplit { draggingSplit = false; updateCursor(); return }
        let dbl = doubleClickAt
        doubleClickAt = nil
        if cropUI.isDragging {
            cropUI.end()
            layoutCrop()
            updateCursor()
        }
        if let p = dbl { toggleZoom(at: p); return }
        if painting {
            painting = false
            onStroke?(.ended, texturePoint(convert(e.locationInWindow, from: nil)))
            shapeUI.active = nil
            layoutShape()
            updateCursor()
        }
    }

    /// Rechtsklick mit Pinsel: Größe, Härte und Deckkraft am Mauszeiger einstellen.
    /// Rechts gedrückt ziehen: waagrecht Größe, senkrecht Härte, ohne Aufklappfenster.
    override func rightMouseDown(with e: NSEvent) {
        guard case .brush = tool, !painting, brushSettings != nil || brush != nil else { super.rightMouseDown(with: e); return }
        let p = convert(e.locationInWindow, from: nil)
        if let b = brush?.wrappedValue { resize = (p, b, false) } else { showBrushSettings(at: p) }
    }

    override func rightMouseDragged(with e: NSEvent) {
        guard var r = resize, let binding = brush else { super.rightMouseDragged(with: e); return }
        let p = convert(e.locationInWindow, from: nil)
        let dx = p.x - r.start.x, dy = p.y - r.start.y
        if !r.dragged, hypot(dx, dy) < 4 { return }
        r.dragged = true
        resize = r
        var b = binding.wrappedValue
        b.radius = min(max(r.brush.radius * exp(Double(dx) * 0.008), 5), 4000)
        b.hardness = min(max(r.brush.hardness + Double(dy) * 0.005, 0), 1)
        binding.wrappedValue = b
        lastMouse = p
        updateCursor()
    }

    override func rightMouseUp(with e: NSEvent) {
        guard let r = resize else { super.rightMouseUp(with: e); return }
        resize = nil
        if !r.dragged { showBrushSettings(at: r.start) }
        updateCursor()
    }

    private func showBrushSettings(at p: CGPoint) {
        guard let content = brushSettings else { return }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView: content())
        pop.show(relativeTo: NSRect(x: p.x, y: p.y, width: 1, height: 1), of: self, preferredEdge: .maxX)
    }

    override func keyDown(with e: NSEvent) {
        if e.charactersIgnoringModifiers == " " {
            spaceDown = true
            updateCursor()
            NSCursor.openHand.set()
            return
        }
        if onKey?(e) == true { return }
        super.keyDown(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.charactersIgnoringModifiers == " " {
            spaceDown = false
            updateCursor()
            return
        }
        super.keyUp(with: e)
    }
}

/// Linie des Vorher/Nachher-Schiebers mit Griff und Beschriftung (Ansichtspunkte, y nach oben).
private final class SplitLayers {
    let line = CAShapeLayer(), knob = CAShapeLayer()
    let left = CATextLayer(), right = CATextLayer()
    var layers: [CALayer] { [line, knob, left, right] }
    private(set) var hidden = true

    init() {
        line.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        line.lineWidth = 1.5
        knob.fillColor = NSColor.white.withAlphaComponent(0.9).cgColor
        knob.strokeColor = NSColor.black.withAlphaComponent(0.5).cgColor
        for l in [line, knob] as [CALayer] {
            l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.7; l.shadowRadius = 1.5; l.shadowOffset = .zero
        }
        for (t, s) in [(left, tr("Vorher")), (right, tr("Nachher"))] {
            t.string = s
            t.fontSize = 11
            t.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            t.foregroundColor = NSColor.white.cgColor
            t.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
            t.cornerRadius = 4
            t.alignmentMode = .center
            t.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        }
        layers.forEach { $0.isHidden = true }
    }

    func layout(_ l: (x: CGFloat, y0: CGFloat, y1: CGFloat)?) {
        hidden = l == nil
        layers.forEach { $0.isHidden = hidden }
        guard let l else { return }
        let p = CGMutablePath()
        p.move(to: CGPoint(x: l.x, y: l.y0)); p.addLine(to: CGPoint(x: l.x, y: l.y1))
        line.path = p
        let my = (l.y0 + l.y1) / 2
        let k = CGMutablePath()
        k.addEllipse(in: CGRect(x: l.x - 9, y: my - 9, width: 18, height: 18))
        // Pfeile nach links und rechts im Griff.
        for d: CGFloat in [-1, 1] {
            k.move(to: CGPoint(x: l.x + d * 2, y: my + 3.5)); k.addLine(to: CGPoint(x: l.x + d * 6, y: my))
            k.addLine(to: CGPoint(x: l.x + d * 2, y: my - 3.5))
        }
        knob.path = k
        let w: CGFloat = 60, h: CGFloat = 16, top = l.y1 - h - 8
        left.frame = CGRect(x: l.x - w - 8, y: top, width: w, height: h)
        right.frame = CGRect(x: l.x + 8, y: top, width: w, height: h)
    }
}
