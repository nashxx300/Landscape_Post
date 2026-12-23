import PhotoSortCore
import SwiftUI

/// Monats-Streifen des Jahreskalenders: 13 Felder (Titel, Jänner…Dezember) mit den gewählten Fotos und Anzahl je Monat.
/// Klick auf einen Monat setzt `selectedMonth` (erneut = aufheben), Doppelklick öffnet die Fotos, Ziehen legt ein Foto dazu.
public struct CalendarMonthStrip: View {
    public let slots: [Int: [URL]]
    /// Fotos je Monat (1…12); 0 = Fotos ohne Datum (optional).
    public let counts: [Int: Int]
    /// Felder, deren Datei zu klein oder noch nicht ausgegeben ist.
    public let warnings: Set<Int>
    @Binding public var selectedMonth: Int?
    public let onAssign: (URL, Int) -> Void
    public let onClearTitle: () -> Void
    public let onOpen: (Int) -> Void

    @State private var dropSlot: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(slots: [Int: [URL]], counts: [Int: Int], warnings: Set<Int> = [], selectedMonth: Binding<Int?>,
                onAssign: @escaping (URL, Int) -> Void, onClearTitle: @escaping () -> Void, onOpen: @escaping (Int) -> Void) {
        self.slots = slots
        self.counts = counts
        self.warnings = warnings
        self._selectedMonth = selectedMonth
        self.onAssign = onAssign
        self.onClearTitle = onClearTitle
        self.onOpen = onOpen
    }

    /// Schmalste Breite, bei der alle Felder samt Abständen passen.
    static let minWidth = Double(CalendarSlot.all.count) * (CalendarSlotField.minWidth + DK.Space.xs) - DK.Space.xs

    /// Neuer Filter nach einem Klick; der Titel filtert nicht.
    static func selection(_ current: Int?, clicked slot: Int) -> Int? {
        guard (1...12).contains(slot) else { return current }
        return current == slot ? nil : slot
    }

    /// Das abgelegte Foto: nur die erste URL; `nil`, wenn es schon in diesem Feld liegt.
    static func dropped(_ urls: [URL], on slot: Int, slots: [Int: [URL]]) -> URL? {
        guard let url = urls.first, url.isFileURL, slots[slot]?.contains(url) != true else { return nil }
        return url
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            HStack(alignment: .top, spacing: DK.Space.xs) {
                ForEach(CalendarSlot.all, id: \.self) { slot in field(slot) }
            }
            if let n = counts[0], n > 0 {
                Text("\(CalendarUIText.count(n, L("Foto"), L("Fotos"))) ohne Datum")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .help(Tip.Calendar.undated)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Monats-Streifen, \(slots.count) von \(CalendarSlot.all.count) Feldern belegt")
    }

    private func field(_ slot: Int) -> some View {
        let urls = slots[slot] ?? []
        return CalendarSlotField(slot: slot, urls: urls, count: slot == 0 ? nil : counts[slot] ?? 0,
                                     warning: warnings.contains(slot), isSelected: slot > 0 && selectedMonth == slot,
                                     isTargeted: dropSlot == slot)
            .onTapGesture { tap(slot) }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = Self.dropped(urls, on: slot, slots: slots) else { return false }
                onAssign(url, slot)
                return true
            } isTargeted: { over in
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                    if over { dropSlot = slot } else if dropSlot == slot { dropSlot = nil }
                }
            }
            .contextMenu { if !urls.isEmpty { fieldButtons(slot) } }
            // Nur für die Tastatursteuerung; ein Klick nimmt dem Raster den Fokus nicht weg.
            .focusable(interactions: .activate)
            .onKeyPress(.space) { toggle(slot); return .handled }
            .onKeyPress(.return) {
                guard !urls.isEmpty else { return .ignored }
                onOpen(slot)
                return .handled
            }
            .onKeyPress(.delete) {
                guard slot == 0, !urls.isEmpty else { return .ignored }
                onClearTitle()
                return .handled
            }
            .accessibilityAction { toggle(slot) }
            .accessibilityActions { if !urls.isEmpty { fieldButtons(slot) } }
            .help(helpText(slot))
    }

    @ViewBuilder private func fieldButtons(_ slot: Int) -> some View {
        Button(slot == 0 ? "Foto öffnen" : "Fotos öffnen") { onOpen(slot) }
        if slot == 0 { Button("Nicht mehr als Titelbild", action: onClearTitle) }
    }

    private func toggle(_ slot: Int) { selectedMonth = Self.selection(selectedMonth, clicked: slot) }

    /// Der zweite Klick eines Doppelklicks hebt den Filterwechsel des ersten wieder auf und öffnet das Foto.
    private func tap(_ slot: Int) {
        toggle(slot)
        guard slots[slot]?.isEmpty == false, let event = NSApp.currentEvent,
              event.type == .leftMouseUp || event.type == .leftMouseDown, event.clickCount == 2 else { return }
        onOpen(slot)
    }

    private func helpText(_ slot: Int) -> String {
        var lines = [slot == 0 ? Tip.Calendar.title : Tip.Calendar.month]
        if let urls = slots[slot], let first = urls.first {
            let what = slot == 0 ? first.lastPathComponent
                : L("\(urls.count) im Kalender von \(CalendarUIText.count(counts[slot] ?? 0, L("Foto"), L("Fotos")))")
            lines.insert("\(CalendarSlot.names[slot]): \(what)", at: 0)
            lines.append(Tip.Calendar.openPhoto)
            if warnings.contains(slot) { lines.append(Tip.Calendar.fieldWarning) }
        }
        return lines.joined(separator: "\n")
    }
}

/// Ein Feld des Streifens, nur Darstellung.
struct CalendarSlotField: View {
    let slot: Int
    let urls: [URL]
    /// Alle Fotos des Monats; `nil` beim Titel.
    let count: Int?
    var warning = false
    var isSelected = false
    var isTargeted = false
    @Environment(\.colorSchemeContrast) private var contrast

    /// 13 Felder mit Abständen passen ab 412 pt (kleinstes Fenster mit Seitenleiste und Inspektor); breiter als `maxWidth` wird ein Feld nie.
    static let minWidth = 28.0
    static let maxWidth = 84.0

    private var isStrong: Bool { isSelected || slot == 0 }

    var body: some View {
        VStack(spacing: DK.Space.xs) {
            Text(CalendarSlot.shortNames[slot])
                .font(DK.Font.micro.weight(isStrong ? .semibold : .regular))
                .foregroundStyle(isStrong ? DK.Text.primary : DK.Text.secondary)
            thumb
            Text(count.map { urls.isEmpty ? "\($0)" : "\(urls.count)/\($0)" } ?? " ")
                .font(DK.Font.micro).minimumScaleFactor(0.7)
                .foregroundStyle(DK.Text.secondary)
        }
        .lineLimit(1)
        .padding(.vertical, DK.Space.xs)
        .frame(minWidth: Self.minWidth, maxWidth: Self.maxWidth)
        .background(isSelected ? DK.State.selectedFill : .clear, in: RoundedRectangle(cornerRadius: DK.Radius.control))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CalendarUIText.slot(slot, photos: urls, count: count, warning: warning))
        .accessibilityHint(slot == 0 ? "" : isSelected ? "Filter aufheben" : "Nur Fotos aus diesem Monat zeigen")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : slot == 0 ? [] : .isButton)
    }

    private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: DK.Radius.thumb)
        return Color.clear
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .overlay {
                if urls.isEmpty {
                    Image(systemName: "plus").font(DK.Font.micro).foregroundStyle(DK.Text.tertiary)
                } else {
                    PhotoMosaic(urls: Array(urls.prefix(CalendarSlot.photosPerMonth.upperBound)))
                }
            }
            .overlay { if isTargeted { DK.State.dropTarget } }
            .clipShape(shape)
            .overlay(alignment: .bottomTrailing) {
                if warning, !urls.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DK.Font.micro).imageScale(.small).foregroundStyle(DK.Feedback.warning)
                        .padding(DK.Size.borderThick)
                        .background(DK.State.scrimStrong, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                }
            }
            .overlay { border(shape) }
    }

    @ViewBuilder private func border(_ shape: RoundedRectangle) -> some View {
        if isTargeted || isSelected {
            shape.strokeBorder(DK.State.accent, lineWidth: DK.line(DK.Size.borderThick, contrast))
        } else if urls.isEmpty {
            shape.strokeBorder(DK.Text.tertiary, style: StrokeStyle(lineWidth: DK.line(DK.Size.border, contrast), dash: DK.Dash.drop))
        } else {
            shape.strokeBorder(DK.Line.strong, lineWidth: DK.line(DK.Size.border, contrast))
        }
    }
}

/// Mehrere Fotos als Kacheln in einem kleinen Feld.
struct PhotoMosaic: View {
    let urls: [URL]
    var draggable = true
    /// Kacheln randlos füllen statt das ganze Foto zu zeigen.
    var fills = false

    /// Kacheln je Reihe: 1 Foto groß, bis 4 in zwei Spalten, bis 6 in drei.
    static func columns(_ n: Int) -> Int { n <= 1 ? 1 : n <= 4 ? 2 : 3 }

    var body: some View {
        let columns = Self.columns(urls.count)
        VStack(spacing: DK.Size.border) {
            ForEach(Array(stride(from: 0, to: urls.count, by: columns)), id: \.self) { start in
                HStack(spacing: DK.Size.border) {
                    ForEach(urls[start..<min(start + columns, urls.count)], id: \.self) { url in
                        if draggable {
                            tile(url).onDrag({ NSItemProvider(object: url as NSURL) },
                                             preview: { PhotobookDragPreview(urls: [url], count: 1) })
                        } else {
                            tile(url)
                        }
                    }
                }
            }
        }
        .background(DK.Surface.sunken)
    }

    private func tile(_ url: URL) -> some View {
        Color.clear
            .overlay { ThumbnailImage(url: url, size: PhotoSortSizing.pixels(CalendarSlotField.maxWidth), contentMode: fills ? .fill : .fit) }
            .clipped()
            .contentShape(Rectangle())
    }
}

/// Beispieldaten für die Previews dieses Ordners.
enum CalendarSampleData {
    static func url(_ name: String) -> URL { URL(filePath: "/tmp/Kalender/\(name).jpg") }
    static let slots: [Int: [URL]] = [0: [url("Hornisse_0046 1")], 9: [url("Almabtrieb")], 10: [url("Nebelwald"), url("Laub"), url("Pilz")],
                                      11: (1...6).map { url("Kraniche \($0)") }, 12: [url("Raureif"), url("Markt")]]
    static let counts = [0: 4, 9: 3, 10: 21, 11: 85, 12: 5]
}

private struct CalendarMonthStripPreview: View {
    @State private var slots = CalendarSampleData.slots
    @State private var month: Int? = 10
    var body: some View {
        CalendarMonthStrip(slots: slots, counts: CalendarSampleData.counts, warnings: [9], selectedMonth: $month,
                           onAssign: { url, slot in
                               slots = slots.mapValues { $0.filter { $0 != url } }
                               slots[slot, default: []].append(url)
                           },
                           onClearTitle: { slots[0] = nil }, onOpen: { _ in })
            .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Schmal, dunkel") { CalendarMonthStripPreview().frame(width: 620).preferredColorScheme(.dark) }
#Preview("Breit, hell") { CalendarMonthStripPreview().frame(width: 1100).preferredColorScheme(.light) }
