import SwiftUI
import PhotoSortCore

/// Schlanker Wertetyp mit den Projekt-Einstellungen des Fotobuch-Arbeitsbereichs.
/// Bewusst unabhängig von `CurationOptions` und den Modellen der Integration; die Abbildung erfolgt später dort.
public struct PhotobookSettingsDraft: Equatable, Sendable {
    public struct Source: Equatable, Sendable, Identifiable {
        public var name: String
        public var photoCount: Int
        public var id: String { name }
        public init(name: String, photoCount: Int) { self.name = name; self.photoCount = photoCount }
    }

    // Quellen
    public var sources: [Source]
    public var includeSubfolders: Bool
    public var excludeVideos: Bool
    // Zeitraum
    public var limitToDateRange: Bool
    public var dateRangeStart: Date
    public var dateRangeEnd: Date
    public var keepPhotosWithoutDate: Bool
    // Zielgrößen
    public var mustHaveTarget: Int
    public var niceTarget: Int
    public var additionalTarget: Int
    // Handyfotos
    public var phoneShareAutomatic: Bool
    public var phoneShare: Double
    // Regeln
    public var balanceByDay: Bool
    public var clusterSimilarMotifs: Bool
    public var respectRatings: Bool
    public var preferFaces: Bool
    public var utilityToRest: Bool
    public var preferRAWOverJPEG: Bool

    public init(sources: [Source] = [], includeSubfolders: Bool = true, excludeVideos: Bool = true,
                limitToDateRange: Bool = false, dateRangeStart: Date = .now, dateRangeEnd: Date = .now,
                keepPhotosWithoutDate: Bool = true,
                mustHaveTarget: Int = 80, niceTarget: Int = 150, additionalTarget: Int = 250,
                phoneShareAutomatic: Bool = true, phoneShare: Double = 0.25,
                balanceByDay: Bool = true, clusterSimilarMotifs: Bool = true, respectRatings: Bool = true,
                preferFaces: Bool = true, utilityToRest: Bool = true, preferRAWOverJPEG: Bool = true) {
        self.sources = sources
        self.includeSubfolders = includeSubfolders
        self.excludeVideos = excludeVideos
        self.limitToDateRange = limitToDateRange
        self.dateRangeStart = dateRangeStart
        self.dateRangeEnd = dateRangeEnd
        self.keepPhotosWithoutDate = keepPhotosWithoutDate
        self.mustHaveTarget = mustHaveTarget
        self.niceTarget = niceTarget
        self.additionalTarget = additionalTarget
        self.phoneShareAutomatic = phoneShareAutomatic
        self.phoneShare = phoneShare
        self.balanceByDay = balanceByDay
        self.clusterSimilarMotifs = clusterSimilarMotifs
        self.respectRatings = respectRatings
        self.preferFaces = preferFaces
        self.utilityToRest = utilityToRest
        self.preferRAWOverJPEG = preferRAWOverJPEG
    }

    var activeRuleCount: Int {
        [balanceByDay, clusterSimilarMotifs, respectRatings, preferFaces, utilityToRest, preferRAWOverJPEG]
            .filter { $0 }.count
    }
    static let ruleCount = 6

    struct Targets: Equatable, Sendable {
        var must, nice, additional: Int
        var total: Int { must + nice + additional }

        /// Startwerte eines neuen Projekts.
        static let standard = Targets(must: 80, nice: 150, additional: 250)

        /// Passende Zielgrößen: 15, 20 und 25 % der Fotos, höchstens die Startwerte. Ab 1000 Fotos gelten also diese.
        static func fitting(photoCount n: Int) -> Targets {
            func share(_ part: Double, _ limit: Int) -> Int {
                let raw = Double(max(n, 0)) * part
                let nice = raw < 20 ? Int(raw.rounded()) : Int((raw / 5).rounded()) * 5
                return min(max(nice, n > 0 ? 1 : 0), limit)
            }
            return Targets(must: share(0.15, standard.must), nice: share(0.2, standard.nice), additional: share(0.25, standard.additional))
        }
    }

    var photoCount: Int { sources.reduce(0) { $0 + $1.photoCount } }
    var targets: Targets {
        get { Targets(must: mustHaveTarget, nice: niceTarget, additional: additionalTarget) }
        set { (mustHaveTarget, niceTarget, additionalTarget) = (newValue.must, newValue.nice, newValue.additional) }
    }
}

/// Zahlen des letzten Analyse-Ergebnisses (Abschnitt ERGEBNIS).
public struct PhotobookResultSummary: Equatable, Sendable {
    public var totalIncluded: Int
    public var phonePhotoCount: Int
    public var phoneMustHave: Int
    public var phoneNice: Int
    public var phoneAdditional: Int
    public var excludedByDate: Int
    public var utilityCount: Int
    public var clusterCount: Int

    public init(totalIncluded: Int, phonePhotoCount: Int, phoneMustHave: Int, phoneNice: Int,
                phoneAdditional: Int, excludedByDate: Int, utilityCount: Int, clusterCount: Int) {
        self.totalIncluded = totalIncluded
        self.phonePhotoCount = phonePhotoCount
        self.phoneMustHave = phoneMustHave
        self.phoneNice = phoneNice
        self.phoneAdditional = phoneAdditional
        self.excludedByDate = excludedByDate
        self.utilityCount = utilityCount
        self.clusterCount = clusterCount
    }
}

/// Bedienung des Inspektors: Projektname, Quellen und die beiden Hauptknöpfe. Ohne Aktionen zeigt der Inspektor nur Felder.
public struct PhotobookInspectorActions {
    public var projectName: Binding<String>?
    public var nameWarning: String?
    public var isAnalyzing = false
    public var analyzeDisabledReason: String?
    public var createTitle = L("Sammlungen anlegen")
    public var createTooltip = Tip.Wizard.createCollections
    public var createDisabledReason: String?
    public var onAddSource: () -> Void = {}
    public var onRemoveSource: (String) -> Void = { _ in }
    public var onAnalyze: () -> Void = {}
    public var onCancel: () -> Void = {}
    public var onCreate: () -> Void = {}
    public var onHelp: () -> Void = {}
    /// Sitzungs-Papierkorb und Output überspringen.
    public var skipTrashAndOutput: Binding<Bool>?
    /// Erscheint nur bei Namensgleichheit (`nameWarning`): vorhandenes Projekt ersetzen.
    public var replaceExisting: Binding<Bool>?
    public var editingNote: String?
    /// EXIF-Bereich der analysierten Fotos und Zahl der Fotos ohne Datum (nach einer Analyse).
    public var photoDateBounds: ClosedRange<Date>?
    public var photosWithoutDate = 0
    /// Automatisch ermittelter Handy-Anteil (Startwert, wenn man auf „manuell“ wechselt).
    public var automaticPhoneShare: Double?
    public var excludedFolders: [URL] = []
    public var onPickSessions: () -> Void = {}
    public var onClearSources: () -> Void = {}
    public var onDropFolders: ([URL]) -> Void = { _ in }
    public init() {}
}

/// Abschnitte des Inspektors; der Einklappzustand wird als kommaseparierte Liste gespeichert.
enum PhotobookInspectorField: String, CaseIterable, Hashable {
    case sources, range, targets, phone, rules

    static let defaultOpen: Set<PhotobookInspectorField> = [.sources, .targets]

    static func encode(_ set: Set<PhotobookInspectorField>) -> String {
        allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")
    }

    /// Unbekannte Einträge (ältere/neuere Version) werden ignoriert; leerer Text = alles zugeklappt.
    static func decode(_ raw: String) -> Set<PhotobookInspectorField> {
        Set(raw.split(separator: ",").compactMap { PhotobookInspectorField(rawValue: String($0)) })
    }
}

/// Inspektor rechts im Fotobuch-Arbeitsbereich: PROJEKT (aufklappbare Felder) und ERGEBNIS.
public struct PhotobookInspector: View {
    @Binding public var draft: PhotobookSettingsDraft
    public let result: PhotobookResultSummary?
    public let actions: PhotobookInspectorActions?

    typealias Field = PhotobookInspectorField
    /// Einklappzustand der Abschnitte, bleibt zwischen Starts erhalten.
    @AppStorage("photobook.inspector.openSections") private var openRaw = PhotobookInspectorField.encode(PhotobookInspectorField.defaultOpen)
    private var open: Set<Field> {
        get { Field.decode(openRaw) }
        nonmutating set { openRaw = Field.encode(newValue) }
    }
    @State private var dropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(draft: Binding<PhotobookSettingsDraft>, result: PhotobookResultSummary?,
                actions: PhotobookInspectorActions? = nil) {
        self._draft = draft
        self.result = result
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            fields
            if let actions {
                Divider().overlay(DK.Line.separator)
                footer(actions)
            }
        }
        .background(DK.Surface.panel)
    }

    private func footer(_ a: PhotobookInspectorActions) -> some View {
        VStack(spacing: DK.Space.s) {
            if a.isAnalyzing {
                Button(action: a.onCancel) { Text("Analyse abbrechen").frame(maxWidth: .infinity) }
                    .help(Tip.Photobook.cancelAnalysis)
            } else {
                Button(action: a.onAnalyze) { Text("Analysieren").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .help(Tip.Photobook.analyze, disabledReason: a.analyzeDisabledReason)
            }
            Button(action: a.onCreate) { Text(a.createTitle).frame(maxWidth: .infinity) }
                .help(a.createTooltip, disabledReason: a.createDisabledReason)
        }
        .controlSize(.large)
        .padding(DK.Space.m)
    }

    private var fields: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DK.Space.m) {
                DKSectionHeader(L("Projekt")) {
                    HStack(spacing: DK.Space.s) {
                        let allClosed = open.isEmpty
                        Button {
                            withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                                open = allClosed ? Set(Field.allCases) : []
                            }
                        } label: {
                            Image(systemName: allClosed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                        }
                        .buttonStyle(.borderless)
                        .help(allClosed ? Tip.Photobook.expandAll : Tip.Photobook.collapseAll)
                        .accessibilityLabel(allClosed ? "Alle aufklappen" : "Alle zuklappen")
                        if let actions {
                            Button(action: actions.onHelp) { Image(systemName: "questionmark.circle") }
                                .buttonStyle(.borderless)
                                .help(Tip.Photobook.help)
                                .accessibilityLabel("Hilfe zum Assistenten")
                        }
                    }
                }
                if let name = actions?.projectName {
                    TextField("Projektname", text: name)
                        .textFieldStyle(.roundedBorder)
                        .help(Tip.Photobook.projectName)
                    if let warning = actions?.nameWarning {
                        DKBanner(.warning, warning)
                        if let replace = actions?.replaceExisting {
                            Toggle("Bestehendes Projekt ersetzen", isOn: replace)
                                .help(Tip.Photobook.replaceExisting)
                        }
                    }
                    if let note = actions?.editingNote {
                        Text(note).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    }
                }
                field(.sources, L("Quellen"), summary: "\(draft.sources.count) · \(draft.sources.map(\.photoCount).reduce(0, +))") {
                    ForEach(draft.sources) { s in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(DK.Text.secondary)
                            Text(s.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: DK.Space.s)
                            Text("\(s.photoCount)").font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                            if let actions {
                                Button { actions.onRemoveSource(s.name) } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                                    .help(Tip.Photobook.removeSource)
                                    .accessibilityLabel("Quelle \(s.name) entfernen")
                            }
                        }
                    }
                    if let actions {
                        VStack(alignment: .leading, spacing: DK.Space.s) {
                            Button(action: actions.onPickSessions) { Label("Sitzungen & Ordner …", systemImage: "rectangle.stack.badge.plus") }
                                .help(Tip.Photobook.pickSessions)
                            HStack(spacing: DK.Space.s) {
                                Button(action: actions.onAddSource) { Label("Handy / Ordner …", systemImage: "folder.badge.plus") }
                                    .help(Tip.Photobook.addSource)
                                Spacer(minLength: 0)
                                if draft.sources.count > 1 {
                                    Button("Leeren", action: actions.onClearSources)
                                        .help(Tip.Wizard.clearSources)
                                }
                            }
                            ExcludedFoldersNote(folders: actions.excludedFolders)
                        }
                        .controlSize(.small)
                    }
                    Toggle("Unterordner einbeziehen", isOn: $draft.includeSubfolders)
                        .help(Tip.Wizard.includeSubfolders)
                    if let skip = actions?.skipTrashAndOutput {
                        Toggle("Papierkorb & Output überspringen", isOn: skip)
                            .help(Tip.Wizard.skipTrashOutput)
                    }
                    Toggle("Videos ausschließen", isOn: $draft.excludeVideos)
                        .help(Tip.Wizard.excludeVideos)
                }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: DK.Radius.control)
                            .stroke(DK.State.accent, lineWidth: DK.Size.borderThick)
                    }
                }
                .onDrop(of: FolderDrop.types, isTargeted: $dropTargeted) { providers in
                    guard let actions else { return false }
                    return FolderDrop.load(providers) { actions.onDropFolders($0) }
                }
                field(.range, L("Zeitraum"),
                      summary: draft.limitToDateRange
                        ? "\(draft.dateRangeStart.formatted(.dateTime.day().month(.twoDigits)))–\(draft.dateRangeEnd.formatted(.dateTime.day().month(.twoDigits)))"
                        : L("alle")) {
                    Toggle("Nur Fotos aus diesem Zeitraum", isOn: $draft.limitToDateRange)
                        .help(Tip.Wizard.dateRange)
                    if draft.limitToDateRange {
                        DatePicker("Von", selection: Binding(
                            get: { draft.dateRangeStart },
                            set: { draft.dateRangeStart = $0; if draft.dateRangeEnd < $0 { draft.dateRangeEnd = $0 } }
                        ), displayedComponents: .date)
                        DatePicker("Bis", selection: Binding(
                            get: { draft.dateRangeEnd },
                            set: { draft.dateRangeEnd = $0; if draft.dateRangeStart > $0 { draft.dateRangeStart = $0 } }
                        ), displayedComponents: .date)
                        Toggle("Fotos ohne EXIF-Datum behalten", isOn: $draft.keepPhotosWithoutDate)
                            .help(Tip.Wizard.keepUndated)
                        if let bounds = actions?.photoDateBounds {
                            HStack {
                                Text("Aufnahmen: \(bounds.lowerBound.formatted(.dateTime.day().month(.twoDigits).year())) – \(bounds.upperBound.formatted(.dateTime.day().month(.twoDigits).year()))")
                                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                                Spacer(minLength: DK.Space.s)
                                Button("Gesamt") {
                                    draft.dateRangeStart = bounds.lowerBound
                                    draft.dateRangeEnd = bounds.upperBound
                                }
                                .controlSize(.mini)
                                .help(Tip.Wizard.fullRange)
                            }
                            if let n = actions?.photosWithoutDate, n > 0 {
                                Text("\(n) Fotos ohne EXIF-Datum (\(draft.keepPhotosWithoutDate ? L("behalten") : L("ausgeschlossen")))")
                                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                            }
                        } else {
                            Text("Der Zeitraum wirkt nach der Analyse.")
                                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                        }
                    }
                }
                field(.targets, L("Zielgrößen"),
                      summary: "\(draft.mustHaveTarget)/\(draft.niceTarget)/\(draft.additionalTarget)") {
                    HStack(spacing: DK.Space.xs) {
                        presetButton(L("Kompakt"), 60, 100, 150)
                        presetButton(L("Fotobuch"), 100, 180, 300)
                        presetButton(L("Große Reise"), 150, 250, 400)
                    }
                    let count = draft.photoCount, fitting = PhotobookSettingsDraft.Targets.fitting(photoCount: count)
                    if count > 0, draft.targets.total > count, draft.targets != fitting {
                        VStack(alignment: .leading, spacing: DK.Space.xs) {
                            Text("Die Ziele ergeben \(draft.targets.total) Fotos, in den Quellen liegen nur \(count).")
                                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Anpassen auf \(fitting.must) / \(fitting.nice) / \(fitting.additional)") { draft.targets = fitting }
                                .controlSize(.small)
                                .help(Tip.Photobook.fitTargets)
                        }
                    }
                    targetRow(.mustHave, value: $draft.mustHaveTarget)
                    targetRow(.nice, value: $draft.niceTarget)
                    targetRow(.additional, value: $draft.additionalTarget)
                }
                field(.phone, L("Handyfotos"),
                      summary: draft.phoneShareAutomatic ? L("auto") : draft.phoneShare.formatted(.percent.precision(.fractionLength(0)))) {
                    Toggle("Anteil automatisch (nach Motiven)", isOn: Binding(
                        get: { draft.phoneShareAutomatic },
                        set: { auto in
                            draft.phoneShareAutomatic = auto
                            // Beim Wechsel auf „manuell“ mit dem automatischen Wert starten (auf 5 % gerundet).
                            if !auto, let a = actions?.automaticPhoneShare { draft.phoneShare = (a * 20).rounded() / 20 }
                        }
                    ))
                    .help(Tip.Photobook.phoneAuto)
                    if !draft.phoneShareAutomatic {
                        HStack(spacing: DK.Space.s) {
                            Slider(value: $draft.phoneShare, in: 0...0.8, step: 0.05)
                                .accessibilityLabel("Handyfoto-Anteil")
                                .help(Tip.Wizard.phoneShare)
                            Text(draft.phoneShare.formatted(.percent.precision(.fractionLength(0))))
                                .font(DK.Font.meta).frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                field(.rules, L("Regeln"), summary: "\(draft.activeRuleCount)/\(PhotobookSettingsDraft.ruleCount)") {
                    Toggle("Urlaubstage gleichmäßig abdecken", isOn: $draft.balanceByDay)
                        .help(Tip.Wizard.coverDays)
                    HStack(spacing: DK.Space.xs) {
                        Toggle("Ähnliche Motive bündeln", isOn: $draft.clusterSimilarMotifs)
                            .help(Tip.Wizard.bundleSimilar)
                        InfoButton(Tip.Wizard.bundleSimilarInfo) { HelpCenter.open(.assistent) }
                    }
                    HStack(spacing: DK.Space.xs) {
                        Toggle("Bestehende Sterne respektieren", isOn: $draft.respectRatings)
                            .help(Tip.Wizard.respectStars)
                        InfoButton(Tip.Wizard.respectStarsInfo) { HelpCenter.open(.assistent) }
                    }
                    Toggle("Personen bevorzugen", isOn: $draft.preferFaces)
                        .help(Tip.Wizard.preferFaces)
                    Toggle("Screenshots & Belege nach Rest", isOn: $draft.utilityToRest)
                        .help(Tip.Wizard.excludeJunk)
                    Toggle("Kamera-RAW vor Handyfoto", isOn: $draft.preferRAWOverJPEG)
                        .help(Tip.Photobook.preferRAW)
                }

                Divider().overlay(DK.Line.separator)
                DKSectionHeader(L("Ergebnis"))
                resultBlock
            }
            .font(DK.Font.body)
            .padding(DK.Space.m)
        }
    }

    private func presetButton(_ title: String, _ must: Int, _ nice: Int, _ additional: Int) -> some View {
        Button(title) {
            draft.mustHaveTarget = must
            draft.niceTarget = nice
            draft.additionalTarget = additional
        }
        .controlSize(.mini)
        .help(Tip.Wizard.preset(name: title, must: must, nice: nice, additional: additional))
    }

    private func targetRow(_ tier: CurationTier, value: Binding<Int>) -> some View {
        HStack {
            DKTierBadge(tier: tier, style: .full)
            Spacer(minLength: DK.Space.s)
            Stepper(value: value, in: 0...2000, step: value.wrappedValue < 30 ? 1 : 10) {
                Text("\(value.wrappedValue)").font(DK.Font.meta)
            }
            .accessibilityLabel("Zielgröße \(tier.title)")
            .help(Tip.Wizard.tierTarget)
        }
    }

    private func field<Content: View>(_ key: Field, _ title: String, summary: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        let isOpen = open.contains(key)
        return VStack(alignment: .leading, spacing: DK.Space.s) {
            Button {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                    if isOpen { open.remove(key) } else { open.insert(key) }
                }
            } label: {
                HStack(spacing: DK.Space.s) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .font(DK.Font.micro).foregroundStyle(DK.Text.tertiary).frame(width: 12)
                    Text(title).font(DK.Font.body.weight(.medium)).foregroundStyle(DK.Text.primary)
                    Spacer(minLength: DK.Space.s)
                    Text(summary).font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(summary)")
            .accessibilityHint(isOpen ? "Zuklappen" : "Aufklappen")
            if isOpen {
                VStack(alignment: .leading, spacing: DK.Space.s, content: content)
                    .padding(.leading, DK.Space.l)
            }
        }
    }

    @ViewBuilder private var resultBlock: some View {
        if let r = result {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                row(L("Berücksichtigt"), "\(r.totalIncluded)")
                row(L("Handyfotos"), "\(r.phonePhotoCount)")
                HStack(spacing: DK.Space.m) {
                    phoneTier(.mustHave, r.phoneMustHave)
                    phoneTier(.nice, r.phoneNice)
                    phoneTier(.additional, r.phoneAdditional)
                }
                .accessibilityElement(children: .combine)
                row(L("Außerhalb Zeitraum"), "\(r.excludedByDate)")
                row(L("Screenshots & Belege"), "\(r.utilityCount)")
                row(L("Motiv-Bündel"), "\(r.clusterCount)")
            }
        } else {
            Text("Noch keine Analyse – „Analysieren“ starten.")
                .foregroundStyle(DK.Text.secondary)
        }
    }

    private func phoneTier(_ tier: CurationTier, _ n: Int) -> some View {
        HStack(spacing: DK.Space.xs) {
            DKTierBadge(tier: tier, style: .symbolAndShort)
            Text("\(n)").font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(DK.Text.secondary)
            Spacer(minLength: DK.Space.s)
            Text(value).font(DK.Font.meta).foregroundStyle(DK.Text.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

enum PhotobookInspectorSample {
    static var draft: PhotobookSettingsDraft {
        let cal = Calendar.current
        return PhotobookSettingsDraft(
            sources: [.init(name: "Madeira/Kamera", photoCount: 2210),
                      .init(name: "Madeira/Handy", photoCount: 1117),
                      .init(name: "Madeira/Drohne", photoCount: 200)],
            limitToDateRange: true,
            dateRangeStart: cal.date(from: DateComponents(year: 2026, month: 11, day: 14))!,
            dateRangeEnd: cal.date(from: DateComponents(year: 2026, month: 11, day: 24))!,
            mustHaveTarget: 100, niceTarget: 180, additionalTarget: 300)
    }
    static let result = PhotobookResultSummary(totalIncluded: 3527, phonePhotoCount: 1117, phoneMustHave: 38,
                                               phoneNice: 71, phoneAdditional: 96, excludedByDate: 412,
                                               utilityCount: 85, clusterCount: 640)
}

private struct PhotobookInspectorPreview: View {
    @State private var draft = PhotobookInspectorSample.draft
    var body: some View {
        PhotobookInspector(draft: $draft, result: PhotobookInspectorSample.result)
            .frame(width: 300, height: 640)
    }
}

#Preview("Dunkel") { PhotobookInspectorPreview().preferredColorScheme(.dark) }
