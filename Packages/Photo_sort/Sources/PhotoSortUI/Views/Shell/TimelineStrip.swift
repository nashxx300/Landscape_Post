import PhotoSortCore
import SwiftUI

/// Aufklappbare Zeitleiste unter der Filterleiste, im Aussehen des Monats-Streifens im Jahreskalender.
/// Klick auf ein Feld zeigt nur dessen Fotos, ein zweiter Klick wieder alle.
struct TimelineStrip: View {
    let timeline: PhotoTimeline
    @Binding var selection: DateInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            if timeline.fields.isEmpty {
                Text("Diese Fotos haben kein Aufnahmedatum.").font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                    .padding(.vertical, DK.Space.s)
            } else {
                ViewThatFits(in: .horizontal) {
                    fields()
                    ScrollView(.horizontal) { fields(width: TimelineField.scrollWidth) }
                }
                if timeline.undated > 0 {
                    Text("\(BrowserModel.fotos(timeline.undated)) ohne Datum").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Eine waagrechte ScrollView nimmt sonst jede angebotene Höhe, also das halbe Fenster.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
        .background(DK.Surface.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zeitleiste")
    }

    /// `width == nil`: Die Felder teilen sich die vorhandene Breite.
    private func fields(width: Double? = nil) -> some View {
        HStack(alignment: .top, spacing: DK.Space.xs) {
            ForEach(timeline.fields) { f in
                let selected = selection == f.period
                TimelineField(field: f, isSelected: selected, width: width) { selection = selected ? nil : f.period }
            }
        }
    }
}

private struct TimelineField: View {
    let field: PhotoTimeline.Field
    let isSelected: Bool
    let width: Double?
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    /// Darunter ist auf den Bildern nichts mehr zu erkennen; dann rollt die Leiste.
    private static let minWidth = 44.0
    static let scrollWidth = 64.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DK.Radius.thumb)
        Button(action: action) {
            VStack(spacing: DK.Space.xs) {
                Text(field.label)
                    .font(DK.Font.micro.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? DK.Text.primary : DK.Text.secondary)
                Color.clear
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay {
                        if field.best.isEmpty { DK.Surface.sunken } else { PhotoMosaic(urls: field.best, draggable: false, fills: true) }
                    }
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(isSelected ? DK.State.accent : DK.Line.strong,
                                           lineWidth: DK.line(isSelected ? DK.Size.borderThick : DK.Size.border, contrast))
                    }
                Text("\(field.count)").font(DK.Font.micro).minimumScaleFactor(0.7).foregroundStyle(DK.Text.secondary)
            }
            .lineLimit(1)
            .padding(.vertical, DK.Space.xs)
            // `idealWidth` entscheidet in `ViewThatFits`, ob alle Felder nebeneinander passen.
            .frame(minWidth: width ?? Self.minWidth, idealWidth: width ?? Self.minWidth, maxWidth: width ?? CalendarSlotField.maxWidth)
            .background(isSelected ? DK.State.selectedFill : .clear, in: RoundedRectangle(cornerRadius: DK.Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Das gewählte Feld bleibt bedienbar, auch wenn inzwischen alle seine Fotos verschoben sind.
        .disabled(field.count == 0 && !isSelected)
        .help("\(field.name): \(BrowserModel.fotos(field.count))\n\(Tip.Browser.timelineField)")
        .accessibilityLabel("\(field.name), \(BrowserModel.fotos(field.count))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
