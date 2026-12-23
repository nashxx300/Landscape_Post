import PhotoSortCore
import SwiftUI

/// Geöffnetes oder neues Kalenderprojekt: Kopf, Monats-Streifen, Stufen-Bänder und Inspektor.
struct CalendarProjectView: View {
    @Bindable var model: PhotobookModel
    @Environment(BrowserModel.self) private var browser
    @State private var showFolderImporter = false

    var body: some View {
        let all = model.tiers
        let photos = model.calendarPhotos
        let shown = model.displayed(of: all).tiers
        let order = CurationTier.allCases.flatMap { shown[$0] ?? [] }
        let tierByURL = PhotobookProjectView.tierIndex(all)
        let selection = browser.selection.selection

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PhotobookHeader(title: model.title, progress: model.progress, progressDetail: model.progressDetail,
                                redistributeDisabledReason: proposeDisabledReason,
                                redistributeTitle: L("Neu vorschlagen"), redistributeHelp: Tip.Calendar.propose,
                                onRedistribute: { model.redistribute() },
                                leading: { PhotobookProjectMenu(model: model) }, trailing: { tools })
                MissingVolumeBanner(group: model.selectedGroup)
                notice
                if isEmpty {
                    Divider().overlay(DK.Line.separator)
                    emptyState
                } else {
                    // Mit allen Leisten im kleinsten Fenster ist es noch schmaler: dann rollt der Streifen.
                    ViewThatFits(in: .horizontal) {
                        strip(all, photos: photos).frame(minWidth: CalendarMonthStrip.minWidth, idealWidth: CalendarMonthStrip.minWidth)
                        ScrollView(.horizontal) { strip(all, photos: photos).frame(width: CalendarMonthStrip.minWidth) }
                    }
                        .padding(.horizontal, DK.Space.l).padding(.bottom, DK.Space.m)
                    Divider().overlay(DK.Line.separator)
                    TierBandsView(photos: shown, targets: model.targets, expanded: $model.expandedTiers, selection: selection,
                                  totals: model.selectedMonth == nil ? nil : all.mapValues(\.count),
                                  onMoveToTier: { urls, tier in model.moveDisplayed(urls, tier) }) { url in
                        let rating = model.calendarRating(url, photos: photos)
                        PhotobookBandCell(url: url, tier: tierByURL[url] ?? .rest, stars: rating.stars, label: rating.label,
                                          isSelected: selection.contains(url), isFocused: browser.selection.focus == url,
                                          infoContent: { AnyView(PhotobookCellInfo(url: url)) })
                            // Vor Menü und Klick: Auch ein Klick auf das Abzeichen wählt das Foto.
                            .overlay { CalendarCellNote(model.calendarNotes(url, photos: photos)) }
                            .modifier(ProjectCellActions(url: url, order: order))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            ProjectSidePanel {
                CalendarInspector(draft: $model.calendarDraft, info: model.calendarInspectorInfo, actions: inspectorActions)
            }
        }
        .background(DK.Surface.canvas)
        .modifier(ProjectSelectionOrder(order: order))
        .sheet(isPresented: $model.showsCalendarSources) {
            ProjectSourcesSheet(model: model) { model.showsCalendarSources = false }
        }
        .fileImporter(isPresented: $showFolderImporter, allowedContentTypes: [.folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { model.addSources(urls) }
        }
    }

    // MARK: Kopf

    private var proposeDisabledReason: String? {
        if model.selectedGroup == nil, model.pendingTiers == nil { return Tip.Calendar.needSearch }
        return model.calendarSearchDisabledReason
    }

    @ViewBuilder private var tools: some View {
        // Neben Seitenleiste und Inspektor bleibt im kleinsten Fenster nur Platz für Symbole.
        ViewThatFits(in: .horizontal) {
            toolButtons.labelStyle(.titleAndIcon).fixedSize()
            toolButtons.labelStyle(.iconOnly).fixedSize()
        }
    }

    private var toolButtons: some View {
        HStack(spacing: DK.Space.s) {
            if let group = model.selectedGroup {
                Button { browser.startReview(group) } label: { Label("Durchsehen", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .help(Tip.Calendar.review, disabledReason: model.pendingTiers == nil ? nil : Tip.Photobook.reviewPending)
            }
            Button { browser.exportShownCalendar() } label: { Label("Ausgeben …", systemImage: "square.and.arrow.up") }
                .help(Tip.Calendar.export, disabledReason: model.calendarExportDisabledReason)
        }
    }

    // MARK: Hinweise

    @ViewBuilder private var notice: some View {
        let message = model.isAnalyzing ? nil : model.calendarNotice
        let showPending = model.pendingTiers != nil && !model.isAnalyzing
        if message != nil || showPending || model.selectedMonth != nil {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                if let message { DKBanner(.warning, message) }
                if showPending {
                    if model.selectedGroup != nil {
                        DKBanner(.info, L("Neuer Vorschlag – Stufen und Monate des Projekts sind noch unverändert."),
                                 action: (L("Verwerfen"), { model.discardPending() }), actionHelp: Tip.Photobook.discardPending)
                    } else {
                        DKBanner(.info, L("Entwurf – gespeichert wird erst mit „Sammlungen anlegen“."))
                    }
                }
                if let month = model.selectedMonth {
                    FilterChip(L("Monat: \(CalendarSlot.names[month])"), isActive: true, reset: { model.selectedMonth = nil }) {
                        Button("Monatsfilter aufheben") { model.selectedMonth = nil }
                    }
                    .help(Tip.Calendar.monthFilterChip)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DK.Space.l).padding(.bottom, DK.Space.s)
        }
    }

    private var isEmpty: Bool { model.selectedGroup == nil && model.pendingTiers == nil }

    @ViewBuilder private var emptyState: some View {
        if model.isAnalyzing {
            PhotobookSkeleton(cellSize: 120).padding(DK.Space.m).frame(maxHeight: .infinity, alignment: .top)
        } else if model.calendarDraft.sources.isEmpty {
            DKEmptyState(symbol: "calendar", title: L("Wo liegen die fertigen Fotos?"),
                         message: L("Die Sitzungen und Ordner des Jahres wählen, gern auch einen Überordner. Photo_sort sucht darin alle bearbeiteten Fotos."),
                         action: (L("Sitzungen & Ordner …"), { model.showsCalendarSources = true }),
                         secondAction: (L("Ordner hinzufügen …"), { showFolderImporter = true }))
        } else {
            DKEmptyState(symbol: "calendar", title: L("Bereit zur Suche"),
                         message: CalendarUIText.searchScope(model.projectSources) + L(" Gesucht werden fertige Dateien im Ordner „Output“ und Fotos mit grünem Etikett. Daraus entsteht ein Vorschlag für Titel und zwölf Monate."),
                         action: (L("Fotos suchen"), { model.searchCalendar() }),
                         secondAction: (L("Sitzungen & Ordner …"), { model.showsCalendarSources = true }))
        }
    }

    // MARK: Monate

    private func strip(_ tiers: [CurationTier: [URL]], photos: [String: CalendarPhoto]) -> some View {
        let slots = model.calendarSlots
        let warnings = slots.filter { _, urls in urls.contains { model.calendarNotes($0, photos: photos).contains { $0 != .new } } }
        return CalendarMonthStrip(
            slots: slots, counts: model.calendarCounts(tiers), warnings: Set(warnings.keys), selectedMonth: $model.selectedMonth,
            onAssign: { url, slot in model.assign(url, toSlot: slot) },
            onClearTitle: { if let url = slots[0]?.first { model.resetSlot(url) } },
            onOpen: { slot in
                guard let url = slots[slot]?.first else { return }
                // Geblättert wird durch die Kalenderbilder in ihrer Reihenfolge.
                browser.openProjectLoupe(at: url, in: CalendarSlot.all.flatMap { slots[$0] ?? [] })
            })
    }

    // MARK: Inspektor

    private var inspectorActions: CalendarInspectorActions {
        var a = CalendarInspectorActions()
        a.searchDisabledReason = model.calendarSearchDisabledReason
        a.commitDisabledReason = model.selectedGroup != nil && model.pendingTiers == nil
            ? model.calendarRefreshDisabledReason : model.calendarCommitDisabledReason
        // Ein gespeicherter Kalender wird nur umbenannt, nie über ein anderes Projekt geschrieben.
        a.replaceExisting = model.selectedGroup == nil ? $model.replaceExisting : nil
        a.onAddSource = { showFolderImporter = true }
        a.onPickSessions = { model.showsCalendarSources = true }
        a.onDropFolders = { model.addSources($0) }
        a.onRemoveSource = { url in model.setSources(model.calendarDraft.sources.map(\.url).filter { $0 != url }) }
        a.onClearSources = { model.removeAllSources() }
        a.onSearch = { model.searchCalendar() }
        a.onCancel = { model.cancelAnalysis() }
        a.onNameCommit = { model.commitCalendarName() }
        a.onCreate = { model.commitCollections() }
        a.onRefresh = { model.refreshCalendar() }
        a.onHelp = { HelpCenter.open(.jahreskalender) }
        a.hintAction = { model.hintAction($0) }
        return a
    }
}

/// Einträge im Kontextmenü eines Fotos, nur im Kalenderprojekt.
struct CalendarPhotoMenu: View {
    let url: URL
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let model: PhotobookModel = browser.photobook
        let current = model.calendarSlots.first { $0.value.contains(url) }?.key
        let photo = model.calendarPhotos[url.path]
        Menu("Auf Monat legen") {
            ForEach(CalendarSlot.all, id: \.self) { slot in
                Button((current == slot ? "✓ " : "") + CalendarSlot.names[slot]) { model.assign(url, toSlot: slot) }
            }
            if let assigned = model.assignedSlot(of: url) {
                Divider()
                Button(assigned == 0 ? "Nicht mehr als Titelbild" : "Zurück in den Aufnahmemonat") { model.resetSlot(url) }
            }
        }
        .help(Tip.Calendar.assignMonth)
        if let photo, photo.versions.count > 1 {
            Menu("Fassung wählen") {
                ForEach(photo.versions, id: \.self) { v in
                    Button((v.path == url.path ? "✓ " : "") + CalendarUIText.version(v)) { model.chooseVersion(v, of: url) }
                }
            }
            .help(Tip.Calendar.versions)
        }
        ExcludeFolderButton(url: url)
        Divider()
    }
}
