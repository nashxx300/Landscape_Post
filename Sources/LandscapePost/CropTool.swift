import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Zuschnitt beim Bearbeiten: Er gilt für das fertige Bild – in Licht &
/// Farbe auf dem Composite, im Ablauf Einzelbild schon in Entwickeln. Ist das Werkzeug aktiv, zeigt die Ansicht das
/// ganze gedrehte Bild mit Rahmen, sonst nur den Ausschnitt. Der Export übernimmt ihn, wie er ist.
@MainActor @Observable
final class CropModel {
    /// Werkzeug aktiv: ganzes Bild mit Rahmen und Anfassern.
    var active = false
    /// Linie entlang des Horizonts ziehen richtet das Bild gerade aus (Gerade ausrichten).
    var straighten = false
    var aspect = AspectRatio.original
    private var lineStart: CGPoint?
    /// Aus dem Export gekommen: Bilder, mit denen es nach „Fertig“ dorthin zurückgeht (`AppModel.cropEnded`).
    @ObservationIgnored var exportReturn: (extras: [PhotoInfo], open: Bool)?

    /// Wirkt der Zuschnitt in der gezeigten Ansicht? Nicht auf einzelnen Aufnahmen einer Serie vor dem Kombinieren.
    func applies(_ app: AppModel) -> Bool {
        guard let p = app.project else { return false }
        switch app.station {
        case .light: return !p.layers.isEmpty
        case .develop: return p.workflow == .single
        default: return false
        }
    }

    /// Warum der Zuschnitt hier nicht geht (Tooltip, Statuszeile).
    static let elsewhere = tr("Der Zuschnitt gilt für das fertige Bild: in Licht & Farbe")

    /// Prüfen und Einpassen: auf dem Composite gegen die Fläche, die alle Ebenen abdecken, auf einer Aufnahme gegen
    /// den Bildrand.
    private struct Geometry {
        /// Gezeigtes Bild in Pixeln und wie viele Pixel der vollen Auflösung eines davon misst.
        var width: Double, height: Double, fullScale: Double
        var baseAspect: Double
        var isValid: (CropRect) -> Bool
        var fit: (CropRect, Bool) -> CropRect
        var auto: (AspectRatio) -> CropRect
    }

    private func geometry(_ app: AppModel) -> Geometry? {
        guard let p = app.project, applies(app) else { return nil }
        if app.station == .light {
            let engine = app.engine
            guard engine.width > 0 else { return nil }
            return Geometry(width: Double(engine.width), height: Double(engine.height), fullScale: engine.fullScale,
                            baseAspect: Double(engine.width) / Double(engine.height),
                            isValid: { engine.cropIsValid(p, $0) }, fit: { engine.fitCrop(p, $0, grow: $1) },
                            auto: { engine.autoCrop(p, aspect: $0) })
        }
        guard let t = app.lightUI.output else { return nil }
        let W = Double(t.width), H = Double(t.height)
        let full = p.frames.first.map { Double(max($0.info.width, $0.info.height)) / max(W, H) } ?? 1
        return Geometry(width: W, height: H, fullScale: max(full, 1), baseAspect: W / H, isValid: { $0.liesInside(width: W, height: H) },
                        fit: { $0.fitted(width: W, height: H, grow: $1) },
                        auto: { CropRect.centered(aspect: $0.value(baseAspect: W / H), baseAspect: W / H) })
    }

    /// Zuschnitt, der angezeigt wird, solange keiner gesetzt ist (auf dem Composite ohne leere Ränder).
    private func proposal(_ app: AppModel, _ g: Geometry) -> CropRect {
        app.project?.crop ?? g.auto(.original)
    }

    /// Ausschnitt, den die Ansicht zeigt, solange das Werkzeug nicht aktiv ist.
    func shown(_ app: AppModel) -> CropRect? {
        guard applies(app), !(active && geometry(app) != nil) else { return nil }
        return app.project?.crop
    }

    /// Zuschnitt für die Bildansicht: Ziehen, Drehen und Cursor erledigt die Ansicht selbst.
    func editor(_ app: AppModel) -> CropEditor? {
        guard active, let g = geometry(app) else { return nil }
        return CropEditor(rect: proposal(app, g), ratio: aspect == .free ? nil : aspect.value(baseAspect: g.baseAspect),
                          isValid: g.isValid, fit: { g.fit($0, false) },
                          onChange: { c in app.checkpoint(); app.project?.crop = c })
    }

    // MARK: Befehle

    func perform(_ c: CommandID, _ app: AppModel) -> Bool {
        switch c {
        case .toolCrop:
            if active && !straighten { active = false } else { activate(app, straighten: false) }
        case .toolStraighten:
            if active && straighten { straighten = false } else { activate(app, straighten: true) }
        default: return false
        }
        return true
    }

    func activate(_ app: AppModel, straighten s: Bool) {
        guard applies(app) else {
            app.lightUI.message = Self.elsewhere
            return
        }
        app.lightUI.tool = .hand
        active = true
        straighten = s
    }

    func finish() {
        active = false
        straighten = false
        lineStart = nil
    }

    func autoCrop(_ app: AppModel) {
        guard let g = geometry(app) else { return }
        app.checkpoint()
        var c = g.auto(aspect)
        if let a = app.project?.crop?.angle {
            c.angle = a
            c = g.fit(c, true)
        }
        app.project?.crop = c
    }

    func reset(_ app: AppModel) {
        guard app.project?.crop != nil else { return }
        app.checkpoint()
        app.project?.crop = nil
    }

    /// Pfeiltasten: Rahmen um `step` Pixel der vollen Auflösung verschieben (x/y: Richtung wie beim Ziehen,
    /// y nach unten). Ohne Zuschnitt vom Vorschlag aus; am Rand gleitet er entlang.
    func nudge(_ app: AppModel, x: Double, y: Double, step: Double) {
        guard let g = geometry(app) else { return }
        var c = proposal(app, g)
        if !g.isValid(c) { c = g.fit(c, false) }
        let d = step / g.fullScale
        let moved = c.moved(dx: x * d, dy: y * d, width: g.width, height: g.height, isValid: g.isValid)
        guard moved != app.project?.crop else { return }
        app.checkpoint()
        app.project?.crop = moved
    }

    /// Größe ändern, Mitte und Seitenverhältnis bleiben.
    func scale(_ app: AppModel, _ f: Double) {
        guard let g = geometry(app) else { return }
        app.checkpoint()
        var c = proposal(app, g)
        let cx = c.centerX, cy = c.centerY
        let s = min(f, 1 / c.width, 1 / c.height)
        c.width *= s; c.height *= s
        c.x = min(max(cx - c.width / 2, 0), 1 - c.width)
        c.y = min(max(cy - c.height / 2, 0), 1 - c.height)
        app.project?.crop = g.fit(c, false)
    }

    /// Wechselt zwischen Quer- und Hochformat.
    func toggleOrientation(_ app: AppModel) {
        guard let g = geometry(app) else { return }
        app.checkpoint()
        var c = proposal(app, g)
        let cx = c.centerX, cy = c.centerY
        let pixelAspect = (c.width * g.baseAspect) / max(c.height, 1e-6)
        let flippedAspect = 1.0 / max(pixelAspect, 1e-6)
        let k = flippedAspect / g.baseAspect
        let w = min(1.0, k), h = min(1.0, 1.0 / k)
        c.width = w; c.height = h
        c.x = min(max(cx - w / 2, 0), 1 - w)
        c.y = min(max(cy - h / 2, 0), 1 - h)
        app.project?.crop = g.fit(c, false)
    }

    /// Drehen: der Zuschnitt wird so groß wie möglich, ohne leere Ecken.
    func setAngle(_ app: AppModel, _ a: Double) {
        guard let g = geometry(app) else { return }
        var c = proposal(app, g)
        c.angle = abs(a) < 0.005 ? nil : a
        app.project?.crop = g.fit(c, true)
    }

    /// Gerade ausrichten: Linie entlang des Horizonts ziehen (Punkte in Pixeln des ungedrehten Bildes).
    func line(_ phase: StrokePhase, _ pt: CGPoint, _ app: AppModel) {
        guard straighten else { return }
        switch phase {
        case .began:
            lineStart = pt
        case .moved: break
        case .ended:
            guard let p0 = lineStart else { return }
            lineStart = nil
            let dx = pt.x - p0.x, dy = pt.y - p0.y
            guard hypot(dx, dy) > 20 else { return }
            // Linie fällt nach rechts = im Uhrzeigersinn gekippt → gegen den Uhrzeigersinn zurückdrehen.
            var a = -atan2(dx >= 0 ? dy : -dy, abs(dx)) * 180 / .pi
            if abs(a) > 45 { a = a > 0 ? a - 90 : a + 90 }   // senkrechte Linie (Kante eines Turms)
            app.checkpoint()
            setAngle(app, a)
            straighten = false
            app.lightUI.message = String(format: tr("Gedreht um %.2f°"), app.project?.crop?.rotation ?? 0)
        }
    }
}

// MARK: - Bedienung

/// Einstellungen des Zuschnitts, während das Werkzeug aktiv ist (in der Werkzeugleiste).
struct CropControls: View {
    @Bindable var app: AppModel
    @Bindable var crop: CropModel

    var body: some View {
        HStack(spacing: 6) {
            CompactMenu(selection: $crop.aspect, values: AspectRatio.allCases) { Text($0.title) }
                .onChange(of: crop.aspect) { crop.autoCrop(app) }
                .tip(tr("Seitenverhältnis"))
            IconButton("rectangle.portrait.rotate", tr("Quer-/Hochformat wechseln")) { crop.toggleOrientation(app) }
            Slider(value: angleBinding, in: -20...20, onEditingChanged: { if $0 { app.checkpoint() } })
                .controlSize(.small)
                .frame(width: 120)
                .tip(tr("Drehen"))
            Text(String(format: "%+.2f°", app.project?.crop?.rotation ?? 0))
                .font(.caption.monospacedDigit())
                .frame(width: 48, alignment: .trailing)
                .onTapGesture(count: 2) { app.checkpoint(); crop.setAngle(app, 0) }
                .tip(tr("Doppelklick = gerade"))
            IconToggle("level", CommandID.toolStraighten.tooltip, isOn: $crop.straighten)
            IconButton("wand.and.stars", tr("Automatisch zuschneiden")) { crop.autoCrop(app) }
            IconButton("xmark", tr("Kein Zuschnitt")) { crop.reset(app) }
            Button("Fertig") { crop.finish() }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .tip(tr("Zuschnitt übernehmen (↩)"))
        }
    }

    private var angleBinding: Binding<Double> {
        Binding { app.project?.crop?.rotation ?? 0 } set: { crop.setAngle(app, $0) }
    }
}

/// Zuschnitt als Werkzeug in einer Spalte (View → Werkzeuge), für alle, die ihn lieber dort bedienen.
struct CropPanel: View {
    @Bindable var app: AppModel
    @Bindable var crop: CropModel

    var body: some View {
        Panel(tr("Zuschnitt"), icon: "crop", id: "edit.crop",
              help: tr("Ecken ziehen = Größe (bei „Frei“ auch Kanten; ⇧ hält das Verhältnis, ⌥ um die Mitte). Innen ziehen = verschieben, außerhalb ziehen oder ⌘ = drehen, ⇧ beim Klicken = neuer Zuschnitt. Über den gültigen Bereich hinaus geht es nicht. Pfeiltasten verschieben den Rahmen (⇧ = 10 px, ⌥ = ¼ px)."),
              accessory: {
            IconToggle("crop", CommandID.toolCrop.tooltip, isOn: Binding { crop.active } set: { on in
                if on { crop.activate(app, straighten: false) } else { crop.finish() }
            })
            IconButton("wand.and.stars", tr("Automatisch zuschneiden")) { crop.autoCrop(app) }
            IconButton("xmark", tr("Kein Zuschnitt")) { crop.reset(app) }
        }) {
            if crop.applies(app) {
                IconRow("aspectratio", tr("Seitenverhältnis")) {
                    CompactMenu(selection: $crop.aspect, values: AspectRatio.allCases) { Text($0.title) }
                        .onChange(of: crop.aspect) { crop.autoCrop(app) }
                    IconButton("rectangle.portrait.rotate", tr("Quer-/Hochformat wechseln")) { crop.toggleOrientation(app) }
                    Spacer()
                    IconButton("minus.magnifyingglass", tr("Zuschnitt kleiner")) { crop.scale(app, 0.97) }
                    IconButton("plus.magnifyingglass", tr("Zuschnitt größer")) { crop.scale(app, 1 / 0.97) }
                }
                HStack(spacing: 6) {
                    LabeledSlider(tr("Drehen"), value: Binding { app.project?.crop?.rotation ?? 0 } set: { crop.setAngle(app, $0) },
                                  range: -20...20, text: String(format: "%+.2f°", app.project?.crop?.rotation ?? 0),
                                  typed: { $0 }, reset: { app.checkpoint(); crop.setAngle(app, 0) }, onBegin: { app.checkpoint() })
                    IconToggle("level", CommandID.toolStraighten.tooltip, isOn: Binding { crop.straighten } set: { on in
                        if on { crop.activate(app, straighten: true) } else { crop.straighten = false }
                    })
                }
                if let c = app.project?.crop {
                    Hint(String(format: tr("%.0f × %.0f %% des Bildes"), c.width * 100, c.height * 100))
                }
            } else {
                Hint(CropModel.elsewhere + ".")
            }
        }
    }
}
