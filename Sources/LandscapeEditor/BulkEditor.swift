import CoreGraphics
import Foundation
import LandscapeCore
import Metal
import Observation

/// Ein Bild in der Bulk-Bearbeitung.
public struct BulkItem: Identifiable, Sendable {
    public var id: URL { photo.url }
    public let photo: PhotoInfo
    public var included = true
    public var analysis: ImageAnalysis?
    public var sceneOverride: SceneKind?
    public var strengthOverride: Double?
    public var hasExistingVariant = false
    /// Rechenart, mit der das Ergebnis gespeichert wird (`Project.quickEditProcess`); die Vorschau rechnet genauso.
    public var process: Int? = DevelopSettings.currentProcess

    public var effectiveScene: SceneKind? { sceneOverride ?? analysis?.scene }
}

/// Zustand und Logik der schnellen Bulk-Bearbeitung (Radiant- / ON1-Prinzip), ohne UI-Abhängigkeit.
@MainActor @Observable
public final class BulkEditor {
    public var items: [BulkItem] = []
    public var presets: [BulkPreset] = BulkPresetStore.all()
    public var selectedPresetID: UUID = BulkPreset.flatProfileID
    public var activePreset: BulkPreset = BulkPreset.builtIns.first(where: { $0.id == BulkPreset.flatProfileID })
        ?? BulkPreset.builtIns[0] {
        // Der Haken „Himmel optimieren“ rendert nicht selbst neu.
        didSet { if activePreset.optimizeSky != oldValue.optimizeSky { refreshPreviews() } }
    }

    public var focusedURL: URL?
    public var isAnalyzing = false
    public var progress = 0.0
    public var status = ""

    /// Entwickelte Vorschauen (CGImage) je URL, für Raster und Vorher/Nachher.
    public var previews: [URL: CGImage] = [:]
    /// Unbearbeitete Vorschauen (Vorher) je URL.
    public var beforePreviews: [URL: CGImage] = [:]

    @ObservationIgnored private var decodedCache: [URL: DecodedImage] = [:]
    /// Himmelsmaske je Bild: einmal aus dem entwickelten Bild gerechnet, wie beim Öffnen der gespeicherten Variante.
    @ObservationIgnored private var skyMasks: [URL: MTLTexture] = [:]
    /// Laufende Nummer der Renderaufträge: Ein älteres Ergebnis ersetzt nie ein neueres.
    @ObservationIgnored private var lastJob = 0
    @ObservationIgnored private var shownJob: [URL: Int] = [:]
    @ObservationIgnored private var droppedJobs = 0
    @ObservationIgnored private let developer = Developer()
    @ObservationIgnored private var analyzeTask: Task<Void, Never>?
    @ObservationIgnored private var renderTask: Task<Void, Never>?

    public init() {}

    public var includedCount: Int { items.filter(\.included).count }
    public var analyzedCount: Int { items.filter { $0.analysis != nil }.count }

    public var focusedItem: BulkItem? {
        guard let u = focusedURL else { return nil }
        return items.first { $0.id == u }
    }

    /// Startet die Analyse für die gewählten Bilder.
    /// `processes`: Aufnahmen, deren vorhandene Variante ihre alte Rechenart behält (standardisierte URLs).
    public func start(photos: [PhotoInfo], existingVariants: Set<URL> = [], processes: [URL: Int] = [:]) {
        cancel()
        let imgs = photos.filter { !$0.isVideo }
        items = imgs.map { p in
            BulkItem(photo: p, included: true, hasExistingVariant: existingVariants.contains(p.url.standardizedFileURL),
                     process: processes[p.url.standardizedFileURL] ?? DevelopSettings.currentProcess)
        }
        previews = [:]
        beforePreviews = [:]
        focusedURL = imgs.count == 1 ? imgs.first?.url : nil
        guard !imgs.isEmpty else { status = tr("Keine Bilder ausgewählt"); return }

        isAnalyzing = true
        progress = 0
        status = tr("Analysiere \(imgs.count) Bilder …")

        let dev = developer
        analyzeTask = Task {
            let total = Double(imgs.count)
            for (idx, photo) in imgs.enumerated() {
                if Task.isCancelled { break }
                let process = self.items.first { $0.id == photo.url }?.process
                let result: (DecodedImage, ImageAnalysis, CGImage)? = await Task.detached(priority: .userInitiated) {
                    var neutral = DevelopSettings()
                    neutral.process = process
                    // Schon das Dekodieren hängt an der Rechenart: eine alte Variante sieht so aus wie gespeichert.
                    guard let dec = try? dev.decode(photo.url, raw: neutral.rawParams, maxSide: 720) else { return nil }
                    let analysis = AutoDevelopEngine.analyze(dec, info: photo)
                    let before = MetalContext.shared.previewImage(dev.developSync(dec, neutral), maxSide: 720)
                    return (dec, analysis, before)
                }.value

                if Task.isCancelled { break }
                if let (dec, analysis, before) = result, let i = self.items.firstIndex(where: { $0.id == photo.url }) {
                    self.decodedCache[photo.url] = dec
                    self.items[i].analysis = analysis
                    self.beforePreviews[photo.url] = before
                    // Erst jetzt mit dem Preset von jetzt: Es kann während der Analyse gewechselt haben.
                    if let job = self.job(for: photo.url) { await self.run(job) }
                }
                if Task.isCancelled { break }
                self.progress = Double(idx + 1) / total
                self.status = tr("Analysiert: \(idx + 1) / \(imgs.count)")
            }
            if !Task.isCancelled {
                self.isAnalyzing = false
                self.status = tr("\(self.analyzedCount) Bilder analysiert")
            }
        }
    }

    /// Bricht Analyse und Rendern ab und gibt die dekodierten Bilder und Masken frei.
    public func cancel() {
        analyzeTask?.cancel()
        renderTask?.cancel()
        droppedJobs = lastJob
        decodedCache = [:]
        skyMasks = [:]
        isAnalyzing = false
    }

    // MARK: Presets

    public func selectPreset(_ id: UUID) {
        guard let p = presets.first(where: { $0.id == id }) else { return }
        selectedPresetID = id
        activePreset = p
        refreshPreviews()
    }

    public func saveAsNewPreset(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var p = activePreset
        p.id = UUID()
        p.name = trimmed
        p.builtIn = false
        presets.append(p)
        selectedPresetID = p.id
        activePreset = p
        if BulkPresetStore.saveCustom(presets) { status = tr("Preset „\(trimmed)“ gespeichert") }
    }

    public func updateCurrentPreset() {
        guard let idx = presets.firstIndex(where: { $0.id == selectedPresetID }), !presets[idx].builtIn else { return }
        var p = activePreset
        p.id = presets[idx].id
        p.name = presets[idx].name
        p.builtIn = false
        presets[idx] = p
        activePreset = p
        if BulkPresetStore.saveCustom(presets) { status = tr("Preset „\(p.name)“ aktualisiert") }
    }

    public func deleteCurrentPreset() {
        guard let idx = presets.firstIndex(where: { $0.id == selectedPresetID }), !presets[idx].builtIn else { return }
        let name = presets[idx].name
        presets.remove(at: idx)
        let saved = BulkPresetStore.saveCustom(presets)
        if let first = presets.first { selectPreset(first.id) }
        if saved { status = tr("Preset „\(name)“ gelöscht") }
    }

    // MARK: Einzelbild-Overrides & Live-Vorschau

    public func setIncluded(_ url: URL, _ on: Bool) {
        if let i = items.firstIndex(where: { $0.id == url }) { items[i].included = on }
    }

    public func setSceneOverride(_ url: URL, _ scene: SceneKind?) {
        if let i = items.firstIndex(where: { $0.id == url }) {
            items[i].sceneOverride = scene
            refreshPreview(for: url)
        }
    }

    public func setStrengthOverride(_ url: URL, _ strength: Double?) {
        if let i = items.firstIndex(where: { $0.id == url }) {
            items[i].strengthOverride = strength
            refreshPreview(for: url)
        }
    }

    public func settings(for item: BulkItem) -> DevelopSettings {
        var d = item.analysis.map {
            AutoDevelopEngine.developSettings(for: $0, preset: activePreset, sceneOverride: item.sceneOverride,
                                              strengthOverride: item.strengthOverride)
        } ?? activePreset.baseDevelop
        d.process = item.process
        return d
    }

    public func skyLayer(for item: BulkItem) -> Adjustment? {
        guard let a = item.analysis else { return nil }
        return AutoDevelopEngine.skyLayer(for: a, preset: activePreset, sceneOverride: item.sceneOverride)
    }

    /// Tier-Ebenen der Automatik in `list` setzen, erneuern oder entfernen.
    public func applyWildlife(for item: BulkItem, to list: inout [Adjustment]) {
        guard let a = item.analysis else { return }
        AutoDevelopEngine.setWildlife(
            AutoDevelopEngine.wildlifeLook(for: a, preset: activePreset, sceneOverride: item.sceneOverride),
            strength: item.strengthOverride ?? activePreset.strength, in: &list)
    }

    /// Die Ebenen, die `AppModel.saveBulkVariant` in eine neue Variante schreibt, in derselben Reihenfolge.
    public func layers(for item: BulkItem) -> [Adjustment] {
        var list = skyLayer(for: item).map { [$0] } ?? []
        applyWildlife(for: item, to: &list)
        return list
    }

    /// Alles, was das Rendern einer Vorschau außerhalb des Hauptthreads braucht.
    private struct Job: @unchecked Sendable {
        let number: Int
        let url: URL
        let image: DecodedImage
        let settings: DevelopSettings
        let layers: [Adjustment]
        let subject: MTLTexture?
        let sky: MTLTexture?
    }

    private func job(for url: URL) -> Job? {
        guard let item = items.first(where: { $0.id == url }), let dec = decodedCache[url] else { return nil }
        lastJob += 1
        // Die Analyse sucht auch weitere Tiere (ab Rechenart 3); ältere Varianten rechnen ihr Motiv selbst.
        return Job(number: lastJob, url: url, image: dec, settings: settings(for: item), layers: layers(for: item),
                   subject: (item.process ?? 1) >= 3 ? item.analysis?.subject?.mask : nil, sky: skyMasks[url])
    }

    private func run(_ job: Job) async {
        let dev = developer
        let (image, sky): (CGImage, MTLTexture) = await Task.detached(priority: .userInitiated) {
            let base = Self.developed(job.image, settings: job.settings, dev: dev)
            // Auch ohne Himmels-Ebene: Preset oder Szene können sie jederzeit zuschalten.
            let sky = job.sky ?? MetalContext.shared.autoSkyMask(base, process: job.settings.process ?? 1)
            let tex = Self.applying(job.layers, to: base, of: job.image, process: job.settings.process,
                                    subject: job.subject, sky: sky, dev: dev)
            return (MetalContext.shared.previewImage(tex, maxSide: 720), sky)
        }.value
        guard job.number > droppedJobs else { return }
        skyMasks[job.url] = sky
        guard job.number > shownJob[job.url] ?? 0 else { return }
        shownJob[job.url] = job.number
        previews[job.url] = image
    }

    /// Rendert die Vorschau eines einzelnen Bildes neu (sofort nach Override).
    public func refreshPreview(for url: URL) {
        guard let job = job(for: url) else { return }
        Task { await run(job) }
    }

    /// Rendert alle bereits analysierten Bilder mit den aktuellen Master-Reglern neu (fokussiertes Bild zuerst).
    public func refreshPreviews() {
        renderTask?.cancel()
        var urls = items.map(\.id)
        if let f = focusedURL, let idx = urls.firstIndex(of: f) { urls.insert(urls.remove(at: idx), at: 0) }
        renderTask = Task {
            for url in urls {
                if Task.isCancelled { break }
                if let job = job(for: url) { await run(job) }
            }
        }
    }

    /// Wie die App die gespeicherte Variante rechnet: entwickeln, dann die Ebenen.
    /// `sky`: fertige Himmelsmaske; nil = aus dem entwickelten Bild rechnen.
    public nonisolated static func renderTexture(_ dec: DecodedImage, settings: DevelopSettings, layers: [Adjustment],
                                                 mask: MTLTexture?, sky: MTLTexture? = nil, dev: Developer) -> MTLTexture {
        applying(layers, to: developed(dec, settings: settings, dev: dev), of: dec, process: settings.process,
                 subject: mask, sky: sky, dev: dev)
    }

    private nonisolated static func developed(_ dec: DecodedImage, settings: DevelopSettings, dev: Developer) -> MTLTexture {
        let base = (settings.temperature != nil || settings.tint != nil)
            ? dev.rebalanced(dec, to: settings.rawParams)
            : dec
        return dev.developSync(base, settings)
    }

    private nonisolated static func applying(_ layers: [Adjustment], to tex: MTLTexture, of dec: DecodedImage, process: Int?,
                                             subject: MTLTexture?, sky: MTLTexture?, dev: Developer) -> MTLTexture {
        guard !layers.isEmpty else { return tex }
        let engine = LightEngine(developer: dev)
        engine.setSize(tex.width, tex.height)
        engine.fullScale = 1 / Double(dec.scale)
        engine.subjectMaskOverride = subject
        engine.skyMaskOverride = sky
        return (try? engine.apply(tex, layers.stamped(process: process ?? 1, reserve: dec.reserve))) ?? tex
    }
}
