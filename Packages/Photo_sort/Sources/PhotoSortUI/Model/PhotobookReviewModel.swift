import Foundation
import Observation
import PhotoSortCore

/// Eine Entscheidung im geführten Durchgang: Beschriftung und Zielstufe.
struct ReviewChoice: Equatable, Identifiable {
    let title: String
    let detail: String
    let target: CurationTier
    /// `false` = in der Zielstufe noch einmal vorlegen („Unsicher“).
    var settled = true
    var id: String { title }
}

/// Wörter im Durchgang: Fotobuch oder Jahreskalender.
struct ReviewWording: Equatable {
    /// „im Buch“, „ins Buch“ und großgeschrieben am Satzanfang.
    let inside, into, insideTitle, intoTitle: String
    /// „das Buch“
    let thing: String

    static let book = ReviewWording(inside: L("im Buch"), into: L("ins Buch"), insideTitle: L("Im Buch"), intoTitle: L("Ins Buch"), thing: L("das Buch"))
    static let calendar = ReviewWording(inside: L("im Kalender"), into: L("in den Kalender"), insideTitle: L("Im Kalender"),
                                        intoTitle: L("In den Kalender"), thing: L("der Kalender"))
}

/// „Fotobuch durchsehen“: führt durch Must Have → Nice → Additional → Rest und legt ein Foto nach dem anderen vor.
///
/// Was noch offen ist, ergibt sich immer aus den Sammlungen und den gespeicherten Häkchen (`groupReview`), nicht aus
/// einem eigenen Zähler. Deshalb geht es nach einem Neustart an derselben Stelle weiter, und ⌘Z legt das letzte Foto
/// von selbst wieder vor.
@Observable @MainActor
public final class PhotobookReviewModel {
    @ObservationIgnored unowned let browser: BrowserModel
    public let group: String

    public private(set) var step: CurationTier = .mustHave
    /// Schlussseite mit Zusammenfassung und Export.
    public private(set) var showsSummary = false
    public private(set) var isLoading = false
    private var dates: [String: Date] = [:]
    /// Fotos des Schritts „Rest“ beim Betreten. Ins Buch geholte bleiben sichtbar, sonst springt die Übersicht.
    public private(set) var restDays: [(key: String, urls: [URL])] = []
    /// Groß angezeigtes Foto (Schritt „Rest“ und Vergleich).
    public var enlarged: URL?
    /// Fotos desselben Motivs (Pfad → alle Pfade in Aufnahme-Reihenfolge); leer, solange die Suche läuft.
    var similar: [String: [String]] = [:]
    @ObservationIgnored var similarTask: Task<Void, Never>?
    /// Im Vergleich gegenüber der Vorauswahl umgeschaltete Fotos.
    var toggledPicks: Set<String> = []
    var showsAllSimilar = false
    /// Motive, die einzeln statt im Vergleich vorgelegt werden (nur für diesen Durchgang).
    var viewedSingly: Set<String> = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Liest Aufnahmezeiten (Tests setzen eine Attrappe ein).
    @ObservationIgnored var dateReader: @Sendable ([URL]) async -> [String: Date] = PhotobookReviewModel.readDates

    static let undoPrefix = L("Durchsehen: ")

    init(browser: BrowserModel, group: String) {
        self.browser = browser
        self.group = group
        // Der Kalender kennt die Aufnahmezeit schon; fertige Dateien haben sie nicht immer.
        let calendar = browser.collectionStore.settings(forGroup: group)?.calendar
        isCalendar = calendar != nil
        dates = calendar?.photos.compactMapValues(\.date) ?? [:]
    }

    let isCalendar: Bool
    var wording: ReviewWording { isCalendar ? .calendar : .book }

    /// Belegte Felder des Kalenders (Titel und zwölf Monate).
    var filledSlots: Int { store.settings(forGroup: group)?.calendar?.slots(mustHave: items(.mustHave)).count ?? 0 }

    // MARK: Stand

    private var store: VirtualCollectionStore { browser.collectionStore }

    private func items(_ tier: CurationTier) -> [String] {
        store.collections.first { $0.groupName == group && $0.tier == tier }?.items ?? []
    }

    func count(_ tier: CurationTier) -> Int { items(tier).count }

    /// Noch nicht entschiedene Fotos einer Stufe, nach Aufnahmezeit.
    func open(_ tier: CurationTier) -> [URL] {
        let review = store.groupReview?[group] ?? [:]
        return items(tier).filter { review[$0] != tier }
            .sorted { a, b in
                let da = dates[a] ?? .distantPast, db = dates[b] ?? .distantPast
                return da != db ? da < db : a.localizedStandardCompare(b) == .orderedAscending
            }
            .map { URL(filePath: $0, directoryHint: .notDirectory) }
    }

    func openCount(_ tier: CurationTier) -> Int {
        let review = store.groupReview?[group] ?? [:]
        return items(tier).reduce(0) { $0 + (review[$1] != tier ? 1 : 0) }
    }

    var bookCount: Int { count(.mustHave) }
    var target: Int { store.mustHaveTarget(forGroup: group) }

    /// Ein Satz zum Stand, ohne Fachwörter.
    var targetText: String {
        let diff = bookCount - target
        if diff == 0 { return L("Genau dein Ziel") }
        return diff > 0 ? L("\(diff) mehr als geplant") : L("Noch Platz für \(-diff)")
    }

    func isInBook(_ url: URL) -> Bool { items(.mustHave).contains(url.path) }
    /// Für die Übersicht: einmal je Aufbau statt je Zelle suchen.
    var bookPaths: Set<String> { Set(items(.mustHave)) }

    func date(of url: URL) -> Date? { dates[url.path] }

    static func choices(for tier: CurationTier, wording: ReviewWording = .book) -> [ReviewChoice] {
        switch tier {
        case .mustHave:
            [ReviewChoice(title: L("Bleibt \(wording.inside)"), detail: CurationTier.mustHave.title, target: .mustHave),
             ReviewChoice(title: L("Unsicher"), detail: L("später bei „\(CurationTier.nice.title)“"), target: .nice, settled: false),
             ReviewChoice(title: L("Raus"), detail: L("nach Rest"), target: .rest)]
        case .nice, .additional:
            [ReviewChoice(title: wording.intoTitle, detail: CurationTier.mustHave.title, target: .mustHave),
             ReviewChoice(title: L("Bleibt hier"), detail: tier.title, target: tier),
             ReviewChoice(title: L("Raus"), detail: L("nach Rest"), target: .rest)]
        case .rest:
            []
        }
    }

    // MARK: Ablauf

    /// Beginnt bei der ersten Stufe mit offenen Fotos.
    func begin() {
        let first = [CurationTier.mustHave, .nice, .additional].first { openCount($0) > 0 } ?? .rest
        go(to: first)
    }

    func go(to tier: CurationTier) {
        step = tier
        showsSummary = false
        resetComparison()
        browser.requestGridFocus()
        loadTask?.cancel()
        let paths = items(tier)
        if tier == .rest { restDays = [] }
        let missing = paths.filter { dates[$0] == nil }
        isLoading = !missing.isEmpty
        let reader = dateReader
        loadTask = Task { [weak self] in
            if !missing.isEmpty {
                let found = await reader(missing.map { URL(filePath: $0, directoryHint: .notDirectory) })
                guard let self, !Task.isCancelled else { return }
                self.dates.merge(found) { _, new in new }
            }
            guard let self, !Task.isCancelled else { return }
            if tier == .rest { self.restDays = self.groupByDay(paths) }
            self.isLoading = false
        }
    }

    func waitForLoad() async { await loadTask?.value }

    func next() {
        if let n = step.demoted { go(to: n) } else { showsSummary = true; enlarged = nil }
    }

    /// Zweiter Durchgang, z. B. wenn das Buch noch zu voll ist.
    func restartStep() {
        let previous = store
        var s = store
        s.clearReview(tier: step, inGroup: group)
        browser.registerCollectionsUndo(previous: previous, name: Self.undoPrefix + L("Noch einmal ansehen"))
        browser.saveCollections(s)
        go(to: step)
    }

    func stop() {
        loadTask?.cancel()
        similarTask?.cancel()
    }

    // MARK: Entscheiden

    func decide(_ choice: ReviewChoice) {
        // Stand der Cursor noch im Ziel-Feld, gehören die Zifferntasten ab jetzt wieder den Knöpfen.
        browser.requestGridFocus()
        guard !isLoading, !showsSummary, let url = open(step).first else { return }
        resetComparison()
        move(url, to: choice.target, settled: choice.settled, name: choice.title)
    }

    /// Schritt „Rest“: Foto ins Buch holen oder wieder herausnehmen.
    func toggleBook(_ url: URL) {
        if isInBook(url) {
            move(url, to: .rest, settled: true, name: L("Wieder heraus"))
        } else {
            move(url, to: .mustHave, settled: true, name: wording.intoTitle)
        }
    }

    private func move(_ url: URL, to tier: CurationTier, settled: Bool, name: String) {
        let previous = store
        var s = store
        s.place(url, in: tier, settled: settled, inGroup: group)
        guard s != previous else { return }
        browser.registerCollectionsUndo(previous: previous, name: Self.undoPrefix + name)
        browser.saveCollections(s)
    }

    /// „Zurück“ nimmt nur Entscheidungen dieses Durchgangs zurück, nie etwas, das davor passiert ist.
    var canGoBack: Bool { browser.canUndo && browser.undoMenuTitle.contains(": " + Self.undoPrefix) }

    func back() {
        guard canGoBack else { return }
        let before = Dictionary(uniqueKeysWithValues: CurationTier.allCases.map { ($0, openCount($0)) })
        browser.undo()
        showsSummary = false
        resetComparison()
        // Gehörte die Entscheidung zu einem früheren Schritt, dorthin zurückgehen: Dort ist jetzt ein Foto mehr offen.
        let reopened = CurationTier.allCases.filter { openCount($0) > before[$0, default: 0] }
        if let origin = reopened.first, !reopened.contains(step) {
            go(to: origin)
        }
    }

    func setTarget(_ n: Int) { browser.setMustHaveTarget(n, forGroup: group) }

    /// Großes Bild: ein Foto vor oder zurück.
    func stepEnlarged(_ delta: Int) {
        let all = step == .rest ? restDays.flatMap(\.urls) : currentComparison?.tiles.map(\.url) ?? []
        guard let cur = enlarged, let i = all.firstIndex(of: cur) else { return }
        enlarged = all[min(max(i + delta, 0), all.count - 1)]
    }

    // MARK: Tastatur

    /// Im Vergleich: Ziffern wählen Fotos, ⏎ = weiter. V zeigt (weitere) ähnliche Fotos.
    /// Sonst 1 · 2 · 3 = die Knöpfe von links nach rechts, ← oder ⌫ = zurück, Esc = schließen bzw. beenden.
    func handleKey(_ key: String) {
        switch key {
        case KeyToken.escape:
            if enlarged != nil { enlarged = nil }
            else if showsAllSimilar { resetComparison() }
            else { browser.endReview() }
        case KeyToken.left where enlarged != nil: stepEnlarged(-1)
        case KeyToken.right where enlarged != nil: stepEnlarged(1)
        case "1" where enlarged != nil: if let e = enlarged { step == .rest ? toggleBook(e) : togglePick(e) }
        case _ where enlarged != nil: break
        case KeyToken.return: finishComparison()
        case "v": showAllSimilar()
        case KeyToken.left, KeyToken.delete: back()
        case "1", "2", "3", "4", "5", "6", "7", "8", "9":
            if let c = currentComparison {
                if let i = Int(key), c.tiles.indices.contains(i - 1) { togglePick(c.tiles[i - 1].url) }
                return
            }
            let choices = Self.choices(for: step, wording: wording)
            if let i = Int(key), choices.indices.contains(i - 1) { decide(choices[i - 1]) }
        default: break
        }
    }

    // MARK: Aufnahmezeiten

    private func groupByDay(_ paths: [String]) -> [(key: String, urls: [URL])] {
        let sorted = paths.sorted { a, b in
            let da = dates[a] ?? .distantFuture, db = dates[b] ?? .distantFuture
            return da != db ? da < db : a.localizedStandardCompare(b) == .orderedAscending
        }
        var out: [(key: String, urls: [URL])] = []
        for p in sorted {
            let key = CurationEngine.dayKey(for: dates[p])
            let url = URL(filePath: p, directoryHint: .notDirectory)
            if out.last?.key == key { out[out.count - 1].urls.append(url) } else { out.append((key, [url])) }
        }
        return out
    }

    /// Aus dem Zwischenspeicher, sonst aus den Dateien (im Hintergrund).
    nonisolated static func readDates(_ urls: [URL]) async -> [String: Date] {
        await Task.detached(priority: .userInitiated) {
            var out: [String: Date] = [:]
            var unknown: [URL] = []
            for u in urls {
                if let hit = PhotoMetadataCache.shared.lookup(path: u.path) { out[u.path] = hit.info.date } else { unknown.append(u) }
            }
            if !unknown.isEmpty {
                let infos = Library.scan(unknown, workers: 8)
                PhotoMetadataCache.shared.store(infos)
                for i in infos { out[i.url.path] = i.date }
            }
            return out
        }.value
    }
}

extension BrowserModel {
    /// Startet den geführten Durchgang für ein Projekt; Seitenleiste und Inspektor treten zurück.
    public func startReview(_ group: String) {
        guard collectionStore.groupNames.contains(group) else { return }
        guard !(photobook.selectedGroup == group && photobook.pendingTiers != nil) else {
            announce(photobook.isCalendar
                ? L("Im Kalender liegt ein neuer Vorschlag. Bitte zuerst übernehmen oder verwerfen.")
                : L("Im Fotobuch liegt ein neuer Vorschlag. Bitte zuerst übernehmen oder verwerfen."))
            return
        }
        if projectLoupe != nil { closeProjectLoupe() }
        if review == nil { panelsBeforeReview = (showSidebar, showInspector) }
        review?.stop()
        let r = PhotobookReviewModel(browser: self, group: group)
        review = r
        showSidebar = false
        showInspector = false
        r.begin()
        r.loadSimilar()
    }

    /// Beendet den Durchgang. Alles Entschiedene ist schon gespeichert.
    public func endReview() {
        guard let r = review else { return }
        r.stop()
        review = nil
        (showSidebar, showInspector) = panelsBeforeReview
        // Die geöffnete Sammlung kann sich geändert haben.
        if case .collection = activeSource, let src = activeSource { loadSource(src) }
        // Nicht im Fotobuch: Dort spränge der Cursor ins Feld für den Projektnamen. Ein Klick auf ein Foto genügt.
        guard workspace != .photobook else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            self?.requestGridFocus()
        }
    }

    /// Ändert nur das Ziel. Verschiebt keine Fotos und verwirft keine Entscheidungen.
    public func setMustHaveTarget(_ n: Int, forGroup group: String) {
        let value = min(max(n, 1), 9999)
        guard collectionStore.groupNames.contains(group), collectionStore.mustHaveTarget(forGroup: group) != value else { return }
        var s = collectionStore
        s.setMustHaveTarget(value, forGroup: group)
        saveCollections(s)
        photobook.adoptMustHaveTarget(value, forGroup: group)
    }
}
