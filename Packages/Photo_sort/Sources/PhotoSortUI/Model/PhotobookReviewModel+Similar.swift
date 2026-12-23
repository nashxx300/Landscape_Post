import Foundation
import PhotoSortCore

/// Ein Foto im Vergleich ähnlicher Fotos, mit dem, was nach „Weiter“ damit passiert.
struct ReviewTile: Equatable, Identifiable {
    enum Outcome: Equatable {
        case book          // kommt ins Buch oder bleibt dort
        case rest          // kommt in den Rest
        case stays(CurationTier)
    }
    let url: URL
    let tier: CurationTier
    let outcome: Outcome
    var id: URL { url }
    var picked: Bool { outcome == .book }
}

/// Vergleich „Welche kommen ins Buch?“ für Fotos desselben Motivs.
struct ReviewComparison: Equatable {
    let tiles: [ReviewTile]
    /// Ähnliche Fotos des Projekts, die gerade nicht gezeigt werden.
    let hiddenCount: Int
    var pickedCount: Int { tiles.filter(\.picked).count }
}

// Ähnliche Fotos nebeneinander. Die Motiv-Bündel kommen aus derselben Bildanalyse wie beim Assistenten.
extension PhotobookReviewModel {
    static let maxOpenTiles = 6
    static let maxBookTiles = 3
    static let maxTiles = 12

    // MARK: Bündel laden

    /// Im Hintergrund; der Durchgang läuft sofort los und zeigt Vergleiche, sobald die Bündel da sind.
    func loadSimilar() {
        similarTask?.cancel()
        let photobook = browser.photobook!
        let group = self.group
        similarTask = Task { [weak self] in
            // Läuft für dieses Projekt gerade die Analyse des Assistenten, deren Ergebnis verwenden.
            if photobook.selectedGroup == group {
                await photobook.waitForWork()
                guard !Task.isCancelled else { return }
                if photobook.selectedGroup == group, let found = photobook.result?.clustersByURL, !found.isEmpty {
                    self?.setSimilar(found)
                    return
                }
            }
            await self?.analyzeSimilar()
        }
    }

    private func analyzeSimilar() async {
        let store = browser.collectionStore
        let urls = store.collections(inGroup: group).flatMap(\.urls)
        var options = store.settings(forGroup: group)?.options ?? CurationOptions()
        options.clusterSimilarMotifs = true
        options.limitToDateRange = false
        let activity = browser.activity
        let id = activity.begin(title: L("Ähnliche Fotos suchen"), progress: 0) { [weak self] in self?.similarTask?.cancel() }
        defer { activity.finish(id) }
        let opts = options
        let work = Task.detached(priority: .utility) { () -> [URL: [URL]] in
            var seen = Set<URL>()
            let present = urls.filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0.path) }
            guard !present.isEmpty, !Task.isCancelled else { return [:] }
            let records = await PhotoAnalyzer.analyzeBatch(urls: present) { done, total, _ in
                Task { @MainActor in activity.update(id, progress: Double(done) / Double(max(total, 1))) }
            }
            guard !Task.isCancelled else { return [:] }
            return CurationEngine.curate(records: records, options: opts).clustersByURL
        }
        let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        setSimilar(found)
    }

    func setSimilar(_ clusters: [URL: [URL]]) {
        similar = Dictionary(clusters.map { ($0.key.path, $0.value.map(\.path)) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Vergleich

    private struct Member {
        let path: String
        let tier: CurationTier
        let isOpen: Bool   // steht in diesem Schritt noch zur Entscheidung
        let distance: Int  // Abstand zum aktuellen Foto in der Aufnahme-Reihenfolge
    }

    /// Fotos desselben Motivs, die im Projekt liegen, in Aufnahme-Reihenfolge.
    private func members(of current: URL) -> [Member] {
        guard let paths = similar[current.path], let center = paths.firstIndex(of: current.path) else { return [] }
        let wanted = Set(paths)
        var tiers: [String: CurationTier] = [:]
        for c in browser.collectionStore.collections(inGroup: group) {
            guard let t = c.tier else { continue }
            for p in c.items where wanted.contains(p) && (tiers[p] == nil || t == step) { tiers[p] = t }
        }
        let marks = browser.collectionStore.groupReview?[group] ?? [:]
        return paths.enumerated().compactMap { i, p in
            tiers[p].map { Member(path: p, tier: $0, isOpen: $0 == step && marks[p] != $0, distance: abs(i - center)) }
        }
    }

    /// Zahl ähnlicher Fotos zum aktuellen (ohne es selbst) und wie viele davon schon im Buch sind.
    func similarCount(to current: URL) -> (total: Int, inBook: Int) {
        let others = members(of: current).filter { $0.path != current.path }
        return (others.count, others.filter { $0.tier == .mustHave }.count)
    }

    /// `nil` = das Foto wird einzeln vorgelegt.
    func comparison(for current: URL) -> ReviewComparison? {
        guard step != .rest else { return nil }
        let all = members(of: current)
        guard all.count > 1 else { return nil }
        let open = all.filter(\.isOpen)
        guard showsAllSimilar || (open.count > 1 && !viewedSingly.contains(current.path)) else { return nil }

        func nearest(_ list: [Member], _ n: Int) -> [Member] {
            Array(list.sorted { $0.distance < $1.distance }.prefix(max(n, 0)))
        }
        var shown = nearest(open, Self.maxOpenTiles)
        let others = all.filter { !$0.isOpen }
        shown += nearest(others.filter { $0.tier == .mustHave }, Self.maxBookTiles)
        if showsAllSimilar {
            let have = Set(shown.map(\.path))
            shown += nearest(others.filter { !have.contains($0.path) }, Self.maxTiles - shown.count)
        }
        let visible = Set(shown.map(\.path))
        // Steht nur ein Foto des Buchs zur Wahl, ist es vorgewählt. Bei mehreren soll bewusst gewählt werden.
        let openInBookIsPicked = open.count == 1
        let tiles = all.filter { visible.contains($0.path) }.map { m -> ReviewTile in
            let preset = m.tier == .mustHave && (!m.isOpen || openInBookIsPicked)
            let outcome: ReviewTile.Outcome = preset != toggledPicks.contains(m.path) ? .book
                : (m.isOpen || m.tier == .mustHave) ? .rest : .stays(m.tier)
            return ReviewTile(url: URL(filePath: m.path, directoryHint: .notDirectory), tier: m.tier, outcome: outcome)
        }
        return ReviewComparison(tiles: tiles, hiddenCount: all.count - tiles.count)
    }

    var currentComparison: ReviewComparison? {
        guard !isLoading, !showsSummary, step != .rest, let url = open(step).first else { return nil }
        return comparison(for: url)
    }

    func togglePick(_ url: URL) {
        if toggledPicks.remove(url.path) == nil { toggledPicks.insert(url.path) }
    }

    /// Zeigt auch die ähnlichen Fotos aus den anderen Stufen.
    func showAllSimilar() {
        guard let url = open(step).first, similarCount(to: url).total > 0 else { return }
        showsAllSimilar = true
    }

    /// Dieses Motiv doch Foto für Foto vorlegen (dort gibt es auch „Unsicher“).
    func viewSingly() {
        guard let url = open(step).first else { return }
        viewedSingly.formUnion(similar[url.path] ?? [])
        resetComparison()
    }

    func resetComparison() {
        toggledPicks = []
        showsAllSimilar = false
        enlarged = nil
    }

    /// Übernimmt die Auswahl als einen Undo-Schritt.
    func finishComparison() {
        guard let c = currentComparison else { return }
        let previous = browser.collectionStore
        var s = previous
        for t in c.tiles {
            switch t.outcome {
            case .book: s.place(t.url, in: .mustHave, settled: true, inGroup: group)
            case .rest: s.place(t.url, in: .rest, settled: true, inGroup: group)
            case .stays: break
            }
        }
        resetComparison()
        browser.requestGridFocus()
        guard s != previous else { return }
        browser.registerCollectionsUndo(previous: previous, name: Self.undoPrefix + L("Ähnliche Fotos"))
        browser.saveCollections(s)
    }
}
