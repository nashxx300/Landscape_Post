import LandscapeCore
import LandscapeEditor
import PhotoSortUI
import SwiftUI

/// Station 1: die Sichten-Ansicht aus Photo_sort, ergänzt um Karte, Varianten und Import (`LibraryEmbedding`).
struct LibraryView: View {
    @Bindable var app: AppModel
    var lib: LibraryModel { app.library }

    var body: some View {
        @Bindable var browser = lib.browser
        return VStack(spacing: 0) {
            if lib.card != nil {
                CardImportBar(app: app) { browser.requestGridFocus() }
                Divider()
            }
            PhotoSortCullView(browser: browser, mirrored: ToolLayout.shared.toolsOnLeft)
        }
        .finderDrop(app, into: app.dropFolder)
        .onAppear {
            // Erst sichern, damit „zuletzt geändert“ auch die offene Variante richtig einordnet.
            app.saveNow()
            app.refreshVariants()
            browser.requestGridFocus()
        }
        // In der Ansicht selbst geändert (Größenregler, Schalter im Inspektor): merken.
        .onChange(of: browser.thumbSize) { _, v in lib.thumbSize = v }
        .onChange(of: browser.autoAdvance) { _, v in lib.autoAdvance = v }
    }
}

/// Fenster ohne Quelle: Session oder Ordner öffnen.
struct SichtenStartView: View {
    @Bindable var app: AppModel
    var lib: LibraryModel { app.library }

    var body: some View {
        VStack(spacing: 12) {
            Text("Session oder Ordner öffnen").font(.title2).foregroundStyle(.secondary)
            HStack {
                Button("Neue Session …") { app.sheet = .newSession }
                Button("Session öffnen …") { app.openSessionPanel() }
                Button("Karte sichten …") {
                    if let cand = ImportSheet.cardCandidates().first { app.showCard(cand) }
                    else { lib.openFolder() }
                }
                Button("Ordner wählen …") { lib.openFolder() }
            }
            if !app.recentSessions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Zuletzt geöffnet").font(.caption).foregroundStyle(.secondary)
                    ForEach(app.recentSessions.prefix(5), id: \.self) { u in
                        Button(u.lastPathComponent) { app.showSession(at: u) }.buttonStyle(.link)
                    }
                }
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Eigene Einträge ganz oben im Kontextmenü eines Fotos.
struct SichtenPhotoMenu: View {
    @Bindable var app: AppModel
    /// Angeklickte Aufnahme und die Aufnahmen, für die der Befehl gilt.
    let photo: PhotoInfo
    let targets: [URL]
    private var lib: LibraryModel { app.library }

    /// Gehört die angeklickte nicht zur Auswahl, gilt der Befehl nur für sie (wie im Finder).
    private func act(_ f: @escaping () -> Void) -> () -> Void {
        {
            if !lib.selection.contains(photo.url) { lib.browser.selection.select(only: photo.url) }
            f()
        }
    }

    var body: some View {
        if !photo.isVideo {
            Button("Öffnen") {
                lib.autoFocused = nil
                lib.focused = photo.url
                app.open(photo)
            }
            Button("Als Einzelbild bearbeiten") { app.editSingle(photo) }
            Button("Schnellbearbeitung (Bulk) …") {
                let wanted = Set(targets)
                app.startBulkEdit(lib.photos.filter { wanted.contains($0.url) && !$0.isVideo })
            }
            CombineMenu(app: app, clicked: photo.url)
            let chosen = lib.photos.filter { targets.contains($0.url) && !$0.isVideo }
            if chosen.count > 1 {
                Button("Variante aus Auswahl (\(chosen.count))", action: act {
                    if let s = lib.seriesFromSelection() { app.createProject(from: s) }
                })
            }
        }
        if lib.card != nil {
            let wanted = Set(targets)
            Menu(targets.count > 1 ? "\(targets.count) in Session importieren" : "In Session importieren") {
                if let s = app.session {
                    Button("Offene Session „\(s.name)“", action: act { app.importFromCard(lib.targets, into: s.root) })
                    Divider()
                }
                SessionPickerItems(choices: Workspace.shared.sessionChoices.filter { $0.root.standardizedFileURL != app.session?.root.standardizedFileURL },
                                   days: SessionChoice.days(lib.photos.filter { wanted.contains($0.url) })) { u in
                    act { app.importFromCard(lib.targets, into: u) }()
                }
                Button("Neue Session …", action: act {
                    app.openImport(selection: true)
                })
            }
            Button(DeletionPlace.label(targets.count > 1 ? Array(targets) : [photo.url], folder: lib.folder) + " (⌫)", role: .destructive,
                   action: act { app.confirmDeleteFromCard() })
        }
        if case .album = lib.source {
            Button("Aus Album entfernen", action: act { app.removeSelectedFromAlbum() })
        }
    }
}

/// Abzeichen einer Rasterzelle: offene Variante, Zahl der Varianten, Video.
struct SichtenCellBadge: View {
    @Bindable var app: AppModel
    let url: URL

    var body: some View {
        let std = url.standardizedFileURL
        let isOpen = app.project?.frames.contains { $0.url.standardizedFileURL == std } ?? false
        HStack(spacing: 3) {
            if isOpen {
                Label("offen", systemImage: "pencil")
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                    .tip(tr("Gehört zur offenen Variante „\(app.project?.name ?? "")“"))
            }
            if let variants = app.library.photoVariants[std], !variants.isEmpty {
                VariantBadge(app: app, variants: variants)
            }
            if ImageLoader.isVideo(url) {
                Image(systemName: "video.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(3)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(.white)
            }
        }
    }
}

/// Knopf in der Kopfzeile einer Serie bzw. für eine Auswahl: Gibt es schon eine Variante aus genau diesen
/// Aufnahmen, heißt er „Öffnen“ und „Neue Variante“ steht im Menü daneben, sonst erstellt er eine.
struct SeriesVariantButton: View {
    @Bindable var app: AppModel
    let series: Series

    var body: some View {
        VariantButton(app: app, photos: series.photos,
                      createTitle: series.kind == .timeBlend ? tr("Time-Blend erstellen") : tr("Variante erstellen"),
                      timeBlend: series.kind == .timeBlend) { series }
    }
}

struct VariantButton: View {
    @Bindable var app: AppModel
    let photos: [PhotoInfo]
    let createTitle: String
    let timeBlend: Bool
    let series: () -> Series?

    var body: some View {
        let existing = app.library.variants(exactly: photos)
        let create = { if let s = series() { timeBlend ? app.createTimeBlendProject(from: s) : app.createProject(from: s) } }
        let createBlend = { if let s = series() { app.createTimeBlendProject(from: s) } }
        if let newest = existing.first {
            Menu {
                ForEach(existing) { e in
                    Button(e.menuTitle) { app.load(e.url) }
                }
                Divider()
                Button("Neue Variante", systemImage: "plus.square.on.square", action: create)
                if !timeBlend && photos.count >= 4 {
                    Button("Neue Variante als Time-Blend", systemImage: "clock.arrow.circlepath", action: createBlend)
                }
            } label: {
                Label("Öffnen", systemImage: "square.stack.3d.up")
            } primaryAction: {
                openExisting()
            }
            .controlSize(.small)
            .fixedSize()
            .tip(tr("„\(newest.name)“ öffnen (zuletzt geändert)"))
        } else if timeBlend {
            Button(createTitle, systemImage: "clock.arrow.circlepath", action: create)
                .controlSize(.small)
        } else {
            Menu {
                Button("Variante erstellen", systemImage: "plus.square.on.square", action: create)
                if photos.count >= 4 {
                    Button("Als Time-Blend (mit Vorselektion)", systemImage: "clock.arrow.circlepath", action: createBlend)
                }
            } label: {
                Label(createTitle, systemImage: "plus.square.on.square")
            } primaryAction: {
                create()
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    /// Die zuletzt geänderte Variante aus genau diesen Aufnahmen öffnen (frisch von der Platte gelesen).
    private func openExisting() {
        if let u = app.existingVariant(for: Series(photos: photos, kind: .focus, roles: [])) {
            app.load(u)
        } else {
            app.refreshVariants()
        }
    }
}

/// Ergänzung zum Inspektor: Aufnahmedaten wie in Entwickeln, Varianten und Schnellbearbeitung.
struct SichtenInspector: View {
    @Bindable var app: AppModel
    let url: URL?
    private var lib: LibraryModel { app.library }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url, let p = lib.photos.first(where: { $0.url == url }) {
                PhotoInfoGrid(p: p, complete: false).font(.callout)
            }
            let selected = lib.photos.filter { lib.selection.contains($0.url) && !$0.isVideo }
            let bulk = selected.isEmpty ? lib.filteredPhotos.filter { !$0.isVideo } : selected
            if !bulk.isEmpty {
                Button { app.startBulkEdit(bulk) } label: {
                    Label("Schnellbearbeitung (\(bulk.count))", systemImage: "wand.and.stars")
                }
                .controlSize(.small)
                .tip(tr("Schnelle Bulk-Bearbeitung mit Bildanalyse & Presets (Radiant-/ON1-Prinzip)"))
                Text("Analysiert die Bilder und schlägt Werte vor. Gespeichert wird jedes als eigene Einzelbild-Variante; eine vorhandene wird aktualisiert.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if lib.selection.count > 1, !selected.isEmpty {
                VariantButton(app: app, photos: selected,
                              createTitle: tr("Variante aus Auswahl (\(lib.selection.count))"), timeBlend: false) {
                    lib.seriesFromSelection()
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Ergänzung zur Seitenleiste: Varianten und Videos der Session, Karte bzw. gesichteter Ordner.
struct SichtenSidebar: View {
    @Bindable var app: AppModel
    private var lib: LibraryModel { app.library }
    @State private var videoCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let session = app.session {
                VStack(alignment: .leading, spacing: 0) {
                    DKSidebarRow(icon: SessionFolderRole.projects.symbol, title: SessionFolderRole.projects.shownTitle,
                                 count: lib.variantEntries.count, isSelected: lib.showsProjects,
                                 action: { app.show(.projects) })
                    if videoCount > 0 {
                        DKSidebarRow(icon: SessionFolderRole.videos.symbol, title: SessionFolderRole.videos.shownTitle,
                                     count: videoCount, isSelected: lib.folder == session.baseURL(.videos),
                                     action: { app.show(.folder(session.baseURL(.videos), recursive: true)) })
                    }
                }
                .task(id: "\(session.root.path)-\(app.sessionRevision)") {
                    let videos = session.baseURL(.videos)
                    videoCount = await Task.detached(priority: .utility) { Session.imagesRecursive(in: videos).count }.value
                }
            }
            if let root = activeCardRoot {
                CardSidebarSections(app: app, root: root)
            }
        }
    }

    /// Aktive Speicherkarte oder gesichteter Quellordner (auch sichtbar, wenn eine Session offen ist).
    private var activeCardRoot: URL? {
        if let cf = lib.cullFolder { return cf }
        if let f = lib.folder, let card = CardRatings.cardRoot(of: f) {
            let dcim = card.appendingPathComponent("DCIM")
            return FileManager.default.fileExists(atPath: dcim.path) ? dcim : card
        }
        if let c = Workspace.shared.card { return c.dcim }
        if let c = Workspace.shared.cards.first { return c }
        if app.session == nil { return lib.cardOrCullRoot }
        return nil
    }
}

/// Aufgaben eines Session-Ordners (Import-Ziel, Beste, Ausgabe) und Leeren des Papierkorbs.
struct SichtenFolderMenu: View {
    @Bindable var app: AppModel
    let folder: URL

    var body: some View {
        if let session = app.session {
            Divider()
            if folder.standardizedFileURL == session.url(.trash).standardizedFileURL {
                Button("Papierkorb leeren …") { app.confirmEmptyTrash() }
            } else {
                Button("Als Capture-Ordner festlegen (Import-Ziel)") { app.updateSession { try $0.setFolder(.capture, folder) } }
                Button("Als Ordner „Beste“ festlegen\(CommandID.moveToSelects.hint)") { app.updateSession { try $0.setFolder(.selects, folder) } }
                Button("Als Ausgabe-Ordner festlegen") { app.updateSession { try $0.setFolder(.output, folder) } }
            }
        }
    }
}

/// EXIF einer Aufnahme (Sichten und Aufnahmedaten in Entwickeln): oben Kacheln, darunter Zeilen.
struct PhotoInfoGrid: View {
    let p: PhotoInfo
    /// `false`: ohne Zeit, Kamera, Objektiv und Größe, die im Inspektor schon oben stehen.
    var complete = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExifTiles(p: p)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                if complete {
                    row(loc("Aufnahme", context: "Zeit"), p.date.map { Series.timeFormatter.string(from: $0) } ?? "–")
                    row(tr("Kamera"), p.camera ?? "–")
                    row(tr("Objektiv"), p.lens ?? "–")
                    row(tr("Größe"), "\(p.width) × \(p.height)")
                }
                if let v = p.focusMode { row(tr("Fokus"), v) }
                if let v = p.whiteBalance { row(tr("Weißabgleich"), v) }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }
}

/// Zwei Reihen Kacheln: Belichtungswerte, darunter Programm, Messmethode, Blitz, Dateiart, GPS.
struct ExifTiles: View {
    let p: PhotoInfo

    var body: some View {
        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            GridRow {
                tile(p.iso.flatMap { Int(exactly: $0.rounded(.towardZero)) }.map { "ISO \($0)" }, help: "ISO")
                tile(p.fNumber.map { String(format: "ƒ/%g", $0) }, help: tr("Blende"))
                tile(p.exposureTime.flatMap { t in   // 0 steht in beschädigten Fotos: 1/0 ließe sich nicht umwandeln.
                    t >= 1 ? String(format: "%g s", t) : t > 0 ? Int(exactly: (1 / t).rounded()).map { "1/\($0) s" } : nil },
                     help: tr("Belichtungszeit"))
                tile(p.exposureBias.map { String(format: "%+.1f EV", $0) }, help: tr("Belichtungskorrektur"))
                tile(p.focalLength.map { String(format: "%g mm", $0) }, help: tr("Brennweite"))
            }
            GridRow {
                tile(programLetter, help: p.program ?? tr("Belichtungsprogramm"))
                symbolTile(metering.symbol, on: p.meteringMode != nil, help: metering.name)
                symbolTile(p.flashFired == true ? "bolt.fill" : "bolt.slash", on: p.flashFired == true,
                           help: p.flashFired == true ? tr("Blitz ausgelöst") : tr("Kein Blitz"))
                tile(ImageLoader.rawExtensions.contains(p.url.pathExtension.lowercased())
                     ? "RAW" : p.url.pathExtension.uppercased(), help: tr("Dateiart"))
                symbolTile("mappin.and.ellipse", on: p.hasGPS == true,
                           help: p.hasGPS == true ? tr("GPS-Position vorhanden") : tr("Keine GPS-Position"))
            }
        }
        .padding(1)
        .background(Color.secondary.opacity(0.35))
        .font(.callout.monospacedDigit())
    }

    /// „Manuell (M)“ → „M“.
    private var programLetter: String? {
        guard let s = p.program else { return nil }
        if let a = s.firstIndex(of: "("), let b = s.firstIndex(of: ")"), a < b { return String(s[s.index(after: a)..<b]) }
        return String(s.prefix(1))
    }

    private var metering: (symbol: String, name: String) {
        switch p.meteringMode {
        case 1: ("camera.metering.center.weighted.average", tr("Integralmessung"))
        case 2: ("camera.metering.center.weighted", tr("Mittenbetonte Messung"))
        case 3: ("camera.metering.spot", tr("Spotmessung"))
        case 4: ("camera.metering.multispot", tr("Mehrfeld-Spotmessung"))
        case 5: ("camera.metering.matrix", tr("Matrixmessung"))
        case 6: ("camera.metering.partial", tr("Selektivmessung"))
        default: ("camera.metering.unknown", tr("Messmethode unbekannt"))
        }
    }

    private func tile(_ text: String?, help: String) -> some View {
        Text(text ?? "–")
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(text == nil ? .tertiary : .primary)
            .modifier(TileFrame(help: help))
    }

    private func symbolTile(_ name: String, on: Bool, help: String) -> some View {
        Image(systemName: name)
            .imageScale(.large)
            .foregroundStyle(on ? .primary : .tertiary)
            .modifier(TileFrame(help: help))
    }

    private struct TileFrame: ViewModifier {
        let help: String
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Color(nsColor: .controlBackgroundColor))
                .tip(help)
        }
    }
}

/// Zeigt nur Aufnahmen ab einer Bewertung (Serienliste und Filmstreifen beim Sichten der Karte).
struct StarsFilterPicker: View {
    @Bindable var lib: LibraryModel

    var body: some View {
        Picker("Filter", selection: $lib.minStars) {
            Text("Alle").tag(0)
            ForEach(1...5, id: \.self) { Text("≥ \($0) ★").tag($0) }
            Text("Abgelehnt").tag(-1)
            // Im Filter-Fenster der Galerie einzeln angekreuzte Sterne.
            if lib.minStars == 99 { Text("Eigene").tag(99) }
        }
        .tip(SettingHelp.tooltip(tr("Filter")))
    }
}

/// Seitenleistenbereich für Speicherkarten und Sichten:
/// Ordnerbaum (z. B. DCIM und Kamera-Unterordner) mit Anzahl der Fotos und Videos.
struct CardSidebarSections: View {
    @Bindable var app: AppModel
    let root: URL
    @State private var tree: [FolderNode] = []
    @State private var rootCounts: (photos: Int, videos: Int)?
    @State private var folderCounts: [URL: (photos: Int, videos: Int)] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(headerTitle).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                headerButtons
            }
            allPhotosRow

            ForEach(tree) { node in
                OutlineGroup(node, children: \.children) { n in
                    folderRow(n)
                        .padding(.leading, 8)
                }
            }
        }
        .padding(.horizontal, 8)
        .task(id: "\(root.path)-\(app.sessionRevision)") { await loadTree() }
        .task(id: "\(root.path)-\(app.sessionRevision)") { await Workspace.shared.refreshSessionChoices() }
    }

    private var headerTitle: String {
        if let vol = CardRatings.cardRoot(of: root) {
            let name = (try? vol.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? vol.lastPathComponent
            return tr("Karte „\(name)“")
        }
        return tr("Ordner „\(root.lastPathComponent)“")
    }

    /// Oberste Zeile: die ganze Karte bzw. der ganze Ordner samt Unterordnern.
    private var allPhotosRow: some View {
        let isCard = CardRatings.cardRoot(of: root) != nil
        let isAllSelected: Bool = {
            if case .folder(let u, let rec) = app.library.source {
                return u.standardizedFileURL == root.standardizedFileURL && rec
            }
            return false
        }()
        return Button {
            app.library.cullFolder = root
            app.show(.folder(root, recursive: true))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCard ? "sdcard.fill" : "folder.fill")
                    .foregroundStyle(isAllSelected ? Color.accentColor : .secondary)
                Text("Alle Aufnahmen (\(root.lastPathComponent))").lineLimit(1)
                Spacer(minLength: 4)
                if let rc = rootCounts {
                    countBadges(photos: rc.photos, videos: rc.videos)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isAllSelected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 5))
        .contextMenu {
            Button("Importieren …") {
                app.library.cullFolder = root
                app.show(.folder(root, recursive: true))
                app.sheet = .importImages
            }
            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
        }
    }

    /// Ordnerbaum und Anzahlen im Hintergrund lesen.
    private func loadTree() async {
        let rootURL = root
        let result = await Task.detached(priority: .utility) { () -> ([FolderNode], (photos: Int, videos: Int), [URL: (photos: Int, videos: Int)]) in
            let rc = Self.counts(in: rootURL, recursive: true)
            let t = FolderNode.tree(rootURL) ?? []
            var map: [URL: (photos: Int, videos: Int)] = [:]
            func walk(_ nodes: [FolderNode]) {
                for n in nodes {
                    let hasChildren = !(n.children?.isEmpty ?? true)
                    map[n.url] = Self.counts(in: n.url, recursive: hasChildren)
                    if let ch = n.children { walk(ch) }
                }
            }
            walk(t)
            return (t, rc, map)
        }.value
        tree = result.0
        rootCounts = result.1
        folderCounts = result.2
    }

    @ViewBuilder private var headerButtons: some View {
        if let vol = CardRatings.cardRoot(of: root) {
            Button { app.ejectCard(vol) } label: { Image(systemName: "eject.fill") }
                .buttonStyle(.borderless).tip(tr("Karte auswerfen"))
        } else if app.session != nil {
            Button {
                app.library.cullFolder = nil
                if let s = app.session { app.show(.folder(s.baseURL(.capture), recursive: true)) }
            } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).tip(tr("Quellordner ausblenden"))
        }
    }

    private func folderRow(_ node: FolderNode) -> some View {
        let url = node.url
        let hasChildren = !(node.children?.isEmpty ?? true)
        let isSelected: Bool = {
            if case .folder(let u, let rec) = app.library.source {
                return u.standardizedFileURL == url.standardizedFileURL && rec == hasChildren
            }
            return false
        }()
        let c = folderCounts[url]
        return Button {
            app.library.cullFolder = root
            app.show(.folder(url, recursive: hasChildren))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                Text(node.name).lineLimit(1)
                Spacer(minLength: 4)
                if let c {
                    countBadges(photos: c.photos, videos: c.videos)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 5))
        .contextMenu {
            Button("Diesen Ordner importieren …") {
                app.library.cullFolder = root
                app.show(.folder(url, recursive: hasChildren))
                app.sheet = .importImages
            }
            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    @ViewBuilder
    private func countBadges(photos: Int, videos: Int) -> some View {
        HStack(spacing: 4) {
            if videos > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "video.fill")
                    Text("\(videos)")
                }
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Color.accentColor.opacity(0.2), in: Capsule())
                .foregroundStyle(.primary)
                .tip("\(videos) \(videos == 1 ? tr("Video") : tr("Videos"))")
            }
            Text("\(photos)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .tip("\(photos) \(photos == 1 ? tr("Foto") : tr("Fotos"))")
        }
    }

    nonisolated private static func counts(in url: URL, recursive: Bool) -> (photos: Int, videos: Int) {
        let files = recursive ? Session.imagesRecursive(in: url) : Library.imageFiles(in: url)
        let vids = files.filter(ImageLoader.isVideo).count
        return (files.count - vids, vids)
    }
}

/// Klickbares Varianten-Badge an einem Thumbnail: öffnet ein Popover mit allen Varianten, die dieses Foto enthalten,
/// nach Serie und Einzelbild getrennt, zuletzt geänderte zuerst.
private struct VariantBadge: View {
    @Bindable var app: AppModel
    let variants: [VariantEntry]
    @State private var show = false

    var body: some View {
        Button {
            app.saveNow()
            app.refreshVariants()
            show.toggle()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "square.stack.3d.up.fill")
                Text("\(variants.count)")
            }
            .font(.system(size: 9, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.accentColor.opacity(0.22), in: Capsule())
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
        .tip(variants.count == 1 ? tr("1 Variante – Klick zum Öffnen") : tr("\(variants.count) Varianten – Klick zum Öffnen"))
        .popover(isPresented: $show) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Varianten mit diesem Foto")
                    .font(.headline)
                group(tr("Serie"), variants.filter { $0.kind == .series })
                group(tr("Einzelbild"), variants.filter { $0.kind == .single })
            }
            .padding(10)
            .frame(minWidth: 260)
        }
    }

    @ViewBuilder private func group(_ title: String, _ entries: [VariantEntry]) -> some View {
        if !entries.isEmpty {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(entries) { e in
                let open = app.projectURL?.standardizedFileURL == e.url.standardizedFileURL
                Button {
                    show = false
                    app.load(e.url)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").opacity(open ? 1 : 0)
                        Text(e.name).lineLimit(1).truncationMode(.middle).fontWeight(open ? .semibold : .regular)
                        Spacer(minLength: 8)
                        Text(e.changedText).font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Rechtsklick auf ausgewählte Aufnahmen: Kombinieren mit einer Verrechnung, die angeklickte als Basis.
struct CombineMenu: View {
    @Bindable var app: AppModel
    let clicked: URL

    private var count: Int {
        let lib = app.library
        return lib.selection.contains(clicked) ? lib.targets.count : 1
    }

    var body: some View {
        Menu(count == 1 ? tr("Kombinieren (1 Aufnahme)") : tr("Kombinieren (\(count) Aufnahmen)")) {
            ForEach(CombineMethod.allCases.filter { $0 != .mixed }) { m in
                Button { app.combine(clicked, as: m) } label: {
                    Label(m == .montage ? tr("Montage – dieses Bild als Hintergrund") : m.title, systemImage: m.symbol)
                }
            }
        }
        .disabled(count < 2)
    }
}
