import PhotoSortCore
import SwiftUI

/// Einstellungen eines Kalenderprojekts, so wie sie der Inspektor bearbeitet.
public struct CalendarDraft: Equatable, Sendable {
    public struct Source: Equatable, Sendable, Identifiable {
        public var url: URL
        /// „Alle Fotos hier sind bearbeitet“
        public var allFinished: Bool
        public var id: URL { url }
        public init(url: URL, allFinished: Bool = false) { self.url = url; self.allFinished = allFinished }
    }

    public var projectName: String
    /// `nil` = alle Jahre.
    public var year: Int?
    public var paper: CalendarPaper
    public var sources: [Source]
    /// Auch grün markierte Fotos ohne fertige Datei.
    public var includeMarked: Bool
    public var mustHaveTarget: Int
    public var niceTarget: Int
    public var additionalTarget: Int
    /// Ordner in den Quellen, deren Fotos nicht zählen.
    public var excluded: [URL]

    public init(projectName: String = "", year: Int?, paper: CalendarPaper = .a3Landscape, sources: [Source] = [],
                includeMarked: Bool = true, mustHaveTarget: Int = CalendarSlot.defaultPhotoCount, niceTarget: Int = 24, additionalTarget: Int = 36,
                excluded: [URL] = []) {
        self.excluded = excluded
        self.projectName = projectName
        self.year = year
        self.paper = paper
        self.sources = sources
        self.includeMarked = includeMarked
        self.mustHaveTarget = mustHaveTarget
        self.niceTarget = niceTarget
        self.additionalTarget = additionalTarget
    }
}

/// Ergebnis der letzten Suche.
public struct CalendarInspectorFindings: Equatable, Sendable {
    public var finished: Int
    public var markedOnly: Int
    public var otherYears: Int
    public var undated: Int
    public init(finished: Int, markedOnly: Int = 0, otherYears: Int = 0, undated: Int = 0) {
        self.finished = finished
        self.markedOnly = markedOnly
        self.otherYears = otherYears
        self.undated = undated
    }
}

/// Hinweis im Inspektor; der Text entsteht in `CalendarUIText.hint`.
public enum CalendarInspectorHint: Hashable, Sendable {
    case emptyMonths([Int])
    /// Monate mit weniger bzw. mehr Fotos als `CalendarSlot.photosPerMonth`.
    case fewPhotos([Int])
    case manyPhotos([Int])
    case tooSmall(Int, CalendarPaper)
    case notExported(Int)
    case unreachableFolders([URL])
    case missingFiles(Int)
    case newPhotos(Int)

    /// Reine Information statt Warnung.
    var isInfo: Bool { if case .newPhotos = self { true } else { false } }
}

/// Reine Anzeigewerte des Inspektors.
public struct CalendarInspectorInfo: Equatable, Sendable {
    /// Bestehendes Projekt: „Aktualisieren“ statt „Sammlungen anlegen“.
    public var isExistingProject: Bool
    public var nameWarning: String?
    /// Jahre zur Auswahl; das gewählte Jahr erscheint immer.
    public var availableYears: [Int]
    /// Gefundene Fotos je Quelle; ohne Eintrag „–“.
    public var sourceCounts: [URL: Int]
    public var unreachableSources: Set<URL>
    public var isSearching: Bool
    /// Text unter „Abbrechen“, z. B. „12 von 42 Ordnern“.
    public var progressText: String?
    public var findings: CalendarInspectorFindings?
    public var hints: [CalendarInspectorHint]
    /// Offener Vorschlag: „Sammlungen anlegen“ bzw. beim bestehenden Projekt „Vorschlag übernehmen“.
    public var hasProposal: Bool

    public init(isExistingProject: Bool = false, nameWarning: String? = nil, availableYears: [Int] = [],
                sourceCounts: [URL: Int] = [:], unreachableSources: Set<URL> = [], isSearching: Bool = false,
                progressText: String? = nil, findings: CalendarInspectorFindings? = nil, hints: [CalendarInspectorHint] = [],
                hasProposal: Bool = false) {
        self.isExistingProject = isExistingProject
        self.nameWarning = nameWarning
        self.availableYears = availableYears
        self.sourceCounts = sourceCounts
        self.unreachableSources = unreachableSources
        self.isSearching = isSearching
        self.progressText = progressText
        self.findings = findings
        self.hints = hints
        self.hasProposal = hasProposal
    }
}

/// Bedienung des Inspektors. `…DisabledReason` sperrt den Knopf und erscheint als Tooltip.
public struct CalendarInspectorActions {
    public var searchDisabledReason: String?
    /// Gilt für den jeweils gezeigten Knopf: „Sammlungen anlegen“, „Vorschlag übernehmen“ oder „Aktualisieren“.
    public var commitDisabledReason: String?
    /// Erscheint nur bei Namensgleichheit (`nameWarning`).
    public var replaceExisting: Binding<Bool>?
    public var onAddSource: () -> Void = {}
    public var onPickSessions: () -> Void = {}
    public var onDropFolders: ([URL]) -> Void = { _ in }
    public var onRemoveSource: (URL) -> Void = { _ in }
    public var onClearSources: () -> Void = {}
    public var onSearch: () -> Void = {}
    public var onCancel: () -> Void = {}
    /// Eingabe des Projektnamens beendet.
    public var onNameCommit: () -> Void = {}
    public var onCreate: () -> Void = {}
    public var onRefresh: () -> Void = {}
    public var onHelp: () -> Void = {}
    /// Aktion zu einem Hinweis; `nil` = nicht klickbar.
    public var hintAction: (CalendarInspectorHint) -> (() -> Void)? = { _ in nil }
    public init() {}
}

/// Inspektor rechts im Kalenderprojekt: PROJEKT, FUNDE und HINWEISE.
public struct CalendarInspector: View {
    @Binding public var draft: CalendarDraft
    public let info: CalendarInspectorInfo
    public let actions: CalendarInspectorActions

    public static let width = 300.0
    /// So viele Quellen stehen ohne „Alle zeigen“ in der Liste.
    static let sourceLimit = 5

    @AppStorage("calendar.inspector.sourcesOpen") private var sourcesOpen = true
    @AppStorage("calendar.inspector.targetsOpen") private var targetsOpen = true
    @State private var showAllSources = false
    @State private var dropTargeted = false
    @FocusState private var nameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(draft: Binding<CalendarDraft>, info: CalendarInspectorInfo, actions: CalendarInspectorActions) {
        self._draft = draft
        self.info = info
        self.actions = actions
    }

    /// Jahre der Auswahl, neueste zuerst; das gewählte fehlt nie.
    static func years(available: [Int], selected: Int?) -> [Int] {
        Set(available + [selected].compactMap { $0 }).sorted(by: >)
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DK.Space.m) {
                    project
                    Divider().overlay(DK.Line.separator)
                    DKSectionHeader(L("Funde"))
                    Text(info.findings.map(CalendarUIText.findings) ?? L("Noch keine Suche, „Fotos suchen“ starten."))
                        .foregroundStyle(info.findings == nil ? DK.Text.secondary : DK.Text.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !info.hints.isEmpty {
                        Divider().overlay(DK.Line.separator)
                        DKSectionHeader(L("Hinweise"))
                        ForEach(info.hints, id: \.self) { hintRow($0) }
                    }
                }
                .font(DK.Font.body)
                .padding(DK.Space.m)
            }
            Divider().overlay(DK.Line.separator)
            footer
        }
        .frame(width: Self.width)
        .background(DK.Surface.panel)
    }

    // MARK: Projekt

    @ViewBuilder private var project: some View {
        DKSectionHeader(L("Projekt")) {
            Button(action: actions.onHelp) { Image(systemName: "questionmark.circle") }
                .buttonStyle(.borderless)
                .help(Tip.Calendar.help)
                .accessibilityLabel("Hilfe zum Jahreskalender")
        }
        TextField("Projektname", text: $draft.projectName)
            .textFieldStyle(.roundedBorder)
            .focused($nameFocused)
            .onSubmit(actions.onNameCommit)
            .onChange(of: nameFocused) { _, focused in if !focused { actions.onNameCommit() } }
            .help(Tip.Calendar.projectName)
        if let warning = info.nameWarning {
            DKBanner(.warning, warning)
            if let replace = actions.replaceExisting {
                Toggle("Bestehendes Projekt ersetzen", isOn: replace).help(Tip.Photobook.replaceExisting)
            }
        }
        labeled(L("Jahr")) {
            Picker("Jahr", selection: $draft.year) {
                Text("Alle Jahre").tag(Int?.none)
                Divider()
                ForEach(Self.years(available: info.availableYears, selected: draft.year), id: \.self) { y in
                    Text(verbatim: String(y)).tag(Int?.some(y))
                }
            }
            .help(Tip.Calendar.year)
        }
        labeled(L("Format")) {
            Picker("Format", selection: $draft.paper) {
                ForEach(CalendarPaper.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .help(Tip.Calendar.paper)
        }
        section(L("Quellen"), summary: "\(draft.sources.count)", isOpen: $sourcesOpen) { sources }
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: DK.Radius.control)
                        .stroke(DK.State.accent, lineWidth: DK.Size.borderThick)
                }
            }
            .onDrop(of: FolderDrop.types, isTargeted: $dropTargeted) { providers in
                FolderDrop.load(providers) { if !$0.isEmpty { actions.onDropFolders($0) } }
            }
        Toggle(isOn: $draft.includeMarked) {
            Text("Grün markierte Fotos ohne fertige Datei").fixedSize(horizontal: false, vertical: true)
        }
        .help(Tip.Calendar.includeMarked)
        section(L("Zielgrößen"), summary: "\(draft.mustHaveTarget)/\(draft.niceTarget)/\(draft.additionalTarget)", isOpen: $targetsOpen) {
            targetRow(.mustHave, value: $draft.mustHaveTarget)
            targetRow(.nice, value: $draft.niceTarget)
            targetRow(.additional, value: $draft.additionalTarget)
        }
    }

    @ViewBuilder private var sources: some View {
        let all = draft.sources.map(\.url)
        let visible = Set(showAllSources ? all : Array(all.prefix(Self.sourceLimit)))
        if all.isEmpty {
            Text("Noch keine Ordner. Hierher ziehen oder unten wählen.")
                .foregroundStyle(DK.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach($draft.sources) { $source in
            if visible.contains(source.url) {
                sourceRow($source, name: CalendarUIText.sourceName(source.url, among: all))
            }
        }
        if all.count > Self.sourceLimit {
            Button(showAllSources ? "Weniger zeigen" : "Alle \(all.count) zeigen") {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) { showAllSources.toggle() }
            }
            .buttonStyle(.link)
            .help(showAllSources ? Tip.Calendar.showFewerSources : Tip.Calendar.showAllSources)
        }
        VStack(alignment: .leading, spacing: DK.Space.s) {
            Button(action: actions.onPickSessions) { Label("Sitzungen & Ordner …", systemImage: "rectangle.stack.badge.plus") }
                .help(Tip.Photobook.pickSessions)
            HStack(spacing: DK.Space.s) {
                Button(action: actions.onAddSource) { Label("Ordner hinzufügen …", systemImage: "folder.badge.plus") }
                    .help(Tip.Calendar.addSource)
                Spacer(minLength: 0)
                if all.count > 1 {
                    Button("Leeren", action: actions.onClearSources).help(Tip.Wizard.clearSources)
                }
            }
            ExcludedFoldersNote(folders: draft.excluded)
        }
        .controlSize(.small)
    }

    private func sourceRow(_ source: Binding<CalendarDraft.Source>, name: String) -> some View {
        let url = source.wrappedValue.url
        let unreachable = info.unreachableSources.contains(url)
        return VStack(alignment: .leading, spacing: DK.Space.xs) {
            HStack(spacing: DK.Space.s) {
                Image(systemName: unreachable ? "exclamationmark.triangle.fill" : "folder")
                    .foregroundStyle(unreachable ? DK.Feedback.warning : DK.Text.secondary)
                    .frame(width: DK.Size.icon)
                    .accessibilityLabel(unreachable ? "nicht erreichbar" : "Ordner")
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: DK.Space.s)
                Text(info.sourceCounts[url].map(String.init) ?? "–").font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                    .accessibilityLabel(info.sourceCounts[url].map { CalendarUIText.count($0, L("Foto"), L("Fotos")) } ?? L("noch nicht gesucht"))
                Button { actions.onRemoveSource(url) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help(Tip.Photobook.removeSource)
                    .accessibilityLabel("Quelle \(name) entfernen")
            }
            .help(unreachable ? "\(url.path)\n\(Tip.Calendar.unreachable)" : url.path)
            Toggle("Alle Fotos hier sind bearbeitet", isOn: source.allFinished)
                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                .controlSize(.small)
                .padding(.leading, DK.Size.icon + DK.Space.s)
                .help(Tip.Calendar.allFinished)
                .accessibilityLabel("Alle Fotos in \(name) sind bearbeitet")
        }
    }

    private func targetRow(_ tier: CurationTier, value: Binding<Int>) -> some View {
        HStack {
            DKTierBadge(tier: tier, style: .full)
            Spacer(minLength: DK.Space.s)
            Stepper(value: value, in: 0...2000) { Text(verbatim: String(value.wrappedValue)).font(DK.Font.meta) }
                .accessibilityLabel("Zielgröße \(tier.title)")
                .help(tier == .mustHave ? Tip.Calendar.targetMust : Tip.Calendar.target)
        }
    }

    // MARK: Hinweise

    @ViewBuilder private func hintRow(_ hint: CalendarInspectorHint) -> some View {
        if let run = actions.hintAction(hint) {
            Button(action: run) { hintLabel(hint, clickable: true) }
                .buttonStyle(.plain)
                .help(Tip.Calendar.showHint)
        } else {
            hintLabel(hint, clickable: false)
        }
    }

    private func hintLabel(_ hint: CalendarInspectorHint, clickable: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DK.Space.s) {
            Image(systemName: hint.isInfo ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(hint.isInfo ? DK.Feedback.info : DK.Feedback.warning)
                .frame(width: DK.Size.icon)
                .accessibilityHidden(true)
            Text(CalendarUIText.hint(hint)).foregroundStyle(DK.Text.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if clickable {
                Image(systemName: "chevron.right").font(DK.Font.micro).foregroundStyle(DK.Text.tertiary).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Knöpfe

    /// Hervorgehoben ist immer nur der nächste Schritt.
    private var footer: some View {
        let adopts = info.hasProposal || !info.isExistingProject
        let commitIsNext = info.isExistingProject || info.hasProposal
        let title = !adopts ? L("Aktualisieren") : info.isExistingProject ? L("Vorschlag übernehmen") : L("Sammlungen anlegen")
        let tip = !adopts ? Tip.Calendar.refresh : info.isExistingProject ? Tip.Calendar.adopt : Tip.Calendar.create
        return VStack(spacing: DK.Space.s) {
            if info.isSearching {
                HStack(spacing: DK.Space.s) {
                    ProgressView().controlSize(.small)
                    Text(info.progressText ?? L("Fotos werden gesucht")).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Button(action: actions.onCancel) { Text("Abbrechen").frame(maxWidth: .infinity) }
                    .help(Tip.Calendar.cancelSearch)
            } else if !info.isExistingProject {
                prominent(!commitIsNext, Button(action: actions.onSearch) { Text("Fotos suchen").frame(maxWidth: .infinity) })
                    .help(Tip.Calendar.search, disabledReason: actions.searchDisabledReason)
            }
            prominent(commitIsNext && !info.isSearching,
                      Button(action: adopts ? actions.onCreate : actions.onRefresh) { Text(title).frame(maxWidth: .infinity) })
                .help(tip, disabledReason: actions.commitDisabledReason)
        }
        .controlSize(.large)
        .padding(DK.Space.m)
    }

    @ViewBuilder private func prominent(_ on: Bool, _ button: some View) -> some View {
        if on { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    // MARK: Bausteine

    private func labeled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title).font(DK.Font.body.weight(.medium)).accessibilityHidden(true)
            Spacer(minLength: DK.Space.s)
            content().labelsHidden().fixedSize()
        }
    }

    private func section(_ title: String, summary: String, isOpen: Binding<Bool>,
                         @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DK.Space.s) {
            Button {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) { isOpen.wrappedValue.toggle() }
            } label: {
                HStack(spacing: DK.Space.s) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                        .font(DK.Font.micro).foregroundStyle(DK.Text.tertiary).frame(width: DK.Size.chevron)
                    Text(title).font(DK.Font.body.weight(.medium)).foregroundStyle(DK.Text.primary)
                    Spacer(minLength: DK.Space.s)
                    Text(summary).font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(summary)")
            .accessibilityHint(isOpen.wrappedValue ? "Zuklappen" : "Aufklappen")
            if isOpen.wrappedValue {
                VStack(alignment: .leading, spacing: DK.Space.s) { content() }
                    .padding(.leading, DK.Space.l)
            }
        }
    }
}

enum CalendarInspectorSample {
    static let sources: [CalendarDraft.Source] = ["Entwickelt", "2026-09-12 Almabtrieb",
                                                  "2026-10-03 Nebelwald im Salzkammergut", "2026-11-08 Kraniche",
                                                  "2026-12-01 Raureif", "2026-12-05 Advent"]
        .map { .init(url: URL(filePath: "/Volumes/Beispiel/\($0)"), allFinished: $0.hasPrefix("Entwickelt")) }
    static let draft = CalendarDraft(projectName: "Jahreskalender 2027", year: 2026, sources: sources)
    static let info = CalendarInspectorInfo(
        isExistingProject: true, availableYears: [2024, 2025, 2026],
        sourceCounts: [sources[0].url: 30, sources[1].url: 3, sources[2].url: 21, sources[3].url: 85],
        unreachableSources: [sources[4].url],
        findings: .init(finished: 81, markedOnly: 12, otherYears: 30),
        hints: [.emptyMonths(Array(1...8)), .tooSmall(4, .a3Landscape), .notExported(2),
                .unreachableFolders([sources[4].url]), .newPhotos(3)])
    static var actions: CalendarInspectorActions {
        var a = CalendarInspectorActions()
        a.hintAction = { hint in
            if case .unreachableFolders = hint { return nil }
            return {}
        }
        return a
    }
}

private struct CalendarInspectorPreview: View {
    @State var draft: CalendarDraft
    let info: CalendarInspectorInfo
    var body: some View {
        CalendarInspector(draft: $draft, info: info, actions: CalendarInspectorSample.actions).frame(height: 860)
    }
}

#Preview("Projekt, dunkel") {
    CalendarInspectorPreview(draft: CalendarInspectorSample.draft, info: CalendarInspectorSample.info).preferredColorScheme(.dark)
}
#Preview("Neu, hell") {
    CalendarInspectorPreview(draft: CalendarDraft(year: 2026), info: CalendarInspectorInfo()).preferredColorScheme(.light)
}
