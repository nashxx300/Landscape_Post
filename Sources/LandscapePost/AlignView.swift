import AppKit
import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI
import simd

// Ausrichten prüfen in Kombinieren (Taste A, docs/Ausrichten.md): Filmstreifen mit Bezug und Bewertung,
// Vergleich Basis ↔ Ebene, Lupen an Prüfpunkten.

/// Vergleichsart in der Ansicht Ausrichten.
enum AlignMode: String, CaseIterable, Identifiable {
    case edges = "Kanten"
    case difference = "Differenz"
    case blend = "Überblenden"
    case blink = "Blinken"
    case split = "Geteilt"
    var id: String { rawValue }

    var legend: String {
        switch self {
        case .edges: tr("Kanten der Basis grün, der Ebene magenta – deckungsgleich wird weiß, Versatz zeigt Doppelkanten")
        case .difference: tr("Kantendifferenz: schwarz = deckungsgleich, hell = Versatz (unabhängig von der Belichtung)")
        case .blend: tr("Basis und Ebene übereinander, Belichtung angeglichen – Versatz zeigt sich als Doppelbild")
        case .blink: tr("\(CommandID.toggleBefore.keyText) wechselt zwischen Basis und Ebene – Versatz springt")
        case .split: tr("Links die Basis, rechts die Ebene – den Schieber über eine Kante ziehen")
        }
    }
}

/// Was die Bewertung einer Ebene bestimmt; ändert es sich, wird neu bewertet.
struct AlignKey: Equatable {
    var matrix: [Float], nudge: [Double], localWarp: LocalWarp?, meshWarp: MeshWarp?, manual: ManualAlign?, base: UUID?, frames: Int
}

extension CombineModel {
    /// Gewählte Ebene für den Vergleich; ist die Basis gewählt, die erste darüber.
    func alignLayer(_ p: Project) -> Layer? {
        if let id = selectedLayer, let l = p.layers.dropFirst().first(where: { $0.id == id }) { return l }
        return p.layers.dropFirst().first
    }

    /// Feste Prüfpunkte (Ecken und Mitte, Anteile der Bildgröße) und der angeklickte.
    static let checkPoints: [CGPoint] = [CGPoint(x: 0.12, y: 0.12), CGPoint(x: 0.88, y: 0.12), CGPoint(x: 0.5, y: 0.5),
                                         CGPoint(x: 0.12, y: 0.88), CGPoint(x: 0.88, y: 0.88)]

    func prepareAlignRender(_ app: AppModel, _ p: Project) -> RenderScheduler.Work? {
        guard let l = alignLayer(p) else { return nil }
        var cmp: AlignCompare
        switch alignMode {
        case .edges: cmp = .edges
        case .difference: cmp = .difference
        case .blend: cmp = .blend(alignMix)
        case .blink: cmp = blinkBase ? .base : .layer
        case .split: cmp = .layer
        }
        // Passpunkte: erst die Basis zeigen, nach dem ersten Klick die Ebene.
        if pickingPoints { cmp = pendingBase == nil ? .base : .layer }
        let engine = app.engine, split = alignMode == .split && !pickingPoints
        let residual = showResidual && !pickingPoints ? residuals[l.id] : nil
        var points = Self.checkPoints + (checkPoint.map { [$0] } ?? [])
        var names = [tr("oben links"), tr("oben rechts"), tr("Mitte"), tr("unten links"), tr("unten rechts"), tr("Prüfpunkt")]
        // Doppellupe: Basis und Ebene am gesetzten Basispunkt.
        let pair: CGPoint? = pickingPoints ? pendingBase.flatMap { b in output.map { o in
            CGPoint(x: b.x / engine.fullScale / Double(o.width), y: b.y / engine.fullScale / Double(o.height)) } } : nil
        if let pair { points = [pair, pair] + Self.checkPoints; names = [tr("Basis"), tr("Ebene")] + names }
        loupeNames = names
        return { [weak self] in
            let t0 = Date()
            var out: MTLTexture?, before: MTLTexture?, failure: String?
            var loupes: [CGImage?] = []
            do {
                out = try engine.render(p, view: .align(l.id, cmp))
                if let o = out, let residual { engine.tintResidual(o, residual) }
                if split { before = try engine.render(p, view: .align(l.id, .base)) }
                if let o = out {
                    let ctx = MetalContext.shared
                    let size = max(160, min(o.width, o.height) / 12)
                    func lp(_ t: MTLTexture, _ q: CGPoint) -> CGImage? {
                        ctx.loupe(t, center: CGPoint(x: q.x * Double(t.width), y: q.y * Double(t.height)), size: size)
                    }
                    loupes = points.map { lp(o, $0) }
                    if let pair {
                        let b = try engine.render(p, view: .align(l.id, .base)), e = try engine.render(p, view: .align(l.id, .layer))
                        loupes[0] = lp(b, pair)
                        loupes[1] = lp(e, pair)
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            let millis = Date().timeIntervalSince(t0) * 1000
            return {
                guard let self else { return }
                if let failure { self.message = failure }
                if let out { self.output = out }
                self.alignCompareTexture = before
                self.loupes = loupes
                self.renderMillis = millis
            }
        }
    }

    /// Bewertet alle Ebenen, deren Lage sich seit der letzten Bewertung geändert hat (im Hintergrund, eine nach
    /// der anderen).
    func updateResiduals(_ app: AppModel) {
        guard let p = app.project, p.layers.count > 1 else { return }
        let todo = p.layers.dropFirst().filter { residualKeys[$0.id] != key($0, p) }
        guard !todo.isEmpty else { return }
        residualTask?.cancel()
        let engine = app.engine
        residualTask = Task { @MainActor in
            // Beim Ziehen nicht bei jedem Schritt messen.
            try? await Task.sleep(for: .milliseconds(400))
            for l in todo {
                if Task.isCancelled { return }
                let k = key(l, p)
                let r = await Task.detached(priority: .utility) { try? engine.alignResidual(p, layer: l.id) }.value
                if Task.isCancelled { return }
                if let r { residuals[l.id] = r; residualKeys[l.id] = k }
            }
        }
    }

    private func key(_ l: Layer, _ p: Project) -> AlignKey {
        AlignKey(matrix: l.matrix, nudge: l.nudge, localWarp: l.localWarp, meshWarp: l.meshWarp, manual: l.manual, base: p.layers.first?.id, frames: p.frames.count)
    }

    /// Klick ins Bild: eigener Prüfpunkt (Anteile der Bildgröße).
    func setCheckPoint(_ pt: CGPoint) {
        guard let o = output else { return }
        checkPoint = CGPoint(x: pt.x / Double(o.width), y: pt.y / Double(o.height))
    }
}

extension AlignResidual.Rating {
    var color: Color {
        switch self {
        case .good: .green
        case .fair: .yellow
        case .poor: .red
        case .unknown: .gray
        }
    }
}

// MARK: Filmstreifen

/// Alle Aufnahmen der Variante: Basis als Bezug, jede Ebene mit Ampel und Restversatz, Häkchen „verwenden“,
/// am Ende „Aufnahme hinzufügen …“. Klick wählt die Ebene; Häkchen und Hinzufügen bauen neu auf (gemalte Masken
/// der übrigen Ebenen bleiben).
struct AlignStrip: View {
    @Bindable var app: AppModel
    @Bindable var model: CombineModel

    var body: some View {
        if let p = app.project {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    // Basis zuerst, dann die Ebenen in Stapelfolge, dann nicht verwendete Aufnahmen.
                    ForEach(order(p), id: \.id) { f in card(f, p) }
                    addCard
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .background(.bar)
        }
    }

    private func order(_ p: Project) -> [Frame] {
        let inLayers = p.layers.compactMap { l in p.frame(l.frameID) }
        return inLayers + p.frames.filter { f in !inLayers.contains(where: { $0.id == f.id }) }
    }

    private func card(_ f: Frame, _ p: Project) -> some View {
        let layer = p.layers.first { $0.frameID == f.id && $0.stack == nil }
        let isBase = p.layers.first?.frameID == f.id
        let used = f.role != .unused
        let selected = !isBase && layer != nil && model.alignLayer(p)?.id == layer?.id
        let r = layer.flatMap { model.residuals[$0.id] }
        return VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .topTrailing) {
                ThumbnailImage(url: f.url, size: 300).frame(width: 112, height: 75)
                    .opacity(used ? 1 : 0.35)
                if layer != nil, !isBase {
                    Circle().fill((r?.rating ?? .unknown).color).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(.black.opacity(0.4), lineWidth: 0.5))
                        .padding(4)
                }
            }
            HStack(spacing: 3) {
                if !isBase {
                    Toggle("", isOn: Binding { used } set: { setUsed(f.id, $0) })
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .controlSize(.small)
                        .disabled(model.isBuilding)
                        .tip(SettingHelp.tooltip(tr("Verwenden"), tr("Nimmt die Aufnahme in die Variante auf oder heraus; danach wird neu aufgebaut, gemalte Masken der übrigen Ebenen bleiben.")))
                }
                Text(f.info.fileName).font(.caption2).lineLimit(1).truncationMode(.middle)
            }
            Group {
                if isBase {
                    Text("Basis · Bezug")
                } else if !used {
                    Text("nicht verwendet")
                } else if layer == nil {
                    Text(loc(f.role.title))
                } else {
                    Text(r.map { $0.partlyLost ? tr("→ passt teils nicht") : String(format: tr("→ Basis · bis %.1f px"), $0.p90) } ?? tr("→ Basis · wird geprüft …"))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .frame(width: 112)
        .padding(4)
        .background(selected ? Color.accentColor.opacity(0.3) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { if let layer, !isBase { model.selectedLayer = layer.id } }
    }

    private var addCard: some View {
        Button { addFrames() } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus.rectangle.on.rectangle").font(.title2)
                Text("Aufnahme\nhinzufügen\u{00A0}…").font(.caption2).multilineTextAlignment(.center)
            }
            .frame(width: 112, height: 105)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(model.isBuilding)
        .tip(tr("Aufnahme hinzufügen"))
    }

    private func setUsed(_ id: UUID, _ used: Bool) {
        app.checkpoint()
        app.project?.setUsed(id, used)
        model.build(app, keepPainted: true)
    }

    /// Bilder wählen (beginnt im Ordner der Aufnahmen) und als weitere Aufnahmen aufnehmen.
    private func addFrames() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = tr("Aufnahmen für diese Variante wählen")
        panel.prompt = tr("Hinzufügen")
        panel.directoryURL = app.project?.frames.first?.url.deletingLastPathComponent()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        model.addFrames(panel.urls, app)
    }
}

// MARK: Lupen

/// Ausschnitte 1:1 an Ecken, Mitte und dem angeklickten Prüfpunkt.
struct AlignLoupes: View {
    @Bindable var model: CombineModel

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.fixed(118), spacing: 6), GridItem(.fixed(118), spacing: 6)], spacing: 6) {
                ForEach(model.loupes.indices, id: \.self) { k in
                    VStack(spacing: 2) {
                        Group {
                            if let img = model.loupes[k] {
                                Image(decorative: img, scale: 2).resizable().interpolation(.none)
                            } else {
                                Color.black
                            }
                        }
                        .frame(width: 118, height: 118)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        Text(k < model.loupeNames.count ? model.loupeNames[k] : "").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(6)
            if model.checkPoint == nil {
                Hint(tr("Klick ins Bild setzt einen eigenen Prüfpunkt, z. B. auf den Horizont.")).padding(.horizontal, 6)
            }
        }
        .frame(width: 254)
        .background(.bar)
    }
}

// MARK: Leiste unter dem Bild

struct AlignBar: View {
    @Bindable var app: AppModel
    @Bindable var model: CombineModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
        // Reicht der Platz nicht für alle Beschriftungen, zeigen die Knöpfe rechts nur ihr Symbol.
        ViewThatFits(in: .horizontal) {
            controls(compact: false)
            controls(compact: true)
        }
        // Zweite Zeile: was zu sehen bzw. zu tun ist, und die letzte Meldung.
        HStack(spacing: 8) {
            Text(legend)
                .font(.system(size: 11, weight: model.pickingPoints || model.warping ? .semibold : .regular))
                .foregroundStyle(model.pickingPoints || model.warping ? Color.orange : Color.secondary)
                .lineLimit(1).truncationMode(.tail)
                .tip(legend)
            Spacer(minLength: 4)
            if !model.message.isEmpty {
                Text(model.message).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private func controls(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Picker("Vergleich", selection: $model.alignMode) {
                ForEach(AlignMode.allCases) { Text(loc($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            if model.alignMode == .blend {
                Slider(value: $model.alignMix, in: 0...1).frame(width: 110).controlSize(.small)
                    .tip(tr("Überblenden"))
            }
            if let p = app.project, let l = model.alignLayer(p) {
                Picker("Ausrichtung", selection: Binding { l.manual != nil } set: { model.setManual($0, app) }) {
                    Text("Automatik").tag(false)
                    Text("Manuell").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .tip(SettingHelp.tooltip(tr("Ausrichtung"), tr("Automatik: die App berechnet die Lage. Manuell: von Hand nachjustieren; Neu aufbauen lässt die Ebene dann in Ruhe.")))
            }
            if let p = app.project, let l = model.alignLayer(p), model.canWarp(l, p) {
                Toggle(isOn: $model.warping) { BarLabel("Verformen", "squareshape.split.3x3", compact: compact) }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .fixedSize()
                    .tip(SettingHelp.tooltip(tr("Verformen"), tr("Ein Gitter im Bild ziehen, bis die Kanten decken. Gilt zusätzlich zur Automatik und übersteht das Neuaufbauen.")))
            }
            if let p = app.project, model.alignLayer(p)?.manual != nil {
                Toggle(isOn: $model.pickingPoints) { BarLabel("Passpunkte", "mappin.and.ellipse", compact: compact) }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .fixedSize()
                    .tip(tr("Passpunkte setzen"))
                Button { model.autoFromHere(app) } label: { BarLabel("Automatik von hier", "wand.and.stars", compact: compact) }
                    .controlSize(.small)
                    .fixedSize()
                    .tip(tr("Automatik von hier"))
            }
            Toggle(isOn: $model.showResidual) { BarLabel("Restfehler", "square.grid.3x3.fill", compact: compact) }
                .toggleStyle(.button)
                .controlSize(.small)
                .fixedSize()
                .tip(tr("Restfehler-Karte"))
            if model.alignMode == .blink {
                Button(model.blinkBase ? "Basis" : "Ebene") { model.blinkBase.toggle() }
                    .controlSize(.small)
                    .tip(tr("Basis/Ebene wechseln\(CommandID.toggleBefore.hint)"))
            }
            Spacer(minLength: 4)
        }
    }

    private var legend: String {
        guard let p = app.project, let l = model.alignLayer(p) else { return "" }
        let name = p.frame(l.frameID)?.info.fileName ?? "?"
        let rating = model.residuals[l.id].map { " · \(name): \($0.summary)" } ?? ""
        if model.warping {
            return tr("Gitter ziehen, bis die Kanten decken · Doppelklick setzt einen Knoten zurück · Esc beendet") + rating
        }
        if model.pickingPoints {
            return (model.pendingBase == nil ? tr("Passpunkt 1/2: markante Stelle in der BASIS anklicken")
                                             : tr("Passpunkt 2/2: dieselbe Stelle in der EBENE anklicken (Lupen: Basis | Ebene)")) + rating
        }
        return model.alignMode.legend + rating
    }
}

/// Symbol mit Beschriftung; in schmalen Fenstern nur das Symbol (die Beschriftung bleibt für VoiceOver).
private struct BarLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let compact: Bool

    init(_ title: LocalizedStringKey, _ symbol: String, compact: Bool) {
        self.title = title; self.symbol = symbol; self.compact = compact
    }

    var body: some View {
        if compact {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
        }
    }
}

extension MetalImageView {
    /// Beschriftung der geteilten Ansicht (Standard: Vorher/Nachher).
    func compareLabels(_ left: String, _ right: String) -> MetalImageView {
        var v = self
        v.compareLabels = (left, right)
        return v
    }
}

// MARK: Manuell ausrichten (Schritt 3)

/// Was ein Zug im Bild bei manueller Ausrichtung bewegt.
enum AlignGrab: Equatable {
    case none, move, rotate, scale
    /// Ecke k (oben links, oben rechts, unten rechts, unten links) mit ⌘: Perspektive.
    case corner(Int)
}

struct AlignDrag {
    var start: SIMD2<Double>
    var manual: ManualAlign?
    var grab: AlignGrab
    var moved = false
}

extension CombineModel {
    /// Umriss der Ebene nach der Handkorrektur (volle Auflösung): ihre Bildfläche, bei einem Bildelement also das
    /// platzierte Bild und nicht die ganze Basis.
    func outline(_ l: Layer, _ man: ManualAlign, _ app: AppModel) -> [SIMD2<Double>] {
        let (W, H) = fullSize(app)
        let m = man.matrix(width: W, height: H)
        return CompositeEngine.footprint(l, width: W, height: H).map { ManualAlign.apply(m, $0) }
    }

    /// Bildgröße der Basis in voller Auflösung.
    func fullSize(_ app: AppModel) -> (Double, Double) {
        let e = app.engine
        let w = e.fullBaseWidth > 0 ? e.fullBaseWidth : Double(e.width)
        return (w, w * Double(e.height) / Double(max(e.width, 1)))
    }

    /// Zug im Bild in der Ansicht Ausrichten: bei manueller Ebene innen verschieben, außen drehen, an einer Ecke
    /// skalieren (mit ⌘ die Ecke allein: Perspektive). Ein Klick ohne Ziehen setzt den Prüfpunkt.
    func alignStroke(_ phase: StrokePhase, _ pt: CGPoint, _ app: AppModel) {
        guard let p = app.project, let l = alignLayer(p), let i = p.layers.firstIndex(where: { $0.id == l.id }) else { return }
        let s = app.engine.fullScale
        let q = SIMD2(pt.x * s, pt.y * s)
        let (W, H) = fullSize(app)
        if warping {
            warpStroke(phase, pt, app)
            return
        }
        if pickingPoints {
            if phase == .ended { pickPoint(q, app) }
            return
        }
        switch phase {
        case .began:
            var grab = AlignGrab.none
            if let man = l.manual {
                let c = outline(l, man, app)
                if let k = c.firstIndex(where: { simd_distance($0, q) < 0.03 * min(W, H) }) {
                    grab = NSEvent.modifierFlags.contains(.command) ? .corner(k) : .scale
                } else {
                    grab = Self.inside(q, c) ? .move : .rotate
                }
                app.checkpoint()
            }
            alignDrag = AlignDrag(start: q, manual: l.manual, grab: grab)
        case .moved, .ended:
            guard var d = alignDrag else { return }
            if simd_distance(q, d.start) > 3 * s { d.moved = true }
            if d.moved, var man = d.manual {
                let c0 = SIMD2(W / 2 + man.dx, H / 2 + man.dy)
                switch d.grab {
                case .none: break
                case .move:
                    man.dx += q.x - d.start.x
                    man.dy += q.y - d.start.y
                case .rotate:
                    let a0 = atan2(d.start.y - c0.y, d.start.x - c0.x), a1 = atan2(q.y - c0.y, q.x - c0.x)
                    man.rotation += (a1 - a0) * 180 / .pi
                case .scale:
                    let r0 = simd_distance(d.start, c0)
                    if r0 > 1 { man.scale *= simd_distance(q, c0) / r0 }
                case .corner(let k):
                    man.corners[2 * k] += q.x - d.start.x
                    man.corners[2 * k + 1] += q.y - d.start.y
                }
                app.project?.layers[safe: i]?.manual = man
            }
            if phase == .ended {
                if !d.moved { setCheckPoint(pt); render(app) }
                alignDrag = nil
            } else {
                alignDrag = d
            }
        }
    }

    /// Passpunkt: erster Klick in der Basis, zweiter an derselben Stelle der Ebene (rastet per Bildvergleich ein).
    /// Aus allen Paaren wird die Lage neu gerechnet: 1 Paar verschieben, 2–3 drehen + Maßstab, ab 4 Perspektive.
    func pickPoint(_ q: SIMD2<Double>, _ app: AppModel) {
        guard let p = app.project, let l = alignLayer(p), let i = p.layers.firstIndex(where: { $0.id == l.id }) else { return }
        guard let b = pendingBase else {
            pendingBase = q
            message = tr("Passpunkt: jetzt dieselbe Stelle in der Ebene anklicken (Esc bricht ab)")
            render(app)
            return
        }
        let (W, H) = fullSize(app)
        var man = l.manual ?? ManualAlign()
        let snapped = (try? app.engine.snapPoint(p, layer: l.id, base: b, guess: q)) ?? nil
        let pre = ManualAlign.apply(man.matrix(width: W, height: H).inverse, snapped ?? q)
        man.points.append([b.x, b.y, pre.x, pre.y])
        app.checkpoint()
        app.project?.layers[safe: i]?.manual = man.solvedFromPoints(width: W, height: H) ?? man
        pendingBase = nil
        let n = man.points.count
        let model = n == 1 ? tr("verschoben") : n < 4 ? tr("verschoben, gedreht, skaliert") : tr("mit Perspektive")
        message = (n == 1 ? tr("1 Passpunkt – Lage \(model)") : tr("\(n) Passpunkte – Lage \(model)")) + (snapped == nil ? tr(" · Punkt nicht eingerastet (zu wenig Struktur), so wie geklickt") : tr(" · eingerastet"))
        render(app)
    }

    /// Letzten oder alle Passpunkte entfernen; mit verbleibenden Punkten wird neu gerechnet.
    func removePoints(all: Bool, _ app: AppModel) {
        guard let p = app.project, let l = alignLayer(p), let i = p.layers.firstIndex(where: { $0.id == l.id }),
              var man = l.manual, !man.points.isEmpty else { return }
        let (W, H) = fullSize(app)
        app.checkpoint()
        if all { man.points = [] } else { man.points.removeLast() }
        app.project?.layers[safe: i]?.manual = man.points.isEmpty ? man : (man.solvedFromPoints(width: W, height: H) ?? man)
    }

    /// Automatik von hier: Restversatz an der aktuellen Lage messen und als Korrektur übernehmen (verfeinert die
    /// Handlage, ersetzt Passpunkte).
    func autoFromHere(_ app: AppModel) {
        guard let p = app.project, let l = alignLayer(p), let i = p.layers.firstIndex(where: { $0.id == l.id }) else { return }
        let (W, H) = fullSize(app)
        let engine = app.engine
        message = tr("Messe Restversatz …")
        Task { @MainActor in
            let r = await Task.detached(priority: .userInitiated) { try? engine.alignResidual(p, layer: l.id) }.value
            guard let r, let c = engine.residualCorrection(r, width: W, height: H) else {
                message = tr("Automatik von hier: zu wenig Struktur zum Messen – Passpunkte setzen")
                return
            }
            let m = (l.manual ?? ManualAlign()).matrix(width: W, height: H)
            app.checkpoint()
            app.project?.layers[safe: i]?.manual = ManualAlign.from(c * m, width: W, height: H)
            message = String(format: tr("Automatik von hier: Restversatz vorher bis %.1f px"), r.p90)
        }
    }

    static func inside(_ p: SIMD2<Double>, _ poly: [SIMD2<Double>]) -> Bool {
        var c = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { c.toggle() }
            j = i
        }
        return c
    }

    /// Automatik ↔ Manuell für die gewählte Ebene. Manuell startet bei der aktuellen Lage.
    func setManual(_ on: Bool, _ app: AppModel) {
        guard let p = app.project, let l = alignLayer(p), let i = p.layers.firstIndex(where: { $0.id == l.id }),
              (l.manual != nil) != on else { return }
        app.checkpoint()
        app.project?.layers[safe: i]?.manual = on ? ManualAlign() : nil
        message = on ? tr("Manuell: innen ziehen = verschieben, außen = drehen, Ecke = skalieren, ⌘ + Ecke = Perspektive")
                     : tr("Automatik: Neu aufbauen berechnet die Lage dieser Ebene wieder")
    }

    /// Umriss des gewählten Bildelements für das Verschieben-Werkzeug (Arbeitspixel).
    func elementMarks(_ app: AppModel) -> SelectionMarks? {
        guard let p = app.project, let id = selectedLayer, let l = p.layers.first(where: { $0.id == id }),
              l.element == true, let man = l.manual else { return nil }
        let s = app.engine.fullScale
        return SelectionMarks(points: [], box: nil, quad: outline(l, man, app).map { CGPoint(x: $0.x / s, y: $0.y / s) })
    }

    /// Markierungen im Bild: Prüfpunkt und bei manueller Ebene der Umriss mit Eckanfassern (Arbeitspixel).
    func alignMarks(_ app: AppModel) -> SelectionMarks? {
        guard let p = app.project, let o = output else { return nil }
        var pts: [(CGPoint, Bool)] = []
        if let c = checkPoint { pts.append((CGPoint(x: c.x * Double(o.width), y: c.y * Double(o.height)), true)) }
        var quad: [CGPoint]?
        let s = app.engine.fullScale
        if let man = alignLayer(p)?.manual {
            let (W, H) = fullSize(app)
            if !pickingPoints, !warping, let l = alignLayer(p) { quad = outline(l, man, app).map { CGPoint(x: $0.x / s, y: $0.y / s) } }
            // Passpunkte: Basis grün, Ebene (aktuelle Lage) rot – nach dem Rechnen liegen sie aufeinander.
            let m = man.matrix(width: W, height: H)
            for q in man.points {
                pts.append((CGPoint(x: q[0] / s, y: q[1] / s), true))
                let l = ManualAlign.apply(m, SIMD2(q[2], q[3]))
                pts.append((CGPoint(x: l.x / s, y: l.y / s), false))
            }
        }
        if let b = pendingBase { pts.append((CGPoint(x: b.x / s, y: b.y / s), true)) }
        let mesh = warping ? meshMarks(app) : nil
        return pts.isEmpty && quad == nil && mesh == nil ? nil : SelectionMarks(points: pts, box: nil, quad: quad, mesh: mesh)
    }
}

/// Einstellungen der manuellen Lage (Seitenleiste, Abschnitt Ausrichten).
struct ManualAlignControls: View {
    @Bindable var app: AppModel
    @Bindable var model: CombineModel
    let index: Int

    private func bind(_ kp: WritableKeyPath<ManualAlign, Double>) -> Binding<Double> {
        Binding { app.project?.layers[safe: index]?.manual?[keyPath: kp] ?? 0 }
            set: { app.project?.layers[safe: index]?.manual?[keyPath: kp] = $0 }
    }

    /// Bildelement: frei platzieren, also große Bereiche (Maßstab bis 2 %, ganze Drehung, ganzes Bild).
    private var element: Bool { app.project?.layers[safe: index]?.element == true }
    private var shiftRange: ClosedRange<Double> {
        guard element else { return -500...500 }
        let w = max(app.engine.fullBaseWidth, Double(app.engine.width), 1000)
        return -w...w
    }

    var body: some View {
        if let man = app.project?.layers[safe: index]?.manual {
            VStack(alignment: .leading, spacing: 2) {
                LabeledSlider(tr("Verschieben x"), value: bind(\.dx), range: shiftRange, text: String(format: "%+.1f px", man.dx),
                              typed: { $0 }, reset: { app.project?.layers[safe: index]?.manual?.dx = 0 }, onBegin: { app.checkpoint() },
                              help: tr("Verschiebt die Ebene waagrecht, in Pixeln der vollen Auflösung."))
                LabeledSlider(tr("Verschieben y"), value: bind(\.dy), range: shiftRange, text: String(format: "%+.1f px", man.dy),
                              typed: { $0 }, reset: { app.project?.layers[safe: index]?.manual?.dy = 0 }, onBegin: { app.checkpoint() },
                              help: tr("Verschiebt die Ebene senkrecht, in Pixeln der vollen Auflösung."))
                LabeledSlider(tr("Drehung"), value: bind(\.rotation), range: element ? -180...180 : -10...10, text: String(format: "%+.2f°", man.rotation),
                              typed: { $0 }, reset: { app.project?.layers[safe: index]?.manual?.rotation = 0 }, onBegin: { app.checkpoint() },
                              help: tr("Dreht die Ebene um die Bildmitte; positiv = im Uhrzeigersinn."))
                LabeledSlider(tr("Maßstab"), value: bind(\.scale), range: element ? 0.02...2 : 0.9...1.1, text: String(format: "%.2f %%", man.scale * 100),
                              typed: { $0 / 100 }, reset: { app.project?.layers[safe: index]?.manual?.scale = 1 }, onBegin: { app.checkpoint() },
                              help: tr("Vergrößert oder verkleinert die Ebene um die Bildmitte, z. B. gegen Focus Breathing."))
                if !man.points.isEmpty {
                    HStack {
                        Text(man.points.count == 1 ? tr("1 Passpunkt") : tr("\(man.points.count) Passpunkte")).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        IconButton("arrow.uturn.backward.circle", tr("Letzten Passpunkt entfernen")) { model.removePoints(all: false, app) }
                        IconButton("trash", tr("Alle Passpunkte entfernen")) { model.removePoints(all: true, app) }
                    }
                }
                HStack {
                    if man.corners.contains(where: { $0 != 0 }) {
                        Text("Perspektive angepasst").font(.caption).foregroundStyle(.secondary)
                        IconButton("arrow.counterclockwise", tr("Perspektive zurücksetzen")) {
                            app.checkpoint(); app.project?.layers[safe: index]?.manual?.corners = [Double](repeating: 0, count: 8)
                        }
                    }
                    Spacer()
                    IconButton("arrow.uturn.backward", tr("Handkorrektur zurücksetzen")) {
                        app.checkpoint(); app.project?.layers[safe: index]?.manual = ManualAlign()
                    }
                }
            }
        }
    }
}
