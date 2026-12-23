import PhotoSortCore
import SwiftUI

/// Statusleiste (24 pt): Status-Text, Anzahl/Auswahl, aktiver Filter, laufende Aufgaben, Miniaturgröße.
struct StatusBar: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection
    @Environment(FilterState.self) private var filter
    @Environment(ActivityCenter.self) private var activity
    @State private var showTasks = false

    var body: some View {
        @Bindable var browser = browser
        HStack(spacing: DK.Space.m) {
            if browser.workspace == .import {
                Text(importStatus)
                    .lineLimit(1)
                    .foregroundStyle(DK.Text.secondary)
                    .layoutPriority(-1)
            } else {
                Text(browser.status)
                    .lineLimit(1)
                    .foregroundStyle(DK.Text.secondary)
                    .layoutPriority(-1)

                if !browser.photos.isEmpty {
                    Text(counts)
                        .foregroundStyle(DK.Text.secondary)
                        .accessibilityLabel(counts)
                }

                if filter.isFiltered {
                    Button { filter.resetFilters() } label: {
                        Label("Filter: \(filterSummary)", systemImage: "xmark")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderless)
                    .help(Tip.Browser.resetFilter)
                }
            }

            Spacer(minLength: 0)

            if let task = activity.tasks.first {
                Button { showTasks.toggle() } label: {
                    HStack(spacing: DK.Space.xs) {
                        taskProgress(task)
                        Text(activity.tasks.count > 1 ? "\(task.title) (+\(activity.tasks.count - 1))" : task.title)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.borderless)
                .help(Tip.Browser.activity)
                .popover(isPresented: $showTasks) { tasksPopover }
            }

            if browser.workspace != .import {
                Slider(value: $browser.thumbSize, in: DKShell.thumbRange, step: DKShell.thumbStep) {
                    Text("Größe")
                } minimumValueLabel: {
                    Image(systemName: "square.grid.3x3")
                } maximumValueLabel: {
                    Image(systemName: "square.grid.2x2")
                }
                .controlSize(.mini)
                .frame(width: DKShell.thumbSliderWidth + DK.Space.xxl * 2)
                .help(Tip.Browser.thumbSize)
            }
        }
        .font(DK.Font.micro)
        .padding(.horizontal, DK.Space.m)
        .frame(height: DKShell.statusBarHeight)
        .background(DK.Surface.panel)
    }

    private var importStatus: String {
        let model = browser.importer
        guard model.source != nil else { return L("Keine Quelle gewählt") }
        guard let infos = model.cachedInfos else { return L("Lese Aufnahmen …") }
        let base = L("\(infos.count) auf Quelle · \(model.selectedURLs.count) ausgewählt")
        guard let plan = model.plan else { return base }
        return L("\(base) · \(plan.toCopy) zum Import")
    }

    private var counts: String {
        let total = browser.photos.count
        let visible = browser.visiblePhotos.count
        let base = visible == total ? BrowserModel.fotos(total) : L("\(visible) von \(BrowserModel.fotos(total))")
        let n = selection.selection.count
        return n > 0 ? L("\(base) · \(n) ausgewählt") : base
    }

    private var filterSummary: String {
        var parts: [String] = []
        if filter.starsFilter != IngestSettings.allStars { parts.append(L("Sterne")) }
        if let label = filter.labelFilter { parts.append(Rating.title(ofLabel: label)) }
        if filter.fileTypes != .all { parts.append(filter.fileTypes.title) }
        let query = filter.searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { parts.append(L("„\(query)“")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func taskProgress(_ task: ActivityTask) -> some View {
        if let p = task.progress {
            ProgressView(value: p).progressViewStyle(.linear).frame(width: DK.Space.xxl * 2)
        } else {
            ProgressView().controlSize(.mini)
        }
    }

    private var tasksPopover: some View {
        VStack(alignment: .leading, spacing: DK.Space.s) {
            DKSectionHeader(L("Aufgaben"), count: activity.tasks.count)
            ForEach(activity.tasks) { task in
                HStack(spacing: DK.Space.s) {
                    VStack(alignment: .leading, spacing: DK.Space.xs) {
                        Text(task.title).font(DK.Font.body)
                        if let p = task.progress {
                            ProgressView(value: p).progressViewStyle(.linear)
                        } else {
                            ProgressView().progressViewStyle(.linear)
                        }
                    }
                    if task.isCancellable {
                        Button("Abbrechen") { activity.cancel(task.id) }
                            .controlSize(.small)
                            .help(Tip.Browser.cancelTask)
                    }
                }
            }
        }
        .padding(DK.Space.m)
        .frame(width: DKShell.sidebarWidth.ideal + DK.Space.xxl * 2)
    }
}
