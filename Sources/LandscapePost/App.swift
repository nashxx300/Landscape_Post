import AppKit
import LandscapeCore
import LandscapeEditor
import Metal
@_exported import LandscapeCore
@_exported import PhotoSortUI
import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Beim Beenden (⌘Q, Abmelden, Neustart) die offenen Varianten speichern.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let ws = Workspace.shared
            for m in ws.models where !m.finishEditing() {
                return .terminateCancel
            }
            // Offene Sessions merken, damit sie beim nächsten Start wieder aufgehen.
            ws.storeOpenSessions()
            ws.isTerminating = true
            if AppLanguage.relaunchRequested { AppLanguage.openAfterExit() }
            return .terminateNow
        }
    }
}

@main
struct LandscapePostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        _ = AppLanguage.atLaunch
        // Lade-, Speicher- und Verschiebefehler des Sichten-Moduls in der Statuszeile zeigen.
        let problems = { for p in StorageProblems.drain() { ErrorReporter.show(p.message) } }
        NotificationCenter.default.addObserver(forName: StorageProblems.didChange, object: nil, queue: nil) { _ in problems() }
        DispatchQueue.main.async { problems() }
        PhotoSortIntegration.configure()
        // Als SwiftPM-Programm gestartet: als normale App mit Dock-Symbol und Menü auftreten.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApp.activate() }
    }

    var body: some Scene {
        // Ein Fenster pro Session (bzw. Ordner/Projekt ohne Session).
        WindowGroup("Landscape Post", for: WindowTarget.self) { $target in
            SessionWindow(target: $target)
        }
        .defaultSize(width: 1500, height: 950)
        .restorationBehavior(.disabled)
        .commands { AppCommands() }

        // Dateiverwaltung: Sessions anlegen, öffnen, zuletzt benutzte.
        Window("Sessions", id: Workspace.managerID) {
            SessionManagerView()
        }
        .defaultSize(width: 720, height: 520)
        .restorationBehavior(.disabled)

        // Bedienungsanleitung (Menü Hilfe).
        Window("Landscape Post – Hilfe", id: HelpModel.windowID) {
            HelpView()
        }
        .defaultSize(width: 1150, height: 820)
        .restorationBehavior(.disabled)

        // Einstellungen (⌘,): Sprache.
        Settings { SettingsView() }
    }
}

/// Menübefehle; sie wirken auf das vorderste Session-Fenster.
struct AppCommands: Commands {
    @FocusedValue(\.appModel) private var app: AppModel?
    @Environment(\.openWindow) private var openWindow
    private var ws: Workspace { Workspace.shared }

    var body: some Commands {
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
        // Ebenen & Masken (Entwickeln, Licht & Farbe), aus dem Befehlskatalog.
        CommandMenu("Ebene") {
            ForEach(Array(CommandID.layerMenu.enumerated()), id: \.offset) { k, section in
                if k > 0 { Divider() }
                ForEach(section, id: \.self) { CommandMenuItem($0, app) }
            }
        }
        // Sichten und Importieren, alles an einer Stelle.
        CommandMenu("Import") {
            let lib = app?.library
            let culling = lib?.card != nil
            let selected = culling ? lib?.selection.count ?? 0 : 0
            Button("Karte sichten …") { openCard() }
                .shortcut(.cullCard)
            Button("Ordner sichten …") { cullFolder() }
                .shortcut(.cullFolder)
            Divider()
            Button("Importieren …") { startImport(selection: false) }
                .shortcut(.importPhotos)
                .disabled(app == nil)
            Button(selected > 1 ? "Die \(selected) ausgewählten importieren …" : "Ausgewählte importieren …") {
                startImport(selection: true)
            }
            .disabled(selected < 2)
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
            Button(targetCount > 1 ? "\(targetCount) von Karte löschen …" : "Von Karte löschen …", role: .destructive) {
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
        CommandMenu("Session") {
            let culling = app?.library.card != nil
            let inSession = app?.session != nil && !culling
            let has = !(app?.library.targets.isEmpty ?? true) && app?.station == .library
            let trash = app?.isShowingTrash ?? false
            Button("Nach Auswahl verschieben") { app?.moveToSelects() }
                .shortcut(.moveToSelects)
                .disabled(!inSession || !has || trash)
            Button(culling ? "Von Karte löschen …" : "In den Session-Papierkorb") {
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
                .disabled(!(app?.session?.hasForeignDatabase ?? false))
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
        guard let app, app.station == .library, app.library.source != .projects, !app.library.photos.isEmpty else { return nil }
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

    /// Import-Blatt öffnen; `selection` = nur die beim Sichten ausgewählten Aufnahmen.
    private func startImport(selection: Bool) {
        guard let app else { return }
        app.importSelection = selection
        app.station = .library
        app.sheet = .importImages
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

/// Ein Arbeitsfenster mit eigenem Zustand (Session, Bibliothek, Projekt, Verlauf).
struct SessionWindow: View {
    @Binding var target: WindowTarget?
    @State private var app = AppModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RootView(app: app)
            .frame(minWidth: 1100, minHeight: 650)
            .background(WindowHook(model: app))
            .focusedSceneValue(\.appModel, app)
            .onAppear(perform: start)
            .onDisappear { Workspace.shared.unregister(app) }
            .onChange(of: app.session?.root) { _, root in
                // Fensterwert nachführen, damit „Session öffnen“ dieses Fenster wiederfindet.
                if let root { target = .session(root) }
            }
    }

    private func start() {
        let ws = Workspace.shared
        ws.openWindow = openWindow
        ws.register(app)
        switch target {
        case .session(let u): app.openSession(at: u)
        case .folder(let u): app.library.load(u)
        case .cull(let u): app.library.load(u, cull: true)
        case .project(let u): app.load(u)
        case nil: launch()
        }
    }

    /// Erstes Fenster nach dem Start: Startargumente, sonst die beim Beenden offenen Sessions.
    private func launch() {
        let ws = Workspace.shared
        guard !ws.didLaunch else { return }
        ws.didLaunch = true
        let a = CommandLine.arguments
        let devArgs = ["--session", "--folder", "--cull", "--project", "--import"].contains { a.contains($0) }
        if devArgs {
            app.handleLaunchArguments(a)
            return
        }
        var reopen = ws.sessionsToReopen
        if reopen.isEmpty, let last = ws.recentSessions.first, FileManager.default.fileExists(atPath: last.path) {
            reopen = [last]
        }
        guard let first = reopen.first else {
            // Nichts offen: nur die Session-Verwaltung zeigen.
            ws.unregister(app)
            dismiss()
            return
        }
        app.openSession(at: first)
        for u in reopen.dropFirst() { ws.openSession(u) }
        app.handleLaunchArguments(a)
    }
}

struct RootView: View {
    @Bindable var app: AppModel

    var body: some View {
        Group {
            switch app.station {
            case .library: LibraryView(app: app)
            case .develop: ProjectGate(app: app) { DevelopStationView(app: app) }
            case .combine: ProjectGate(app: app) { CombineStationView(app: app) }
            case .light: ProjectGate(app: app) { LightStationView(app: app) }
            case .export: ProjectGate(app: app) { ExportStationView(app: app) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    if let p = app.project {
                        Menu {
                            Picker("Ablauf", selection: Binding { p.workflow } set: { app.setWorkflow($0) }) {
                                ForEach(Workflow.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Image(systemName: p.workflow.symbol)
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .tip(tr("Ablauf: \(p.workflow.title)"))
                    }
                    Picker("Station", selection: $app.station) {
                        ForEach(app.stations) { s in
                            let needsCombine = s == .combine && app.project?.workflow == .landscape && (app.project?.layers.isEmpty ?? false)
                            Text(needsCombine ? "\(app.title(s)) ◦" : app.title(s)).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: app.stations.count <= 3 ? 360 : 600)
                }
            }
        }
        .navigationTitle(title)
        .overlay(alignment: .top) { CardBanner(app: app) }
        .sheet(item: $app.sheet) { SessionSheetView(app: app, sheet: $0) }
    }

    static func snapshot(_ window: NSWindow? = nil, to url: URL) {
        guard let w = window ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }), let v = w.contentView?.superview ?? w.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        // Metal-Ansichten erscheinen nicht im Cache: ihren Inhalt separat einzeichnen.
        if let g = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = g
            func visit(_ x: NSView) {
                // Unsichtbare (z. B. unter der Galerie) auslassen; SwiftUI blendet über die Deckkraft der Ebenen aus.
                func shown(_ y: NSView?) -> Bool {
                    guard let y else { return true }
                    return !y.isHidden && y.alphaValue > 0 && (y.layer?.opacity ?? 1) > 0 && shown(y.superview)
                }
                if let m = x as? ImageMTKView, shown(m), let img = m.snapshotImage() {
                    let f = m.convert(m.bounds, to: v)
                    let s = min(f.width / CGFloat(img.width), f.height / CGFloat(img.height))
                    let r = CGRect(x: f.midX - CGFloat(img.width) * s / 2, y: f.midY - CGFloat(img.height) * s / 2,
                                   width: CGFloat(img.width) * s, height: CGFloat(img.height) * s)
                    // Ansicht ist nicht gespiegelt → y von unten.
                    let flipped = v.isFlipped ? CGRect(x: r.minX, y: v.bounds.height - r.maxY, width: r.width, height: r.height) : r
                    g.cgContext.draw(img, in: flipped)
                }
                x.subviews.forEach(visit)
            }
            visit(v)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        // Einstellungen, Hilfe und Blätter sind eigene Fenster: daneben ablegen (NAME.2.png …), dazu die Menütitel.
        for (k, w) in NSApp.windows.filter({ $0.isVisible && $0.contentView?.window != v.window && $0.frame.width > 200 }).enumerated() {
            guard let c = w.contentView, let r = c.bitmapImageRepForCachingDisplay(in: c.bounds) else { continue }
            c.cacheDisplay(in: c.bounds, to: r)
            // Webansicht (Hilfe) zeichnet nicht in den Cache: eigener Schnappschuss.
            func web(_ x: NSView) -> WKWebView? { x as? WKWebView ?? x.subviews.lazy.compactMap(web).first }
            if let h = web(c) {
                let to = url.deletingPathExtension().appendingPathExtension("web.png")
                h.takeSnapshot(with: nil) { img, _ in
                    guard let t = img?.tiffRepresentation, let b = NSBitmapImageRep(data: t) else { return }
                    try? b.representation(using: .png, properties: [:])?.write(to: to)
                }
            }
            try? r.representation(using: .png, properties: [:])?
                .write(to: url.deletingPathExtension().appendingPathExtension("\(k + 2).png"))
        }
        if CommandLine.arguments.contains("--open") {
            let menus = (NSApp.mainMenu?.items ?? []).map { m in
                m.title + ": " + (m.submenu?.items.filter { !$0.isSeparatorItem }.map(\.title).joined(separator: " | ") ?? "")
            }
            try? menus.joined(separator: "\n").write(to: url.deletingPathExtension().appendingPathExtension("menu.txt"),
                                                    atomically: true, encoding: .utf8)
        }
        // Aufklappfenster sind eigene Fenster: daneben ablegen (NAME-popover.png).
        if let p = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("Popover") })?.contentView,
           let r = p.bitmapImageRepForCachingDisplay(in: p.bounds) {
            p.cacheDisplay(in: p.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?
                .write(to: url.deletingPathExtension().appendingPathExtension("popover.png"))
        }
    }

    private var title: String {
        let prefix = app.session.map { $0.name + " – " } ?? ""
        guard let p = app.project else {
            return app.session?.name ?? app.library.folder?.lastPathComponent ?? tr("Landscape Post")
        }
        return prefix + p.name
    }
}

/// Zeigt den Inhalt nur, wenn eine Variante offen ist; sonst die Varianten der Session zur Auswahl.
struct ProjectGate<Content: View>: View {
    let app: AppModel
    @ViewBuilder let content: () -> Content
    var body: some View {
        if app.project != nil {
            content()
        } else if let s = app.session, !s.projectFiles().isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Variante wählen").font(.title3)
                    Spacer()
                    Button("Neue Variante in Sichten …") { app.station = .library }
                }
                .padding(12)
                Divider()
                ProjectsBrowser(app: app, session: s)
            }
        } else {
            VStack(spacing: 12) {
                Text("Keine Variante offen").font(.title2).foregroundStyle(.secondary)
                Text("In „Sichten“ eine Serie wählen und „Variante erstellen“.")
                    .foregroundStyle(.secondary)
                Button("Zu Sichten") { app.station = .library }
            }
        }
    }
}

extension AppModel {
    /// Entwicklerhilfe: `--session PFAD`, `--folder PFAD` öffnet einen Ordner, `--project PFAD` ein Projekt.
    func handleLaunchArguments(_ a: [String]) {
        let app = self
        if let i = a.firstIndex(of: "--session"), i + 1 < a.count {
            app.openSession(at: URL(fileURLWithPath: a[i + 1]))
        }
        if let i = a.firstIndex(of: "--folder"), i + 1 < a.count {
            app.library.load(URL(fileURLWithPath: a[i + 1]))
        }
        if let i = a.firstIndex(of: "--cull"), i + 1 < a.count {
            app.library.load(URL(fileURLWithPath: a[i + 1]), cull: true)
        }
        if let i = a.firstIndex(of: "--project"), i + 1 < a.count {
            app.load(URL(fileURLWithPath: a[i + 1]))
        }
        if let i = a.firstIndex(of: "--station"), i + 1 < a.count, let n = Int(a[i + 1]),
           let s = Station(rawValue: n - 1) {
            app.station = s
        }
        // `--add KIND` fügt in Station 4 einen Baustein hinzu (UI-Tests).
        if let i = a.firstIndex(of: "--add"), i + 1 < a.count, let k = AdjustmentKind(rawValue: a[i + 1]) {
            app.project?.adjustments.append(Adjustment(kind: k))
        }
        // `--layer N` wählt Ebene N (0 = unterste) in Ebenen & Masken, `--tool NAME` das Werkzeug (UI-Tests).
        if let i = a.firstIndex(of: "--layer"), i + 1 < a.count, let n = Int(a[i + 1]),
           let adj = app.project?.adjustments, adj.indices.contains(n) {
            app.lightUI.selected = adj[n].id
        }
        if let i = a.firstIndex(of: "--tool"), i + 1 < a.count, let t = LightTool(rawValue: a[i + 1]) {
            app.lightUI.tool = t
        }
        // `--select "box:x0,y0,x1,y1;x,y;x,y,-"` zieht Rahmen und klickt Punkte (normiert) mit „Objekt auswählen“,
        // ab 3 s je eine Eingabe pro Sekunde, über dieselben Zeigerereignisse wie die Maus (UI-Tests).
        if let i = a.firstIndex(of: "--select"), i + 1 < a.count {
            let steps = a[i + 1].split(separator: ";").map(String.init)
            for (k, step) in steps.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(k)) {
                    guard let size = app.lightUI.canvas.imageSize() else { return }
                    let W = Double(size.width), H = Double(size.height)
                    app.lightUI.tool = .select
                    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * W, y: y * H) }
                    if step.hasPrefix("box:") {
                        let f = step.dropFirst(4).split(separator: ",").compactMap { Double($0) }
                        guard f.count == 4 else { return }
                        app.lightUI.stroke(PointerEvent(.began, pt(f[0], f[1])), app)
                        app.lightUI.stroke(PointerEvent(.moved, pt((f[0] + f[2]) / 2, (f[1] + f[3]) / 2)), app)
                        app.lightUI.stroke(PointerEvent(.moved, pt(f[2], f[3])), app)
                        app.lightUI.stroke(PointerEvent(.ended, pt(f[2], f[3])), app)
                    } else {
                        let f = step.split(separator: ",")
                        guard f.count >= 2, let x = Double(f[0]), let y = Double(f[1]) else { return }
                        let mods: KeyShortcut.Modifiers = f.count > 2 ? [.option] : []
                        app.lightUI.stroke(PointerEvent(.began, pt(x, y), modifiers: mods), app)
                        app.lightUI.stroke(PointerEvent(.ended, pt(x, y), modifiers: mods), app)
                    }
                }
            }
        }
        // `--repair "x,y;x,y;…"` übermalt nach 4 s mit „Reparieren“ in einem Zug, wie mit der Maus (UI-Tests).
        if let i = a.firstIndex(of: "--repair"), i + 1 < a.count {
            let path = a[i + 1].split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 2 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard let size = app.lightUI.canvas.imageSize(), path.count > 1 else { return }
                app.lightUI.tool = .repair
                for (k, p) in path.enumerated() {
                    let at = CGPoint(x: p[0] * Double(size.width), y: p[1] * Double(size.height))
                    app.lightUI.stroke(PointerEvent(k == 0 ? .began : k == path.count - 1 ? .ended : .moved, at), app)
                }
            }
        }
        // `--align [Kanten|Differenz|Überblenden|Blinken|Geteilt]` öffnet in Kombinieren „Ausrichten prüfen“ (UI-Tests).
        if let i = a.firstIndex(of: "--align") {
            CombineModel.launchAlign = i + 1 < a.count ? AlignMode(rawValue: a[i + 1]) ?? .edges : .edges
            CombineModel.launchResidual = a.contains("--residual")
        }
        // `--align-drag "x0,y0,x1,y1;…"` zieht in „Ausrichten prüfen“ (normiert, ab 4 s je ein Zug pro Sekunde),
        // `--manual` schaltet die gewählte Ebene vorher auf Manuell (UI-Tests).
        if let i = a.firstIndex(of: "--align-drag"), i + 1 < a.count {
            CombineModel.launchDrags = a[i + 1].split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }
                .filter { $0.count == 4 }
        }
        CombineModel.launchManual = a.contains("--manual")
        CombineModel.launchPoints = a.contains("--points")
        // `--crop` schaltet das Zuschnitt-Werkzeug ein (UI-Tests).
        if a.contains("--crop") { app.cropUI.activate(app, straighten: false) }
        // `--shortcuts [edit]` öffnet die Tastenbelegung, `--record BEFEHL` wartet dort auf eine Taste (UI-Tests).
        if let i = a.firstIndex(of: "--shortcuts") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                ShortcutPanel.shared.show(editing: i + 1 < a.count && a[i + 1] == "edit")
                if let r = a.firstIndex(of: "--record"), r + 1 < a.count, let c = CommandID(rawValue: a[r + 1]) { ShortcutPanel.shared.record(c) }
            }
        }
        // `--key "m,m"` drückt Tasten (auch „⇧⌘k“), ab 5 s je eine pro Sekunde; mit `--no-focus 1` liegt der Fokus nicht im Bild (UI-Tests).
        // „regler“ statt einer Taste stellt die Belichtung um, als würde ihr Regler bedient.
        if let i = a.firstIndex(of: "--key"), i + 1 < a.count {
            for (k, key) in a[i + 1].split(separator: ",").map(String.init).enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5 + Double(k)) {
                    if key == "regler" {
                        let ed = app.lightUI.layers
                        ed.beginEdit()
                        ed.set(.exposure, 1.5, on: ed.paramTarget)
                        return
                    }
                    let s = KeyShortcut(stored: key), char = s?.key ?? key
                    guard let w = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }),
                          let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: s?.modifiers.flags ?? [],
                                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: w.windowNumber, context: nil, characters: char,
                                                   charactersIgnoringModifiers: char, isARepeat: false, keyCode: key == "↩" ? 36 : 0) else { return }
                    if a.contains("--no-focus") { w.makeFirstResponder(nil) }
                    NSApp.postEvent(e, atStart: false)
                }
            }
        }
        // `--gallery` öffnet beim Bearbeiten die Galerie (UI-Tests).
        if a.contains("--gallery") { SessionStripSettings.shared.gallery = true }
        // `--arrange 1` öffnet „Reiter und Werkzeuge einrichten“ (UI-Tests).
        if a.contains("--arrange") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { ToolLayout.shared.requestArrange(app.station) }
        }
        // `--open settings|help` öffnet das Fenster über seinen Menüpunkt (UI-Tests).
        if let i = a.firstIndex(of: "--open"), i + 1 < a.count {
            let key = a[i + 1] == "help" ? "?" : ","
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                    if let k = m.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask.contains(.command) }) {
                        m.performActionForItem(at: k)
                        return
                    }
                }
            }
        }
        // `--set-language de|en|system` wählt die Sprache und startet neu wie der Knopf in den Einstellungen (UI-Tests).
        if let i = a.firstIndex(of: "--set-language"), i + 1 < a.count, let l = AppLanguage(rawValue: a[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                AppLanguage.store(l)
                AppLanguage.relaunch()
            }
        }
        // `--import [QUELLE]` öffnet das Import-Blatt (UI-Tests).
        if let i = a.firstIndex(of: "--import") {
            if i + 1 < a.count, !a[i + 1].hasPrefix("--") { ImportSheet.launchSource = URL(fileURLWithPath: a[i + 1]) }
            app.sheet = .importImages
        }
        // `--snapshot PFAD [--snapshot-delay S]` schreibt das Fenster nach 6 s (oder S) als PNG (funktioniert auch bei gesperrtem Bildschirm).
        if let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count {
            let path = a[i + 1]
            let delay = a.firstIndex(of: "--snapshot-delay").flatMap { $0 + 1 < a.count ? Double(a[$0 + 1]) : nil } ?? 6
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                RootView.snapshot(to: URL(fileURLWithPath: path))
                // Schwebendes Fenster (Tastenbelegung) daneben als eigenes Bild.
                if let p = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }) {
                    RootView.snapshot(p, to: URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("panel.png"))
                }
            }
        }
    }
}

extension AppModel {
    /// Karte oder Ordner zum Sichten direkt im aktuellen Fenster zeigen (auch bei offener Session,
    /// damit man links im Ordnerpanel zwischen Karte und Session wechseln und direkt in die Session importieren kann).
    func showCard(_ dcim: URL) {
        library.load(dcim, cull: true)
        station = .library
    }
}

extension AppModel {
    /// Karte auswerfen; ein Fenster, das sie zeigt, wird geleert bzw. kehrt zur Session zurück.
    func ejectCard(_ volume: URL) {
        for m in Workspace.shared.models where m.library.card != nil && m.library.folder?.path.hasPrefix(volume.path) == true {
            m.library.cullFolder = nil
            m.library.card = nil
            if let s = m.session {
                m.show(.folder(s.baseURL(.capture), recursive: true))
            } else {
                m.library.source = nil
                m.library.folder = nil
                m.library.photos = []
                m.library.series = []
            }
        }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
            library.status = tr("Karte ausgeworfen")
        } catch {
            library.status = tr("Karte auswerfen fehlgeschlagen: \(error.localizedDescription)")
        }
    }
}

/// Banner oben im Fenster, wenn eine Speicherkarte eingesteckt wurde (wie ein Importdialog,
/// aber ohne automatisch zu importieren).
struct CardBanner: View {
    @Bindable var app: AppModel
    var ws: Workspace { Workspace.shared }

    var body: some View {
        if let c = ws.card, !(app.library.card != nil && app.library.folder?.standardizedFileURL == c.dcim.standardizedFileURL) {
            HStack(spacing: 10) {
                Image(systemName: "sdcard.fill").foregroundStyle(Color.accentColor)
                Text("Karte „\(c.name)“ · \(c.count) Bilder").font(.callout.bold())
                Button("Sichten") { app.showCard(c.dcim); ws.card = nil }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                Button { ws.card = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).tip(tr("Schließen"))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: .capsule)
            .shadow(radius: 6)
            .padding(.top, 8)
        }
    }
}
