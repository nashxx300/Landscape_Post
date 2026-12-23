import PhotoSortCore
import SwiftUI

/// Ein Foto auf einem Kalenderfeld in der Ausgabe; ein Monat hat mehrere.
public struct CalendarExportSheetField: Equatable, Sendable, Identifiable {
    public var slot: Int
    /// Gezeigte Fassung; `nil` = Feld leer.
    public var url: URL?
    /// Pixelmaße der fertigen Datei; `nil` = noch nicht ausgegeben (wird ausgelassen).
    public var width: Int?
    public var height: Int?
    public var id: String { "\(slot)|\(url?.path ?? "")" }

    public init(slot: Int, url: URL? = nil, width: Int? = nil, height: Int? = nil) {
        self.slot = slot
        self.url = url
        self.width = width
        self.height = height
    }

    var longEdge: Int? { if let width, let height { max(width, height) } else { nil } }
    var isExportable: Bool { url != nil && longEdge != nil }
    var isNotExported: Bool { url != nil && longEdge == nil }
    func isTooSmall(_ paper: CalendarPaper) -> Bool { isExportable && paper.isTooSmall(longEdge: longEdge ?? 0, fullPage: slot == 0) }
}

/// Reine Anzeigewerte des Ausgabe-Dialogs.
public struct CalendarExportSheetInfo: Equatable, Sendable {
    public var title: String
    public var paper: CalendarPaper
    /// Belegte Felder genügen; fehlende gelten als leer.
    public var fields: [CalendarExportSheetField]
    /// Fertige Fotos der Stufe Nice.
    public var niceCount: Int
    /// Nice-Fotos ohne fertige Datei.
    public var niceNotExported: [URL]
    /// Fotos in „Must Have“ ohne Datum und ohne gewählten Monat; sie werden nicht ausgegeben.
    public var unassignedCount: Int
    /// Grund, warum der gewählte Zielordner nicht geht.
    public var destinationProblem: String?

    public init(title: String, paper: CalendarPaper, fields: [CalendarExportSheetField], niceCount: Int = 0,
                niceNotExported: [URL] = [], unassignedCount: Int = 0,
                destinationProblem: String? = nil) {
        self.destinationProblem = destinationProblem
        self.title = title
        self.paper = paper
        self.fields = fields
        self.niceCount = niceCount
        self.niceNotExported = niceNotExported
        self.unassignedCount = unassignedCount
    }

    /// Alle Felder in Kalenderreihenfolge, leere als eigene Zeile.
    var allFields: [CalendarExportSheetField] {
        CalendarSlot.all.flatMap { s in
            let own = fields.filter { $0.slot == s }
            return own.isEmpty ? [.init(slot: s)] : own
        }
    }

    /// Fotos, die mangels fertiger Datei ausgelassen werden, mit Feldname bzw. „Nice“.
    func skipped(includeNice: Bool) -> [(place: String, url: URL)] {
        allFields.filter(\.isNotExported).compactMap { f in f.url.map { (CalendarSlot.names[f.slot], $0) } }
            + (includeNice ? niceNotExported.map { (CurationTier.nice.title, $0) } : [])
    }
}

/// Einstellungen der Ausgabe.
public struct CalendarExportSheetDraft: Equatable, Sendable {
    public var destination: URL?
    /// Größte lange Seite in Pixel; 0 = Originalgröße.
    public var maxLongEdge: Int
    public var jpegQuality: Double
    public var includeNice: Bool

    public init(destination: URL? = nil, maxLongEdge: Int = 0, jpegQuality: Double = 0.95, includeNice: Bool = false) {
        self.destination = destination
        self.maxLongEdge = maxLongEdge
        self.jpegQuality = jpegQuality
        self.includeNice = includeNice
    }
}

public struct CalendarExportSheetResult: Equatable, Sendable {
    public var exportedCount: Int
    public var errors: [String]
    public var wasCancelled: Bool
    public init(exportedCount: Int, errors: [String] = [], wasCancelled: Bool = false) {
        self.exportedCount = exportedCount
        self.errors = errors
        self.wasCancelled = wasCancelled
    }
}

public enum CalendarExportSheetPhase: Equatable, Sendable {
    case ready
    case running(done: Int, total: Int, file: String)
    case finished(CalendarExportSheetResult)
}

public struct CalendarExportSheetActions {
    /// Ordnerdialog öffnen und `draft.destination` setzen.
    public var onChooseDestination: () -> Void = {}
    public var onStart: () -> Void = {}
    /// Laufende Ausgabe abbrechen.
    public var onCancel: () -> Void = {}
    public var onReveal: () -> Void = {}
    /// Dialog schließen.
    public var onClose: () -> Void = {}
    public var onHelp: (() -> Void)?
    public init() {}
}

/// Dialog „Kalender ausgeben“: alle Felder mit Druckprüfung, Zielordner, Größe, Fortschritt und Ergebnis.
public struct CalendarExportSheet: View {
    public let info: CalendarExportSheetInfo
    @Binding public var draft: CalendarExportSheetDraft
    public let phase: CalendarExportSheetPhase
    public let actions: CalendarExportSheetActions

    public init(info: CalendarExportSheetInfo, draft: Binding<CalendarExportSheetDraft>, phase: CalendarExportSheetPhase,
                actions: CalendarExportSheetActions) {
        self.info = info
        self._draft = draft
        self.phase = phase
        self.actions = actions
    }

    private var isRunning: Bool { if case .running = phase { true } else { false } }
    private var result: CalendarExportSheetResult? { if case .finished(let r) = phase { r } else { nil } }

    /// Grund, warum „Ausgeben“ gesperrt ist; `nil` = Start möglich.
    static func blockReason(info: CalendarExportSheetInfo, draft: CalendarExportSheetDraft) -> String? {
        let hasNice = draft.includeNice && info.niceCount > 0
        if !hasNice && !info.fields.contains(where: \.isExportable) { return Tip.Calendar.exportNothing }
        return draft.destination == nil ? Tip.Export.needFolder : info.destinationProblem
    }

    /// „A3 quer · 45 Fotos für 13 von 13 Feldern · 24 Nice in einen Unterordner“
    static func summary(info: CalendarExportSheetInfo, includeNice: Bool) -> String {
        let ready = info.fields.filter(\.isExportable)
        var parts = [info.paper.title, L("\(CalendarUIText.count(ready.count, L("Foto"), L("Fotos"))) für \(Set(ready.map(\.slot)).count) von \(CalendarSlot.all.count) Feldern")]
        if includeNice, info.niceCount > 0 { parts.append(L("\(info.niceCount) aus „Nice“ in einen Unterordner")) }
        return parts.joined(separator: " · ")
    }

    static func skippedMessage(_ n: Int, finished: Bool) -> String {
        let verb = finished ? (n == 1 ? L("wurde") : L("wurden")) : (n == 1 ? L("wird") : L("werden"))
        return L("\(CalendarUIText.count(n, L("Foto"), L("Fotos"))) \(verb) ausgelassen. Zuerst in Landscape Post ausgeben, dann das Projekt aktualisieren.")
    }

    public var body: some View {
        DKSheet(
            title: L("Kalender ausgeben"),
            help: actions.onHelp,
            primary: primary,
            cancelTitle: isRunning ? L("Ausgabe abbrechen") : L("Abbrechen"),
            cancelHelp: isRunning ? Tip.Calendar.exportCancel : nil,
            showsCancel: result == nil,
            layout: .medium,
            footerLeading: footerLeading,
            cancel: { if isRunning { actions.onCancel() } else { actions.onClose() } }
        ) {
            // Fortschritt und Ergebnis stehen über der langen Feldliste, damit sie ohne Scrollen sichtbar sind.
            VStack(spacing: 0) {
                status
                form
            }
            .frame(height: 600)
        }
    }

    private var primary: DKSheetPrimary {
        if result != nil { return .init(L("Schließen"), help: L("Dialog schließen"), run: actions.onClose) }
        return .init(L("Ausgeben"), isWorking: isRunning, help: Tip.Calendar.exportStart,
                     disabledReason: isRunning ? nil : Self.blockReason(info: info, draft: draft), run: actions.onStart)
    }

    private var footerLeading: AnyView? {
        guard let result, result.exportedCount > 0 else { return nil }
        return AnyView(Button("Im Finder zeigen", systemImage: "folder", action: actions.onReveal).help(Tip.Calendar.exportReveal))
    }

    @ViewBuilder private var status: some View {
        switch phase {
        case .ready:
            EmptyView()
        case let .running(done, total, file):
            VStack(alignment: .leading, spacing: DK.Space.xs) {
                ProgressView(value: Double(min(done, max(total, 1))), total: Double(max(total, 1)))
                    .accessibilityLabel("Fortschritt der Ausgabe")
                Text("\(done) von \(total) · \(file)")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, DK.Space.l).padding(.top, DK.Space.m)
        case .finished(let r):
            VStack(alignment: .leading, spacing: DK.Space.s) {
                HStack(spacing: DK.Space.s) {
                    resultIcon(r)
                    Text(CalendarUIText.exportResult(r)).font(DK.Font.body.weight(.medium)).foregroundStyle(DK.Text.primary)
                }
                if !r.errors.isEmpty {
                    DKBanner(.warning, L("\(r.errors.count) Fehler: \(r.errors.prefix(3).joined(separator: "; "))"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DK.Space.l).padding(.top, DK.Space.m)
        }
    }

    @ViewBuilder private func resultIcon(_ r: CalendarExportSheetResult) -> some View {
        Group {
            if r.wasCancelled {
                Image(systemName: "stop.circle.fill").foregroundStyle(DK.Feedback.warning)
            } else if r.exportedCount > 0 {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DK.Feedback.success)
            } else {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(DK.Feedback.error)
            }
        }
        .accessibilityHidden(true)
    }

    private var form: some View {
        Form {
            if result == nil { summarySection }
            skippedSection
            targetSection.disabled(isRunning || result != nil)
            Section("Felder") { ForEach(info.allFields) { fieldRow($0) } }
        }
    }

    private var summarySection: some View {
        let tooSmall = info.fields.filter { $0.isTooSmall(info.paper) }.count
        return Section {
            VStack(alignment: .leading, spacing: DK.Space.xs) {
                Text(info.title).font(DK.Font.body.weight(.medium)).foregroundStyle(DK.Text.primary)
                Text(Self.summary(info: info, includeNice: draft.includeNice)).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                if info.unassignedCount > 0 {
                    Text("\(CalendarUIText.count(info.unassignedCount, L("Foto"), L("Fotos"))) in „Must Have“ ohne Monat, nicht in der Ausgabe")
                        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
                if tooSmall > 0 {
                    // Die Feldliste steht weiter unten; die wichtigste Prüfung muss ohne Scrollen sichtbar sein.
                    HStack(spacing: DK.Space.xs) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DK.Feedback.warning).accessibilityHidden(true)
                        Text("\(CalendarUIText.hint(.tooSmall(tooSmall, info.paper))), Einzelheiten unter „Felder“").foregroundStyle(DK.Text.primary)
                    }
                    .font(DK.Font.micro)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var skippedSection: some View {
        let skipped = info.skipped(includeNice: draft.includeNice)
        if !skipped.isEmpty {
            Section("Noch nicht ausgegeben") {
                DKBanner(.warning, Self.skippedMessage(skipped.count, finished: result != nil))
                ForEach(Array(skipped.enumerated()), id: \.offset) { _, item in
                    LabeledContent(item.place) {
                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    .help(item.url.path)
                }
            }
        }
    }

    private var targetSection: some View {
        Section("Ausgabe (sRGB JPEG)") {
            LabeledContent("Zielordner") {
                HStack {
                    Text(draft.destination?.path ?? L("nicht gewählt"))
                        .lineLimit(1).truncationMode(.head)
                        .foregroundStyle(DK.Text.secondary)
                    Button("Wählen …", action: actions.onChooseDestination)
                        .controlSize(.small)
                        .help(Tip.Calendar.exportFolder)
                }
            }
            if let problem = info.destinationProblem { DKBanner(.warning, problem) }
            sizePicker
            HStack {
                Text("JPEG-Qualität")
                Spacer()
                Slider(value: $draft.jpegQuality, in: 0.75...1.0, step: 0.01)
                    .labelsHidden()
                    .frame(width: 180)
                    .accessibilityLabel("JPEG-Qualität")
                    .help(Tip.Calendar.exportQuality)
                Text("\(Int((draft.jpegQuality * 100).rounded())) %")
                    .font(DK.Font.meta)
                    .frame(width: 44, alignment: .trailing)
            }
            Toggle("„Nice“ als Ersatz mit ausgeben (\(CalendarUIText.count(info.niceCount, L("Foto"), L("Fotos"))))", isOn: $draft.includeNice)
                .help(Tip.Calendar.exportNice, disabledReason: info.niceCount == 0 && !draft.includeNice ? Tip.Calendar.exportNoNice : nil)
        }
    }

    private var sizePicker: some View {
        let full = CalendarUIText.printPixels(info.paper)
        return Picker("Größe (lange Seite)", selection: $draft.maxLongEdge) {
            Text("Originalgröße").tag(0)
            Text(verbatim: L("\(full) px (\(CalendarUIText.sizeName(info.paper)) mit 300 dpi)")).tag(full)
            // Gespeicherter anderer Wert, z. B. nach einem Formatwechsel.
            if draft.maxLongEdge != 0, draft.maxLongEdge != full {
                Text(verbatim: "\(draft.maxLongEdge) px").tag(draft.maxLongEdge)
            }
        }
        .help(Tip.Calendar.exportSize)
    }

    private func fieldRow(_ f: CalendarExportSheetField) -> some View {
        let tooSmall = f.isTooSmall(info.paper)
        let tone = f.url == nil ? DK.Text.secondary : DK.Text.primary
        return HStack(alignment: .firstTextBaseline, spacing: DK.Space.s) {
            fieldIcon(f, warning: tooSmall || f.isNotExported)
            Text(CalendarSlot.names[f.slot]).foregroundStyle(tone).frame(width: 80, alignment: .leading)
            VStack(alignment: .leading, spacing: DK.Space.xs) {
                HStack(spacing: DK.Space.s) {
                    Text(f.url?.lastPathComponent ?? L("leer")).lineLimit(1).truncationMode(.middle).foregroundStyle(tone)
                    Spacer(minLength: DK.Space.s)
                    Group {
                        if f.isNotExported {
                            Text(result == nil ? "wird ausgelassen" : "ausgelassen")
                        } else if f.url != nil, let w = f.width, let h = f.height {
                            Text(CalendarUIText.pixels(width: w, height: h, paper: info.paper, fullPage: f.slot == 0))
                        }
                    }
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary).fixedSize()
                }
                if tooSmall, let edge = f.longEdge {
                    Text(CalendarUIText.tooSmall(longEdge: edge, paper: info.paper, fullPage: f.slot == 0))
                        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .help(f.url?.path ?? "")
        .accessibilityElement(children: .combine)
    }

    private func fieldIcon(_ f: CalendarExportSheetField, warning: Bool) -> some View {
        Group {
            if f.url == nil {
                Image(systemName: "circle.dashed").foregroundStyle(DK.Text.tertiary)
            } else if warning {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DK.Feedback.warning)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DK.Feedback.success)
            }
        }
        .frame(width: DK.Size.icon)
        .accessibilityHidden(true)
    }
}

enum CalendarExportSample {
    static let info = CalendarExportSheetInfo(
        title: "Jahreskalender 2027", paper: .a3Landscape,
        fields: [.init(slot: 0, url: CalendarSampleData.url("Hornisse_0046 1"), width: 6000, height: 4000),
                 .init(slot: 9, url: CalendarSampleData.url("Almabtrieb"), width: 2048, height: 1365),
                 .init(slot: 10, url: CalendarSampleData.url("Nebelwald im Salzkammergut, frühmorgens 2"), width: 4961, height: 3307),
                 .init(slot: 11, url: URL(filePath: "/tmp/Kalender/Kraniche.CR3")),
                 .init(slot: 12, url: CalendarSampleData.url("Raureif"), width: 3400, height: 5100)],
        niceCount: 24, niceNotExported: [URL(filePath: "/tmp/Kalender/Reh.CR3")], unassignedCount: 2)
}

private struct CalendarExportSheetPreview: View {
    @State private var draft = CalendarExportSheetDraft(destination: URL(filePath: "/tmp/Kalender/Druck"), includeNice: true)
    let phase: CalendarExportSheetPhase
    var body: some View {
        CalendarExportSheet(info: CalendarExportSample.info, draft: $draft, phase: phase, actions: .init())
    }
}

#Preview("Bereit, dunkel") { CalendarExportSheetPreview(phase: .ready).preferredColorScheme(.dark) }
#Preview("Läuft, hell") {
    CalendarExportSheetPreview(phase: .running(done: 2, total: 4, file: "09_September_Almabtrieb.jpg")).preferredColorScheme(.light)
}
#Preview("Fertig, dunkel") { CalendarExportSheetPreview(phase: .finished(.init(exportedCount: 4))).preferredColorScheme(.dark) }
