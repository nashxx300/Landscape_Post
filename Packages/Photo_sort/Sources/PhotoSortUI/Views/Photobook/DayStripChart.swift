import SwiftUI
import Charts
import PhotoSortCore

/// Ein Aufnahmetag im Tages-Streifen.
public struct DayStripEntry: Identifiable, Equatable, Sendable {
    public let day: Date
    /// Alle Fotos dieses Tages (im Zeitraum).
    public let total: Int
    /// Davon in der Stufe Must Have.
    public let mustHave: Int
    public var id: Date { day }

    public init(day: Date, total: Int, mustHave: Int) {
        self.day = day
        self.total = total
        self.mustHave = mustHave
    }

    /// Lücke: Tag ohne Must Have.
    public var isGap: Bool { mustHave == 0 }
}

/// Tages-Streifen: Fotos je Aufnahmetag, Must-Have-Anteil in der Stufenfarbe.
/// Klick auf einen Tag setzt `selectedDay` (erneuter Klick hebt auf). Tage ohne Must Have tragen ein Warnsymbol.
public struct DayStripChart: View {
    public let days: [DayStripEntry]
    @Binding public var selectedDay: Date?

    public init(days: [DayStripEntry], selectedDay: Binding<Date?>) {
        self.days = days
        self._selectedDay = selectedDay
    }

    private var calendar: Calendar { .current }
    private var maxTotal: Int { max(days.map(\.total).max() ?? 1, 1) }

    private func isSelected(_ d: DayStripEntry) -> Bool {
        guard let s = selectedDay else { return false }
        return calendar.isDate(d.day, inSameDayAs: s)
    }

    private func dayLabel(_ d: DayStripEntry) -> String {
        d.day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    public var body: some View {
        HStack(alignment: .top, spacing: DK.Space.m) {
            Text("Tage")
                .font(DK.Font.section)
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(DK.Text.secondary)
                .frame(width: 44, alignment: .leading)
            chart.frame(height: 64)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tages-Streifen, \(days.count) Tage")
    }

    private var chart: some View {
        Chart(days) { d in
            let dim = selectedDay != nil && !isSelected(d)
            BarMark(x: .value("Tag", d.day, unit: .day), y: .value(CurationTier.mustHave.title, d.mustHave))
                .foregroundStyle(DK.Tier.color(.mustHave))
                .opacity(dim ? DK.State.dimmed : 1)
            BarMark(x: .value("Tag", d.day, unit: .day), y: .value("Übrige", max(0, d.total - d.mustHave)))
                .foregroundStyle(DK.Text.tertiary)
                .opacity(dim ? DK.State.dimmed : 1)
                .annotation(position: .top, spacing: 1) {
                    if d.isGap {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DK.Font.micro)
                            .foregroundStyle(DK.Feedback.warning)
                    }
                }
        }
        .chartYScale(domain: 0...(Double(maxTotal) * 1.3))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.day(), centered: true)
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Text.secondary)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { loc in
                        guard let frame = proxy.plotFrame else { return }
                        let x = loc.x - geo[frame].origin.x
                        guard let date: Date = proxy.value(atX: x),
                              let hit = days.first(where: { calendar.isDate($0.day, inSameDayAs: date) })
                        else { return }
                        selectedDay = isSelected(hit) ? nil : hit.day
                    }
            }
        }
        .accessibilityChildren {
            HStack {
                ForEach(days) { d in
                    Button(action: { selectedDay = isSelected(d) ? nil : d.day }) {
                        Text("\(dayLabel(d)): \(d.total) Fotos, \(d.mustHave) in „Must Have“\(d.isGap ? L(", Lücke: keines in „Must Have“") : "")")
                    }
                    .accessibilityAddTraits(isSelected(d) ? .isSelected : [])
                }
            }
        }
    }
}

/// Beispieldaten für die Previews dieses Ordners.
enum PhotobookSampleData {
    static let urls: [URL] = (0..<400).map { URL(fileURLWithPath: "/tmp/IMG_\($0).jpg") }

    /// 11 Urlaubstage, 14.–24.11.2026; Tag 18 ohne Must Have.
    static var days: [DayStripEntry] {
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: 2026, month: 11, day: 14))!
        let totals = [210, 340, 520, 410, 480, 150, 90, 330, 470, 380, 120]
        let mh = [6, 9, 14, 11, 0, 8, 4, 12, 15, 10, 8]
        return (0..<11).map {
            DayStripEntry(day: cal.date(byAdding: .day, value: $0, to: start)!, total: totals[$0], mustHave: mh[$0])
        }
    }
}

private struct DayStripChartPreview: View {
    @State private var selected: Date?
    var body: some View {
        DayStripChart(days: PhotobookSampleData.days, selectedDay: $selected)
            .padding(DK.Space.l).frame(width: 640).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DayStripChartPreview().preferredColorScheme(.dark) }
