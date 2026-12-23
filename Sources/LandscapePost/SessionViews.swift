import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Ordner der Seitenleiste mit Unterordnern (für `OutlineGroup`).
struct FolderNode: Identifiable, Hashable {
    let url: URL
    var children: [FolderNode]?
    var id: URL { url }
    var name: String { url.lastPathComponent }

    static func tree(_ url: URL, depth: Int = 3) -> [FolderNode]? {
        guard depth > 0 else { return nil }
        let subs = Session.subfolders(of: url)
        return subs.isEmpty ? nil : subs.map { FolderNode(url: $0.standardizedFileURL, children: tree($0, depth: depth - 1)) }
    }
}

/// Seitenleiste der Bibliothek:
/// Session-Ordner, Alben, intelligente Alben, Favoriten.
struct SessionSidebarSections: View {
    @Bindable var app: AppModel
    let session: Session

    var body: some View {
        let _ = app.sessionRevision
        Section("Session-Ordner") {
            roleRow(.capture, folder: session.baseURL(.capture), recursive: true)
                .finderDrop(app, into: nil)
            if let kids = FolderNode.tree(session.baseURL(.capture)) {
                ForEach(kids) { node in
                    OutlineGroup(node, children: \.children) { n in
                        folderRow(n.url, name: n.name).padding(.leading, 12).finderDrop(app, into: n.url)
                    }
                }
            }
            roleRow(.selects, folder: session.url(.selects), recursive: true)
            Button { app.show(.projects) } label: {
                row(loc(SessionFolderRole.projects.title), symbol: SessionFolderRole.projects.symbol,
                    count: session.projectFiles().count, selected: app.library.source == .projects)
            }
            .buttonStyle(.plain)
            roleRow(.output, folder: session.url(.output), recursive: true)
            roleRow(.videos, folder: session.baseURL(.videos), recursive: true)
            if let kids = FolderNode.tree(session.baseURL(.videos)) {
                ForEach(kids) { node in
                    OutlineGroup(node, children: \.children) { n in
                        folderRow(n.url, name: n.name).padding(.leading, 12).finderDrop(app, into: n.url)
                    }
                }
            }
            roleRow(.trash, folder: session.url(.trash), recursive: false)
                .contextMenu {
                    Button("Papierkorb leeren …") { confirmEmpty = true }
                }
        }
        .confirmationDialog("Session-Papierkorb leeren?", isPresented: $confirmEmpty) {
            Button("In den Papierkorb von macOS legen", role: .destructive) { app.emptyTrash() }
        } message: {
            Text("Die Dateien landen im Papierkorb von macOS und lassen sich dort noch zurückholen.")
        }

        Section {
            ForEach(session.manifest.albums) { a in
                Button { app.show(.album(a.id)) } label: {
                    row(a.name, symbol: "rectangle.stack", count: a.files.count, selected: app.library.source == .album(a.id))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Auswahl hinzufügen") { app.addSelected(toAlbum: a.id) }
                        .disabled(app.library.targets.isEmpty)
                    Button("Umbenennen …") { app.sheet = .renameAlbum(a.id) }
                    Button("Album löschen", role: .destructive) { app.updateSession { try $0.deleteAlbum(a.id) } }
                }
            }
        } header: {
            HStack {
                Text("Alben")
                Spacer()
                Button { app.sheet = .newAlbum } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).tip(tr("Neues Album"))
            }
        }

        Section {
            ForEach(session.manifest.smartAlbums) { a in
                Button { app.show(.smartAlbum(a.id)) } label: {
                    row(a.name, symbol: "gearshape", count: nil, selected: app.library.source == .smartAlbum(a.id))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Bearbeiten …") { app.sheet = .newSmartAlbum(a) }
                    Button("Album löschen", role: .destructive) { app.updateSession { try $0.deleteAlbum(a.id) } }
                }
            }
        } header: {
            HStack {
                Text("Intelligente Alben")
                Spacer()
                Button { app.sheet = .newSmartAlbum(nil) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).tip(tr("Neues intelligentes Album"))
            }
        }

        Section {
            ForEach(session.favoriteURLs, id: \.self) { u in
                folderRow(u, name: u.lastPathComponent, symbol: "heart")
                    .contextMenu {
                        folderMenu(u)
                        Divider()
                        Button("Aus Favoriten entfernen") { app.updateSession { try $0.removeFavorite(u) } }
                    }
            }
        } header: {
            HStack {
                Text("Favoriten")
                Spacer()
                Button { app.addFavoritePanel() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless).tip(tr("Ordner als Favorit hinzufügen"))
            }
        }
    }

    @State private var confirmEmpty = false

    private func roleRow(_ role: SessionFolderRole, folder: URL, recursive: Bool) -> some View {
        let count: Int? = role == .videos ? Session.imagesRecursive(in: folder).count : nil
        return Button { app.show(.folder(folder, recursive: recursive)) } label: {
            row(loc(role.title), symbol: role.symbol, count: count == 0 ? nil : count,
                selected: app.library.source == .folder(folder, recursive: recursive),
                badge: role == .capture && session.url(.capture) == folder ? tr("Ziel") : nil)
        }
        .buttonStyle(.plain)
        .contextMenu { folderMenu(folder) }
    }

    private func folderRow(_ u: URL, name: String, symbol: String = "folder") -> some View {
        Button { app.show(.folder(u, recursive: false)) } label: {
            row(name, symbol: symbol, count: nil, selected: app.library.source == .folder(u, recursive: false),
                badge: badge(u))
        }
        .buttonStyle(.plain)
        .contextMenu { folderMenu(u) }
    }

    /// Kennzeichnet einen Ordner, der eine Aufgabe übernommen hat.
    private func badge(_ u: URL) -> String? {
        let u = u.standardizedFileURL
        if session.url(.capture) == u { return tr("Ziel") }
        if session.url(.selects) == u && session.baseURL(.selects) != u { return tr("Auswahl") }
        if session.url(.output) == u && session.baseURL(.output) != u { return tr("Ausgabe") }
        return nil
    }

    @ViewBuilder private func folderMenu(_ u: URL) -> some View {
        Button("Als Capture-Ordner festlegen (Import-Ziel)") { app.updateSession { try $0.setFolder(.capture, u) } }
        Button("Als Auswahl-Ordner festlegen\(CommandID.moveToSelects.hint)") { app.updateSession { try $0.setFolder(.selects, u) } }
        Button("Als Ausgabe-Ordner festlegen") { app.updateSession { try $0.setFolder(.output, u) } }
        Divider()
        Button("Auswahl hierher verschieben") { app.moveSelected(to: u) }
            .disabled(app.library.targets.isEmpty)
        Button("Neuer Unterordner …") { app.sheet = .newFolder(u) }
        if !session.manifest.favorites.contains(session.store(u)) {
            Button("Zu Favoriten hinzufügen") { app.updateSession { try $0.addFavorite(u) } }
        }
        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }

    private func row(_ title: String, symbol: String, count: Int?, selected: Bool, badge: String? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(selected ? Color.accentColor : .secondary)
            Text(title).lineLimit(1).truncationMode(.middle)
            if let badge {
                Text(badge).font(.caption2).padding(.horizontal, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.25)))
            }
            Spacer(minLength: 0)
            if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary) }
        }
        .fontWeight(selected ? .semibold : .regular)
        .contentShape(Rectangle())
    }
}

/// Menüeinträge für ausgewählte Aufnahmen (Kontextmenü im Raster).
struct SessionPhotoMenu: View {
    @Bindable var app: AppModel
    /// Angeklickte Aufnahme: Gehört sie nicht zur Auswahl, gilt der Befehl nur für sie (wie im Finder).
    let clicked: URL

    private func act(_ f: @escaping () -> Void) -> () -> Void {
        {
            let lib = app.library
            if !lib.selection.contains(clicked) { lib.selection = [clicked]; lib.focused = clicked }
            f()
        }
    }

    var body: some View {
        if app.library.card != nil {
            Button("Von Karte löschen … (⌫)", role: .destructive, action: act {
                app.confirmDeleteFromCard()
            })
            Divider()
        } else if let s = app.session {
            if app.isShowingTrash {
                Button("Wiederherstellen", action: act { app.restoreFromTrash() })
            } else {
                Button("Nach Auswahl verschieben\(CommandID.moveToSelects.hint)", action: act { app.moveToSelects() })
                Button("In den Session-Papierkorb\(CommandID.moveToTrash.hint)", action: act { app.moveToTrash() })
            }
            Menu("Verschieben nach") {
                Button(loc(SessionFolderRole.capture.title) + tr(" (Ziel)"), action: act { app.moveSelected(to: s.url(.capture)) })
                ForEach(allFolders(s), id: \.self) { u in
                    Button(s.store(u), action: act { app.moveSelected(to: u) })
                }
                Divider()
                ForEach(s.favoriteURLs, id: \.self) { u in
                    Button("♥ " + u.lastPathComponent, action: act { app.moveSelected(to: u) })
                }
            }
            Menu("Zu Album hinzufügen") {
                ForEach(s.manifest.albums) { a in Button(a.name, action: act { app.addSelected(toAlbum: a.id) }) }
                Divider()
                Button("Neues Album …", action: act { app.sheet = .newAlbum })
            }
            if case .album = app.library.source {
                Button("Aus Album entfernen", action: act { app.removeSelectedFromAlbum() })
            }
            Divider()
        } else if app.library.folder != nil {
            Button("Aus Quellordner löschen …", role: .destructive, action: act {
                app.confirmDeleteFromCard()
            })
            Divider()
        }
        Button("Im Finder zeigen", action: act { app.revealInFinder(app.library.targets) })
    }

    private func allFolders(_ s: Session) -> [URL] {
        func walk(_ n: [FolderNode]?) -> [URL] { (n ?? []).flatMap { [$0.url] + walk($0.children) } }
        return [s.baseURL(.capture)] + walk(FolderNode.tree(s.baseURL(.capture))) + [s.url(.selects)]
    }
}

/// Liste der Projekte im Projekte-Ordner.
struct ProjectsBrowser: View {
    @Bindable var app: AppModel
    let session: Session

    var body: some View {
        let _ = app.sessionRevision
        let files = session.projectFiles()
        ScrollView {
            if files.isEmpty {
                Text("Noch keine Varianten. In „Sichten“ eine Serie wählen und „Variante erstellen“.")
                    .foregroundStyle(.secondary).padding(40)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 12)], spacing: 12) {
                ForEach(files, id: \.self) { u in
                    let p = try? Project.load(from: u)
                    VStack(alignment: .leading, spacing: 4) {
                        if let f = p?.frames.first?.url {
                            ThumbnailImage(url: f, size: 400).frame(height: 140)
                        } else {
                            Rectangle().fill(.quaternary).frame(height: 140)
                        }
                        Text(u.deletingPathExtension().lastPathComponent).font(.headline).lineLimit(1)
                        if let p {
                            Text("\(p.frames.count) Aufnahmen · \(p.layers.count) Ebenen · \(p.adjustments.count) Anpassungen")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(app.projectURL == u ? Color.accentColor.opacity(0.2) : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { app.load(u) }
                    .contextMenu {
                        Button("Öffnen") { app.load(u) }
                        Button("Duplizieren") { app.duplicateVariant(u) }
                        Button("Umbenennen …") { app.sheet = .renameVariant(u) }
                        Divider()
                        Button("Im Finder zeigen") { app.revealInFinder([u]) }
                        Divider()
                        Button("In den Papierkorb …", role: .destructive) { app.deleteVariant(u) }
                    }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - Dialoge

struct SessionSheetView: View {
    @Bindable var app: AppModel
    let sheet: SessionSheet

    var body: some View {
        switch sheet {
        case .newSession: NewSessionSheet(app: app)
        case .importImages: ImportSheet(app: app)
        case .newAlbum:
            NameSheet(title: tr("Neues Album"), prompt: tr("Name"), initial: tr("Album"),
                      note: app.library.targets.isEmpty ? nil : tr("\(app.library.targets.count) ausgewählte Aufnahmen kommen hinein.")) { name in
                let files = app.library.targets
                app.updateSession { _ = try $0.addAlbum(name, files: files) }
            }
        case .renameAlbum(let id):
            let a = app.session?.manifest.albums.first { $0.id == id }
            NameSheet(title: tr("Album umbenennen"), prompt: tr("Name"), initial: a?.name ?? "") { name in
                app.updateSession { try $0.renameAlbum(id, to: name) }
            }
        case .chooseSession(let series): ChooseSessionSheet(app: app, series: series)
        case .renameVariant(let u):
            NameSheet(title: tr("Variante umbenennen"), prompt: tr("Name"), initial: u.deletingPathExtension().lastPathComponent) { name in
                app.renameVariant(u, to: name)
            }
        case .bulkEdit(let photos):
            BulkEditView(app: app, photos: photos)
        case .newSmartAlbum(let a): SmartAlbumSheet(app: app, album: a ?? SmartAlbum(name: tr("Intelligentes Album"), rule: SmartRule()))
        case .newFolder(let parent):
            NameSheet(title: tr("Neuer Unterordner in \(parent.lastPathComponent)"), prompt: tr("Name"),
                      initial: NameTemplate.render("{datum}", NameTemplate.Values())) { name in
                let u = parent.appendingPathComponent(NameTemplate.safe(name), isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
                } catch {
                    app.library.status = "\(error.localizedDescription)"
                }
                app.sessionRevision += 1
            }
        case .saveTemplate:
            NameSheet(title: tr("Session als Vorlage sichern"), prompt: tr("Vorlage"), initial: app.session?.name ?? tr("Vorlage"),
                      note: tr("Gesichert werden Ordnernamen, Alben (ohne Inhalt), intelligente Alben und die Benennung.")) { name in
                guard let s = app.session else { return }
                do {
                    try s.makeTemplate(name: name).save()
                    app.library.status = tr("Vorlage „\(name)“ gesichert")
                } catch {
                    app.library.status = "\(error)"
                }
            }
        }
    }
}

struct NameSheet: View {
    let title: String
    let prompt: String
    let initial: String
    var note: String?
    let done: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField(prompt, text: $text).frame(width: 320).onSubmit(commit)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("OK", action: commit).keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .onAppear { text = initial }
    }

    private func commit() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        done(t)
        dismiss()
    }
}

/// Dialog „Neue Session“. Ohne Fenster-Modell (aus der Session-Verwaltung) geht immer ein neues Fenster auf.
struct NewSessionSheet: View {
    var app: AppModel?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newSessionInNewWindow") private var inNewWindow = true
    @AppStorage("newSessionParent") private var parentPath =
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].path
    @State private var name = ""
    @State private var templates = SessionTemplate.all()
    @State private var templateName = SessionTemplate.standard.name
    @State private var folderNames: [SessionFolderRole: String] = [:]
    @State private var error: String?

    private var parent: URL { URL(fileURLWithPath: parentPath, isDirectory: true) }
    /// Das Fenster zeigt schon etwas: dann entscheidet der Haken, ob ein neues aufgeht.
    private var canReuseWindow: Bool { app.map { !$0.isEmpty } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Neue Session").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("z. B. Dolomiten 2026-10"))
                LabeledContent("Speicherort") {
                    HStack {
                        Text(parent.path).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                        Button("Wählen …", action: choose)
                    }
                }
                Picker("Vorlage", selection: $templateName) {
                    ForEach(templates) { Text($0.name).tag($0.name) }
                }
                .tip(SettingHelp.tooltip(tr("Vorlage")))
                if canReuseWindow && app?.pendingSeries == nil {
                    Toggle("In neuem Fenster öffnen", isOn: $inNewWindow)
                        .tip(SettingHelp.tooltip(tr("In neuem Fenster öffnen")))
                }
                Section("Ordner") {
                    ForEach(SessionFolderRole.allCases) { r in
                        TextField(loc(r.title), text: Binding(get: { folderNames[r] ?? r.defaultName },
                                                         set: { folderNames[r] = $0 }))
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 460, height: canReuseWindow ? 420 : 380)
            Text("Legt \(parent.lastPathComponent)/\(NameTemplate.safe(name.isEmpty ? "…" : name))/ mit den Ordnern an. Die RAWs kommen per Import\(CommandID.importPhotos.hint) in den Capture-Ordner.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(width: 460, alignment: .leading)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red).frame(width: 460, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Anlegen", action: create).keyboardShortcut(.defaultAction)
                    .disabled(NameTemplate.safe(name).isEmpty)
            }
        }
        .padding(20)
        .onAppear { loadTemplate() }
        .onChange(of: templateName) { loadTemplate() }
    }

    private var template: SessionTemplate { templates.first { $0.name == templateName } ?? .standard }

    private func loadTemplate() {
        for r in SessionFolderRole.allCases { folderNames[r] = template.folderNames[r.rawValue] ?? r.defaultName }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = parent
        if p.runModal() == .OK, let u = p.url { parentPath = u.path }
    }

    private func create() {
        var t = template
        for (r, n) in folderNames { t.folderNames[r.rawValue] = n }
        let s: Session
        do {
            s = try Session.create(name: name, in: parent, template: t)
        } catch {
            self.error = tr("Session anlegen fehlgeschlagen: \(error)")
            return
        }
        dismiss()
        // Für eine Variante aus einem Ordner ohne Session: immer dieses Fenster.
        if let app, !canReuseWindow || !inNewWindow || app.pendingSeries != nil {
            app.replaceSession(with: s)
        } else {
            Workspace.shared.openSession(s.root)
        }
    }
}

/// Varianten gibt es nur in einer Session: Aus einem Ordner ohne Session wählt man hier, wohin
/// die Aufnahmen importiert werden und die Variante entsteht.
struct ChooseSessionSheet: View {
    @Bindable var app: AppModel
    let series: Series
    @Environment(\.dismiss) private var dismiss

    private var openSessions: [AppModel] { Workspace.shared.models.filter { $0.session != nil } }
    private var recent: [URL] {
        let open = Set(openSessions.compactMap { $0.session?.root.standardizedFileURL.path })
        return app.recentSessions.filter { !open.contains($0.standardizedFileURL.path) && FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("In welche Session?").font(.headline)
            Text("Varianten gibt es nur in einer Session. Die \(series.photos.count) Aufnahmen werden in deren Capture-Ordner kopiert, dann entsteht dort die Variante.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                if !openSessions.isEmpty {
                    Section("Geöffnet") {
                        ForEach(openSessions, id: \.session!.root) { m in
                            Button(m.session!.name) { pick(model: m) }.buttonStyle(.link)
                        }
                    }
                }
                if !recent.isEmpty {
                    Section("Zuletzt geöffnet") {
                        ForEach(recent.prefix(8), id: \.self) { u in
                            Button(u.lastPathComponent) { pick(url: u) }.buttonStyle(.link)
                        }
                    }
                }
            }
            .frame(width: 420, height: 220)
            HStack {
                Button("Andere Session …") {
                    guard let u = AppModel.chooseSession() else { return }
                    pick(url: u)
                }
                Button("Neue Session …") {
                    app.pendingSeries = series
                    dismiss()
                    DispatchQueue.main.async { app.sheet = .newSession }
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
    }

    private func pick(model m: AppModel) {
        dismiss()
        m.bringToFront()
        m.createProject(from: series)
    }

    private func pick(url: URL) {
        if let m = Workspace.shared.model(showing: Session.rootURL(for: url)) { return pick(model: m) }
        dismiss()
        // Dieses Fenster zeigt nur einen Ordner: Es übernimmt die Session.
        app.openSession(at: url)
        if app.session != nil { app.createProject(from: series) }
    }
}

/// Fotos und Ordner aus dem Finder hierher ziehen = in die Session importieren.
struct FinderDrop: ViewModifier {
    let app: AppModel
    let folder: URL?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .background(targeted ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 5))
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty, app.session != nil else { return false }
                app.importDropped(files, into: folder)
                return true
            } isTargeted: { targeted = $0 }
    }
}

extension View {
    /// `into` nil: Capture-Ordner mit Unterordner nach der Import-Benennung.
    func finderDrop(_ app: AppModel, into folder: URL?) -> some View {
        modifier(FinderDrop(app: app, folder: folder))
    }
}

struct SmartAlbumSheet: View {
    @Bindable var app: AppModel
    @State var album: SmartAlbum
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Intelligentes Album").font(.headline)
            Form {
                TextField("Name", text: $album.name)
                Picker("Sterne", selection: $album.rule.minStars) {
                    Text("egal").tag(0)
                    ForEach(1...5, id: \.self) { Text("≥ \($0) ★").tag($0) }
                }
                .tip(SettingHelp.tooltip(tr("Sterne"), tr("Nur Bilder mit mindestens so vielen Sternen.")))
                Picker("Farbetikett", selection: $album.rule.label) {
                    Text("egal").tag(String?.none)
                    ForEach(Rating.labels, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .tip(SettingHelp.tooltip(tr("Farbetikett")))
                Picker("Abgelehnte", selection: $album.rule.rejected) {
                    ForEach(SmartRule.Rejected.allCases, id: \.self) { Text(loc($0.title)).tag($0) }
                }
                .tip(SettingHelp.tooltip(tr("Abgelehnte")))
                TextField("Dateiname enthält", text: $album.rule.nameContains)
                    .tip(SettingHelp.tooltip(tr("Dateiname enthält")))
                Toggle("Nur RAW-Dateien", isOn: $album.rule.rawOnly)
                    .tip(SettingHelp.tooltip(tr("Nur RAW-Dateien")))
            }
            .formStyle(.grouped)
            .frame(width: 400, height: 280)
            Text("Durchsucht Aufnahmen, Auswahl und Favoriten der Session (nicht Ausgabe und Papierkorb).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sichern") {
                    let a = album
                    app.updateSession { try $0.setSmartAlbum(a) }
                    app.show(.smartAlbum(a.id))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(album.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }
}
