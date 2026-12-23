import PhotoSortCore
import SwiftUI

/// Hinweise zu einem Foto im Kalenderprojekt.
public enum CalendarCellNoteKind: Hashable, Sendable {
    case new
    /// `fullPage`: Titelbild; Monatsfotos werden höchstens halb so breit gedruckt.
    case tooSmall(longEdge: Int, paper: CalendarPaper, fullPage: Bool = false)
    case notExported

    var title: String {
        switch self {
        case .new: L("neu")
        case .tooSmall: L("zu klein")
        case .notExported: L("nicht ausgegeben")
        }
    }
    var tooltip: String {
        switch self {
        case .new: Tip.Calendar.noteNew
        case .tooSmall(let edge, let paper, let full): CalendarUIText.tooSmall(longEdge: edge, paper: paper, fullPage: full)
        case .notExported: Tip.Calendar.noteNotExported
        }
    }
    var tint: Color { self == .new ? DK.Text.onPhoto : DK.Feedback.warning }
    var symbol: String { self == .new ? "sparkles" : "exclamationmark.triangle.fill" }

    /// Hinweise zu einem gespeicherten Foto; `path` ist die gezeigte Fassung.
    public static func notes(for photo: CalendarPhoto, path: String, paper: CalendarPaper, fullPage: Bool = false) -> [CalendarCellNoteKind] {
        var out: [CalendarCellNoteKind] = photo.isNew ? [.new] : []
        if photo.needsExport {
            out.append(.notExported)
        } else if let v = photo.versions.first(where: { $0.path == path }) ?? photo.versions.first,
                  paper.isTooSmall(longEdge: v.longEdge, fullPage: fullPage) {
            out.append(.tooSmall(longEdge: v.longEdge, paper: paper, fullPage: fullPage))
        }
        return out
    }
}

/// Abzeichen über einer Stufen-Zelle: `zelle.overlay { CalendarCellNote(notes) }`.
/// Steht links in der Bildmitte; oben (Stapel, ⓘ, Status) und unten (Sterne, Stufe) bleibt frei für die `ThumbCell`.
public struct CalendarCellNote: View {
    public let notes: [CalendarCellNoteKind]

    public init(_ notes: [CalendarCellNoteKind]) { self.notes = notes }

    public var body: some View {
        VStack(alignment: .leading, spacing: DK.Size.borderThick) {
            // Mehr als zwei Zeilen passen nicht zwischen die vorhandenen Abzeichen.
            ForEach(notes.prefix(2), id: \.self) { badge($0) }
        }
        // Ganze Bildbreite nutzen: „nicht ausgegeben“ passt in eine 120-pt-Zelle nur so als Text.
        .padding(.horizontal, DK.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func badge(_ note: CalendarCellNoteKind) -> some View {
        // Zu schmal für Symbol und Text: nur Text, notfalls nur Symbol.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DK.Space.xs) { icon(note); text(note) }
            text(note)
            icon(note)
        }
        .font(DK.Font.micro)
        .padding(.horizontal, DK.Space.xs)
        .background(DK.State.scrimStrong, in: .capsule)
        // Der Rand zeigt die Warnung auch, wenn das Symbol keinen Platz hat.
        .overlay { if note != .new { Capsule().strokeBorder(note.tint, lineWidth: DK.Size.border) } }
        .help(note.tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.title)
        .accessibilityHint(note.tooltip)
    }

    private func icon(_ note: CalendarCellNoteKind) -> some View {
        Image(systemName: note.symbol).imageScale(.small).foregroundStyle(note.tint)
    }
    private func text(_ note: CalendarCellNoteKind) -> some View {
        Text(note.title).lineLimit(1).fixedSize().foregroundStyle(DK.Text.onPhoto)
    }
}

struct CalendarCellNotePreview: View {
    var body: some View {
        let cases: [[CalendarCellNoteKind]] = [[.new], [.tooSmall(longEdge: 2048, paper: .a3Landscape)], [.notExported],
                                               [.new, .tooSmall(longEdge: 2048, paper: .a3Landscape)], [.new, .notExported]]
        HStack(spacing: DK.Space.s) {
            ForEach(cases, id: \.self) { notes in
                // Alle vorhandenen Abzeichen zugleich, um Überdeckung zu sehen.
                ThumbCell(model: ThumbCellModel(id: "a", title: "Nebelwald.jpg", rating: 5, label: "Grün", tier: .mustHave,
                                                flags: [.inCollection, .developed, .imported], stackCount: 7), state: .hovered)
                    .frame(width: 120, height: ThumbCell.height(forWidth: 120, density: .standard))
                    .overlay { CalendarCellNote(notes) }
            }
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { CalendarCellNotePreview().preferredColorScheme(.dark) }
#Preview("Hell") { CalendarCellNotePreview().preferredColorScheme(.light) }
