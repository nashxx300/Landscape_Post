import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

extension SessionFolderRole {
    /// Name in der App. „Auswahl“ (aus Photo_sort) heißt hier „Beste“, damit es nicht mit den markierten Bildern
    /// verwechselt wird; der Ordner auf der Platte bleibt.
    var shownTitle: String { self == .selects ? tr("Beste") : loc(title) }
}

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

/// Übersicht der Varianten der Session: Art, Stand und letzte Änderung; ein Klick wählt, ein Doppelklick öffnet.
struct ProjectsBrowser: View {
    @Bindable var app: AppModel
    let session: Session

    private enum Sort: String { case modified, name }
    private enum Show: String { case all, series, single }
    @AppStorage("variants.sort") private var sort = Sort.modified
    @AppStorage("variants.show") private var shown = Show.all
    @State private var selected: URL?
    /// Stand in Worten je Variante, im Hintergrund gelesen.
    @State private var states: [URL: String] = [:]

    private var lib: LibraryModel { app.library }

    private var entries: [VariantEntry] {
        let all = lib.variantEntries.filter { e in
            shown == .all || (shown == .series) == (e.kind == .series)
        }
        return sort == .modified ? all : all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Anzeigen", selection: $shown) {
                    Text("Alle").tag(Show.all)
                    Text("Serien").tag(Show.series)
                    Text("Einzelbilder").tag(Show.single)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Picker("Sortieren", selection: $sort) {
                    Text("Letzte Änderung").tag(Sort.modified)
                    Text("Name").tag(Sort.name)
                }
                .fixedSize()
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 5)
            Divider()
            ScrollView {
                if lib.variantsLoaded && lib.variantEntries.isEmpty && lib.unreadableVariants.isEmpty {
                    Text("Noch keine Varianten. In „Sichten“ eine Serie wählen und „Variante erstellen“.")
                        .foregroundStyle(.secondary).padding(40)
                } else if !lib.variantEntries.isEmpty && entries.isEmpty {
                    Text("Keine Variante dieser Art.").foregroundStyle(.secondary).padding(40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 12)], spacing: 12) {
                    ForEach(entries) { e in card(e) }
                    if shown == .all {
                        ForEach(lib.unreadableVariants, id: \.self) { u in unreadableCard(u) }
                    }
                }
                .padding(12)
            }
        }
        .onAppear {
            app.saveNow()
            app.refreshVariants()
        }
        .task(id: lib.variantEntries) {
            let urls = lib.variantEntries.map(\.url)
            states = await Task.detached(priority: .utility) {
                var out: [URL: String] = [:]
                for u in urls {
                    if let p = try? Project.load(from: u) { out[u] = Self.state(p) }
                }
                return out
            }.value
        }
    }

    /// Nur, was aus den gespeicherten Daten sicher hervorgeht.
    nonisolated private static func state(_ p: Project) -> String {
        var parts: [String] = []
        let developed = !p.develop.sameValues(as: .standard) || p.frames.contains { !$0.adjustments.isEmpty }
        if p.frames.count > 1 && p.workflow == .landscape {
            parts.append(p.layers.isEmpty ? tr("noch nicht aufgebaut") : tr("Ebenen aufgebaut"))
        }
        if !p.adjustments.isEmpty || !p.backgroundLook.isNeutral { parts.append(tr("mit Licht & Farbe")) }
        if developed { parts.append(parts.isEmpty ? tr("nur entwickelt") : tr("entwickelt")) }
        if p.crop != nil { parts.append(tr("zugeschnitten")) }
        return parts.isEmpty ? tr("unbearbeitet") : parts.joined(separator: " · ")
    }

    private func card(_ e: VariantEntry) -> some View {
        let open = app.projectURL?.standardizedFileURL == e.url.standardizedFileURL
        return VStack(alignment: .leading, spacing: 4) {
            if let f = e.photos.first {
                ThumbnailImage(url: f, size: 400).frame(height: 140).frame(maxWidth: .infinity)
            } else {
                Rectangle().fill(.quaternary).frame(height: 140)
            }
            HStack(spacing: 4) {
                Text(e.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if open {
                    Text("offen").font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.accentColor, in: Capsule()).foregroundStyle(.white)
                }
            }
            Group {
                Text(e.kindText)
                Text(states[e.url] ?? " ")
                Text("Geändert \(e.changedText)")
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(open ? Color.accentColor.opacity(0.2) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected == e.url ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.load(e.url) }
        .simultaneousGesture(TapGesture().onEnded { selected = e.url })
        .contextMenu { menu(e.url) }
    }

    private func unreadableCard(_ u: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(.quaternary).frame(height: 140)
            Text(u.deletingPathExtension().lastPathComponent).font(.headline).lineLimit(1)
            Text("nicht lesbar").font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.load(u) }
        .contextMenu { menu(u) }
    }

    @ViewBuilder private func menu(_ u: URL) -> some View {
        Button("Öffnen") { app.load(u) }
        Button("Duplizieren") { app.duplicateVariant(u) }
        Button("Umbenennen …") { app.sheet = .renameVariant(u) }
        Divider()
        Button("Im Finder zeigen") { app.revealInFinder([u]) }
        Divider()
        Button("In den Papierkorb …", role: .destructive) { app.deleteVariant(u) }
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
                      note: app.library.targets.isEmpty ? nil
                        : app.library.targets.count == 1 ? tr("1 ausgewählte Aufnahme kommt hinein.")
                        : tr("\(app.library.targets.count) ausgewählte Aufnahmen kommen hinein.")) { name in
                let files = app.library.targets
                app.updateSession { _ = try $0.addAlbum(name, files: files) }
            }
        case .renameAlbum(let id):
            let a = app.session?.manifest.albums.first { $0.id == id }
            NameSheet(title: tr("Album umbenennen"), prompt: tr("Name"), initial: a?.name ?? "") { name in
                app.updateSession { try $0.renameAlbum(id, to: name) }
            }
        case .chooseSession(let purpose): ChooseSessionSheet(app: app, purpose: purpose)
        case .copyIntoSession(let request): CopySheet(app: app, request: request)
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
                    app.library.status = error.localizedDescription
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
                    app.library.status = error.localizedDescription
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

/// Rückfrage, bevor Aufnahmen von außerhalb (Karte, fremder Ordner) in die Session kopiert werden.
struct CopySheet: View {
    let app: AppModel
    let request: CopyRequest
    @State private var silent = false
    @State private var chosen: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let n = request.plan?.toCopy ?? 0, folder = request.folderName
        let own = request.session.root, root = chosen ?? own
        let days = SessionChoice.days(request.purpose.photos), choices = Workspace.shared.sessionChoices
        VStack(alignment: .leading, spacing: 12) {
            Text("In die Session kopieren?").font(.headline)
            LabeledContent("Session:") {
                SessionPicker(choices: choices, days: days, selected: root) { pick($0) }
                    .tip(tr("Session, in die kopiert wird; vom selben Aufnahmetag stehen oben"))
            }
            if let m = choices.mismatch(root, days: days) {
                SessionDayHint(days: days, own: m.own, better: m.better) { pick($0) }
            }
            Text(n == 1
                 ? tr("1 Aufnahme wird nach „\(folder)“ kopiert; das Original bleibt, wo es ist.")
                 : tr("\(n) Aufnahmen werden nach „\(folder)“ kopiert; die Originale bleiben, wo sie sind."))
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Nicht mehr fragen", isOn: $silent)
                .tip(tr("Unter Einstellungen wieder einschaltbar"))
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Kopieren und bearbeiten") {
                    if silent { UserDefaults.standard.set(true, forKey: OutsideImport.suppressKey) }
                    dismiss()
                    if root.standardizedFileURL == own.standardizedFileURL { app.copyIntoSession(request) }
                    else { app.copy(request, intoSessionAt: root) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420)
        .padding(20)
        .task { await Workspace.shared.refreshSessionChoices() }
    }

    private func pick(_ folder: URL) {
        guard let s = Session.enclosing(folder) else {
            app.library.status = tr("In „\(folder.lastPathComponent)“ liegt keine Session.")
            return
        }
        chosen = s.root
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
                if canReuseWindow && app?.pendingPurpose == nil {
                    Toggle("In neuem Fenster öffnen", isOn: $inNewWindow)
                        .tip(SettingHelp.tooltip(tr("In neuem Fenster öffnen")))
                }
                Section("Ordner") {
                    ForEach(SessionFolderRole.allCases) { r in
                        TextField(r.shownTitle, text: Binding(get: { folderNames[r] ?? r.defaultName },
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
                Button("Abbrechen") { app?.pendingPurpose = nil; dismiss() }.keyboardShortcut(.cancelAction)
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
            self.error = tr("Session anlegen fehlgeschlagen: \(error.localizedDescription)")
            return
        }
        dismiss()
        // Für eine Variante aus einem Ordner ohne Session: immer dieses Fenster.
        if let app, !canReuseWindow || !inNewWindow || app.pendingPurpose != nil {
            app.replaceSession(with: s)
        } else {
            Workspace.shared.openSession(s.root)
        }
    }
}

/// Varianten gibt es nur in einer Session: Aus einem Ordner ohne Session wählt man hier, wohin
/// die Aufnahmen importiert werden, bevor die Variante entsteht bzw. die Schnellbearbeitung öffnet.
struct ChooseSessionSheet: View {
    @Bindable var app: AppModel
    let purpose: ImportPurpose
    @Environment(\.dismiss) private var dismiss

    private var explanation: String {
        let n = purpose.photos.count
        switch purpose {
        case .variant:
            return n == 1
                ? tr("Varianten gibt es nur in einer Session. Die Aufnahme wird in deren Capture-Ordner kopiert, dann entsteht dort die Variante.")
                : tr("Varianten gibt es nur in einer Session. Die \(n) Aufnahmen werden in deren Capture-Ordner kopiert, dann entsteht dort die Variante.")
        case .bulkEdit:
            return tr("Die Schnellbearbeitung speichert Varianten, und die gibt es nur in einer Session. Die Aufnahmen werden vorher in deren Capture-Ordner kopiert.")
        }
    }

    private var openSessions: [AppModel] { Workspace.shared.models.filter { $0.session != nil } }
    private var recent: [URL] {
        let open = Set(openSessions.compactMap { $0.session?.root.standardizedFileURL.path })
        return app.recentSessions.filter { !open.contains($0.standardizedFileURL.path) && FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("In welche Session?").font(.headline)
            Text(explanation)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            let sameDay = Workspace.shared.sessionChoices.matching(SessionChoice.days(purpose.photos))
            List {
                if !sameDay.isEmpty {
                    Section("Vom selben Aufnahmetag") {
                        ForEach(sameDay.prefix(4)) { c in
                            Button(c.name) { pick(url: c.root) }.buttonStyle(.link)
                        }
                    }
                }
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
                    app.pendingPurpose = purpose
                    app.present(.newSession)
                    dismiss()
                }
                Spacer()
                Button("Abbrechen") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .task { await Workspace.shared.refreshSessionChoices() }
    }

    private func pick(model m: AppModel) {
        dismiss()
        m.bringToFront()
        m.start(purpose)
    }

    private func pick(url: URL) {
        if let m = Workspace.shared.model(showing: Session.rootURL(for: url)) { return pick(model: m) }
        dismiss()
        // Dieses Fenster zeigt nur einen Ordner: Es übernimmt die Session.
        app.openSession(at: url)
        if app.session != nil { app.start(purpose) }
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
                // Aus dem eigenen Raster gezogene Bilder sind schon da; nur Fremdes importieren.
                let shown = Set(app.library.photos.map { $0.url.standardizedFileURL })
                let files = urls.filter { $0.isFileURL && !shown.contains($0.standardizedFileURL) }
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
            Text("Durchsucht Aufnahmen, Beste und Favoriten der Session (nicht Ausgabe und Papierkorb).")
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
