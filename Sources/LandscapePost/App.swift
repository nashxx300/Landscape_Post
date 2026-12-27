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
                // Auch in der Sichten-Ansicht geschlossen („Session schließen“): merken.
                app.refreshVariants()
                if root == nil { Workspace.shared.storeOpenSessions() }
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
                    VariantSwitcher(app: app)
                    Picker("Station", selection: $app.station) {
                        ForEach(app.stations) { s in
                            Text(app.segmentTitle(s)).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: app.stations.count <= 3 ? 360 : 600)
                    .tip(tr("✓ bearbeitet · ◦ braucht Aufmerksamkeit · ohne Zeichen offen"))
                }
            }
            ToolbarItem(placement: .primaryAction) { StationNextButton(app: app) }
        }
        .onChange(of: app.cropUI.active) { app.cropEnded() }
        .onChange(of: app.station) { app.forgetCropReturn() }
        .navigationTitle(title)
        .overlay(alignment: .top) { CardBanner(app: app) }
        .sheet(item: $app.sheet, onDismiss: { app.sheetDismissed() }) {
            SessionSheetView(app: app, sheet: $0).onAppear { app.sheetChain.appeared() }
        }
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
                    // Gitter, Umrisse und Passpunkte liegen als eigene Ebenen über dem Bild.
                    let c = g.cgContext
                    c.saveGState()
                    c.translateBy(x: f.minX, y: v.isFlipped ? v.bounds.height - f.maxY : f.minY)
                    for l in m.layer?.sublayers ?? [] where l is CAShapeLayer && !l.isHidden { l.render(in: c) }
                    c.restoreGState()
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
                    Text("Variante wählen").font(.title2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Neue Variante in Sichten …") { app.station = .library }
                }
                .padding(12)
                Divider()
                ProjectsBrowser(app: app, session: s)
            }
        } else {
            StationEmptyState(title: tr("Keine Variante offen"),
                              text: tr("In „Sichten“ ein Bild doppelklicken oder zu einer Serie „Variante erstellen“.")) {
                Button("Zu Sichten") { app.station = .library }.buttonStyle(.borderedProminent)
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
        for m in Workspace.shared.models where m.library.card != nil { m.leaveSource(on: volume) }
        Task {
            // Vorschauen, die gerade noch gelesen werden, halten die Karte kurz fest: dann noch einmal versuchen.
            for attempt in 1...4 {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
                    return   // Die Meldung kommt von `Workspace.noteUnmounted`.
                } catch {
                    library.status = tr("Karte auswerfen fehlgeschlagen: \(error.localizedDescription)")
                    if attempt < 4 { try? await Task.sleep(for: .milliseconds(400)) }
                }
            }
        }
    }
}

extension AppModel {
    /// Zeigt das Fenster einen Ordner auf diesem Laufwerk, geht es zurück zur Session bzw. wird geleert. Sonst blieben
    /// Aufnahmen stehen, die es nicht mehr gibt. Liegt die Session selbst darauf, bleibt alles, wie es ist.
    @discardableResult
    func leaveSource(on volume: URL, note: String? = nil) -> Bool {
        guard session.map({ !OutsideImport.lies($0.root, on: volume) }) ?? true else { return false }
        // Auch wenn gerade etwas anderes zu sehen ist: Sonst böte die Seitenleiste die Karte weiter an.
        if let c = library.cullFolder, OutsideImport.lies(c, on: volume) { library.cullFolder = nil }
        guard case .folder(let shown) = library.browser.activeSource, OutsideImport.lies(shown, on: volume) else { return false }
        let showedProjects = library.showsProjects
        library.card = nil
        if let s = session {
            library.pendingNote = note
            show(.folder(s.baseURL(.capture), recursive: true))
            library.showsProjects = showedProjects
        } else {
            library.clear()
            if let note { library.status = note }
        }
        return true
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
