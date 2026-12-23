import AppKit
import PhotoSortCore
import SwiftUI

/// Inspektor (rechts): Info (mit Histogramm), Bewertung (Sterne, Etikett, Stufe, Auto-Weiter),
/// Schnell-Entwicklung. Bei Mehrfachauswahl zeigen Sterne, Etikett und Stufe „gemischt“, wenn die Werte abweichen.
struct InspectorView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection
    @State private var loader = InspectorInfoLoader()

    /// Foto, dessen Infos gezeigt werden: das aktive in Vergleich und Übersicht, dann der Fokus, sonst das einzige ausgewählte.
    private var shownURL: URL? { browser.viewTarget ?? selection.focus ?? selection.targets.first }

    /// Gewählte Fotos, die nicht zur geöffneten Quelle gehören.
    private var outsideURLs: [URL] {
        guard browser.workspace == .photobook else { return [] }
        return selection.targets.filter { browser.visibleByPath[$0.path] == nil }.sorted { $0.path < $1.path }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                InspectorInfoSection(loader: loader, url: shownURL)
                InspectorCollectionsSection(url: shownURL)
                InspectorRatingSection(loader: loader)
                DKPanel(L("Schnell-Entwicklung"), icon: "slider.horizontal.3", id: "inspector.develop") {
                    if let url = browser.viewTarget ?? selection.focus ?? browser.visiblePhotos.first?.url {
                        BrowserDevelopPanel(currentURL: url)
                    } else {
                        Text("Zuerst ein Foto auswählen")
                            .font(DK.Font.body)
                            .foregroundStyle(DK.Text.tertiary)
                    }
                }
            }
        }
        .background(DK.Surface.panel)
        .onChange(of: shownURL, initial: true) { _, new in loader.show(new) }
        .onChange(of: outsideURLs, initial: true) { _, new in loader.loadOutside(new) }
    }
}

// MARK: - Info

struct InspectorInfoSection: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection
    let loader: InspectorInfoLoader
    let url: URL?

    var body: some View {
        DKPanel(L("Info"), icon: "info.circle", id: "inspector.info") {
            if let url {
                DKHistogram(data: loader.url == url ? loader.histogram : nil)
                    .frame(height: DK.Size.histogram)
                    .clipShape(RoundedRectangle(cornerRadius: DK.Radius.control))
                if browser.effectiveViewMode == .compare, browser.viewTarget != nil {
                    Text(browser.compareActiveSide == .pinned ? "Zeigt das fixierte Foto" : "Zeigt den Kandidaten")
                        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                } else if browser.viewTarget == nil, selection.selection.count > 1 {
                    Text("\(selection.selection.count) Fotos ausgewählt – Info für das fokussierte Foto")
                        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
                let rows = infoRows(url)
                VStack(alignment: .leading, spacing: DK.Space.xs) {
                    ForEach(rows) { row in
                        HStack(alignment: .firstTextBaseline, spacing: DK.Space.s) {
                            Text(row.label).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                                .frame(width: 84, alignment: .leading)
                            Text(row.value).font(DK.Font.body).foregroundStyle(DK.Text.primary)
                                .lineLimit(2).truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.link)
                        .font(DK.Font.micro)
                        .help("Foto im Finder anzeigen (Ordner und Datei)")
                }
            } else {
                Text("Kein Foto ausgewählt").font(DK.Font.body).foregroundStyle(DK.Text.tertiary)
            }
        }
    }

    private func infoRows(_ url: URL) -> [InspectorLogic.InfoRow] {
        let size = loader.url == url ? loader.fileSize : nil
        guard let p = browser.visibleByPath[url.path] ?? loader.outside[url]?.info else {
            return [InspectorLogic.InfoRow(label: L("Dateiname"), value: url.lastPathComponent)]
        }
        return InspectorLogic.infoRows(for: p, fileSize: size)
    }
}

// MARK: - Bewertung

struct InspectorRatingSection: View {
    let loader: InspectorInfoLoader
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        @Bindable var browser = browser
        let targets = browser.viewTarget.map { [$0] } ?? selection.targets
        let store = browser.collectionStore
        let group = InspectorLogic.projectGroup(for: targets, active: browser.ratings.activePhotobookGroup, store: store)
        // Zeigt das Fotobuch einen noch nicht übernommenen Vorschlag, gelten dessen Stufen (wie ⌥1–⌥4 und Ziehen).
        let pending = browser.workspace == .photobook && group != nil && group == browser.photobook.selectedGroup
            ? browser.photobook.pendingTiers : nil
        let tierIndex = pending.map { tiers in
            Dictionary(tiers.flatMap { t, urls in urls.map { ($0.standardizedFileURL.path, t) } }, uniquingKeysWith: { a, _ in a })
        } ?? group.map { InspectorLogic.tierIndex(group: $0, store: store) } ?? [:]
        let summary = InspectorLogic.summary(
            ratings: targets.map { rating(of: $0) },
            tiers: targets.map { tierIndex[$0.standardizedFileURL.path] })
        let enabled = !targets.isEmpty

        DKPanel(L("Bewertung"), icon: "star", id: "inspector.rating") {
            VStack(alignment: .leading, spacing: DK.Space.m) {
                DKRatingControl(
                    stars: Binding(
                        get: { summary.stars.uniformValue ?? 0 },
                        set: { browser.ratings.setStars($0, for: targets, allowAutoAdvance: false) }),
                    isMixed: summary.stars.isMixed, style: .onPanel)
                    .help(Tip.Inspector.stars, disabledReason: enabled ? nil : Tip.Inspector.noSelection)

                DKLabelPicker(
                    label: Binding(
                        get: { summary.label.uniformValue ?? nil },
                        set: { browser.ratings.setColorLabel($0, for: targets, allowAutoAdvance: false) }),
                    isMixed: summary.label.isMixed, shortcuts: labelShortcuts)
                    .help(Tip.Inspector.label, disabledReason: enabled ? nil : Tip.Inspector.noSelection)

                if browser.workspace == .photobook, browser.photobook.isCalendar, enabled {
                    Text(Tip.Calendar.ratingNote).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let group {
                    VStack(alignment: .leading, spacing: DK.Space.xs) {
                        Text("Stufe in „\(group)“").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                        DKTierSegment(
                            tier: Binding(
                                get: { summary.tier.uniformValue ?? nil },
                                set: { t in
                                    guard let t else { return }
                                    if pending != nil {
                                        browser.photobook.moveToTier(targets, t)
                                    } else {
                                        browser.ratings.moveToTier(t, urls: targets, inGroup: group)
                                    }
                                }),
                            isMixed: summary.tier.isMixed)
                            .help(Tip.Inspector.tier)
                    }
                }

                Toggle("Nach Bewertung weiter", isOn: $browser.autoAdvance)
                    .toggleStyle(.checkbox)
                    .font(DK.Font.body)
                    .help(Tip.Browser.autoAdvance)
            }
        }
    }

    private func rating(of url: URL) -> Rating {
        if let p = browser.visibleByPath[url.path] { return browser.rating(for: p) }
        return browser.ratingsByURL[url] ?? loader.outside[url]?.rating ?? Rating()
    }

    private var labelShortcuts: [String: String] {
        var out: [String: String] = [:]
        for action in RatingAction.colorActions {
            guard let name = action.labelValue ?? nil else { continue }
            let sc = browser.shortcutSettings.shortcut(for: action)
            if sc.isAssigned { out[name] = sc.displayString }
        }
        return out
    }
}

// MARK: - Sammlungen

/// Welche Sammlungen das angezeigte Foto enthält. Ein Klick öffnet die Sammlung.
struct InspectorCollectionsSection: View {
    @Environment(BrowserModel.self) private var browser
    let url: URL?

    var body: some View {
        DKPanel(L("Sammlungen"), icon: "rectangle.stack", id: "inspector.collections") {
            if let url {
                let collections = browser.collectionStore.collections(containing: url)
                if collections.isEmpty {
                    Text("In keiner Sammlung")
                        .font(DK.Font.body)
                        .foregroundStyle(DK.Text.tertiary)
                } else {
                    VStack(alignment: .leading, spacing: DK.Space.xs) {
                        ForEach(collections) { c in
                            Button {
                                browser.switchWorkspace(.library)
                                browser.selectSource(.collection(c.id))
                            } label: {
                                Label(c.shortDisplayName, systemImage: c.tier.map { DK.Tier.symbol($0) } ?? "rectangle.stack")
                                    .font(DK.Font.body)
                            }
                            .buttonStyle(.link)
                            .help("Sammlung „\(c.shortDisplayName)“ öffnen")
                        }
                    }
                }
            } else {
                Text("Kein Foto ausgewählt")
                    .font(DK.Font.body)
                    .foregroundStyle(DK.Text.tertiary)
            }
        }
    }
}
