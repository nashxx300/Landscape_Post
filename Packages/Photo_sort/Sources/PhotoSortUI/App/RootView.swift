import PhotoSortCore
import SwiftUI

/// Fensterhülle: `NavigationSplitView` (Seitenleiste | Inhalt) + Inspektor, native Werkzeugleiste,
/// Filterleiste, Statusleiste und Toasts. Sheets, Alerts und Tastatur hängen in `PhotoSortBrowserView`.
struct RootView: View {
    @Environment(BrowserModel.self) private var browser
    @State private var storageAlert: String?

    var body: some View {
        @Bindable var browser = browser
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            PhotoSortSidebarView()
                .toolbar(removing: .sidebarToggle)
                // Muss außen stehen: `.toolbar(removing:)` darüber verschluckt die Breitengrenzen.
                .navigationSplitViewColumnWidth(
                    min: DKShell.sidebarWidth.min, ideal: DKShell.sidebarWidth.ideal, max: DKShell.sidebarWidth.max
                )
        } detail: {
            workspaceContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        Divider()
                        StatusBar()
                    }
                }
                .overlay { ToastOverlay() }
        }
        .inspector(isPresented: appInspector) {
            if browser.workspace == .import {
                ImportInspector()
                    .inspectorColumnWidth(
                        min: DKShell.importInspectorWidth.min, ideal: DKShell.importInspectorWidth.ideal,
                        max: DKShell.importInspectorWidth.max
                    )
            } else {
                InspectorView()
                    .inspectorColumnWidth(
                        min: DKShell.inspectorWidth.min, ideal: DKShell.inspectorWidth.ideal, max: DKShell.inspectorWidth.max
                    )
            }
        }
        // In der (wieder eingeblendeten) Seitenleiste etwas anderes geöffnet: Durchgang verlassen.
        .onChange(of: browser.activeSource) { _, _ in browser.endReview() }
        .navigationTitle(browser.activeSourceTitle ?? "Photo_sort")
        .toolbar(id: "main") { ShellToolbar(browser: browser) }
        .task { showStorageProblems() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let found = LandscapePostLauncher.locateApp() != nil
            if browser.hasLandscapePost != found { browser.hasLandscapePost = found }
        }
        .onReceive(NotificationCenter.default.publisher(for: StorageProblems.didChange).receive(on: DispatchQueue.main)) { _ in
            showStorageProblems()
        }
        .alert("Hinweis zu Ihren Daten", isPresented: Binding(get: { storageAlert != nil }, set: { if !$0 { storageAlert = nil } })) {
            Button("OK") {}
        } message: {
            Text(storageAlert ?? "")
        }
    }

    private func showStorageProblems() {
        let problems = StorageProblems.drain()
        for p in problems where !p.important { browser.fail(p.message) }
        let important = problems.filter(\.important).map(\.message)
        if !important.isEmpty { storageAlert = ([storageAlert].compactMap { $0 } + important).joined(separator: "\n\n") }
    }

    /// „Fotobuch & Kalender“ hat rechts seine eigene Spalte (`ProjectSidePanel`); eine zweite daneben verwirrt nur.
    private var appInspector: Binding<Bool> {
        Binding(get: { browser.showInspector && browser.workspace != .photobook && !browser.isStartScreen },
                set: { if browser.workspace != .photobook && !browser.isStartScreen { browser.showInspector = $0 } })
    }

    @ViewBuilder
    private var workspaceContent: some View {
        if let review = browser.review {
            PhotobookReviewView(review: review)
        } else {
            workspaceScreen
        }
    }

    @ViewBuilder
    private var workspaceScreen: some View {
        switch browser.workspace {
        case .photobook:
            PhotobookScreen()
        case .import:
            ImportWorkspaceView()
        case .library:
            // Suchfeld nur hier: Am ganzen Fenster würde jeder Wechsel des Arbeitsbereichs die Seitenleiste neu aufbauen.
            BrowserMainContent()
                .searchable(
                    text: Binding(get: { browser.filter.searchText }, set: { browser.filter.searchText = $0 }),
                    placement: .toolbar,
                    prompt: "Dateiname"
                )
        }
    }

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { browser.showSidebar ? .all : .detailOnly },
            set: { browser.showSidebar = ($0 != .detailOnly) }
        )
    }
}
