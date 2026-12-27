import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Menübefehle; sie wirken auf das vorderste Session-Fenster.
struct AppCommands: Commands {
    @FocusedValue(\.appModel) private var app: AppModel?
    @Environment(\.openWindow) private var openWindow
    private var ws: Workspace { Workspace.shared }

    var body: some Commands {
        fileCommands
        editCommands
        layerCommands
        importCommands
        sessionCommands
        viewCommands
        helpCommands
    }

    /// Ablage: Sessions, Ordner und Varianten.
    @CommandsBuilder private var fileCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Neue Session …") {
                if let app { app.sheet = .newSession } else { ws.showManager(newSession: true) }
            }
            .shortcut(.newSession)
            Button("Session öffnen …") {
                if let app { app.openSessionPanel() } else if let u = AppModel.chooseSession() { ws.openSession(u) }
            }
            .shortcut(.openSession)
            Menu("Zuletzt geöffnete Sessions") {
                ForEach(ws.recentSessions, id: \.self) { u in
                    Button(u.lastPathComponent) {
                        if let app { app.showSession(at: u) } else { ws.openSession(u) }
                    }
                }
            }
            .disabled(ws.recentSessions.isEmpty)
            Button("Sessions verwalten …") { openWindow(id: Workspace.managerID) }
                .shortcut(.manageSessions)
            Divider()
            Button("Ordner öffnen …") { openFolder() }
                .shortcut(.openFolder)
            Divider()
            Button(app?.session != nil ? "Session schließen" : "Fenster schließen") {
                if let app { app.requestClose() } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
        }
        // Kein Sichern: Varianten werden automatisch gespeichert.
        CommandGroup(replacing: .saveItem) {
            Button("Variante duplizieren") { if let app, let u = app.projectURL { app.duplicateVariant(u) } }
                .shortcut(.duplicateVariant)
                .disabled(app?.projectURL == nil)
            Button("Variante umbenennen …") { if let app, let u = app.projectURL { app.sheet = .renameVariant(u) } }
                .shortcut(.renameVariant)
                .disabled(app?.projectURL == nil)
        }
    }

    /// Bearbeiten: Widerrufen, Zwischenablage und Auswahl.
    @CommandsBuilder private var editCommands: some Commands {
        CommandGroup(replacing: .undoRedo) {
            CommandMenuItem(.undo, app)
            CommandMenuItem(.redo, app)
        }
        // Bearbeiten: in Textfeldern wie gewohnt, in Sichten wählt ⌘A die gezeigten Bilder.
        CommandGroup(replacing: .pasteboard) {
            Button("Ausschneiden") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button("Kopieren") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                .keyboardShortcut("c")
            Button("Einsetzen") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v")
            Divider()
            CommandMenuItem(.copyAdjustments, app)
            CommandMenuItem(.applyAdjustments, app)
            Divider()
            Button("Alles auswählen") {
                if NSApp.keyWindow?.firstResponder is NSText || browsing == nil {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                } else {
                    browsing?.selectAll()
                }
            }
            .keyboardShortcut("a")
            Button("Auswahl aufheben") { browsing?.deselectAll() }
                .shortcut(.selectNone)
                .disabled(browsing == nil)
            Button("Auswahl umkehren") { browsing?.invertSelection() }
                .shortcut(.invertSelection)
                .disabled(browsing == nil)
            Menu("Auswählen nach Bewertung") {
                ForEach([5, 4, 3, 2, 1, 0, -1], id: \.self) { n in
                    Button(n < 0 ? tr("Abgelehnt") : n == 0 ? tr("Ohne Sterne") : String(repeating: "★", count: n)) {
                        browsing?.select(stars: n)
                    }
                }
            }
            .disabled(browsing == nil)
            Menu("Auswählen nach Farbe") {
                ForEach(Rating.labels + [""], id: \.self) { l in
                    Button(l.isEmpty ? tr("Ohne Farbe") : loc(l)) { browsing?.select(label: l) }
                }
            }
            .disabled(browsing == nil || browsing?.card != nil)
        }
    }

    /// Ebenen & Masken (Entwickeln, Licht & Farbe), aus dem Befehlskatalog.
    @CommandsBuilder private var layerCommands: some Commands {
        CommandMenu("Ebene") {
            ForEach(Array(CommandID.layerMenu.enumerated()), id: \.offset) { k, section in
                if k > 0 { Divider() }
                ForEach(section, id: \.self) { CommandMenuItem($0, app) }
            }
        }
    }

    /// Sichten und Importieren, alles an einer Stelle.
    @CommandsBuilder private var importCommands: some Commands {
        CommandMenu("Import") {
            let lib = app?.library
            let culling = lib?.card != nil
            let selected = culling ? lib?.selection.count ?? 0 : 0
            Button("Karte sichten …") { openCard() }
                .shortcut(.cullCard)
            Button("Ordner sichten …") { cullFolder() }
                .shortcut(.cullFolder)
            Divider()
            Button(selected > 1 ? "Die \(selected) ausgewählten importieren …" : culling ? "Alle importieren …" : "Importieren …") {
                startImport()
            }
                .shortcut(.importPhotos)
                .disabled(app == nil)
            Button(selected > 1 ? "Alle importieren …" : "Nur das ausgewählte importieren …") {
                startImport(selection: selected == 1)
            }
            .disabled(selected < 1)
            Divider()
            Menu("Sterne importieren") {
                ForEach([-1, 0, 1, 2, 3, 4, 5], id: \.self) { n in
                    Toggle(n < 0 ? tr("Abgelehnt") : n == 0 ? tr("Ohne Sterne") : String(repeating: "★", count: n), isOn: Binding(
                        get: { lib?.importStars.contains(n) ?? false },
                        set: { on in if on { lib?.importStars.insert(n) } else { lib?.importStars.remove(n) } }))
                }
                Divider()
                Button("Alle") { lib?.importStars = IngestSettings.allStars }
                ForEach(1...5, id: \.self) { n in Button("ab \(n) ★") { lib?.importStars = Set(n...5) } }
            }
            .disabled(!culling)
            Button("Passende auswählen") { if let lib { lib.selection = Set(lib.importCandidates.map(\.url)) } }
                .disabled(!culling)
            let targetCount = culling ? lib?.targets.count ?? 0 : 0
            Button(DeletionPlace.label(targetCount > 0 ? lib?.targets ?? [] : [], folder: lib?.folder), role: .destructive) {
                app?.confirmDeleteFromCard()
            }
            .disabled(!culling || targetCount == 0)
            Toggle("Nach Bewertung weiter", isOn: Binding(
                get: { lib?.autoAdvance ?? true }, set: { lib?.autoAdvance = $0 }))
                .disabled(lib == nil)
            Divider()
            Button("Karte auswerfen") { if let app, let v = cardVolume { app.ejectCard(v) } }
                .disabled(cardVolume == nil || app == nil)
        }
    }

    @CommandsBuilder private var sessionCommands: some Commands {
        CommandMenu("Session") {
            let culling = app?.library.card != nil
            let inSession = app?.session != nil && !culling
            let has = !(app?.library.targets.isEmpty ?? true) && app?.station == .library
            let trash = app?.isShowingTrash ?? false
            Button("Nach „Beste“ verschieben") { app?.moveToSelects() }
                .shortcut(.moveToSelects)
                .disabled(!inSession || !has || trash)
            Button(culling ? DeletionPlace.label(app?.library.targets ?? [], folder: app?.library.folder) : tr("In den Session-Papierkorb")) {
                if culling { app?.confirmDeleteFromCard() } else { app?.moveToTrash() }
            }
            .shortcut(.moveToTrash)
            .disabled((!inSession && !culling) || !has || (inSession && trash))
            Button("Aus Papierkorb wiederherstellen") { app?.restoreFromTrash() }
                .disabled(!inSession || !has || !trash)
            Button("Papierkorb anzeigen") {
                if let app, let s = app.session { app.show(.folder(s.url(.trash), recursive: false)); app.station = .library }
            }
            .disabled(!inSession)
            Divider()
            Button("Neues Album …") { app?.sheet = .newAlbum }
                .shortcut(.newAlbum)
                .disabled(!inSession)
            Button("Neues intelligentes Album …") { app?.sheet = .newSmartAlbum(nil) }
                .shortcut(.newSmartAlbum)
                .disabled(!inSession)
            Button("Ordner zu Favoriten hinzufügen …") { app?.addFavoritePanel() }
                .disabled(!inSession)
            Button("Alben aus fremder Session übernehmen") { app?.mergeForeignAlbums() }
                .disabled(!(app?.session?.hasCaptureOneDatabase ?? false))
            Divider()
            Button("Als Vorlage sichern …") { app?.sheet = .saveTemplate }
                .disabled(!inSession)
            Button("Session im Finder zeigen") { if let app, let s = app.session { app.revealInFinder([s.manifestURL]) } }
                .disabled(!inSession)
            Button("Export im Finder zeigen") { app?.revealExport() }
                .shortcut(.revealExport)
                .disabled(!inSession)
            Button("Neu laden") { app?.reloadLibrary() }
                .shortcut(.reloadLibrary)
                .disabled(app == nil)
        }
    }

    /// Menü View und Station: was das Fenster zeigt.
    @CommandsBuilder private var viewCommands: some Commands {
        // Menü View: Elemente ein- und ausschalten, Reiter und Werkzeuge, Arbeitsbereich.
        CommandGroup(before: .toolbar) {
            ViewMenuItems(station: app?.station) { if let s = app?.station { ToolLayout.shared.requestArrange(s) } }
            Divider()
        }
        CommandMenu("Station") {
            let list = app?.stations ?? Station.allCases
            ForEach(Array(list.enumerated()), id: \.element) { i, s in
                Button(app?.title(s) ?? s.name) { app?.station = s }
                    .shortcut(CommandID.stationCommands[i])
                    .disabled(app == nil)
            }
            Divider()
            Picker("Ablauf", selection: Binding { app?.project?.workflow ?? .landscape } set: { app?.setWorkflow($0) }) {
                ForEach(Workflow.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .disabled(app?.project == nil)
        }
    }

    @CommandsBuilder private var helpCommands: some Commands {
        CommandGroup(replacing: .help) {
            Button("Landscape Post-Hilfe") { openHelp(nil) }
                .shortcut(.showHelp)
            Button("Hilfe zu „\(app.map { $0.title($0.station) } ?? tr("Sichten"))“") { openHelp(app.map { HelpModel.anchor(for: $0.station) }) }
                .disabled(app == nil)
            Button("Montage: Bildelement einsetzen") { openHelp(tr("montage-ein-bildelement-einsetzen")) }
            // Schwebendes Fenster mit der geltenden Belegung; dort lässt sie sich auch ändern.
            Section("Tastenbelegung") {
                Button(ShortcutPanel.shared.isVisible ? "Tastenbelegung ausblenden" : "Tastenbelegung anzeigen") { ShortcutPanel.shared.toggle() }
                    .shortcut(.showShortcuts)
                Button("Tasten anpassen …") { ShortcutPanel.shared.show(editing: true) }
                Button("Alle Tastenkürzel (Anleitung)") { openHelp(tr("10-alle-tastenkürzel")) }
            }
            if let link = Self.donationLink {
                Divider()
                Button("Kaffee spendieren …") { NSWorkspace.shared.open(link) }
            }
        }
    }

    /// Nur in der veröffentlichten Fassung gesetzt (Datei `SPENDENLINK`, eingetragen von scripts/make-app.sh), sonst nil.
    private static let donationLink: URL? = (Bundle.main.object(forInfoDictionaryKey: "LPDonationLink") as? String)
        .flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }

    private func openHelp(_ anchor: String?) {
        openWindow(id: HelpModel.windowID)
        HelpModel.shared.show(anchor ?? HelpModel.shared.target ?? "ueberblick")
    }

    /// Bibliothek, wenn Sichten die Bilder zeigt (Ziel der Auswahlbefehle).
    private var browsing: LibraryModel? {
        guard let app, app.station == .library, !app.library.photos.isEmpty else { return nil }
        return app.library
    }

    /// Speicherkarte sichten: die eingelegte Karte (DCIM), bei keiner oder mehreren Karten ein Auswahldialog.
    private func openCard() {
        if let c = ws.card { app?.showCard(c.dcim) ?? ws.open(.cull(c.dcim)); return }
        var u = ImportSheet.cardCandidates().count == 1 ? ImportSheet.cardCandidates()[0] : nil
        if u == nil {
            let p = NSOpenPanel()
            p.canChooseDirectories = true
            p.canChooseFiles = false
            p.directoryURL = URL(fileURLWithPath: "/Volumes")
            p.message = tr("Speicherkarte wählen (Ordner DCIM)")
            guard p.runModal() == .OK else { return }
            u = p.url
        }
        guard let u else { return }
        if let app { app.showCard(u) } else { ws.open(.cull(u)) }
    }

    /// Import-Blatt öffnen; `selection` = nur die beim Sichten ausgewählten Aufnahmen, ohne Angabe wie `openImport`.
    private func startImport(selection: Bool? = nil) {
        guard let app else { return }
        app.station = .library
        app.openImport(selection: selection)
    }

    /// Gezeigte Karte, sonst die eingesteckte.
    private var cardVolume: URL? {
        if let f = app?.library.folder, app?.library.card != nil, let root = CardRatings.cardRoot(of: f) { return root }
        return ws.card.flatMap { CardRatings.cardRoot(of: $0.dcim) }
    }

    /// Ordner mit Aufnahmen (z. B. Kopie der Karte) wie eine Karte sichten und davon importieren.
    private func cullFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = tr("Ordner mit Aufnahmen zum Sichten und Importieren")
        guard p.runModal() == .OK, let u = p.url else { return }
        if let app { app.showCard(u) } else { ws.open(.cull(u)) }
    }

    /// Ein leeres Fenster übernimmt den Ordner, sonst geht ein neues auf.
    private func openFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = tr("Ordner mit Aufnahmen wählen (ohne Session)")
        guard p.runModal() == .OK, let u = p.url else { return }
        if let app, app.isEmpty {
            app.library.load(u)
            app.station = .library
        } else {
            ws.open(.folder(u))
        }
    }
}
