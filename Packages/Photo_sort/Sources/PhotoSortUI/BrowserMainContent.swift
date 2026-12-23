import AppKit
import PhotoSortCore
import SwiftUI

/// Arbeitsbereich Sichten: Tab-Leiste, Filterleiste, Raster/Lupe/Vergleich/Übersicht.
/// Werkzeugleiste, Statusleiste und Inspektor (Schnell-Entwicklung) liegen in der `RootView`.
struct BrowserMainContent: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection
    @Environment(FilterState.self) private var filter

    var body: some View {
        VStack(spacing: 0) {
            BrowserTabBarView(
                tabs: browser.tabs,
                activeTabID: browser.activeTabID,
                session: browser.session,
                collections: browser.collectionStore.collections,
                activePhotoCount: browser.photos.count,
                activeVisibleCount: browser.visiblePhotos.count,
                activeTotalBytes: browser.activeTotalBytes,
                onSelect: { browser.switchToTab($0) },
                onClose: { browser.closeTab($0) },
                onAddTab: { browser.addEmptyTab() },
                onOpenInNewTab: { browser.openInNewTab($0) },
                onMergeTabs: { src, dst in browser.mergeTabs(sourceID: src, targetID: dst) },
                onSplitTab: { browser.splitTab($0) },
                onMergeAllFolderTabs: { browser.mergeAllFolderTabs() },
                onCloseOtherTabs: { browser.closeOtherTabs(keeping: $0) },
                onDropURLs: { urls, target, copy in browser.files.handleDrop(urls: urls, onto: target, copy: copy) },
                onDropURLsToCollection: { urls, colID in browser.addPhotos(urls, toCollection: colID) }
            )
            Divider()
            if !browser.isStartScreen {
                FilterBar()
                    .zIndex(1)   // Die Zeitleiste gleitet darunter hervor.
                Divider()
                if let timeline = browser.timeline, browser.viewMode == .grid, !browser.photos.isEmpty {
                    TimelineStrip(timeline: timeline, selection: Bindable(filter).period)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Divider()
                }
            }
            if browser.activeSource == nil && browser.folder == nil {
                BrowserEmptyState()
            } else if browser.scanning && browser.photos.isEmpty {
                ProgressView("Lese Aufnahmen …")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if browser.photos.isEmpty {
                DKEmptyState(
                    symbol: "photo.on.rectangle", title: L("Keine Fotos hier"),
                    message: L("Diese Quelle enthält keine Fotos oder Videos, die Photo_sort kennt."),
                    action: (L("Anderen Ordner wählen …"), { browser.chooseFolder() })
                )
            } else if browser.visiblePhotos.isEmpty && filter.isFiltered {
                DKEmptyState(
                    symbol: "line.3.horizontal.decrease.circle", title: L("Keine Treffer"),
                    message: L("Mit den aktuellen Filtern bleibt kein Foto übrig."),
                    action: (L("Filter zurücksetzen"), { filter.resetFilters() })
                )
            } else {
                Group {
                    switch browser.viewMode {
                    case .compare:
                        CompareHostView()
                    case .survey:
                        SurveyHostView()
                    case .loupe:
                        if let focus = selection.focus,
                           let photo = browser.visiblePhotos.first(where: { $0.url == focus }) ?? browser.visiblePhotos.first {
                            LoupeHost(photo: photo)
                        } else {
                            PhotoGridView()
                        }
                    case .grid:
                        PhotoGridView()
                    }
                }
            }
        }
    }
}

/// Schnell-Entwicklung für ein Foto (im Inspektor).
struct BrowserDevelopPanel: View {
    let currentURL: URL
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        QuickDevelopPanelView(
            photoURL: currentURL,
            settings: Binding(
                get: { browser.developStore.settings(for: currentURL) },
                set: { browser.setDevelop($0, for: [currentURL]) }
            ),
            hasClipboard: browser.developClipboard != nil,
            selectionCount: selection.selection.count,
            onCopy: {
                browser.developClipboard = browser.developStore.settings(for: currentURL)
                browser.status = L("Entwicklungseinstellungen kopiert")
            },
            onPaste: {
                guard let clip = browser.developClipboard else { return }
                browser.setDevelop(clip, for: [currentURL])
                browser.status = L("Entwicklungseinstellungen eingefügt")
            },
            onPasteToSelection: {
                guard let clip = browser.developClipboard else { return }
                let targets = selection.selection.isEmpty ? [currentURL] : selection.targets
                browser.setDevelop(clip, for: targets)
                browser.status = L("Entwicklung auf \(targets.count) Foto(s) angewendet")
            },
            onOpenInLandscapePost: !browser.hasLandscapePost ? nil : {
                let targets = selection.selection.contains(currentURL) ? selection.targets : [currentURL]
                LandscapePostLauncher.open(browser.landscapePostURLs(for: targets)) { msg in browser.status = msg }
            },
            onExportPhotobook: {
                // Ohne Mehrfachauswahl geht die ganze Sammlung hinaus, auch wenn daneben ein Fotobuch offen ist.
                if browser.isShowingCalendar { browser.exportShownCalendar(); return }
                if selection.selection.count <= 1, let g = browser.activeCalendarCollectionGroup { browser.exportCalendar(g); return }
                let urls = selection.selection.count > 1 ? selection.targets : browser.visiblePhotos.map(\.url)
                browser.curation.exportPhotobook(title: browser.activeSourceTitle ?? L("Fotobuch-Auswahl"), urls: urls)
            },
            exportTitle: browser.isShowingCalendar ? L("Kalender ausgeben …") : nil,
            exportHelp: browser.isShowingCalendar ? Tip.Calendar.export : nil
        )
    }
}

/// Startbild ohne geöffnete Quelle (auch neuer Tab): die drei Wege in die App, darunter die Sitzung.
struct BrowserEmptyState: View {
    @Environment(BrowserModel.self) private var browser
    /// Erkannte Speicherkarte; die Suche läuft im Hintergrund.
    @State private var card: URL?

    var body: some View {
        VStack(spacing: DK.Space.l) {
            Text("Womit anfangen?").font(DK.Font.title).foregroundStyle(DK.Text.primary)
            VStack(spacing: DK.Space.s) {
                if let card {
                    choice("sdcard", L("Speicherkarte ansehen"), L("Eine Karte ist eingelegt. Fotos ansehen und bewerten, importiert wird danach."),
                           help: Tip.Import.browseFirst) { browser.selectSource(.folder(card.standardizedFileURL)) }
                }
                choice("square.and.arrow.down", L("Fotos importieren"), L("Von Speicherkarte oder Ordner auf den Mac kopieren."),
                       help: Tip.Browser.startImport) { browser.switchWorkspace(.import) }
                choice("folder", L("Ordner ansehen"), L("Fotos, die schon auf dem Mac liegen, ansehen und bewerten."),
                       help: Tip.Browser.openFolder) { browser.chooseFolder() }
                choice("book.closed", L("Fotobuch oder Jahreskalender"), L("Die besten Fotos aussuchen lassen und selbst nachbessern."),
                       help: Tip.Browser.startProject) { browser.switchWorkspace(.photobook) }
            }
            .frame(maxWidth: 460)
            VStack(spacing: DK.Space.s) {
                Text("Eine Sitzung ist der Ordner zu einem Anlass, z. B. einer Reise. Der Import legt sie an.")
                    .font(DK.Font.meta).foregroundStyle(DK.Text.secondary).multilineTextAlignment(.center)
                HStack(spacing: DK.Space.l) {
                    Button("Sitzung öffnen …") { browser.chooseSession() }.help(Tip.Sidebar.openSession)
                    Button("Erste Schritte") { HelpCenter.open(.kurzanleitung) }.help(Tip.Browser.startHelp)
                }
                .buttonStyle(.link)
            }
        }
        .padding(DK.Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { card = await ImportModel.detectCardsAsync().first }
    }

    private func choice(_ symbol: String, _ title: String, _ text: String, help: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: DK.Space.m) {
                Image(systemName: symbol).font(DK.Font.title).foregroundStyle(DK.State.accent).frame(width: 32)
                VStack(alignment: .leading, spacing: DK.Space.xs) {
                    Text(title).font(DK.Font.section).foregroundStyle(DK.Text.primary)
                    Text(text).font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(DK.Space.m)
            .background(DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
