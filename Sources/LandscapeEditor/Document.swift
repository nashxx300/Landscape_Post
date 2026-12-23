import Foundation
import LandscapeCore
import Metal
import Observation

/// Eine offene Variante mit allem, was zum Bearbeiten gehört: Projekt, Engines mit den gemalten Masken,
/// Rückgängig/Wiederholen und automatisches Speichern. Kennt keine Oberfläche –
/// Fehler meldet es über `report`, die Oberfläche entscheidet, wie sie sie zeigt.
@MainActor @Observable
public final class Document {
    /// Offene Variante (im Code `Project`). Jede Änderung wird kurz danach automatisch gespeichert.
    public var project: Project? {
        didSet {
            guard !suspendAutosave, let p = project, let o = oldValue, p != o else { return }
            projectDirty = true
            // Ebenen oder Bausteine hinzugefügt/entfernt: deren Masken-Dateien mit aufräumen.
            if p.layers.map({ "\($0.id)\($0.hasMask)" }) != o.layers.map({ "\($0.id)\($0.hasMask)" }) { masksDirty = true }
            if p.allAdjustments.map(\.id) != o.allAdjustments.map(\.id) { lightDirty = true }
            scheduleSave()
        }
    }
    /// Paket der Variante.
    public private(set) var url: URL?

    /// Ebenen, Masken und Pinsel in Kombinieren. Hält die Masken, die mit dem Projekt gesichert werden.
    public private(set) var engine = CompositeEngine()
    /// Ebenen & Masken (Composite und einzelne Aufnahmen): gemalte Masken und Malebenen.
    public private(set) var light = LightEngine() { didSet { FrameLayerBridge.register(light) } }
    /// Zählt Maskenänderungen in Kombinieren (Malen, Rückgängig), damit Ansichten neu rendern.
    public var maskRevision = 0 { didSet { guard !suspendAutosave else { return }; masksDirty = true; scheduleSave() } }
    /// Zählt Malvorgänge in Ebenen & Masken.
    public var lightRevision = 0 { didSet { guard !suspendAutosave else { return }; lightDirty = true; scheduleSave() } }

    /// Fehlermeldungen (Speichern), für die Statuszeile.
    @ObservationIgnored public var report: (String) -> Void = { _ in }
    /// Läuft vor jedem Rückgängig-Punkt (die Oberfläche blendet z. B. das Masken-Overlay aus).
    @ObservationIgnored public var willCheckpoint: () -> Void = {}
    /// Wartezeit, bevor automatisch gespeichert wird (Regler ziehen erzeugt viele Änderungen hintereinander).
    @ObservationIgnored public var autosaveDelay: Duration = .seconds(1)

    @ObservationIgnored private var projectDirty = false
    @ObservationIgnored private var masksDirty = false
    @ObservationIgnored private var lightDirty = false
    @ObservationIgnored private var suspendAutosave = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    public init() { FrameLayerBridge.register(light) }

    public var isOpen: Bool { project != nil }
    /// Ungesicherte Änderungen.
    public var isDirty: Bool { projectDirty || masksDirty || lightDirty }

    /// Ändert das Projekt, ohne dass es als ungesichert gilt (z. B. Name nach dem Umbenennen der Datei).
    public func updateQuietly(_ change: (inout Project) -> Void) {
        guard project != nil else { return }
        suspendAutosave = true
        change(&project!)
        suspendAutosave = false
    }

    // MARK: Öffnen, Anlegen, Schließen

    /// Öffnet eine gespeicherte Variante mit ihren Masken. `needsSave`: Projekt wurde beim Öffnen angepasst
    /// (z. B. verschobene Aufnahmen gefunden) und soll gleich gesichert werden.
    public func open(_ p: Project, at u: URL, needsSave: Bool = false) {
        stashHistory()
        suspendAutosave = true
        engine = CompositeEngine(workSide: MemoryBudget.workSide(for: p))
        engine.loadMasks(p, from: u)
        light = LightEngine()
        light.load(p.allAdjustments, from: u)
        project = p
        url = u
        suspendAutosave = false
        projectDirty = needsSave
        masksDirty = false
        lightDirty = false
        restoreHistory(u)
        if needsSave { scheduleSave() }
    }

    /// Neue Variante, die schon unter `u` gespeichert ist (ohne Masken).
    public func create(_ p: Project, at u: URL) {
        stashHistory()
        suspendAutosave = true
        engine = CompositeEngine(workSide: MemoryBudget.workSide(for: p))
        light = LightEngine()
        project = p
        url = u
        suspendAutosave = false
        resetHistory()
    }

    /// Schließt die Variante (gespeichert sein sollte sie schon). Der Verlauf bleibt für ein Wiederöffnen.
    public func close() {
        stashHistory()
        suspendAutosave = true
        project = nil
        url = nil
        suspendAutosave = false
        resetHistory()
    }

    /// Die Datei wurde umbenannt bzw. verschoben: neuer Ort und Name, Verlauf zieht mit.
    public func moved(to dst: URL, name: String) {
        if let old = url, let h = histories.removeValue(forKey: old.standardizedFileURL) { histories[dst.standardizedFileURL] = h }
        updateQuietly { $0.name = name }
        url = dst
    }

    /// Die Variante wird gelöscht: nichts mehr speichern, schließen, Verlauf vergessen.
    public func discard() {
        let u = url
        saveTask?.cancel()
        projectDirty = false; masksDirty = false; lightDirty = false
        close()
        if let u { histories[u.standardizedFileURL] = nil }
    }

    // MARK: Speichern (automatisch)

    func scheduleSave() {
        guard url != nil else { return }
        saveTask?.cancel()
        let delay = autosaveDelay
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Schreibt, was sich geändert hat, in das Paket der Variante. Liefert false bei einem Fehler.
    @discardableResult
    public func saveNow() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard let p = project, let u = url, isDirty else { return true }
        do {
            if projectDirty { try p.save(to: u) }
            if masksDirty { try engine.saveMasks(p, to: u) }
            if lightDirty { try light.save(p.allAdjustments, to: u) }
            projectDirty = false
            masksDirty = false
            lightDirty = false
            return true
        } catch {
            report(tr("Speichern fehlgeschlagen: \(error.localizedDescription)"))
            return false
        }
    }

    // MARK: Verlauf (Rückgängig)

    public enum UndoItem {
        case project(Project)
        case mask(layer: UUID, texture: MTLTexture?)
        /// Mehrere Masken auf einmal (Momentpinsel blendet darüberliegende Ebenen mit aus).
        case masks([(UUID, MTLTexture?)])
        /// Projekt samt Masken (z. B. vor „Ebenen neu aufbauen“, damit ⌘Z beides gemeinsam wiederherstellt).
        case projectAndMasks(Project, [(UUID, MTLTexture?)])
        case light(id: UUID, snapshot: LightEngine.Snapshot)
        /// Projekt samt gemalter Maske einer Ebene (erster Strich, Füllen, Objekt auswählen).
        case projectAndLight(Project, id: UUID, snapshot: LightEngine.Snapshot)
    }

    private var undoStack: [UndoItem] = []
    private var redoStack: [UndoItem] = []
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Vor einer Änderung aufrufen (Regler anfassen, Knopf drücken): merkt den jetzigen Stand.
    public func checkpoint() {
        willCheckpoint()
        guard let p = project else { return }
        if case .project(let last) = undoStack.last, last == p { return }
        push(.project(p))
    }

    /// Vor einem Pinselstrich in Kombinieren: merkt die Maske der Ebene.
    public func checkpointMask(_ layer: UUID) {
        push(.mask(layer: layer, texture: engine.snapshotMask(layer)))
    }

    /// Vor einem Strich des Momentpinsels: merkt die Masken aller betroffenen Ebenen.
    public func checkpointMasks(_ layers: [UUID]) {
        push(.masks(layers.map { ($0, engine.snapshotMask($0)) }))
    }

    /// Vor einem kompletten Neu-Aufbau: merkt Projekt und alle gemalten Masken als einen Rückgängig-Schritt.
    public func checkpointRebuild(_ layers: [UUID]) {
        willCheckpoint()
        guard let p = project else { return }
        push(.projectAndMasks(p, layers.map { ($0, engine.snapshotMask($0)) }))
    }

    /// Vor einem Pinselstrich in Ebenen & Masken: merkt Maske und Malebene der Ebene.
    public func checkpointLight(_ id: UUID) {
        push(.light(id: id, snapshot: light.snapshot(id)))
    }

    /// Wie `checkpointLight`, wenn sich dabei auch die Ebene selbst ändert: ein Schritt für beides.
    public func checkpointProjectAndLight(_ id: UUID) {
        willCheckpoint()
        guard let p = project else { return }
        push(.projectAndLight(p, id: id, snapshot: light.snapshot(id)))
    }

    private func push(_ item: UndoItem) {
        undoStack.append(item)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack = []
    }

    /// Stellt einen Stand her und liefert den Gegen-Eintrag.
    private func apply(_ item: UndoItem) -> UndoItem? {
        switch item {
        case .project(let p):
            guard let cur = project else { return nil }
            project = p
            return .project(cur)
        case .mask(let id, let tex):
            let cur = engine.snapshotMask(id)
            engine.setMask(id, tex)
            maskRevision += 1
            return .mask(layer: id, texture: cur)
        case .masks(let list):
            let cur = list.map { ($0.0, engine.snapshotMask($0.0)) }
            for (id, tex) in list { engine.setMask(id, tex) }
            maskRevision += 1
            return .masks(cur)
        case .projectAndMasks(let p, let list):
            guard let curP = project else { return nil }
            let curM = list.map { ($0.0, engine.snapshotMask($0.0)) }
            project = p
            for (id, tex) in list { engine.setMask(id, tex) }
            maskRevision += 1
            return .projectAndMasks(curP, curM)
        case .light(let id, let snap):
            let cur = light.snapshot(id)
            light.restore(id, snap)
            lightRevision += 1
            return .light(id: id, snapshot: cur)
        case .projectAndLight(let p, let id, let snap):
            guard let curP = project else { return nil }
            let cur = light.snapshot(id)
            project = p
            light.restore(id, snap)
            lightRevision += 1
            return .projectAndLight(curP, id: id, snapshot: cur)
        }
    }

    public func undo() {
        guard let item = undoStack.popLast(), let inverse = apply(item) else { return }
        redoStack.append(inverse)
    }

    public func redo() {
        guard let item = redoStack.popLast(), let inverse = apply(item) else { return }
        undoStack.append(inverse)
    }

    private func resetHistory() { undoStack = []; redoStack = [] }

    /// Verlauf der zuletzt bearbeiteten Varianten, damit ⌘Z nach einem Wechsel weiter geht.
    @ObservationIgnored private var histories: [URL: (undo: [UndoItem], redo: [UndoItem])] = [:]
    @ObservationIgnored private var historyOrder: [URL] = []

    private func stashHistory() {
        guard let u = url?.standardizedFileURL else { return }
        histories[u] = (undoStack, redoStack)
        historyOrder.removeAll { $0 == u }
        historyOrder.append(u)
        // Masken im Verlauf brauchen Speicher: nur die letzten vier Varianten behalten.
        while historyOrder.count > 4 { histories[historyOrder.removeFirst()] = nil }
    }

    private func restoreHistory(_ u: URL) {
        let h = histories[u.standardizedFileURL]
        undoStack = h?.undo ?? []
        redoStack = h?.redo ?? []
    }
}
