import Foundation
import PhotoSortCore

/// Reine Hilfsfunktionen des Arbeitsbereichs Fotobuch (ohne Zustand, gut testbar).
enum PhotobookLogic {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// Tages-Streifen aus `CurationResult.dayBreakdowns`. Wurde nach der Berechnung von Hand zwischen Stufen
    /// verschoben, passt das die Must-Have-Zahl je Tag an (`baseMustHave` = Stand des Ergebnisses,
    /// `currentMustHave` = aktuell angezeigte Stufe). Tage ohne Datum erscheinen nicht im Streifen.
    static func dayEntries(
        breakdowns: [CurationDayBreakdown],
        baseMustHave: [URL],
        currentMustHave: [URL],
        dayKeys: [URL: String]
    ) -> [DayStripEntry] {
        var delta: [String: Int] = [:]
        let base = Set(baseMustHave), current = Set(currentMustHave)
        if base != current {
            for u in current.subtracting(base) { if let k = dayKeys[u] { delta[k, default: 0] += 1 } }
            for u in base.subtracting(current) { if let k = dayKeys[u] { delta[k, default: 0] -= 1 } }
        }
        return breakdowns.compactMap { b in
            guard b.dayKey != "0000-00-00", let day = dayFormatter.date(from: b.dayKey) else { return nil }
            let mh = min(max(b.mustHave + (delta[b.dayKey] ?? 0), 0), b.total)
            return DayStripEntry(day: day, total: b.total, mustHave: mh)
        }
    }

    /// Tagesfilter: behält nur Fotos des gewählten Tages (`nil` = alles).
    static func filter(_ tiers: [CurationTier: [URL]], day: Date?, dayKeys: [URL: String]) -> [CurationTier: [URL]] {
        guard let day else { return tiers }
        let key = CurationEngine.dayKey(for: day)
        return tiers.mapValues { $0.filter { dayKeys[$0] == key } }
    }

    /// Klappt Motiv-Bündel (Cluster) je Stufe zu: nur das erste Foto je Bündel bleibt sichtbar.
    /// `hidden[url]` = Anzahl der verborgenen Bündel-Mitglieder derselben Stufe; `expanded` = Bündel-Schlüssel
    /// (erstes Mitglied), die offen bleiben.
    static func collapseStacks(
        _ tiers: [CurationTier: [URL]], clusters: [URL: [URL]], expanded: Set<URL> = []
    ) -> (tiers: [CurationTier: [URL]], hidden: [URL: Int]) {
        var out: [CurationTier: [URL]] = [:]
        var hidden: [URL: Int] = [:]
        for (tier, urls) in tiers {
            let present = Set(urls)
            var seen = Set<URL>()
            var shown: [URL] = []
            for u in urls {
                guard let cl = clusters[u], let key = cl.first, !expanded.contains(key) else { shown.append(u); continue }
                if seen.insert(key).inserted {
                    shown.append(u)
                    let n = cl.filter { present.contains($0) }.count - 1
                    if n > 0 { hidden[u] = n }
                }
            }
            out[tier] = shown
        }
        return (out, hidden)
    }

    /// Anzeigename einer Quelle: „Elternordner/Ordner“.
    static func sourceName(_ url: URL) -> String {
        let last = url.lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? last : "\(parent)/\(last)"
    }
}

/// Fortschritt der Fotobuch-Analyse mit Geschwindigkeit, Restzeit und Cache-Treffern (reine Rechnung, testbar).
public struct AnalysisProgressInfo: Equatable, Sendable {
    public var done: Int
    public var total: Int
    public var cacheHits: Int
    /// Seit dem Start vergangene Zeit in Sekunden.
    public var elapsed: TimeInterval

    public init(done: Int, total: Int, cacheHits: Int, elapsed: TimeInterval) {
        self.done = done; self.total = total; self.cacheHits = cacheHits; self.elapsed = elapsed
    }

    /// Fotos pro Sekunde; erst nach einer Sekunde und mindestens einem Foto aussagekräftig.
    public var photosPerSecond: Double? {
        guard elapsed >= 1, done > 0 else { return nil }
        return Double(done) / elapsed
    }

    /// Geschätzte Restzeit in Sekunden (`nil`, solange keine Geschwindigkeit bekannt ist).
    public var remainingSeconds: TimeInterval? {
        guard let rate = photosPerSecond, total >= done else { return nil }
        return Double(total - done) / rate
    }

    /// „45 s“, „1 Min 22 s“, „1 Std 05 Min“.
    public static func durationText(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return L("\(s / 60) Min \(s % 60) s") }
        return L("\(s / 3600) Std \(String(format: "%02d", (s % 3600) / 60)) Min")
    }

    public var text: String {
        var parts = [L("\(done.formatted()) von \(total.formatted())")]
        if let r = photosPerSecond { parts.append(L("\(Int(r.rounded())) Fotos/s")) }
        if let rest = remainingSeconds, done < total { parts.append(L("noch ca. \(Self.durationText(rest))")) }
        if cacheHits > 0 { parts.append(L("\(cacheHits.formatted()) aus dem Cache")) }
        return parts.joined(separator: " · ")
    }
}
