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

    public var effectiveScene: SceneKind? { sceneOverride ?? analysis?.scene }
}

/// Zustand und Logik der schnellen Bulk-Bearbeitung (Radiant- / ON1-Prinzip), ohne UI-Abhängigkeit.
@MainActor @Observable
public final class BulkEditor {
    public var items: [BulkItem] = []
    public var presets: [BulkPreset] = BulkPresetStore.all()
    public var selectedPresetID: UUID = BulkPreset.flatProfileID
    public var activePreset: BulkPreset = BulkPreset.builtIns.first(where: { $0.id == BulkPreset.flatProfileID }) ?? BulkPreset.builtIns[0]

    public var focusedURL: URL?
    public var isAnalyzing = false
    public var progress = 0.0
    public var status = ""

    /// Entwickelte Vorschauen (CGImage) je URL, für Raster und Vorher/Nachher.
    public var previews: [URL: CGImage] = [:]
    /// Unbearbeitete Vorschauen (Vorher) je URL.
    public var beforePreviews: [URL: CGImage] = [:]

    @ObservationIgnored private var decodedCache: [URL: DecodedImage] = [:]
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
    public func start(photos: [PhotoInfo], existingVariants: Set<URL> = []) {
        cancel()
        let imgs = photos.filter { !$0.isVideo }
        items = imgs.map { p in
            BulkItem(photo: p, included: true, hasExistingVariant: existingVariants.contains(p.url.standardizedFileURL))
        }
        previews = [:]
        beforePreviews = [:]
        decodedCache = [:]
        focusedURL = imgs.count == 1 ? imgs.first?.url : nil
        guard !imgs.isEmpty else { status = tr("Keine Bilder ausgewählt"); return }

        isAnalyzing = true
        progress = 0
        status = tr("Analysiere \(imgs.count) Bilder …")

        let preset = activePreset
        let dev = developer
        analyzeTask = Task {
            let total = Double(imgs.count)
            for (idx, photo) in imgs.enumerated() {
                if Task.isCancelled { break }
                let result: (DecodedImage, ImageAnalysis, CGImage, CGImage)? = await Task.detached(priority: .userInitiated) {
                    guard let dec = try? dev.decode(photo.url, raw: DevelopSettings().rawParams, maxSide: 720) else { return nil }
                    let analysis = AutoDevelopEngine.analyze(dec, info: photo)
                    let neutralTex = dev.developSync(dec, DevelopSettings())
                    let before = MetalContext.shared.previewImage(neutralTex, maxSide: 720)
                    let settings = AutoDevelopEngine.developSettings(for: analysis, preset: preset)
                    var layers: [Adjustment] = []
                    AutoDevelopEngine.setWildlife(AutoDevelopEngine.wildlifeLook(for: analysis, preset: preset),
                                                  strength: preset.strength, in: &layers)
                    let afterTex = Self.renderTexture(dec, settings: settings, layers: layers, mask: analysis.subject?.mask, dev: dev)
                    let after = MetalContext.shared.previewImage(afterTex, maxSide: 720)
                    return (dec, analysis, before, after)
                }.value

                if Task.isCancelled { break }
                if let (dec, analysis, before, after) = result {
                    self.decodedCache[photo.url] = dec
                    if let i = self.items.firstIndex(where: { $0.id == photo.url }) {
                        self.items[i].analysis = analysis
                    }
                    self.beforePreviews[photo.url] = before
                    self.previews[photo.url] = after
                }
                self.progress = Double(idx + 1) / total
                self.status = tr("Analysiert: \(idx + 1) / \(imgs.count)")
            }
            if !Task.isCancelled {
                self.isAnalyzing = false
                self.status = tr("\(self.analyzedCount) Bilder analysiert")
            }
        }
    }

    public func cancel() {
        analyzeTask?.cancel()
        renderTask?.cancel()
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
        guard let a = item.analysis else { return activePreset.baseDevelop }
        return AutoDevelopEngine.developSettings(for: a, preset: activePreset,
                                                 sceneOverride: item.sceneOverride,
                                                 strengthOverride: item.strengthOverride)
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

    private func previewLayers(for item: BulkItem) -> [Adjustment] {
        var list: [Adjustment] = []
        applyWildlife(for: item, to: &list)
        return list
    }

    /// Rendert die Vorschau eines einzelnen Bildes neu (sofort nach Override).
    public func refreshPreview(for url: URL) {
        guard let item = items.first(where: { $0.id == url }), let dec = decodedCache[url] else { return }
        let s = settings(for: item)
        let layers = previewLayers(for: item), subject = item.analysis?.subject
        let dev = developer
        Task.detached(priority: .userInitiated) {
            let tex = Self.renderTexture(dec, settings: s, layers: layers, mask: subject?.mask, dev: dev)
            let img = MetalContext.shared.previewImage(tex, maxSide: 720)
            await MainActor.run {
                self.previews[url] = img
            }
        }
    }

    /// Rendert alle bereits analysierten Bilder mit den aktuellen Master-Reglern neu (fokussiertes Bild zuerst).
    public func refreshPreviews() {
        renderTask?.cancel()
        let focused = focusedURL
        var work: [(URL, DecodedImage, DevelopSettings, [Adjustment], Subject?)] = []
        for item in items {
            guard let dec = decodedCache[item.id] else { continue }
            work.append((item.id, dec, settings(for: item), previewLayers(for: item), item.analysis?.subject))
        }
        if let f = focused, let idx = work.firstIndex(where: { $0.0 == f }) {
            let first = work.remove(at: idx)
            work.insert(first, at: 0)
        }
        let dev = developer
        renderTask = Task {
            for (url, dec, s, layers, subject) in work {
                if Task.isCancelled { break }
                let img: CGImage = await Task.detached(priority: .userInitiated) {
                    let tex = Self.renderTexture(dec, settings: s, layers: layers, mask: subject?.mask, dev: dev)
                    return MetalContext.shared.previewImage(tex, maxSide: 720)
                }.value
                if Task.isCancelled { break }
                self.previews[url] = img
            }
        }
    }

    public nonisolated static func renderTexture(_ dec: DecodedImage, settings: DevelopSettings, layers: [Adjustment],
                                                 mask: MTLTexture?, dev: Developer) -> MTLTexture {
        let base = (settings.temperature != nil || settings.tint != nil)
            ? dev.rebalanced(dec, to: settings.rawParams)
            : dec
        let tex = dev.developSync(base, settings)
        guard !layers.isEmpty else { return tex }
        let engine = LightEngine(developer: dev)
        engine.setSize(tex.width, tex.height)
        engine.fullScale = 1 / Double(dec.scale)
        engine.subjectMaskOverride = mask
        return (try? engine.apply(tex, layers)) ?? tex
    }
}
