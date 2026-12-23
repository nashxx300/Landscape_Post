import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Was ein Arbeitsfenster zeigt. Jede Session läuft in einem eigenen Fenster.
enum WindowTarget: Codable, Hashable {
    case session(URL)
    /// Einzelner Ordner ohne Session, z. B. direkt auf der Speicherkarte.
    case folder(URL)
    /// Karte oder Ordner sichten und davon importieren.
    case cull(URL)
    /// Projekt; gehört es zu einer Session, öffnet das Fenster diese mit.
    case project(URL)
}

/// App-weiter Zustand über alle Fenster: zuletzt benutzte Sessions, offene Fenster.
@MainActor @Observable
final class Workspace {
    static let shared = Workspace()

    var recentSessions: [URL] = (UserDefaults.standard.stringArray(forKey: "recentSessions") ?? [])
        .map { URL(fileURLWithPath: $0) }
    /// Offene Arbeitsfenster.
    private(set) var models: [AppModel] = []
    /// Von einer Ansicht gesetzt, damit Modelle Fenster öffnen können.
    var openWindow: OpenWindowAction?
    /// Die Session-Verwaltung soll den Dialog „Neue Session“ zeigen.
    var managerWantsNewSession = false
    /// Beim Beenden: Fenster nicht mehr aus der Liste der offenen Sessions streichen.
    var isTerminating = false
    /// Das erste Fenster nach dem Start übernimmt Startargumente und offene Sessions vom letzten Mal.
    var didLaunch = false

    static let managerID = "sessions"

    /// Eingesteckte Speicherkarte, für das Banner „Karte sichten“ (nil = keine oder weggeklickt).
    struct Card: Equatable {
        var name: String
        var dcim: URL
        var count: Int
    }
    var card: Card?
    @ObservationIgnored private var mountObservers: [NSObjectProtocol] = []

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        mountObservers.append(nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { n in
            guard let vol = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { Workspace.shared.noteMounted(vol) }
        })
        mountObservers.append(nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { n in
            guard let vol = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated {
                let ws = Workspace.shared
                if ws.card?.dcim.deletingLastPathComponent().standardizedFileURL == vol.standardizedFileURL { ws.card = nil }
            }
        })
    }

    /// Neues Volume: Hat es einen DCIM-Ordner, zeigt jedes Fenster das Banner (kein automatischer Import).
    func noteMounted(_ vol: URL) {
        let dcim = vol.appendingPathComponent("DCIM")
        guard FileManager.default.fileExists(atPath: dcim.path) else { return }
        let name = (try? vol.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? vol.lastPathComponent
        Task.detached(priority: .utility) {
            let n = Session.imagesRecursive(in: dcim).count
            await MainActor.run { Workspace.shared.card = Card(name: name, dcim: dcim, count: n) }
        }
    }

    func register(_ m: AppModel) {
        if !models.contains(where: { $0 === m }) { models.append(m) }
    }

    func unregister(_ m: AppModel) {
        models.removeAll { $0 === m }
        guard !isTerminating else { return }
        storeOpenSessions()
        // Letztes Fenster zu: die Verwaltung zeigen, damit man nicht vor leerem Bildschirm steht.
        if models.isEmpty { openWindow?(id: Self.managerID) }
    }

    /// Fenster, das diese Session zeigt.
    func model(showing root: URL) -> AppModel? {
        let r = root.standardizedFileURL
        return models.first { $0.session?.root.standardizedFileURL == r }
    }

    func isOpen(_ root: URL) -> Bool { model(showing: root) != nil }

    /// Öffnet eine Session in einem eigenen Fenster oder holt deren Fenster nach vorne.
    func openSession(_ url: URL) {
        let root = Session.rootURL(for: url)
        if let m = model(showing: root) {
            m.bringToFront()
        } else {
            openWindow?(value: WindowTarget.session(root))
        }
    }

    func open(_ target: WindowTarget) {
        if case .session(let u) = target { openSession(u); return }
        openWindow?(value: target)
    }

    func showManager(newSession: Bool = false) {
        managerWantsNewSession = newSession
        openWindow?(id: Self.managerID)
    }

    // MARK: Zuletzt benutzt

    func noteOpened(_ root: URL) {
        recentSessions.removeAll { $0.standardizedFileURL == root.standardizedFileURL }
        recentSessions.insert(root, at: 0)
        recentSessions = Array(recentSessions.prefix(20))
        storeRecents()
        storeOpenSessions()
    }

    func forget(_ url: URL) {
        recentSessions.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        storeRecents()
    }

    private func storeRecents() {
        UserDefaults.standard.set(recentSessions.map(\.path), forKey: "recentSessions")
    }

    /// Sessions, die beim nächsten Start wieder in Fenstern aufgehen.
    func storeOpenSessions() {
        let open = models.compactMap { $0.session?.root.path }
        UserDefaults.standard.set(open, forKey: "openSessions")
    }

    var sessionsToReopen: [URL] {
        (UserDefaults.standard.stringArray(forKey: "openSessions") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

extension Session {
    /// Session-Ordner zu einer `.lpsession`-Datei oder einem Ordner.
    static func rootURL(for url: URL) -> URL {
        let ext = url.pathExtension.lowercased()
        return (ext == fileExtension || ext == ForeignSession.databaseExtension ? url.deletingLastPathComponent() : url).standardizedFileURL
    }
}

// MARK: - Fokus für Menübefehle

private struct AppModelKey: FocusedValueKey {
    typealias Value = AppModel
}

extension FocusedValues {
    /// Modell des vordersten Arbeitsfensters; Menübefehle wirken darauf.
    var appModel: AppModel? {
        get { self[AppModelKey.self] }
        set { self[AppModelKey.self] = newValue }
    }
}

// MARK: - Fenster schließen abfangen

/// Holt das NSWindow einer Ansicht. Der rote Schließknopf speichert vorher die offene Variante
/// (⌘W läuft über das Menü).
struct WindowHook: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> NSView {
        let v = HookView()
        v.model = model
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class HookView: NSView {
        weak var model: AppModel?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, let model else { return }
            model.window = w
            if let b = w.standardWindowButton(.closeButton) {
                b.target = self
                b.action = #selector(closeClicked)
            }
        }

        @objc private func closeClicked(_ sender: Any?) {
            model?.requestClose()
        }
    }
}

extension AppModel {
    /// Fenster schließen; vorher die offene Variante speichern.
    func requestClose() {
        guard finishEditing() else { return }
        window?.close()
    }
}
