import Foundation
import Observation
import PhotoSortCore

/// Fachlogik des Imports (Quelle, Auswahl, Plan, Lauf, Abbruch). Gehört zum Arbeitsbereich Import
/// (`browser.importer`) und zum Dialog für Host-Apps (`PhotoSortImportSheet`).
///
/// Alle Dateizugriffe (Karten suchen, Quelle scannen, Import-Protokoll lesen, Plan berechnen, Kopieren)
/// laufen im Hintergrund; das Modell selbst hält nur Zustand und lebt auf dem Main-Thread.
/// Mit `activity`/`toasts` läuft der Import sichtbar im Hintergrund weiter (Statusleiste, Toast am Ende),
/// auch wenn der Arbeitsbereich gewechselt wird.
@Observable @MainActor
public final class ImportModel {

    /// Was der Aufrufer über die aktuelle Ansicht weiß (Ordner, Auswahl, Sitzung).
    public struct Context: @unchecked Sendable {
        public var initialSource: URL?
        public var preloadedPhotos: [PhotoInfo]?
        public var initialSelection: Set<URL>
        public var preferOnlySelection: Bool
        public var activeSession: Session?
        public var initialCardRatings: CardRatings?
        /// `true`: eine erkannte Karte hat Vorrang vor `initialSource` (dann entfallen Vorladung, Auswahl, Bewertungen).
        public var preferCard: Bool

        public init(initialSource: URL? = nil, preloadedPhotos: [PhotoInfo]? = nil,
                    initialSelection: Set<URL> = [], preferOnlySelection: Bool = false,
                    activeSession: Session? = nil, initialCardRatings: CardRatings? = nil,
                    preferCard: Bool = false) {
            self.initialSource = initialSource
            self.preloadedPhotos = preloadedPhotos
            self.initialSelection = initialSelection
            self.preferOnlySelection = preferOnlySelection
            self.activeSession = activeSession
            self.initialCardRatings = initialCardRatings
            self.preferCard = preferCard
        }
    }

    /// Ergebnis des Einlesens einer Quelle (im Hintergrund berechnet).
    struct SourceScan: @unchecked Sendable {
        var infos: [PhotoInfo]
        var targets: [URL: URL]
        var ratings: CardRatings?
        var readOnly: Bool
    }

    public typealias Scanner = @Sendable (URL) -> [PhotoInfo]
    public typealias CardFinder = @Sendable () -> [URL]
    /// Kopiert den Plan: `progress(erledigt, gesamt)`, `shouldStop` wird vor jeder Datei gefragt.
    /// `warning`: Aufnahme kopiert, aber Sterne/Metadaten nicht geschrieben.
    public typealias Runner = @Sendable (SessionImport, @escaping @Sendable (Int, Int) -> Void, @escaping @Sendable () -> Bool,
                                         _ warning: @escaping @Sendable (String) -> Void) throws -> [URL]

    // MARK: Zustand (beobachtet)

    public var settings: IngestSettings
    public var meta: MetadataTemplate
    public var source: URL?
    public var newSession = true
    public var folder = ""
    public private(set) var plan: SessionImport?
    public private(set) var planning = false
    public private(set) var running = false
    public private(set) var cancelRequested = false
    public private(set) var progress = (0, 0)
    public var error = ""
    public private(set) var onlySelection = false
    public private(set) var cachedInfos: [PhotoInfo]?
    public var selectedURLs: Set<URL> = []
    public private(set) var alreadyImportedURLs: Set<URL> = []
    public private(set) var importedTargets: [URL: URL] = [:]
    public private(set) var availableCards: [URL] = []
    /// `true`, sobald die Kartensuche mindestens einmal durchgelaufen ist.
    public private(set) var cardsLoaded = false
    public private(set) var cardRatings: CardRatings?
    /// Quelle liegt auf einem schreibgeschützten Volume (Originale lassen sich nicht löschen).
    public private(set) var sourceReadOnly = false

    // MARK: Anbindung

    @ObservationIgnored public var context: Context
    @ObservationIgnored public weak var activity: ActivityCenter?
    @ObservationIgnored public weak var toasts: ToastCenter?
    @ObservationIgnored public var onStarsChanged: ((Set<Int>) -> Void)?
    /// Nach einem Lauf, der etwas kopiert hat (auch bei Abbruch).
    @ObservationIgnored public var onFinished: ((PhotoSortImportResult) -> Void)?

    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private let scanner: Scanner
    @ObservationIgnored private let cardFinder: CardFinder
    @ObservationIgnored private let runner: Runner
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var cachedSource: URL?
    @ObservationIgnored private var hasInitializedSelection = false
    @ObservationIgnored private var activityID: UUID?
    /// Für Tests: wartet auf Planung bzw. Lauf.
    @ObservationIgnored public private(set) var planTask: Task<Void, Never>?
    @ObservationIgnored public private(set) var runTask: Task<Void, Never>?

    public init(context: Context = Context(),
                settings: IngestSettings? = nil, meta: MetadataTemplate? = nil,
                persist: Bool = true,
                scanner: @escaping Scanner = { SessionImport.scanSource($0) },
                cardFinder: @escaping CardFinder = { ImportModel.detectCards() },
                runner: @escaping Runner = { plan, progress, stop, warning in
                    try plan.run(progress: progress, shouldStop: stop, warning: warning)
                }) {
        self.context = context
        self.settings = settings ?? IngestSettings.load()
        self.meta = meta ?? MetadataTemplate.load()
        self.persist = persist
        self.scanner = scanner
        self.cardFinder = cardFinder
        self.runner = runner
    }

    // MARK: Karten

    /// Eingehängte Volumes mit DCIM-Ordner. Greift auf das Dateisystem zu – nie auf dem Main-Thread aufrufen.
    public nonisolated static func detectCards() -> [URL] {
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return vols.map { $0.appendingPathComponent("DCIM") }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Karten im Hintergrund suchen.
    public nonisolated static func detectCardsAsync() async -> [URL] {
        await Task.detached(priority: .userInitiated) { detectCards() }.value
    }

    public func refreshCards() async {
        let finder = cardFinder
        let cards = await Task.detached(priority: .userInitiated) { finder() }.value
        availableCards = cards
        cardsLoaded = true
    }

    /// „Karten neu suchen“: übernimmt eine gefundene Karte, wenn noch keine Quelle gewählt ist; sonst Hinweis.
    public func searchCards() async {
        await refreshCards()
        guard source == nil else { return }
        if let card = availableCards.first { selectSource(card) } else { toasts?.show(L("Keine Speicherkarte gefunden")) }
    }

    // MARK: Start

    /// Übernimmt Vorgaben der Sitzung, sucht Karten (im Hintergrund), wählt die Quelle und plant.
    public func begin() async {
        applySessionDefaults()
        newSession = true
        await refreshCards()
        if source == nil { chooseInitialSource() }
        onlySelection = context.initialSelection.count > 1 && context.preferOnlySelection
        replan()
    }

    /// Neuer Kontext (z. B. beim Öffnen des Arbeitsbereichs); verwirft Quelle und Auswahl.
    public func reset(context: Context) {
        self.context = context
        source = nil
        clearSourceState()
        planTask?.cancel()
        plan = nil
    }

    private func applySessionDefaults() {
        guard let s = context.activeSession else { return }
        folder = s.manifest.naming.importFolder
        for (f, v) in s.manifest.metadata where meta[f].isEmpty { meta[f] = v; meta.enabled.insert(f) }
    }

    private func chooseInitialSource() {
        if context.preferCard, let card = availableCards.first {
            source = card
            context.initialSource = card
            context.preloadedPhotos = nil
            context.initialSelection = []
            context.initialCardRatings = nil
            context.preferOnlySelection = false
        } else {
            source = context.initialSource ?? availableCards.first
        }
    }

    public var hasSession: Bool { context.activeSession != nil }
    public var cardSelection: Int { context.initialSelection.count }

    // MARK: Quelle & Auswahl

    public func selectSource(_ url: URL) {
        source = url
        clearSourceState()
        replan()
    }

    private func clearSourceState() {
        cachedSource = nil
        cachedInfos = nil
        selectedURLs = []
        alreadyImportedURLs = []
        importedTargets = [:]
        hasInitializedSelection = false
        cardRatings = nil
        sourceReadOnly = false
    }

    /// Quelle neu einlesen (z. B. nach einem Import, damit „Importiert“-Markierungen stimmen).
    public func reload() {
        guard source != nil else { return }
        clearSourceState()
        replan()
    }

    public func setOnlySelection(_ only: Bool) {
        onlySelection = only
        if only {
            selectedURLs = context.initialSelection
        } else if let infos = cachedInfos {
            let unimported = infos.map(\.url).filter { !alreadyImportedURLs.contains($0) }
            selectedURLs = Set(unimported.isEmpty ? infos.map(\.url) : unimported)
        }
        replan()
    }

    /// Gibt es Hinweise (Banner) zum aktuellen Zustand?
    public var hasBanners: Bool {
        !error.isEmpty || sourceReadOnly || (!running && filteredCount > 0) || !selectedAlreadyImported.isEmpty
            || (source != nil && newSession && settings.primary == nil)
            || (settings.useSecondary && settings.secondary == nil)
    }

    /// Ausgewählte Aufnahmen, die Sterne- oder Dateityp-Filter weglassen. Unbewertete fallen mit der Vorgabe 2–5 ★ darunter.
    public var filteredCount: Int { plan?.filtered ?? 0 }

    /// Filter aufheben: alles Ausgewählte importieren.
    public func takeAll() {
        settings.stars = IngestSettings.allStars
        settings.fileTypes = .all
    }

    /// Eingeschaltete „Weitere Optionen“, damit zugeklappt nichts Unbemerktes gilt.
    public var optionsSummary: String {
        var parts = [settings.rename ? L("Umbenennen an") : L("Dateinamen bleiben")]
        if settings.applyMetadata, !meta.active.isEmpty { parts.append(L("Metadaten werden geschrieben")) }
        parts.append(settings.useSecondary ? L("Zweite Kopie an") : L("keine zweite Kopie"))
        return parts.joined(separator: " · ")
    }

    public var selectedAlreadyImported: [URL] {
        selectedURLs.filter { alreadyImportedURLs.contains($0) }
    }

    public func deselectAlreadyImported() {
        selectedURLs.subtract(selectedAlreadyImported)
    }

    /// Zielwert beim Zurücksetzen des Bildzählers `{seqn}` (Standard „0001“, Präfix und Stellenzahl bleiben erhalten).
    public var resetSeqnValue: String {
        let p = IngestSequence.parse(settings.seqn)
        return p.prefix + String(format: "%0\(max(p.width, 4))d", 1)
    }

    public func resetSeqn() {
        settings.seqn = resetSeqnValue
    }

    // MARK: Abgeleitete Werte

    public var nameTemplates: String {
        (settings.rename ? settings.fileName : "") + " " + (newSession ? settings.sessionName : "")
    }

    public var usedFields: Set<MetaField> { MetaField.used(in: nameTemplates) }

    public var emptyFields: [String] {
        var v = NameTemplate.Values()
        v.metadata = meta.active
        v.original = "x"; v.seqn = "1"; v.iseq = "1"
        // Felder mit ihrem Namen nennen, z. B. „Anlass“ statt {event}.
        return NameTemplate.emptyTokens(nameTemplates, v).map { token in
            let key = token.trimmingCharacters(in: ["{", "}"]).lowercased()
            return MetaField.allCases.first { $0.tokens.contains(key) }?.title ?? token
        }
    }

    /// Grund, warum „Importieren“ gesperrt ist; `nil` = Import möglich.
    public var importBlockReason: String? {
        if running { return Tip.Import.running }
        if source == nil { return Tip.Import.needSource }
        if planning { return Tip.Import.planning }
        guard let plan else { return Tip.Import.needSource }
        if plan.toCopy == 0 || selectedURLs.isEmpty { return Tip.Import.nothingSelected }
        if newSession && settings.primary == nil { return Tip.Import.needPrimary }
        if settings.useSecondary && settings.secondary == nil { return Tip.Import.needSecondary }
        return nil
    }

    public var importButtonTitle: String {
        if running { return L("Importieren …") }
        let count = plan?.toCopy ?? 0
        return count == 1 ? L("1 Aufnahme importieren") : L("\(count) Aufnahmen importieren")
    }

    /// Kurzfassung für die Fußzeile: „214 neu · 3,8 GB“.
    public var summaryLine: String? {
        guard let plan else { return nil }
        let gb = Double(plan.bytes) / 1_000_000_000
        let size = gb >= 0.1 ? String(format: "%.1f GB", gb).localDecimal
                             : String(format: "%.0f MB", Double(plan.bytes) / 1_000_000)
        return L("\(plan.toCopy) neu · \(size)")
    }

    public func options() -> SessionImport.Options {
        var o = SessionImport.Options()
        o.only = selectedURLs
        o.stars = settings.stars
        o.ratingLookup = cardRatings?.lookup
        o.fileTypes = settings.fileTypes
        o.name = settings.rename ? settings.fileName : "{original}"
        o.seqn = settings.seqn
        o.iseq = settings.iseq
        o.sessionPerDay = settings.sessionPerDay
        o.metadata = settings.applyMetadata ? meta.active : [:]
        o.nameMetadata = meta.active
        o.addKeywords = meta.addKeywords
        o.transliterate = settings.transliterate
        o.skipExisting = settings.onlyNew
        o.importLog = ImportLog()
        o.folder = newSession ? "" : folder
        o.backup = settings.useSecondary ? settings.secondary.map { URL(fileURLWithPath: $0) } : nil
        return o
    }

    // MARK: Planen

    /// Eingaben, bei deren Änderung neu geplant wird (für `onChange`).
    public struct PlanInputs: Equatable {
        var settings: IngestSettings
        var meta: MetadataTemplate
        var newSession: Bool
        var folder: String
        var selected: Set<URL>
    }

    public var planInputs: PlanInputs {
        PlanInputs(settings: settings, meta: meta, newSession: newSession, folder: folder, selected: selectedURLs)
    }

    public func starsChanged(old: Set<Int>, new: Set<Int>) {
        guard old != new else { return }
        onStarsChanged?(new)
    }

    /// Liest die Quelle (falls nötig) und berechnet den Plan – beides im Hintergrund.
    public func replan() {
        planTask?.cancel()
        guard let src = source else { plan = nil; planning = false; return }
        generation += 1
        let gen = generation
        planning = true
        let std = src.standardizedFileURL
        let cached: [PhotoInfo]? = cachedSource?.standardizedFileURL == std ? cachedInfos : nil
        let scanner = self.scanner
        let preloaded: [PhotoInfo]? = {
            if context.initialSource?.standardizedFileURL == std, let pre = context.preloadedPhotos, !pre.isEmpty { return pre }
            return nil
        }()
        let givenRatings: CardRatings? = context.initialSource?.standardizedFileURL == std ? context.initialCardRatings : nil

        planTask = Task { [weak self] in
            var infos = cached
            if infos == nil {
                let scan = await Task.detached(priority: .userInitiated) { () -> SourceScan in
                    let infos = preloaded ?? scanner(src)
                    let log = ImportLog()
                    var targets: [URL: URL] = [:]
                    for info in infos { if let t = log.target(info) { targets[info.url] = t } }
                    let ratings = givenRatings ?? CardRatings.forSource(src)
                    let readOnly = (try? src.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
                    return SourceScan(infos: infos, targets: targets, ratings: ratings, readOnly: readOnly)
                }.value
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                self.adopt(scan, for: src)
                infos = scan.infos
            }
            guard let self, gen == self.generation, let infos else { return }
            let fresh = self.newSession || !self.hasSession
            let parent = self.settings.primary.map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            let name = self.settings.sessionName
            let session = self.context.activeSession
            let o = self.options()
            let p = await Task.detached(priority: .userInitiated) { () -> SessionImport? in
                fresh
                    ? SessionImport.plan(rawInfos: infos, newSessionIn: parent, sessionName: name, options: o)
                    : session.map { SessionImport.plan(rawInfos: infos, session: $0, options: o) }
            }.value
            guard gen == self.generation, !Task.isCancelled else { return }
            self.plan = p
            self.mergePlanSkippedIntoImported(p)
            self.planning = false
        }
    }

    private func adopt(_ scan: SourceScan, for src: URL) {
        cachedSource = src
        cachedInfos = scan.infos
        cardRatings = scan.ratings
        sourceReadOnly = scan.readOnly
        importedTargets = scan.targets
        alreadyImportedURLs = Set(scan.targets.keys)
        if !hasInitializedSelection {
            if onlySelection && cardSelection > 1 {
                selectedURLs = context.initialSelection
            } else {
                let unimported = scan.infos.map(\.url).filter { scan.targets[$0] == nil }
                selectedURLs = Set(unimported.isEmpty ? scan.infos.map(\.url) : unimported)
            }
            hasInitializedSelection = true
        }
    }

    private func mergePlanSkippedIntoImported(_ plan: SessionImport?) {
        guard let plan else { return }
        var changed = false
        var targets = importedTargets
        var imported = alreadyImportedURLs
        for item in plan.items where item.skip || item.alreadyImported {
            if imported.insert(item.source).inserted { changed = true }
            if targets[item.source] == nil {
                targets[item.source] = item.target
                changed = true
            }
        }
        if changed {
            importedTargets = targets
            alreadyImportedURLs = imported
        }
    }

    // MARK: Lauf

    /// Startet den Import im Hintergrund. Gesperrt, solange `importBlockReason` einen Grund nennt.
    public func start() {
        guard importBlockReason == nil, let plan else { return }
        running = true
        cancelRequested = false
        error = ""
        progress = (0, plan.toCopy)
        let o = options()
        let folder = folder
        let runner = self.runner
        activityID = activity?.begin(title: L("Import · 0 von \(plan.toCopy)"), progress: 0) { [weak self] in
            self?.cancel()
        }
        let flag = ImportStopFlag()
        let warnings = ImportWarnings()
        stopFlag = flag
        runTask = Task { [weak self] in
            let (outcome, created) = await Task.detached(priority: .userInitiated) { () -> (Result<[URL], Error>, [URL]) in
                // Nur Sitzungsordner, die dieser Import selbst anlegt, dürfen beim Abbruch wieder weg.
                let fresh = Self.sessionRoots(plan).filter { !FileManager.default.fileExists(atPath: $0.path) }
                do {
                    return (.success(try runner(plan, { n, total in
                        Task { @MainActor in self?.report(n, total) }
                    }, { flag.isSet }, { warnings.add($0) })), fresh)
                } catch {
                    return (.failure(error), fresh)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success(let done):
                self.finish(plan, o, folder, done, stopped: flag.isSet, created: created, warnings: warnings.all)
            case .failure(let err):
                self.fail("\(err)")
            }
        }
    }

    @ObservationIgnored private var stopFlag: ImportStopFlag?

    private func report(_ n: Int, _ total: Int) {
        // Parallele Kopien melden nicht in Reihenfolge; die Anzeige läuft nur vorwärts.
        guard running, n > progress.0 else { return }
        progress = (n, total)
        if let id = activityID {
            activity?.update(id, title: L("Import · \(n) von \(total)"), progress: total > 0 ? Double(n) / Double(total) : nil)
        }
    }

    /// Bricht den laufenden Import ab; bereits kopierte Dateien bleiben erhalten.
    public func cancel() {
        guard running else { return }
        cancelRequested = true
        stopFlag?.set()
    }

    private func fail(_ message: String) {
        running = false
        error = message
        activity?.finish(activityID); activityID = nil
        toasts?.show(L("Import fehlgeschlagen: \(message)"))
    }

    private func finish(_ plan: SessionImport, _ o: SessionImport.Options, _ folder: String, _ done: [URL], stopped: Bool,
                        created: [URL], warnings: [String]) {
        activity?.finish(activityID); activityID = nil
        let newRoots = plan.newSessionRoots.isEmpty ? [plan.newSessionRoot].compactMap({ $0 }) : plan.newSessionRoots
        if stopped && done.isEmpty {
            Task.detached(priority: .utility) { for root in created { Session.trashIfSkeleton(root) } }
            running = false
            error = L("Import abgebrochen, nichts kopiert.")
            toasts?.show(error)
            return
        }
        if !newRoots.isEmpty { settings.iseq = plan.nextISeq }
        if settings.rename { settings.seqn = plan.nextSeqn }
        meta.noteUsed()
        if persist {
            let s = settings, m = meta
            Task.detached(priority: .utility) { try? s.save(); try? m.save() }
        }
        running = false
        let failed = stopped ? 0 : plan.toCopy - done.count
        // Nicht alles sicher kopiert: Karte stecken lassen, damit sie niemand für gesichert hält und formatiert.
        let complete = !stopped && failed == 0 && warnings.isEmpty
        let result = PhotoSortImportResult(
            plan: plan, options: o, folder: folder, copied: done, stopped: stopped,
            deleteAfterImport: settings.deleteAfterImport && warnings.isEmpty, ejectCard: settings.eject && complete, source: source
        )
        if failed > 0 { error = L("\(failed) von \(plan.toCopy) Aufnahmen wurden nicht kopiert. Karte noch nicht löschen.") }
        else if !warnings.isEmpty {
            error = L("Alle Fotos sind kopiert, aber bei \(warnings.count) fehlen Sterne oder Metadaten: \(warnings.prefix(3).joined(separator: "; "))")
        }
        toasts?.show(stopped
            ? L("Import abgebrochen: \(done.count) von \(plan.toCopy) kopiert")
            : failed > 0 || !warnings.isEmpty ? error
            : (done.count == 1 ? L("1 Aufnahme importiert") : L("\(done.count) Aufnahmen importiert")))
        onFinished?(result)
    }

    /// Ordner der neuen Sitzungen und ihrer Sicherungen (wie in `SessionImport.run`).
    nonisolated private static func sessionRoots(_ plan: SessionImport) -> [URL] {
        let roots = plan.newSessionRoots.isEmpty ? [plan.newSessionRoot].compactMap({ $0 }) : plan.newSessionRoots
        return roots + roots.compactMap { r in plan.newSessionBackup?.appendingPathComponent(r.lastPathComponent) }
    }
}

/// Sammelt Hinweise aus den parallelen Kopien.
final class ImportWarnings: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

/// Von mehreren Threads lesbares Abbruch-Kennzeichen.
final class ImportStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Ergebnis eines abgeschlossenen (oder abgebrochenen) Imports.
public struct PhotoSortImportResult: Sendable {
    public let plan: SessionImport
    public let options: SessionImport.Options
    public let folder: String
    public let copied: [URL]
    public let stopped: Bool
    public let deleteAfterImport: Bool
    public let ejectCard: Bool
    public let source: URL?

    public init(
        plan: SessionImport,
        options: SessionImport.Options,
        folder: String,
        copied: [URL],
        stopped: Bool,
        deleteAfterImport: Bool,
        ejectCard: Bool,
        source: URL?
    ) {
        self.plan = plan
        self.options = options
        self.folder = folder
        self.copied = copied
        self.stopped = stopped
        self.deleteAfterImport = deleteAfterImport
        self.ejectCard = ejectCard
        self.source = source
    }
}
