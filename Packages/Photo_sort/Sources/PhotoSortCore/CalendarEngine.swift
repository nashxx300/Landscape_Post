import Foundation

/// Verteilt bearbeitete Fotos auf Titelbild, Monate und Stufen (docs/Konzept-Jahreskalender.md, Kapitel 4).
public enum CalendarEngine {
    /// Abzug bei zu kleiner Datei oder fehlender Ausgabe: entscheidet nur bei etwa gleicher Güte.
    private static let handicap = 0.03

    private struct Item {
        let path: String
        let date: Date?
        /// 1…12, 0 = ohne Datum.
        let month: Int
        let stars: Int
        let featurePrint: Data?
        let score: Double
        /// Wie `score`, aber für das ganzseitige Titelbild: Dort zählen auch Ausrichtung und volle Druckgröße.
        let titleScore: Double
        /// 5★: kommt immer vor den anderen.
        let isTop: Bool
        /// Ausschuss: nie höher als Rest.
        let toRest: Bool
        var url: URL { URL(filePath: path, directoryHint: .notDirectory) }
    }

    /// - Jeder Monat bekommt zuerst drei Fotos, dann die besten übrigen bis höchstens sechs (`CalendarSlot.photosPerMonth`).
    /// - `mustHaveCount` ist die Obergrenze: Unter 13 entfällt zuerst das Titelbild, dann die Monate mit den schwächsten
    ///   Fotos. Leere Monate werden nicht mit Fotos aus anderen aufgefüllt.
    /// - Der Zeitraum in `options` gilt hier nicht, das Jahr filtert schon die Suche. Sterne kommen vom `FinishedPhoto`.
    /// - Fotos ohne Analyse-Datensatz zählen mit mittleren Werten.
    public static func propose(photos: [FinishedPhoto], records: [PhotoCurationRecord], options: CurationOptions,
                               paper: CalendarPaper, calendar: Calendar = .current) -> CalendarProposal {
        let metrics = Dictionary(records.map { ($0.url.path, $0.metrics) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let items = photos
            .compactMap { item($0, metrics: metrics, options: options, paper: paper, calendar: calendar) }
            .filter { seen.insert($0.path).inserted }
            .sorted(by: chronological)

        var pool = items.filter { !$0.toRest }.sorted(by: better)
        var mustHave: [Item] = []
        var slots: [Int: [String]] = [:]
        func take(_ it: Item, slot: Int) {
            mustHave.append(it)
            pool.removeAll { $0.path == it.path }
            slots[slot, default: []].append(it.path)
        }
        func isFresh(_ it: Item) -> Bool { !mustHave.contains { similar($0, it, options) } }

        // Monate: Reicht die Obergrenze nicht für alle, zählen die mit den besten Fotos.
        let limit = max(0, options.mustHaveCount)
        let byMonth = Dictionary(grouping: pool.filter { $0.month > 0 }, by: \.month)
        let months = byMonth.keys
            .sorted { better(byMonth[$0]![0], byMonth[$1]![0]) }
            .prefix(limit)
            // 5★ zuerst, dann Monate mit wenig Auswahl: Die anderen können einem ähnlichen Motiv eher ausweichen.
            .sorted { a, b in
                let x = byMonth[a]!, y = byMonth[b]!
                if x[0].isTop != y[0].isTop { return x[0].isTop }
                return x.count != y.count ? x.count < y.count : a < b
            }
        for m in months {
            // Gibt es nur Ähnliches, ist das besser als ein leeres Feld.
            take(byMonth[m]!.first(where: isFresh) ?? byMonth[m]![0], slot: m)
        }
        // Titelbild: nur ein Motiv, das nicht schon in einem Monat vorkommt.
        if mustHave.count < limit {
            let title = pool.filter(isFresh).min { a, b in
                if a.isTop != b.isTop { return a.isTop }
                return a.titleScore != b.titleScore ? a.titleScore > b.titleScore : better(a, b)
            }
            if let title { take(title, slot: 0) }
        }
        // Reihum auf die Mindestzahl; Ähnliches nur, wenn der Monat sonst nichts hat.
        for _ in 1..<CalendarSlot.photosPerMonth.lowerBound {
            for m in months where mustHave.count < limit {
                let open = pool.filter { $0.month == m }
                if let next = open.first(where: isFresh) ?? open.first { take(next, slot: m) }
            }
        }
        // Dann die besten übrigen. Was jetzt schon zu ähnlich ist, bleibt es: Ein Durchgang genügt.
        for it in pool where mustHave.count < limit && it.month > 0 {
            if slots[it.month, default: []].count < CalendarSlot.photosPerMonth.upperBound, isFresh(it) { take(it, slot: it.month) }
        }

        let nice = spread(&pool, count: options.niceCount, options: options)
        let additional = spread(&pool, count: options.additionalCount, options: options)
        let used = Set((mustHave + nice + additional).map(\.path))

        // Must Have in der Reihenfolge der Felder, alles andere nach Aufnahmezeit.
        let inOrder = mustHave.sorted(by: chronological)
        slots = slots.mapValues { paths in inOrder.map(\.path).filter(paths.contains) }
        let byPath = Dictionary(uniqueKeysWithValues: mustHave.map { ($0.path, $0.url) })
        return CalendarProposal(tiers: [
            .mustHave: CalendarSlot.all.flatMap { slots[$0] ?? [] }.compactMap { byPath[$0] },
            .nice: nice.sorted(by: chronological).map(\.url),
            .additional: additional.sorted(by: chronological).map(\.url),
            .rest: items.filter { !used.contains($0.path) }.map(\.url),
        ], slots: slots)
    }

    private static func item(_ photo: FinishedPhoto, metrics: [String: PhotoAnalysisMetrics], options: CurationOptions,
                             paper: CalendarPaper, calendar: Calendar) -> Item? {
        guard let path = photo.displayPath else { return nil }
        let m = metrics[path] ?? PhotoAnalysisMetrics()
        // Nur die Aufnahmezeit zählt; das Dateidatum ist meist der Tag der Ausgabe.
        let date = photo.hasEXIFDate ? photo.date : nil
        // Reihen-Sterne (2★/4★) sind bei fertigen Fotos kein Nachteil: werten wie 3★.
        let rated = PhotoCurationRecord(
            url: URL(filePath: path, directoryHint: .notDirectory), date: date, camera: nil, isRAW: false,
            userStars: CurationOptions.isBracketRating(photo.stars) ? 3 : photo.stars, metrics: m)
        var score = CurationEngine.baseScore(for: rated, options: options)
        var titleScore = score
        if let v = photo.versions.first {
            if paper.isTooSmall(longEdge: v.longEdge, fullPage: false) { score -= handicap }
            if v.width != v.height, (v.width > v.height) != paper.isLandscape { titleScore -= handicap }
            // Ganzseitig fällt eine zu kleine Datei deutlich auf.
            if paper.isTooSmall(longEdge: v.longEdge) { titleScore -= 3 * handicap }
        } else {
            score -= handicap
            titleScore -= handicap
        }
        let rejected = options.respectRatings && CurationOptions.isRejectRating(photo.stars)
        let utility = options.utilityToRest && m.isUtility && !(options.respectRatings && photo.stars >= 2)
        return Item(path: path, date: date, month: date.map { calendar.component(.month, from: $0) } ?? 0,
                    stars: photo.stars, featurePrint: m.featurePrintData, score: score, titleScore: titleScore,
                    isTop: options.respectRatings && photo.stars >= 5, toRest: rejected || utility)
    }

    private static func chronological(_ a: Item, _ b: Item) -> Bool {
        let da = a.date ?? .distantFuture, db = b.date ?? .distantFuture
        return da != db ? da < db : a.path < b.path
    }

    private static func better(_ a: Item, _ b: Item) -> Bool {
        if a.isTop != b.isTop { return a.isTop }
        return a.score != b.score ? a.score > b.score : chronological(a, b)
    }

    /// Gleiches Motiv? Schwellen wie im Fotobuch, aber auch über Tage und Monate hinweg.
    private static func similar(_ a: Item, _ b: Item, _ options: CurationOptions) -> Bool {
        let dt: TimeInterval? = if let x = a.date, let y = b.date { abs(x.timeIntervalSince(y)) } else { nil }
        // Fokus-/Belichtungsreihe: gehört zusammen, auch wenn die Bilder verschieden aussehen.
        if options.respectRatings, let dt, dt <= options.bracketSeriesWindow,
           CurationOptions.isBracketRating(a.stars), CurationOptions.isBracketRating(b.stars) { return true }
        guard options.clusterSimilarMotifs, let x = a.featurePrint, let y = b.featurePrint,
              let distance = CurationEngine.featureDistance(x, y) else { return false }
        var threshold = options.motifThreshold(secondsApart: dt)
        if let dt, dt <= options.motifDiversityWindow { threshold = max(threshold, options.motifDiversityDistance) }
        return distance <= threshold
    }

    /// Holt reihum das beste Foto aus dem Monat, der in dieser Stufe am wenigsten hat (ohne Datum = eigene Gruppe).
    /// Ähnliche Motive kommen erst dran, wenn sonst nichts mehr da ist. `pool` ist nach Güte sortiert.
    private static func spread(_ pool: inout [Item], count: Int, options: CurationOptions) -> [Item] {
        var chosen: [Item] = []
        var taken = Set<String>()
        var perMonth: [Int: Int] = [:]
        for avoidSimilar in [true, false] {
            var open = pool.filter { !taken.contains($0.path) }
            // `min` nimmt bei Gleichstand das erste, also das bessere Foto.
            while chosen.count < count,
                  let i = open.indices.min(by: { perMonth[open[$0].month, default: 0] < perMonth[open[$1].month, default: 0] }) {
                let it = open.remove(at: i)
                if avoidSimilar, chosen.contains(where: { similar($0, it, options) }) { continue }
                perMonth[it.month, default: 0] += 1
                chosen.append(it)
                taken.insert(it.path)
            }
        }
        pool.removeAll { taken.contains($0.path) }
        return chosen
    }
}
