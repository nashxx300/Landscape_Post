import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI

/// Rendert die Vorschau der gewählten Aufnahme mit den aktuellen Einstellungen.
@MainActor @Observable
final class DevelopModel {
    let developer = Developer()
    var selectedID: UUID?
    var output: MTLTexture?
    /// Vorher: dieselbe Aufnahme unbearbeitet (Weißabgleich wie aufgenommen, alle Regler auf null, nicht angeglichen,
    /// ohne Ebenen). Wird nur gerechnet, solange Vorher oder der Schieber an ist.
    var beforeOutput: MTLTexture?
    var wantsBefore = false
    /// Zuletzt gerechnetes Vorher-Bild: die Textur wird festgehalten, sonst könnte eine neue Textur an derselben
    /// Adresse einen falschen Treffer liefern.
    @ObservationIgnored private var beforeKey: (key: String, texture: MTLTexture)?
    var outputMode: DevelopOutput = .image
    var fullResolution = false
    var isDecoding = false
    var isMatching = false
    var asShot: (temperature: Double, tint: Double)?
    var renderMillis = 0.0
    var message = ""
    /// Dekodiertes Bild der gezeigten Aufnahme (Himmelsmaske der Ebenen) und volle / Arbeitsauflösung.
    @ObservationIgnored var sky: MTLTexture?
    @ObservationIgnored var fullScale = 1.0
    /// Zuletzt entwickelter Stand: ändert sich nur eine Ebene, muss nicht neu entwickelt werden.
    @ObservationIgnored private var lastInputs: (key: String, texture: MTLTexture, develop: DevelopSettings, adjust: FrameAdjust, mode: DevelopOutput)?

    private var cache: [String: DecodedImage] = [:]
    private var cacheOrder: [String] = []
    private var decoding: Set<String> = []
    nonisolated static let previewSide = 2800

    private func key(_ url: URL, _ raw: RawParams, full: Bool) -> String {
        "\(url.path)|\(raw.hashValue)|\(full)"
    }

    func refresh(_ project: Project?) {
        guard let p = project else { output = nil; return }
        if selectedID == nil || !p.frames.contains(where: { $0.id == selectedID }) {
            selectedID = (p.frames.first { $0.role == .base } ?? p.frames.first)?.id
        }
        guard let f = p.frames.first(where: { $0.id == selectedID }) else { return }
        let raw = p.develop.rawParams
        let full = fullResolution
        if let img = decoded(f.url, raw, full: full) {
            render(img, p.develop, f.adjust)
        } else if let near = nearest(f.url, raw, full: full) {
            // Während dekodiert wird (Weißabgleich ziehen): die nächstliegende Version, angenähert umgerechnet.
            render(developer.rebalanced(near, to: raw), p.develop, f.adjust)
        } else if let any = cache.first(where: { $0.key.hasPrefix(f.url.path + "|") })?.value {
            // Während dekodiert wird, die vorhandene Version derselben Aufnahme weiter zeigen.
            render(any, p.develop, f.adjust)
        }
        refreshBefore(f.url, raw, full: full)
    }

    /// Dekodierte Version derselben Aufnahme, die sich nur im Weißabgleich unterscheidet; von mehreren die mit
    /// dem kleinsten Abstand (Temperatur in Mired, damit 500 K bei 3000 K mehr zählen als bei 9000 K).
    private func nearest(_ url: URL, _ raw: RawParams, full: Bool) -> DecodedImage? {
        func neutral(_ r: RawParams, _ img: DecodedImage) -> (mired: Double, tint: Double) {
            (1e6 / max(r.temperature ?? img.asShotTemperature ?? 6500, 1), r.tint ?? img.asShotTint ?? 0)
        }
        var best: (distance: Double, img: DecodedImage)?
        for (k, img) in cache where k.hasPrefix(url.path + "|") && k.hasSuffix("|\(full)")
            && img.raw.lensCorrection == raw.lensCorrection && img.raw.noiseReduction == raw.noiseReduction {
            let have = neutral(img.raw, img), want = neutral(raw, img)
            let d = abs(have.mired - want.mired) + abs(have.tint - want.tint)
            if best == nil || d < best!.distance { best = (d, img) }
        }
        return best?.img
    }

    /// Vorher-Bild rechnen. Die Objektivkorrektur bleibt wie eingestellt, sonst passt die Geometrie
    /// nicht zum Nachher-Bild (Schieber).
    private func refreshBefore(_ url: URL, _ raw: RawParams, full: Bool) {
        guard wantsBefore else { beforeOutput = nil; beforeKey = nil; return }
        var neutral = DevelopSettings()
        neutral.lensCorrection = raw.lensCorrection
        neutral.process = raw.process
        guard let img = decoded(url, neutral.rawParams, full: full) else { return }
        let k = "\(img.url.path)|\(img.width)|\(raw.process)"
        if let b = beforeKey, b.key == k, b.texture === img.texture, beforeOutput != nil { return }
        beforeKey = (k, img.texture)
        beforeOutput = developer.developSync(img, neutral, FrameAdjust())
    }

    /// Dekodierte Aufnahme aus dem Zwischenspeicher; fehlt sie, wird sie im Hintergrund dekodiert
    /// (danach rendert `refresh` neu) und das Ergebnis ist nil.
    /// Es dekodiert immer nur eine Aufnahme auf einer eigenen Queue; was währenddessen angefragt wird,
    /// wartet, und nur die neueste Anfrage bleibt stehen. Viele gleichzeitige Dekodierungen (Regler ziehen)
    /// blockierten sonst den Thread-Pool, und der RAW-Decoder kam nicht mehr weiter (App hing).
    private func decoded(_ url: URL, _ raw: RawParams, full: Bool) -> DecodedImage? {
        let k = key(url, raw, full: full)
        if let img = cache[k] { return img }
        guard !decoding.contains(k) else { return nil }
        if decoding.isEmpty { startDecode(k, url, raw, full: full) } else { nextDecode = (k, url, raw, full) }
        return nil
    }

    @ObservationIgnored private var nextDecode: (key: String, url: URL, raw: RawParams, full: Bool)?
    nonisolated private static let decodeQueue = DispatchQueue(label: "LandscapePost.decode", qos: .userInitiated)

    private func startDecode(_ k: String, _ url: URL, _ raw: RawParams, full: Bool) {
        decoding.insert(k)
        isDecoding = true
        let dev = developer
        Self.decodeQueue.async {
            let result = Result { try dev.decode(url, raw: raw, maxSide: full ? nil : Self.previewSide) }
            Task { @MainActor in
                self.decoding.remove(k)
                switch result {
                case .success(let img): self.store(k, img)
                case .failure(let e): self.message = e.localizedDescription
                }
                if let n = self.nextDecode {
                    self.nextDecode = nil
                    if self.cache[n.key] == nil { self.startDecode(n.key, n.url, n.raw, full: n.full) }
                }
                self.isDecoding = !self.decoding.isEmpty
                if case .success = result { self.refresh(self.latestProject) }
            }
        }
    }

    /// Zuletzt gesehener Projektstand (für das Nachrendern nach dem Dekodieren).
    var latestProject: Project?

    private func store(_ k: String, _ img: DecodedImage) {
        cache[k] = img
        cacheOrder.removeAll { $0 == k }
        cacheOrder.append(k)
        // Vorschauen sind klein (~60 MB), volle Auflösung groß (~600 MB): davon nur eine behalten,
        // mit Vorher zwei (sonst verdrängen sich Vorher und Nachher gegenseitig).
        let maxFull = wantsBefore ? 2 : 1
        while cacheOrder.count > 8 || cacheOrder.filter({ $0.hasSuffix("|true") }).count > maxFull {
            let victim = cacheOrder.first { cacheOrder.count > 8 || $0.hasSuffix("|true") }!
            cache[victim] = nil
            cacheOrder.removeAll { $0 == victim }
        }
    }

    private func render(_ img: DecodedImage, _ s: DevelopSettings, _ a: FrameAdjust) {
        if let t = img.asShotTemperature, let n = img.asShotTint { asShot = (t, n) }
        let key = "\(img.url.path)|\(img.width)"
        if let l = lastInputs, l.key == key, l.texture === img.texture, l.develop == s, l.adjust == a, l.mode == outputMode,
           output != nil { return }
        lastInputs = (key, img.texture, s, a, outputMode)
        let t0 = Date()
        sky = img.texture
        fullScale = 1 / Double(max(img.scale, 1e-6))
        output = developer.developSync(img, s, a, view: outputMode)
        renderMillis = Date().timeIntervalSince(t0) * 1000
    }

    /// Alle anderen Aufnahmen an die Basis angleichen (Belichtung, Tiefen, bei dunkleren Belichtungen Lichter).
    func matchAll(_ app: AppModel) {
        guard let p = app.project, !isMatching else { return }
        guard let base = p.frames.first(where: { $0.role == .base }) else {
            message = tr("Angleichen braucht eine Aufnahme mit der Rolle „Basis“")
            return
        }
        isMatching = true
        message = tr("Gleiche an …")
        let dev = developer
        let others = p.frames.filter { $0.id != base.id && $0.role != .unused }
        Task.detached(priority: .userInitiated) {
            var result: [UUID: FrameAdjust] = [:]
            do {
                let b = try dev.decode(base.url, raw: p.develop.rawParams, maxSide: 1200)
                for f in others {
                    let o = try dev.decode(f.url, raw: p.develop.rawParams, maxSide: 1200)
                    guard o.width == b.width, o.height == b.height else { continue }
                    result[f.id] = dev.match(o, to: b, settings: p.develop, baseAdjust: base.adjust,
                                             keepHighlights: f.role == .exposure, current: f.adjust)
                }
            } catch {
                await MainActor.run { self.message = tr("Angleichen fehlgeschlagen: \(error.localizedDescription)") }
            }
            let matched = result
            await MainActor.run {
                app.checkpoint()
                for (id, adj) in matched {
                    if let i = app.project?.frames.firstIndex(where: { $0.id == id }) { app.project?.frames[i].adjust = adj }
                }
                self.isMatching = false
                self.message = tr("\(matched.count) Aufnahmen angeglichen")
            }
        }
    }
}

/// Station 2: synchrone Entwicklung der ganzen Serie, Angleichen, Vorschärfen.
/// Die Mitte zeigt immer die gewählte Aufnahme; Ebenen & Masken wirken hier auf diese Aufnahme –
/// dasselbe Werkzeug wie in Licht & Farbe, nur vor dem Kombinieren.
struct DevelopStationView: View {
    @Bindable var app: AppModel
    @State private var model = DevelopModel()
    @State private var category: InspectorCategory = .all
    private var light: LightModel { app.lightUI }

    var body: some View {
        let docks = DockVisibility.shared
        let context = EditTool.context(app, light)
        // Histogramm und Kategorien stehen über der Spalte mit den Reglern (Standard rechts, gespiegelt links).
        let tools: DockID = ToolLayout.shared.station(.develop).toolsOnLeft ? .left : .right
        return HSplitView {
            if let left = docks.dock(.left, of: .develop, context: context) { column(left, .left, tools == .left, context) }
            WithToolbar { EditToolbar(app: app, station: .develop, fullResolution: $model.fullResolution) } content: {
            if let p = app.project, p.frames.count > 1 { SeriesBar(app: app, develop: model) }
            ToolOptionsBar(app: app, light: light)
            WithSessionStrip(app: app) {
            ZStack(alignment: .bottomTrailing) {
                if model.outputMode == .image {
                    LightCanvas(app: app, model: light)
                } else {
                    MetalImageView(texture: model.output)
                }
                if model.isDecoding || !model.message.isEmpty {
                    HStack(spacing: 8) {
                        if model.isDecoding { ProgressView().controlSize(.small) }
                        if !model.message.isEmpty { Text(model.message).font(.caption) }
                    }
                    .padding(6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                }
            }
            }
            }
            .frame(minWidth: 500)
            if let right = docks.dock(.right, of: .develop, context: context) { column(right, .right, tools == .right, context) }
        }
        .dockDropZones(.develop, context: context)
        .onAppear {
            model.latestProject = app.project
            model.refresh(app.project)
            let devModel = model
            light.canvas.asShotWhiteBalance = { [weak devModel] in devModel?.asShot }
            takeFrameRequest()
            followFrame()
        }
        .onChange(of: app.frameRequest) { takeFrameRequest() }
        .onChange(of: app.project) { _, p in model.latestProject = p; model.refresh(p) }
        .onChange(of: model.selectedID) { model.refresh(app.project); followFrame() }
        .onChange(of: model.outputMode) { model.refresh(app.project) }
        .onChange(of: model.fullResolution) { model.refresh(app.project) }
        .onChange(of: model.output.map(ObjectIdentifier.init)) { showFrame() }
        .onChange(of: model.beforeOutput.map(ObjectIdentifier.init)) { showFrame() }
        .onChange(of: light.before || light.split, initial: true) { _, on in
            model.wantsBefore = on
            model.refresh(app.project)
        }
    }

    /// Klick oder Pfeiltaste im Streifen auf eine Aufnahme der offenen Serie.
    private func takeFrameRequest() {
        guard let u = app.frameRequest?.standardizedFileURL else { return }
        if let f = app.project?.frames.first(where: { $0.url.standardizedFileURL == u }) { model.selectedID = f.id }
        app.frameRequest = nil
    }

    /// Ebenen & Masken auf die gewählte Aufnahme richten. Läuft bei jedem Wechsel der gewählten Aufnahme.
    private func followFrame() {
        guard let id = model.selectedID else { return }
        if light.scope != .frame(id) {
            light.scope = .frame(id)
            if light.index(app) == nil { light.selected = nil }
        }
        if let u = app.project?.frames.first(where: { $0.id == id })?.url.standardizedFileURL {
            app.currentFrame = u
            if let match = app.library.photos.first(where: { $0.url.standardizedFileURL == u })?.url {
                app.library.focused = match
                app.library.selection = [match]
            }
        }
        showFrame()
    }

    private func showFrame() {
        light.frameBase = model.output
        light.frameBefore = model.beforeOutput
        light.frameSky = model.sky
        light.frameScale = model.fullScale
        light.render(app)
    }

    @ViewBuilder
    private func column(_ dock: Dock, _ side: DockID, _ inspector: Bool, _ context: ToolContext) -> some View {
        if inspector {
            VStack(spacing: 0) {
                ScopeLine(app: app)
                if ViewElements.shared.histogram {
                    LiveHistogramPanel(light: light, texture: light.output ?? model.output)
                        .padding(.horizontal, 10)
                        .background(.bar)
                }
                // Eigene Reiter gliedern die Spalte schon; der Filter darüber ließe sie leer erscheinen.
                if dock.tabs.count == 1 { InspectorCategoryBar(selection: $category) }
                Divider()
                DockColumn(station: .develop, side: side, dock: dock, context: context, 
                           filter: dock.tabs.count == 1 ? category.includes : { _ in true }, content: tool)
            }
            .dockWidth(dock)
        } else {
            DockColumn(station: .develop, side: side, dock: dock, context: context, content: tool).dockWidth(dock)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Inhalt eines Werkzeugs aus dem Layout.
    @ViewBuilder
    private func tool(_ t: ToolID) -> some View {
        if t == .photoInfo { photoInfo }
        else { EditTool(app: app, develop: model, light: light, frameView: true, tool: t) }
    }

    /// Aufnahmedaten der gezeigten Aufnahme (nimmt nur ihre Höhe).
    private var photoInfo: some View {
        Panel(tr("Aufnahmedaten"), icon: "info.circle", id: "tool.photoInfo") {
            if let f = app.project?.frames.first(where: { $0.id == model.selectedID }) ?? app.project?.frames.first {
                VStack(alignment: .leading, spacing: 6) {
                    Text(f.info.fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                    PhotoInfoGrid(p: f.info).font(.callout)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Aufnahmen der Serie als schlanke Leiste über dem Bild: Vorschau, Dateiname, Rolle; rechts das Angleichen.
struct SeriesBar: View {
    @Bindable var app: AppModel
    @Bindable var develop: DevelopModel

    var body: some View {
        if let p = app.project {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Serie (\(p.frames.count))").font(.caption.bold()).foregroundStyle(.secondary).fixedSize()
                    ScrollViewReader { proxy in
                        OverflowScroller {
                            HStack(spacing: 6) { ForEach(p.frames) { cell($0).id($0.id) } }
                        }
                        .onChange(of: develop.selectedID, initial: true) { _, id in if let id { proxy.scrollTo(id) } }
                    }
                    Button {
                        develop.matchAll(app)
                    } label: {
                        Label(develop.isMatching ? tr("Gleiche an …") : tr("Alle an Basis angleichen"), systemImage: "equal.square")
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(develop.isMatching)
                    .tip(tr("Belichtung und Tiefen aller Aufnahmen an die Basis angleichen (bei dunkleren Belichtungen auch die Lichter)"))
                }
                .padding(.horizontal, 10)
                .frame(height: 58)
                .background(.bar)
                Divider()
            }
        }
    }

    private func cell(_ f: Frame) -> some View {
        let on = f.id == develop.selectedID
        return HStack(spacing: 6) {
            ThumbnailImage(url: f.url, size: 160).frame(width: 64, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(f.info.fileName).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading)
                    if !f.adjustments.isEmpty {
                        Image(systemName: "square.3.layers.3d").foregroundStyle(.secondary)
                            .tip(tr("\(f.adjustments.count) Ebenen"))
                    }
                    if !f.adjust.isZero {
                        Text(String(format: "%+.1f", f.adjust.exposure))
                            .monospacedDigit().foregroundStyle(.orange)
                            .tip(tr("Angeglichen: Belichtung \(f.adjust.exposure), Tiefen \(f.adjust.shadows), Lichter \(f.adjust.highlights)")
                                 + (f.adjust.whites == 0 && f.adjust.blacks == 0 ? "" : tr(", Weiß \(f.adjust.whites), Schwarz \(f.adjust.blacks)")))
                    }
                }
                roleMenu(f)
            }
            .font(.caption)
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.accentColor : Color.clear, lineWidth: 1.5))
        .fixedSize()
        .contentShape(Rectangle())
        .onTapGesture { develop.selectedID = f.id }
        .contextMenu { rolePicker(f.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(f.info.fileName)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { develop.selectedID = f.id }
    }

    private func roleMenu(_ f: Frame) -> some View {
        Menu { rolePicker(f.id).pickerStyle(.inline) } label: {
            Label(loc(f.role.title), systemImage: f.role.symbol).labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .tip(tr("Rolle der Aufnahme beim Kombinieren"))
    }

    private func rolePicker(_ id: UUID) -> some View {
        Picker("Rolle", selection: roleBinding(id)) {
            ForEach(Role.allCases) { r in Label(loc(r.title), systemImage: r.symbol).tag(r) }
        }
    }

    private func roleBinding(_ id: UUID) -> Binding<Role> {
        Binding {
            app.project?.frames.first { $0.id == id }?.role ?? .unused
        } set: { r in
            app.checkpoint()
            guard let i = app.project?.frames.firstIndex(where: { $0.id == id }) else { return }
            // Es gibt genau eine Basis.
            if r == .base {
                for j in app.project!.frames.indices where app.project!.frames[j].role == .base {
                    app.project!.frames[j].role = .focus
                }
            }
            app.project!.frames[i].role = r
        }
    }
}
