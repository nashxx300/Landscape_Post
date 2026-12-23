import PhotoSortCore
import SwiftUI

/// Native, anpassbare Werkzeugleiste (`.toolbar(id: "main")`, Spez. 4.1).
/// Standardbelegung: Seitenleiste · Arbeitsbereich · Ansicht · Ordner öffnen · Landscape Post · Inspektor.
/// Importieren und Assistent sind über „Werkzeugleiste anpassen …“ einblendbar (auch per Menü/⌘1 erreichbar).
struct ShellToolbar: CustomizableToolbarContent {
    let browser: BrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "sidebar", placement: .navigation) {
            Button("Seitenleiste", systemImage: "sidebar.left") { browser.toggleSidebar() }
            .help(Tip.Browser.sidebar, action: .toggleSidebar, settings: browser.shortcutSettings)
        }

        ToolbarItem(id: "history", placement: .navigation) {
            ControlGroup {
                Button("Zurück", systemImage: "chevron.left") { browser.goBackSource() }
                    .disabled(!browser.canGoBackSource)
                    .help("Vorherige Quelle öffnen")
                Button("Vor", systemImage: "chevron.right") { browser.goForwardSource() }
                    .disabled(!browser.canGoForwardSource)
                    .help("Wieder vor zur nächsten Quelle")
            }
        }

        ToolbarItem(id: "workspace", placement: .principal) {
            Picker("Arbeitsbereich", selection: Binding(
                get: { browser.workspace },
                set: { browser.switchWorkspace($0) }
            )) {
                ForEach(Workspace.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help(Tip.Browser.workspace + " (\(workspaceShortcuts))")
        }

        ToolbarItem(id: "viewMode", placement: .primaryAction) {
            ControlGroup {
                ForEach(BrowserViewMode.allCases) { mode in
                    Toggle(isOn: Binding(
                        get: { browser.viewMode == mode },
                        set: { if $0 { browser.switchView(to: mode) } }
                    )) {
                        Label(mode.title, systemImage: mode.symbol)
                    }
                    .toggleStyle(.button)
                    .disabled(browser.workspace != .library)
                    .help(browser.workspace == .library ? Self.tip(for: mode) + browser.keyHint(mode.action) : Tip.Browser.viewOnlyInLibrary)
                }
            }
            .labelStyle(.iconOnly)
        }

        ToolbarItem(id: "openFolder", placement: .primaryAction) {
            Button("Ordner / Karte …", systemImage: "folder") { browser.chooseFolder() }
                .help(Tip.Browser.openFolder)
        }

        ToolbarItem(id: "asTabs", placement: .primaryAction) {
            if let multi = browser.activeSource, multi.isMultiFolder {
                Button("Als Tabs", systemImage: "rectangle.on.rectangle") {
                    browser.openFoldersAsTabs(multi.folderURLs)
                }
                .help(Tip.Browser.asTabs)
            }
        }

        ToolbarItem(id: "landscapePost", placement: .primaryAction) {
            if browser.hasLandscapePost {
                Button("Landscape Post", systemImage: "arrow.up.forward.app") {
                    browser.openSelectionInLandscapePost()
                }
                .help(Tip.Browser.landscapePost, action: .openInLandscapePost, settings: browser.shortcutSettings)
            }
        }

        ToolbarItem(id: "export", placement: .primaryAction) {
            Button("Exportieren …", systemImage: "square.and.arrow.up") {
                browser.requestExport()
            }
            .disabled(browser.workspace == .import || (browser.selection.targets.isEmpty && browser.selection.focus == nil))
            .help("Ausgewählte Fotos exportieren (⇧⌘E)")
        }

        ToolbarItem(id: "import", placement: .primaryAction) {
            Button("Importieren …", systemImage: "square.and.arrow.down") { browser.switchWorkspace(.import) }
                .help(Tip.Browser.importPhotos, action: .workspaceImport, settings: browser.shortcutSettings)
        }
        .defaultCustomization(.hidden)

        ToolbarItem(id: "wizard", placement: .primaryAction) {
            Menu("Assistent", systemImage: "wand.and.stars") {
                NewProjectButtons(browser: browser)
            } primaryAction: {
                browser.startPhotobookProject()
            }
            .help(Tip.Browser.wizard)
        }
        .defaultCustomization(.hidden)

        ToolbarItem(id: "inspector", placement: .primaryAction) {
            Button("Inspektor", systemImage: "sidebar.right") {
                withAnimation(DK.Motion.medium(reduce: reduceMotion)) { browser.showInspector.toggle() }
            }
            .disabled(browser.isStartScreen)
            .help(Tip.Browser.inspector, action: .toggleInspector, settings: browser.shortcutSettings)
        }
    }

    private static func tip(for mode: BrowserViewMode) -> String {
        switch mode {
        case .grid: Tip.Compare.viewGrid
        case .loupe: Tip.Compare.viewLoupe
        case .compare: Tip.Compare.viewCompare
        case .survey: Tip.Compare.viewOverview
        }
    }

    private var workspaceShortcuts: String {
        [ShortcutAction.workspaceImport, .workspaceBrowse, .workspacePhotobook]
            .map { browser.shortcutSettings.shortcut(for: $0).displayString }
            .joined(separator: " / ")
    }
}
