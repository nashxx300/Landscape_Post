import SwiftUI
import UniformTypeIdentifiers
import PhotoSortCore

/// Arbeitsbereich Fotobuch (⌘3): ohne Projekt die Projektwahl, sonst Kopf, Tages-Streifen,
/// Stufen-Bänder und der Assistent als Inspektor. Kein modaler Dialog.
struct PhotobookScreen: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        if let model = browser.photobook {
            Group {
                if model.hasProject, model.isCalendar {
                    CalendarProjectView(model: model)
                        .accessibilityHidden(browser.projectLoupe != nil)
                } else if model.hasProject {
                    PhotobookProjectView(model: model)
                        .accessibilityHidden(browser.projectLoupe != nil)
                } else {
                    PhotobookProjectChooser(model: model)
                }
            }
            .overlay {
                // Doppelklick auf eine Zelle: Lupe nur mit den Fotos des Projekts; Esc kehrt hierher zurück.
                if browser.projectLoupe != nil { ProjectLoupeOverlay() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DK.Surface.panel)
        }
    }
}

/// „Neues Fotobuch“ und „Neuer Jahreskalender“ für Menüs.
struct NewProjectButtons: View {
    let browser: BrowserModel

    var body: some View {
        Button("Neues Fotobuch", systemImage: "book.closed") { browser.startPhotobookProject() }.help(Tip.Photobook.newProject)
        Button("Neuer Jahreskalender", systemImage: "calendar") { browser.startCalendarProject() }.help(Tip.Calendar.newProject)
    }
}

/// Projekt wechseln, neu anlegen oder schließen (hinter dem Projekttitel).
struct PhotobookProjectMenu: View {
    let model: PhotobookModel
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        Menu {
            ForEach(model.projects, id: \.self) { name in
                Button(name, systemImage: browser.collectionStore.projectSymbol(name)) { model.openProject(name) }.help(Tip.Photobook.openProject)
            }
            if !model.projects.isEmpty { Divider() }
            NewProjectButtons(browser: browser)
            Divider()
            Button("Projekt schließen") { model.closeProject() }
                .help(Tip.Photobook.closeProject)
        } label: {
            Image(systemName: "chevron.down.circle")
        }
        .labelStyle(.titleAndIcon)
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(Tip.Photobook.projectPicker)
        .accessibilityLabel("Projekt wechseln")
    }
}

extension VirtualCollectionStore {
    /// Symbol eines Projekts in Listen.
    func projectSymbol(_ group: String) -> String { isCalendar(group: group) ? "calendar" : "book.closed" }
}

/// Projektwahl: vorhandene Projekte (Gruppen) und neue anlegen; ohne Projekt ein Leerzustand.
struct PhotobookProjectChooser: View {
    let model: PhotobookModel
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let projects = model.projects
        if projects.isEmpty {
            DKEmptyState(
                symbol: "book.closed",
                title: L("Noch kein Projekt"),
                message: L("Ein Projekt sucht aus den gewählten Ordnern die besten Fotos heraus und legt sie in vier Stufen ab: Must Have, Nice, Additional und Rest. Ein Jahreskalender nimmt dafür nur bearbeitete Fotos und verteilt sie auf Titel und zwölf Monate."),
                action: (L("Neues Fotobuch"), { model.startNewProject() }),
                secondAction: (L("Neuer Jahreskalender"), { model.startNewCalendar() })
            )
            .frame(maxWidth: 640)
        } else {
            VStack(alignment: .leading, spacing: DK.Space.m) {
                DKSectionHeader(L("Projekte"), count: projects.count) {
                    HStack(spacing: DK.Space.s) {
                        Button { model.startNewProject() } label: { Label("Neues Fotobuch", systemImage: "book.closed") }
                            .help(Tip.Photobook.newProject)
                        Button { model.startNewCalendar() } label: { Label("Neuer Jahreskalender", systemImage: "calendar") }
                            .help(Tip.Calendar.newProject)
                    }
                    .labelStyle(.titleAndIcon)
                }
                ScrollView {
                    VStack(spacing: DK.Space.s) {
                        ForEach(projects, id: \.self) { name in row(name) }
                    }
                }
            }
            .padding(DK.Space.xl)
            .frame(maxWidth: 560)
        }
    }

    private func row(_ name: String) -> some View {
        let cols = browser.collectionStore.collections(inGroup: name)
        return Button { model.openProject(name) } label: {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                Label(name, systemImage: browser.collectionStore.projectSymbol(name))
                    .labelStyle(.titleAndIcon)
                    .font(DK.Font.section).foregroundStyle(DK.Text.primary)
                HStack(spacing: DK.Space.m) {
                    ForEach(CurationTier.allCases, id: \.self) { tier in
                        HStack(spacing: DK.Space.xs) {
                            DKTierBadge(tier: tier, style: .symbolAndShort)
                            Text("\(cols.first { $0.tier == tier }?.items.count ?? 0)")
                                .font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DK.Space.m)
            .background(DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Projekt „\(name)“ öffnen und bearbeiten")
        .accessibilityLabel("\(browser.collectionStore.isCalendar(group: name) ? L("Jahreskalender") : L("Projekt")) \(name) öffnen")
    }
}

/// Geöffnetes oder neues Projekt.
struct PhotobookProjectView: View {
    @Bindable var model: PhotobookModel
    @Environment(BrowserModel.self) private var browser
    @State private var showFolderImporter = false
    @State private var showSessionPicker = false

    var body: some View {
        let all = model.tiers
        let shown = model.displayed(of: all)
        let tierByURL = Self.tierIndex(all)
        let order = CurationTier.allCases.flatMap { shown.tiers[$0] ?? [] }
        let totals = Dictionary(uniqueKeysWithValues: CurationTier.allCases.map { ($0, all[$0]?.count ?? 0) })
        let selection = browser.selection.selection
        let hasPhotos = !order.isEmpty

        PhotobookWorkspaceView(
            title: model.title,
            progress: model.progress,
            progressDetail: model.progressDetail,
            days: model.dayEntries,
            selectedDay: $model.selectedDay,
            photos: shown.tiers,
            totals: (model.selectedDay != nil || model.stacksCollapsed) ? totals : nil,
            targets: model.targets,
            expandedTiers: $model.expandedTiers,
            selection: selection,
            draft: $model.draft,
            result: model.resultSummary,
            actions: inspectorActions,
            isLoading: model.isAnalyzing && !hasPhotos,
            redistributeDisabledReason: model.folders.isEmpty ? L("Zuerst mindestens einen Quellordner hinzufügen") : nil,
            onRedistribute: { model.redistribute() },
            onMoveToTier: { urls, tier in model.moveDisplayed(urls, tier) },
            headerLeading: { PhotobookProjectMenu(model: model) },
            headerTrailing: { headerTools },
            notice: {
                MissingVolumeBanner(group: model.selectedGroup)
                notice
            }
        ) { url in
            PhotobookBandCell(
                url: url,
                tier: tierByURL[url] ?? .rest,
                stars: browser.ratingsByURL[url]?.stars ?? model.recordStars[url] ?? 0,
                label: browser.ratingsByURL[url]?.label,
                isSelected: selection.contains(url),
                isFocused: browser.selection.focus == url,
                hiddenCount: shown.hidden[url] ?? 0,
                onToggleStack: { toggleStack(url) },
                infoContent: { AnyView(PhotobookCellInfo(url: url)) }
            )
            .modifier(ProjectCellActions(url: url, order: order))
        }
        .modifier(ProjectSelectionOrder(order: order))
        .sheet(isPresented: $showSessionPicker) {
            ProjectSourcesSheet(model: model) { showSessionPicker = false }
        }
        .fileImporter(isPresented: $showFolderImporter, allowedContentTypes: [.folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { model.addSources(urls) }
        }
    }

    static func tierIndex(_ tiers: [CurationTier: [URL]]) -> [URL: CurationTier] {
        var out: [URL: CurationTier] = [:]
        for (t, urls) in tiers { for u in urls { out[u] = t } }
        return out
    }

    private func toggleStack(_ url: URL) {
        guard let key = model.result?.clustersByURL[url]?.first else { return }
        if model.expandedStacks.contains(key) { model.expandedStacks.remove(key) } else { model.expandedStacks.insert(key) }
    }

    private var inspectorActions: PhotobookInspectorActions {
        var a = PhotobookInspectorActions()
        a.projectName = $model.projectName
        a.nameWarning = model.nameCollides ? L("Ein anderes Projekt heißt schon so.") : nil
        a.isAnalyzing = model.isAnalyzing
        a.analyzeDisabledReason = model.analyzeDisabledReason
        let editing = model.selectedGroup != nil
        a.createTitle = editing ? L("Sammlungen aktualisieren") : L("Sammlungen anlegen")
        a.createTooltip = editing ? Tip.Wizard.updateProject : Tip.Wizard.createCollections
        a.createDisabledReason = model.createDisabledReason
        a.replaceExisting = $model.replaceExisting
        a.editingNote = model.selectedGroup != nil ? Tip.Photobook.editingNote : nil
        a.skipTrashAndOutput = Binding(get: { model.skipSessionTrashAndOutput }, set: { model.setSkipSessionTrashAndOutput($0) })
        a.photoDateBounds = model.photoDateBounds
        a.photosWithoutDate = model.photosWithoutDate
        a.automaticPhoneShare = model.result?.automaticPhoneShare
        a.excludedFolders = model.photobookExcluded
        a.onPickSessions = { showSessionPicker = true }
        a.onClearSources = { model.removeAllSources() }
        a.onDropFolders = { model.addSources($0) }
        a.onAddSource = { showFolderImporter = true }
        a.onRemoveSource = { model.removeSource(named: $0) }
        a.onAnalyze = { model.analyze() }
        a.onCancel = { model.cancelAnalysis() }
        a.onCreate = { model.commitCollections() }
        a.onHelp = { HelpCenter.open(.assistent) }
        return a
    }

    @ViewBuilder private var headerTools: some View {
        if let group = model.selectedGroup {
            Button { browser.startReview(group) } label: { Label("Durchsehen", systemImage: "play.fill").labelStyle(.titleAndIcon) }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .help(Tip.Photobook.review, disabledReason: model.pendingTiers == nil ? nil : Tip.Photobook.reviewPending)
            Button { browser.exportPhotobook(group: group) } label: {
                Label("Ausgeben …", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
            }
            .fixedSize()
            .help(Tip.Photobook.export, disabledReason: model.pendingTiers != nil ? Tip.Photobook.exportPending
                  : (model.tiers[.mustHave] ?? []).isEmpty ? Tip.Photobook.exportEmpty : nil)
        }
        stackToggle
    }

    private var stackToggle: some View {
        Toggle(isOn: $model.stacksCollapsed) {
            Label("Stapel", systemImage: "square.stack")
        }
        .toggleStyle(.button)
        .help(Tip.Photobook.stacks + browser.keyHint(.toggleStacks), disabledReason: model.result == nil ? Tip.Photobook.needAnalysis
              : (model.result?.clustersByURL.isEmpty ?? true) ? Tip.Photobook.noClusters : nil)
    }

    @ViewBuilder private var notice: some View {
        let showPending = model.pendingTiers != nil && !model.isAnalyzing
        if showPending || model.selectedDay != nil {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                if showPending {
                    if model.selectedGroup != nil {
                        DKBanner(.info, L("Neuer Vorschlag – die gespeicherten Sammlungen sind noch unverändert."),
                                 action: (L("Verwerfen"), { model.discardPending() }), actionHelp: Tip.Photobook.discardPending)
                    } else {
                        DKBanner(.info, L("Entwurf – die Sammlungen entstehen erst mit „Sammlungen anlegen“."))
                    }
                }
                if let day = model.selectedDay {
                    HStack {
                        FilterChip(L("Tag: \(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"),
                                   isActive: true, reset: { model.selectedDay = nil }) {
                            Button("Tagesfilter aufheben") { model.selectedDay = nil }
                        }
                        .help(Tip.Photobook.dayFilterChip)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, DK.Space.l).padding(.bottom, DK.Space.s)
        }
    }
}

/// Kontextmenü, Auswahl und Lupe einer Zelle in den Stufen-Bändern.
struct ProjectCellActions: ViewModifier {
    let url: URL
    /// Fotos in Bandreihenfolge, für die Lupe.
    let order: [URL]
    @Environment(BrowserModel.self) private var browser

    func body(content: Content) -> some View {
        content
            .contextMenu { PhotoContextMenu(photo: browser.projectLoupeInfo(for: url), inProject: true) }
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                browser.selection.select(only: url)
                browser.openProjectLoupe(at: url, in: order)
            })
            .onTapGesture {
                browser.requestGridFocus()
                var m: SelectionModel.ClickModifiers = []
                let mods = NSEvent.modifierFlags
                if mods.contains(.command) { m.insert(.command) }
                if mods.contains(.shift) { m.insert(.shift) }
                browser.selection.click(url, modifiers: m)
            }
    }
}

/// Reihenfolge für Pfeiltasten, ⇧-Klick und die Projekt-Lupe.
struct ProjectSelectionOrder: ViewModifier {
    let order: [URL]
    @Environment(BrowserModel.self) private var browser

    func body(content: Content) -> some View {
        content
            .onAppear { browser.selection.order = order }
            .onChange(of: order) { _, new in
                // Bei offener Projekt-Lupe bleibt die Reihenfolge der Lupe in Takt (z. B. nach ⌥1–⌥4 in der Lupe).
                if browser.projectLoupe != nil { browser.projectLoupe?.urls = new }
                browser.selection.order = new
            }
    }
}

/// Zelle der Stufen-Bänder: die gemeinsame `ThumbCell` mit Stufen-Abzeichen, Stapel-Zähler (`+n` → Stapelgröße) und Auswahlrahmen.
/// Liest nur reine Werte, damit ein Band mit vielen Zellen bei einer Änderung nicht komplett neu rechnet.
struct PhotobookBandCell: View, Equatable {
    let url: URL
    let tier: CurationTier
    let stars: Int
    var label: String?
    let isSelected: Bool
    var isFocused = false
    var hiddenCount = 0
    var onToggleStack: () -> Void = {}
    /// Inhalt des Info-Popovers (ⓘ beim Hover); nicht Teil der Gleichheit.
    var infoContent: (() -> AnyView)?
    @State private var hover = false
    @State private var infoOpen = false

    static func == (a: Self, b: Self) -> Bool {
        a.url == b.url && a.tier == b.tier && a.stars == b.stars && a.label == b.label && a.isSelected == b.isSelected
            && a.isFocused == b.isFocused && a.hiddenCount == b.hiddenCount
    }

    /// Zellmodell der Bänder (Stufe, Sterne, Stapelgröße).
    static func model(url: URL, tier: CurationTier, stars: Int, label: String?, hiddenCount: Int) -> ThumbCellModel {
        ThumbCellModel(id: url.path, title: url.lastPathComponent, image: .file(url, pixels: 320),
                       rating: stars, label: label, tier: tier, stackCount: hiddenCount > 0 ? hiddenCount + 1 : 1)
    }

    var body: some View {
        var s: ThumbCellState = []
        if hover { s.insert(.hovered) }
        if isSelected { s.insert(.selected) }
        if isFocused { s.insert(.focused) }
        if infoOpen { s.insert(.infoOpen) }
        return ThumbCell(model: Self.model(url: url, tier: tier, stars: stars, label: label, hiddenCount: hiddenCount),
                         state: s, onInfo: infoContent == nil ? nil : { infoOpen.toggle() },
                         onToggleStack: hiddenCount > 0 ? onToggleStack : nil)
            .popover(isPresented: $infoOpen, arrowEdge: .trailing) { infoContent?() }
            .onHover { hover = $0 }
            .help(url.lastPathComponent)
            .accessibilityLabel("\(url.lastPathComponent), \(tier.title)\(stars > 0 ? L(", \(stars) Sterne") : "")\(hiddenCount > 0 ? L(", Stapel mit \(hiddenCount) weiteren") : "")")
    }
}
