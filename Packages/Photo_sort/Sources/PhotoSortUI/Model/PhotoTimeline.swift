import Foundation
import PhotoSortCore

/// Zeitleiste einer Quelle: bis 31 Tage ein Feld je Tag, sonst je Monat. Innerhalb eines Jahres stehen immer alle zwölf Monate da.
struct PhotoTimeline: Equatable {
    struct Field: Identifiable, Equatable {
        let period: DateInterval
        /// „Sa 7.“, „Nov“ bzw. „Nov 26“.
        let label: String
        /// „Samstag, 7. November“ bzw. „November 2026“.
        let name: String
        /// Die bestbewerteten Fotos, für das Bild im Feld.
        var best: [URL] = []
        var count = 0
        var id: Date { period.start }
    }

    static let maxDays = 31
    static let photosPerField = 4

    var fields: [Field] = []
    /// Fotos ohne Aufnahmedatum; sie liegen in keinem Feld.
    var undated = 0

    /// Fotos im Zeitraum; das Ende gehört schon zum nächsten Feld.
    static func contains(_ period: DateInterval, _ date: Date?) -> Bool {
        guard let date else { return false }
        return date >= period.start && date < period.end
    }

    /// `all` bestimmt die Felder, `shown` (nach Sternen, Etikett … gefiltert) ihren Inhalt: So bleibt die Leiste beim Filtern stehen.
    static func make(all: [PhotoInfo], shown: [PhotoInfo], calendar: Calendar = .current,
                     date: (PhotoInfo) -> Date?, stars: (PhotoInfo) -> Int) -> PhotoTimeline {
        var out = PhotoTimeline()
        out.undated = shown.count { date($0) == nil }
        let dates = all.compactMap(date)
        guard let first = dates.min(), let last = dates.max() else { return out }

        let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day ?? 0) + 1
        let unit: Calendar.Component = days <= maxDays ? .day : .month
        var starts: [Date]
        let years = calendar.component(.year, from: first)...calendar.component(.year, from: last)
        if unit == .day {
            starts = (0..<days).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: first)) }
        } else if years.count == 1 {
            starts = (1...12).compactMap { calendar.date(from: DateComponents(year: years.lowerBound, month: $0)) }
        } else {
            // Mehrere Jahre: nur Monate mit Fotos. Ein falsches Kameradatum ergäbe sonst Hunderte leere Felder.
            starts = Set(dates.compactMap { calendar.dateInterval(of: .month, for: $0)?.start }).sorted()
        }

        var content: [Date: [(url: URL, stars: Int)]] = [:]
        for p in shown {
            guard let d = date(p), let start = calendar.dateInterval(of: unit, for: d)?.start else { continue }
            content[start, default: []].append((p.url, stars(p)))
        }
        let short = formatter(AppLanguage.isEnglish ? "EEE d" : "EEEEEE d.", calendar),
            long = formatter(AppLanguage.isEnglish ? "EEEE, d MMMM" : "EEEE, d. MMMM", calendar)
        out.fields = starts.compactMap { start in
            guard let period = calendar.dateInterval(of: unit, for: start) else { return nil }
            let month = calendar.component(.month, from: start), year = calendar.component(.year, from: start)
            var f = unit == .day
                ? Field(period: period, label: short.string(from: start).replacingOccurrences(of: ". ", with: " "), name: long.string(from: start))
                : Field(period: period,
                        label: CalendarSlot.shortNames[month] + (years.count > 1 ? String(format: " %02d", year % 100) : ""),
                        name: "\(CalendarSlot.names[month]) \(year)")
            let photos = content[period.start] ?? []
            f.count = photos.count
            // Bei gleichen Sternen gleichmäßig über den Zeitraum verteilt, nicht viermal dasselbe Motiv vom Anfang.
            let top = photos.map(\.stars).max() ?? 0
            let candidates = photos.filter { $0.stars == top }.map(\.url)
            f.best = spread(candidates, photosPerField)
            if f.best.count < photosPerField {
                let rest = photos.filter { $0.stars < top }.sorted { $0.stars > $1.stars }.map(\.url)
                f.best += rest.prefix(photosPerField - f.best.count)
            }
            return f
        }
        return out
    }

    static func spread(_ urls: [URL], _ n: Int) -> [URL] {
        guard urls.count > n else { return urls }
        return (0..<n).map { urls[$0 * urls.count / n] }
    }

    private static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = AppLanguage.locale
        f.dateFormat = format
        return f
    }
}
