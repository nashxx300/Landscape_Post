import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Dateiverwaltung: neue Session anlegen, vorhandene öffnen. Jede Session geht in einem eigenen Fenster auf.
struct SessionManagerView: View {
    @Environment(\.openWindow) private var openWindow
    @State private var ws = Workspace.shared
    @State private var selection: URL?
    @State private var search = ""
    @State private var showNew = false
    @State private var tab = Tab.recent
    @State private var c1 = ForeignSessions.shared

    enum Tab: Hashable { case recent, foreign }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("", selection: $tab) {
                Text("Zuletzt geöffnet").tag(Tab.recent)
                Text("Fremde Sessions").tag(Tab.foreign)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.top, 10)
            switch tab {
            case .recent:
                if ws.recentSessions.isEmpty { empty } else { list }
            case .foreign:
                foreignSessionList
            }
            Divider()
            footer
        }
        .frame(minWidth: 620, minHeight: 420)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showNew) { NewSessionSheet(app: nil) }
        .onAppear {
            ws.openWindow = openWindow
            takeNewSessionRequest()
        }
        .onChange(of: ws.managerWantsNewSession) { takeNewSessionRequest() }
    }

    private func takeNewSessionRequest() {
        guard ws.managerWantsNewSession else { return }
        ws.managerWantsNewSession = false
        showNew = true
    }

    // MARK: Teile

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sessions").font(.title2.weight(.semibold))
                Text("Eine Session pro Tour oder Ort, jede in einem eigenen Fenster")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showNew = true } label: { Label("Neue Session …", systemImage: "plus") }
                .tip(tr("Neue Session"))
            Button { if let u = AppModel.chooseSession() { ws.openSession(u) } } label: {
                Label("Session öffnen …", systemImage: "folder")
            }
            .tip(tr("Session öffnen"))
        }
        .padding(16)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.on.rectangle").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Noch keine Session").font(.title3).foregroundStyle(.secondary)
            Text("Eine Session ist ein Ordner mit Capture, Selects, Output, Trash und Projects. Vorhandene Sessions anderer Programme mit gleicher Ordnerstruktur lassen sich direkt öffnen.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack {
                Button("Neue Session …") { showNew = true }.keyboardShortcut(.defaultAction)
                Button("Session öffnen …") { if let u = AppModel.chooseSession() { ws.openSession(u) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filtered: [URL] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ws.recentSessions }
        return ws.recentSessions.filter { $0.path.localizedCaseInsensitiveContains(q) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Zuletzt geöffnet").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                TextField("Suchen", text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            List(filtered, id: \.self, selection: $selection) { u in
                SessionRow(url: u, isOpen: ws.isOpen(u))
                    .tag(u)
                    .contextMenu {
                        Button("Öffnen") { ws.openSession(u) }
                        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                        Divider()
                        Button("Aus Liste entfernen") { ws.forget(u) }
                    }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: URL.self, menu: { _ in }, primaryAction: { urls in
                urls.forEach { ws.openSession($0) }
            })
            .onKeyPress(.return) {
                guard let selection else { return .ignored }
                ws.openSession(selection)
                return .handled
            }
        }
    }

    // MARK: Fremde Sessions

    private var c1Filtered: [ForeignSession.Found] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return c1.found }
        return c1.found.filter { $0.root.path.localizedCaseInsensitiveContains(q) }
    }

    @ViewBuilder private var foreignSessionList: some View {
        if c1.roots.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "externaldrive").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("Fremde Sessions suchen").font(.title3).foregroundStyle(.secondary)
                Text("Ordner wählen, unter dem Sessions anderer Programme liegen, etwa die externe Platte. Die App zeigt alle Sessions darin. Beim ersten Öffnen legt sie neben der fremden Datenbank eine eigene Steuerdatei an und übernimmt Sterne, Farben und Alben; die fremden Daten bleiben unverändert.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                Button("Ordner wählen …") { c1.addRootPanel() }.keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(c1.roots, id: \.self) { r in
                            Button("„\(r.lastPathComponent)“ nicht mehr durchsuchen") { c1.removeRoot(r) }
                        }
                        Divider()
                        Button("Ordner hinzufügen …") { c1.addRootPanel() }
                    } label: {
                        Text(c1.roots.map(\.lastPathComponent).joined(separator: ", "))
                    }
                    .fixedSize()
                    .tip(tr("Durchsuchte Ordner"))
                    if c1.isScanning {
                        ProgressView().controlSize(.small)
                        Text(loc("Suche …", context: "läuft")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("\(c1.found.count) Sessions").font(.caption).foregroundStyle(.secondary)
                        Button { c1.scan() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless)
                            .tip(tr("Neu suchen"))
                    }
                    Spacer()
                    TextField("Suchen", text: $search).textFieldStyle(.roundedBorder).frame(width: 200)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                List(c1Filtered, id: \.root, selection: $selection) { f in
                    ForeignSessionRow(found: f, isOpen: ws.isOpen(f.root))
                        .tag(f.root)
                        .contextMenu {
                            Button("Öffnen") { ws.openSession(f.root) }
                            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([f.database]) }
                        }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: URL.self, menu: { _ in }, primaryAction: { urls in
                    urls.forEach { ws.openSession($0) }
                })
                .onKeyPress(.return) {
                    guard let selection else { return .ignored }
                    ws.openSession(selection)
                    return .handled
                }
            }
            .onAppear { if c1.found.isEmpty && !c1.isScanning { c1.scan() } }
        }
    }

    private var footer: some View {
        HStack {
            Button("Ordner ohne Session öffnen …") {
                let p = NSOpenPanel()
                p.canChooseDirectories = true
                p.canChooseFiles = false
                p.message = tr("Ordner mit Aufnahmen wählen (ohne Session)")
                if p.runModal() == .OK, let u = p.url { ws.open(.folder(u)) }
            }
            .buttonStyle(.link)
            Spacer()
            Button("Öffnen") { if let selection { ws.openSession(selection) } }
                .disabled(selection == nil || !FileManager.default.fileExists(atPath: selection!.path))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

/// Eine Zeile der Verwaltung: Name, Ort, Projekte, Anlegedatum, ob offen.
private struct SessionRow: View {
    let url: URL
    let isOpen: Bool
    @State private var info: Info?

    struct Info {
        var exists: Bool
        var name: String
        var created: Date?
        var projects = 0
        var captureFolders = 0
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: info?.exists == false ? "questionmark.folder" : "camera.aperture")
                .font(.title2)
                .foregroundStyle(info?.exists == false ? Color.secondary : Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info?.name ?? url.lastPathComponent).font(.body.weight(.medium))
                    if isOpen {
                        Text("geöffnet").font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                    }
                }
                Text(url.deletingLastPathComponent().path)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            if let info {
                if info.exists {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(info.captureFolders) Aufnahmeordner · \(info.projects) \(info.projects == 1 ? tr("Variante") : tr("Varianten"))")
                            .font(.caption).foregroundStyle(.secondary)
                        if let d = info.created {
                            Text("angelegt \(d.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Text("nicht gefunden").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .opacity(info?.exists == false ? 0.5 : 1)
        .task(id: url) { info = await Self.load(url) }
    }

    /// Liest nur die Steuerdatei und zählt Ordner; legt nichts an (anders als `Session.open`).
    static func load(_ url: URL) async -> Info {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path) else {
                return Info(exists: false, name: url.lastPathComponent)
            }
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            var info = Info(exists: true, name: url.lastPathComponent)
            var folders = ["capture": "Capture", "projects": "Projects"]
            if let f = items.first(where: { $0.pathExtension == Session.fileExtension }),
               let data = try? Data(contentsOf: f),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                info.name = f.deletingPathExtension().lastPathComponent
                if let c = json["created"] as? String { info.created = ISO8601DateFormatter().date(from: c) }
                if let fo = json["folders"] as? [String: String] {
                    for k in folders.keys { if let v = fo[k] { folders[k] = v } }
                }
            }
            // Capture-Ziel kann ein Unterordner sein: die Ebene unter „Capture“ zählen.
            let capture = url.appendingPathComponent(folders["capture"]!.split(separator: "/").first.map(String.init) ?? tr("Capture"))
            info.captureFolders = ((try? fm.contentsOfDirectory(at: capture, includingPropertiesForKeys: [.isDirectoryKey],
                                                                options: .skipsHiddenFiles)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.count
            let projects = url.appendingPathComponent(folders["projects"]!)
            info.projects = ((try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == Project.fileExtension }.count
            return info
        }.value
    }
}

// MARK: - Fremde Sessions

/// Fremd-Sessions unter den gewählten Ordnern (z. B. der externen Platte). Die Ordner merkt sich die App.
@MainActor @Observable
final class ForeignSessions {
    static let shared = ForeignSessions()

    var roots: [URL] = (UserDefaults.standard.stringArray(forKey: "foreignSessionRoots") ?? []).map { URL(fileURLWithPath: $0) }
    var found: [ForeignSession.Found] = []
    var isScanning = false
    private var generation = 0

    func scan() {
        generation += 1
        let gen = generation, roots = roots
        isScanning = true
        Task.detached(priority: .userInitiated) {
            // Nicht verbundene Platten überspringen, damit die Liste der übrigen trotzdem erscheint.
            let all = roots.filter { FileManager.default.fileExists(atPath: $0.path) }
                .flatMap { ForeignSession.findSessions(under: $0) }
            var seen = Set<String>()
            let unique = all.filter { seen.insert($0.root.path).inserted }
            await MainActor.run {
                guard self.generation == gen else { return }
                self.found = unique
                self.isScanning = false
            }
        }
    }

    func addRootPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = tr("Ordner wählen, unter dem Sessions anderer Programme liegen (z. B. die externe Platte)")
        guard p.runModal() == .OK, let u = p.url else { return }
        guard !roots.contains(u) else { return }
        roots.append(u)
        store()
        scan()
    }

    func removeRoot(_ u: URL) {
        roots.removeAll { $0 == u }
        store()
        scan()
    }

    private func store() {
        UserDefaults.standard.set(roots.map(\.path), forKey: "foreignSessionRoots")
    }
}

/// Eine gefundene Fremd-Session: Name, Ort, Bilder laut Datenbank, ob schon übernommen oder offen.
private struct ForeignSessionRow: View {
    let found: ForeignSession.Found
    let isOpen: Bool
    @State private var images: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "camera.aperture")
                .font(.title2)
                .foregroundStyle(found.adopted ? Color.accentColor : Color.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(found.name).font(.body.weight(.medium))
                    if isOpen { badge(tr("geöffnet")) } else if found.adopted { badge(tr("übernommen")) }
                }
                Text(found.root.deletingLastPathComponent().path)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            if let images {
                Text("\(images) \(images == 1 ? tr("Bild") : tr("Bilder"))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .task(id: found.database) {
            let db = found.database
            images = await Task.detached(priority: .utility) { ForeignSession.imageCount(db: db) }.value
        }
    }

    private func badge(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.25)))
    }
}
