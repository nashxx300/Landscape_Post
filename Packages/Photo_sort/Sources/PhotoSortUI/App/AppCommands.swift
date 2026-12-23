import PhotoSortCore
import AppKit
import SwiftUI

public extension FocusedValues {
    /// Browser-Modell des aktiven Fensters (für Menübefehle).
    @Entry var browser: BrowserModel?
}

/// Menübefehle über `FocusedValue` statt `NotificationCenter`: wirken auf das Fenster im Fokus,
/// sind ohne Fenster automatisch deaktiviert.
public struct AppCommands: Commands {
    @FocusedValue(\.browser) private var browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    private func selectAllInBrowser() {
        if NSApp.keyWindow?.firstResponder is NSText {
            send(#selector(NSResponder.selectAll(_:)))
        } else if browser?.review != nil {
            // Geführter Durchgang: nichts Unsichtbares dahinter markieren.
        } else if let browser, browser.workspace != .import {
            browser.selection.selectAll()
        } else {
            send(#selector(NSResponder.selectAll(_:)))
        }
    }

    private func send(_ action: Selector) { NSApp.sendAction(action, to: nil, from: nil) }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Sitzung öffnen …") { browser?.chooseSession() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(browser == nil)

            Button("Ordner / Karte öffnen …") { browser?.chooseFolder() }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(browser == nil)

            Button("Importieren …") { browser?.switchWorkspace(.import) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(browser == nil)

            Button("Exportieren …") { browser?.requestExport() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(browser == nil || browser?.workspace == .import
                          || (browser?.selection.targets.isEmpty != false && browser?.selection.focus == nil))

            Divider()

            EditWithMenu(disabled: browser == nil || browser?.workspace == .import
                         || (browser?.selection.targets.isEmpty != false && browser?.selection.focus == nil)) {
                browser?.editSelection(with: $0)
            }

            OfflineProjectsMenu(browser: browser)

            Divider()

            Button("Neuer Tab") { browser?.addEmptyTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(browser == nil)

            Button("Tab schließen") { browser?.closeActiveTab() }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(browser == nil)
        }
        CommandGroup(after: .toolbar) {
            Button("Zurück zur vorherigen Quelle") { browser?.goBackSource() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(browser == nil || browser?.canGoBackSource != true)
            Button("Vor zur nächsten Quelle") { browser?.goForwardSource() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(browser == nil || browser?.canGoForwardSource != true)
        }
        // Ersetzt statt ergänzt: Ein zweiter Befehl mit ⌘A verliert sein Kürzel an das „Alles auswählen“ des Systems.
        CommandGroup(replacing: .pasteboard) {
            Button("Ausschneiden") { send(#selector(NSText.cut(_:))) }
                .keyboardShortcut("x", modifiers: .command)
            Button("Kopieren") { send(#selector(NSText.copy(_:))) }
                .keyboardShortcut("c", modifiers: .command)
            Button("Einsetzen") { send(#selector(NSText.paste(_:))) }
                .keyboardShortcut("v", modifiers: .command)
            Divider()
            // In Textfeldern markiert ⌘A den Text, sonst alle sichtbaren Fotos.
            // Im Import übernimmt der Knopf „Gefilterte“ mit demselben Kürzel.
            Button("Alle auswählen") { selectAllInBrowser() }
                .keyboardShortcut("a", modifiers: .command)
            Button("Auswahl aufheben") { browser?.selection.clear() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(browser == nil || browser?.workspace == .import)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(browser?.undoMenuTitle ?? L("Rückgängig")) { browser?.undo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(browser == nil || browser?.canUndo != true)

            Button(browser?.redoMenuTitle ?? L("Wiederholen")) { browser?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(browser == nil || browser?.canRedo != true)
        }
        CommandGroup(after: .sidebar) {
            Button("Navigationsleiste ein-/ausblenden") { browser?.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(browser == nil)

            // Die Kürzel ⌘1–⌘3 und ⌥⌘I laufen über den KeyRouter (konfigurierbar); hier bewusst ohne festes
            // Menü-Kürzel, damit nichts doppelt feuert.
            Button("Inspektor ein-/ausblenden") {
                withAnimation(DK.Motion.medium(reduce: reduceMotion)) { browser?.showInspector.toggle() }
            }
            .disabled(browser == nil)

            Divider()

            ForEach(Workspace.allCases) { workspace in
                Button("Arbeitsbereich \(workspace.title)") { browser?.switchWorkspace(workspace) }
                    .disabled(browser == nil || browser?.workspace == workspace)
            }
        }
    }
}
