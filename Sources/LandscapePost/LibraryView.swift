import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Station 1: Ordner sichten, bewerten, Serien erkennen, Projekt anlegen.
struct LibraryView: View {
    @Bindable var app: AppModel
    var lib: LibraryModel { app.library }
    @State private var loupe = false
    @State private var zoom = false
    @State private var zoomAnchor = UnitPoint.center
    @FocusState private var gridFocused: Bool
    /// Breite der Galerie, um ↑/↓ eine Zeile weit springen zu lassen.
    @State private var gridWidth: CGFloat = 800
    /// Linke Leiste im Einzelbild (Bewertung, EXIF); eingeklappt wird das Bild größer.
    @AppStorage("sichten.infoPanel") private var infoPanel = true
    /// Linke Ordner- und Serienleiste in der Rasteransicht.
    @AppStorage("sichten.leftSidebar") private var showLeftSidebar = true

    var body: some View {
        let showLeft = !single && showLeftSidebar
        // Einzelbild: links die Infoleiste, unten der Filmstreifen. Serienliste
        // und Inspektor bleiben in der Ansicht (nur eingeklappt), sonst baut die Teilung neu auf und die Tasten
        // gehen verloren. Wie in den anderen Stationen: Ordner links, Inspektor rechts (gespiegelt mit „Werkzeuge
        // links“).
        let nav = seriesList
            .frame(minWidth: showLeft ? 220 : 0, idealWidth: showLeft ? 260 : 0, maxWidth: showLeft ? 360 : 0)
            .opacity(showLeft ? 1 : 0)
        // Leer im Einzelbild: ohne volle Höhe schrumpft die ganze Teilung auf einen Streifen in der Fenstermitte.
        let inspector = VStack { if !single { inspectorContent(preview: true) } }
            .frame(minWidth: single ? 0 : 280, idealWidth: single ? 0 : 330, maxWidth: single ? 0 : 420,
                   maxHeight: .infinity)
        let mirrored = ToolLayout.shared.toolsOnLeft
        return HSplitView {
            if mirrored { inspector } else { nav }
            VStack(spacing: 0) {
                if lib.card != nil {
                    CardImportBar(app: app, showSidebar: single ? $infoPanel : $showLeftSidebar, loupe: $loupe) {
                        refocus()
                    }
                }
                if !loupe, lib.source != .projects, lib.source != nil {
                    GalleryBar(lib: lib, showSidebar: $showLeftSidebar, loupe: $loupe) { refocus() }
                }
                // Tasten für Raster und Einzelbild gemeinsam, damit der Fokus beim Umschalten bleibt.
                ScrollViewReader { proxy in
                    ZStack {
                        if lib.source == .projects, let session = app.session {
                            ProjectsBrowser(app: app, session: session)
                        } else {
                            grid
                        }
                        if loupe, lib.focused != nil {
                            SingleView(lib: lib, order: flatOrder, zoom: $zoom, zoomAnchor: $zoomAnchor,
                                       showInfo: $infoPanel, refocus: refocus,
                                       closeLoupe: { loupe = false; zoom = false }) {
                                VStack(spacing: 0) {
                                    if let root = activeCardRoot {
                                        List {
                                            CardSidebarSections(app: app, root: root)
                                        }
                                        .listStyle(.sidebar)
                                        .frame(maxHeight: 240)
                                        Divider()
                                    }
                                    ScrollView {
                                        inspectorContent(preview: false)
                                    }
                                }
                            }
                        }
                    }
                    .focusable()
                    .focused($gridFocused)
                    .focusEffectDisabled()
                    .onKeyPress(phases: .down) { press in handleKey(press, proxy: proxy) }
                    .onAppear {
                        gridFocused = true
                        startCard()
                        lib.refreshPhotoVariants(session: app.session)
                        scrollToFocused(proxy)
                    }
                    // Neues Fenster (z. B. Karte sichten): Fokus erst, wenn es aktiv ist und Bilder zeigt.
                    .onChange(of: lib.source) { gridFocused = true; startCard() }
                    .onChange(of: lib.photos.count) { gridFocused = true; startCard() }
                    .onChange(of: loupe) { _, isLoupe in
                        if !isLoupe { scrollToFocused(proxy) }
                    }
                    .onChange(of: app.sessionRevision) { lib.refreshPhotoVariants(session: app.session) }
                    .onChange(of: app.session?.root) { lib.refreshPhotoVariants(session: app.session) }
                    .onChange(of: lib.focused) { _, f in
                        if let f, !loupe { DispatchQueue.main.async { proxy.scrollTo(f, anchor: .center) } }
                    }
                    // Filter blendet das gezeigte Bild aus: beim ersten gezeigten weitermachen.
                    .onChange(of: lib.filter) {
                        if let f = lib.focused, !flatOrder.contains(f), let first = flatOrder.first {
                            lib.focused = first
                            lib.selection = [first]
                        }
                        refocus()
                    }
                }
            }
            .frame(minWidth: 500)
            if mirrored { nav } else { inspector }
        }
        .overlay {
            if lib.source == nil {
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
            }
        }
    }

    /// Einzelbild (Escape oder G führt ins Raster mit Serienliste).
    private var single: Bool { loupe && lib.focused != nil }

    /// Fokus neu setzen, auch wenn er schon `true` ist (nach Neuaufbau der Ansicht greift das sonst nicht).
    private func refocus() {
        gridFocused = false
        DispatchQueue.main.async { gridFocused = true }
    }

    /// Scrollt nach einem Ansichts- oder Stationswechsel zuverlässig zur fokussierten Aufnahme
    /// (ein zweiter kurzer Verzögerungs-Schritt greift auch bei großen LazyVGrids nach dem Layout).
    private func scrollToFocused(_ proxy: ScrollViewProxy) {
        guard let f = lib.focused, !loupe else { return }
        DispatchQueue.main.async { proxy.scrollTo(f, anchor: .center) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard lib.focused == f, !loupe else { return }
            proxy.scrollTo(f, anchor: .center)
        }
    }

    /// Wählt beim Öffnen einer Karte oder eines Ordners automatisch die erste Aufnahme aus,
    /// ohne die gewählte Ansicht (Raster / Einzelbild) zu überschreiben.
    private func startCard() {
        guard lib.focused == nil, let first = flatOrder.first else { return }
        lib.focused = first
        if lib.selection.isEmpty { lib.selection = [first] }
    }

    /// Aktive Speicherkarte oder gesichteter Quellordner (auch sichtbar, wenn eine Session offen ist).
    private var activeCardRoot: URL? {
        if let cf = lib.cullFolder { return cf }
        if let f = lib.folder, let card = CardRatings.cardRoot(of: f) {
            let dcim = card.appendingPathComponent("DCIM")
            return FileManager.default.fileExists(atPath: dcim.path) ? dcim : card
        }
        if let c = Workspace.shared.card { return c.dcim }
        if let cand = ImportSheet.cardCandidates().first { return cand }
        if app.session == nil { return lib.cardOrCullRoot }
        return nil
    }

    // MARK: Serienliste

    private var seriesList: some View {
        VStack(spacing: 0) {
            StarsFilterPicker(lib: lib).padding(8)
            List {
                if let root = activeCardRoot {
                    CardSidebarSections(app: app, root: root)
                }
                if let session = app.session {
                    SessionSidebarSections(app: app, session: session)
                }
                Section(lib.title.isEmpty ? "Serien" : "Serien in „\(lib.title)“") {
                ForEach(lib.visibleSeries.filter { $0.kind != .single }) { s in
                    Button {
                        lib.selection = Set(s.photos.map(\.url))
                        lib.focused = s.photos.first?.url
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loc(s.kind.title)).font(.headline)
                            Text("\(s.photos.count) Aufnahmen · \(Series.timeFormatter.string(from: s.photos.first?.date ?? .distantPast))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Variante aus Serie erstellen") { app.createProject(from: s) }
                    }
                }
                }
            }
            .listStyle(.sidebar)
            Divider()
            Text(lib.status).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
    }

    // MARK: Raster

    private var flatOrder: [URL] { lib.visibleURLs }

    private var grid: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    ForEach(lib.visibleSeries) { s in
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: lib.thumbSize, maximum: lib.thumbSize * 1.4),
                                                         spacing: 8)], spacing: 8) {
                                ForEach(Array(zip(s.photos, s.roles)), id: \.0.url) { p, role in
                                    cell(p, role: s.kind != .single ? role : nil)
                                        .id(p.url)
                                        .contextMenu {
                                            if !p.isVideo {
                                                Button("Als Einzelbild bearbeiten") {
                                                    app.editSingle(p)
                                                }
                                                Button("Schnellbearbeitung (Bulk) …") {
                                                    let targets = lib.selection.contains(p.url) && lib.selection.count > 1
                                                        ? lib.photos.filter { lib.selection.contains($0.url) && !$0.isVideo }
                                                        : [p]
                                                    app.sheet = .bulkEdit(targets)
                                                }
                                                CombineMenu(app: app, clicked: p.url)
                                                Divider()
                                            }
                                            SessionPhotoMenu(app: app, clicked: p.url)
                                        }
                                }
                            }
                            .padding(.horizontal, 10)
                        } header: {
                            header(s)
                        }
                    }
                }
                .padding(.bottom, 20)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .finderDrop(app, into: app.dropFolder)
    }

    private func header(_ s: Series) -> some View {
        HStack {
            if s.photos.count > 1 {
                Menu {
                    ForEach(SeriesKind.allCases, id: \.self) { kind in
                        Button {
                            lib.setSeriesKind(s.id, to: kind)
                        } label: {
                            if s.kind == kind {
                                Label(kind == .single ? tr("Einzelbilder") : loc(kind.title), systemImage: "checkmark")
                            } else {
                                Text(kind == .single ? tr("Einzelbilder") : loc(kind.title))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(s.kind == .single ? tr("Einzelbilder") : loc(s.kind.title)).font(.headline)
                        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .tip(tr("Serienart ändern"))
            } else {
                Text(loc(s.kind.title)).font(.headline)
            }
            Text("\(s.photos.count) · \(Series.timeFormatter.string(from: s.photos.first?.date ?? .distantPast))")
                .foregroundStyle(.secondary)
            Spacer()
            if s.kind == .timeBlend {
                Button("Time-Blend erstellen", systemImage: "clock.arrow.circlepath") { app.createTimeBlendProject(from: s) }
                    .controlSize(.small)
            } else if s.kind != .single {
                Menu {
                    Button("Variante erstellen", systemImage: "plus.square.on.square") { app.createProject(from: s) }
                    if s.photos.count >= 4 {
                        Button("Als Time-Blend (mit Vorselektion)", systemImage: "clock.arrow.circlepath") {
                            app.createTimeBlendProject(from: s)
                        }
                    }
                } label: {
                    Label("Variante erstellen", systemImage: "plus.square.on.square")
                } primaryAction: {
                    app.createProject(from: s)
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    private func cell(_ p: PhotoInfo, role: Role?) -> some View {
        let r = lib.rating(p.url)
        let selected = lib.selection.contains(p.url)
        return VStack(spacing: 4) {
            ThumbnailImage(url: p.url, size: Self.pixels(lib.thumbSize))
                .frame(height: lib.thumbSize * 0.76)
                .opacity(r.isRejected || lib.belowImport(p.url) ? 0.35 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if p.isVideo {
                        HStack(spacing: 3) {
                            Image(systemName: "video.fill")
                            if let dur = p.durationText {
                                Text(dur)
                            }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                        .foregroundStyle(.white)
                        .padding(4)
                    }
                }
            HStack(spacing: 4) {
                if let c = Rating.color(r.label) { Circle().fill(c).frame(width: 8, height: 8) }
                if p.isVideo {
                    Image(systemName: "video").font(.caption).foregroundStyle(.secondary)
                }
                Text(p.fileName).font(.caption).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                if let variants = lib.photoVariants[p.url.standardizedFileURL], !variants.isEmpty {
                    VariantBadge(app: app, variants: variants)
                }
                if let role {
                    Image(systemName: role.symbol).font(.caption).foregroundStyle(.secondary).tip(loc(role.title))
                }
                if lib.imported.contains(p.url) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green).tip(tr("Schon importiert"))
                }
            }
            StarsView(stars: r.stars).font(.system(size: 9))
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor.opacity(0.25) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(lib.focused == p.url ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        // Doppelklick: als Einzelbild in Entwickeln öffnen (Lupe: Leertaste).
        .onTapGesture(count: 2) {
            lib.focused = p.url
            // Auf der Karte oder bei Videos: Doppelklick zeigt das Einzelbild / Video-Player.
            if lib.card != nil || p.isVideo { lib.selection = [p.url]; loupe = true } else { app.editSingle(p) }
        }
        .onTapGesture { click(p.url) }
    }

    /// Pixelgröße der Vorschau zur Zellgröße (wenige Stufen, damit der Zwischenspeicher passt).
    static func pixels(_ points: Double) -> Int {
        points <= 200 ? 400 : points <= 380 ? 800 : 1400
    }

    /// Bilder pro Zeile im adaptiven Raster.
    private var columns: Int {
        max(1, Int((gridWidth - 20 + 8) / (lib.thumbSize + 8)))
    }

    private func click(_ u: URL) {
        gridFocused = true
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if lib.selection.contains(u) { lib.selection.remove(u) } else { lib.selection.insert(u) }
        } else if mods.contains(.shift), let f = lib.focused,
                  let a = flatOrder.firstIndex(of: f), let b = flatOrder.firstIndex(of: u) {
            lib.selection.formUnion(flatOrder[min(a, b)...max(a, b)])
        } else {
            lib.selection = [u]
        }
        lib.focused = u
    }

    private func handleKey(_ press: KeyPress, proxy: ScrollViewProxy) -> KeyPress.Result {
        let order = flatOrder
        func move(_ step: Int, extend: Bool = false) {
            guard !order.isEmpty else { return }
            let cur = lib.focused.flatMap { order.firstIndex(of: $0) } ?? -step
            let next = order[min(max(cur + step, 0), order.count - 1)]
            if extend { lib.selection.insert(next) } else { lib.selection = [next] }
            lib.focused = next
            // 100 % bleibt beim Weiterblättern (Schärfe vergleichen).
            proxy.scrollTo(next)
        }
        // Noch nichts gewählt: beim ersten Bild anfangen.
        if lib.focused == nil, lib.selection.isEmpty, let first = order.first {
            lib.focused = first
            lib.selection = [first]
        }
        // Sterne: danach weiter zum nächsten Bild (nicht, wenn mehrere ausgewählt sind).
        func rate(_ n: Int) {
            let single = lib.selection.count <= 1
            let cur = lib.focused
            lib.setStars(n)
            guard lib.autoAdvance && single else { return }
            let now = flatOrder
            if let cur, !now.contains(cur), let i = order.firstIndex(of: cur) {
                // Fällt durch den Filter heraus: zum nächsten noch gezeigten Bild.
                guard let next = order[(i + 1)...].first(where: now.contains) ?? now.last else { return }
                lib.selection = [next]
                lib.focused = next
                proxy.scrollTo(next)
            } else {
                move(1)
            }
        }
        for c in CommandID.matching(press, in: .library) {
            switch c {
            case .reject: rate(-1)
            case .labelRed, .labelYellow, .labelGreen, .labelBlue: if lib.card == nil { lib.setLabel(c.photoLabel!) }
            // Seitenleiste links im Einzelbild oder Raster ein- und ausklappen.
            case .toggleInfo: if loupe { infoPanel.toggle() } else { showLeftSidebar.toggle() }
            case .loupeZoom where loupe: zoom.toggle(); zoomAnchor = .center
            // Galerie; nochmal dieselbe Taste zurück zum Einzelbild.
            case .toggleGallery:
                if loupe { loupe = false; zoom = false } else if lib.focused != nil { loupe = true }
                if let f = lib.focused { DispatchQueue.main.async { proxy.scrollTo(f, anchor: .center) } }
            case .thumbsLarger where !loupe, .thumbsSmaller where !loupe:
                lib.scaleThumbs(c == .thumbsLarger ? 1.25 : 0.8)
                if let f = lib.focused { DispatchQueue.main.async { proxy.scrollTo(f, anchor: .center) } }
            default:
                guard let n = c.stars else { continue }
                rate(n)
            }
            return .handled
        }
        // ⌫ (Rücktaste): auf der Karte / im Quellordner mit Sicherheitsabfrage löschen, in der Session in den Papierkorb.
        if press.key == .delete || press.key == .deleteForward {
            if lib.card != nil || app.session == nil {
                app.confirmDeleteFromCard()
                return .handled
            } else if !app.isShowingTrash {
                app.moveToTrash()
                return .handled
            }
        }
        if press.key == .space || press.key == .return {
            loupe.toggle(); zoom = false; return .handled
        }
        if press.key == .escape {
            if zoom { zoom = false } else { loupe = false }
            return .handled
        }
        guard !order.isEmpty else { return .ignored }
        switch press.key {
        case .rightArrow: move(1, extend: press.modifiers.contains(.shift))
        case .leftArrow: move(-1, extend: press.modifiers.contains(.shift))
        // Im Einzelbild läuft der Filmstreifen senkrecht: auf/ab = ein Bild.
        case .downArrow: move(loupe ? 1 : columns, extend: press.modifiers.contains(.shift))
        case .upArrow: move(loupe ? -1 : -columns, extend: press.modifiers.contains(.shift))
        default: return .ignored
        }
        return .handled
    }

    // MARK: Inspektor

    /// Die wichtigsten Tasten in Kürze (geltende Belegung); Befehle ohne Taste fehlen.
    private var keyHint: String {
        func part(_ label: String, _ commands: [CommandID]) -> String? {
            let keys = commands.compactMap { $0.shortcut?.display }
            guard let first = keys.first, let last = keys.last else { return nil }
            // Fortlaufende Ziffern als Bereich: „1–5“.
            let row = keys.count > 2 && zip(keys, keys.dropFirst()).allSatisfy { a, b in Int(a).map { $0 + 1 == Int(b) } ?? false }
            return (row ? "\(first)–\(last)" : keys.joined(separator: " ")) + " " + label
        }
        return tr("Tasten: ") + [
            part(tr("Sterne"), [.stars1, .stars2, .stars3, .stars4, .stars5]), "← → " + tr("blättern"),
            part(tr("keine"), [.stars0]), part(tr("ablehnen"), [.reject]),
            lib.card == nil ? part(tr("Farbe"), [.labelRed, .labelYellow, .labelGreen, .labelBlue]) : nil,
            part(tr("Galerie/Einzelbild"), [.toggleGallery]), part(tr("Infoleiste"), [.toggleInfo]),
            part(tr("Größe"), [.thumbsLarger, .thumbsSmaller]), part("100 %", [.loupeZoom]), "⌘A " + tr("alle"),
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// Bewertung und EXIF des fokussierten Bildes; rechts in der Galerie, links im Einzelbild (dort ohne Vorschau).
    private func inspectorContent(preview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let u = lib.focused, let p = lib.photos.first(where: { $0.url == u }) {
                if preview { ThumbnailImage(url: u, size: 1000).frame(maxHeight: 220) }
                HistogramView(url: u)
                Text(p.fileName).font(.headline)
                let r = lib.rating(u)
                HStack {
                    ForEach(1...5, id: \.self) { n in
                        Button { lib.selection = lib.selection.isEmpty ? [u] : lib.selection; lib.setStars(n) } label: {
                            Image(systemName: n <= r.stars ? "star.fill" : "star")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(n <= r.stars ? Color.yellow : Color.secondary)
                        .tip(n == 1 ? tr("1 Stern") : tr("\(n) Sterne"))
                    }
                    Spacer()
                    if lib.card == nil {
                    ForEach(Rating.labels, id: \.self) { l in
                        Button { lib.setLabel(l) } label: {
                            Circle().fill(Rating.color(l)!).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(.primary, lineWidth: r.label == l ? 2 : 0))
                        }
                        .buttonStyle(.borderless)
                        .tip(l)
                    }
                    }
                }
                PhotoInfoGrid(p: p).font(.callout)
            }
            Spacer()
            if !lib.visibleSeries.isEmpty {
                let selectedPhotos = lib.photos.filter { lib.selection.contains($0.url) && !$0.isVideo }
                let bulkTargets = selectedPhotos.isEmpty
                    ? lib.visibleSeries.flatMap(\.photos).filter { !$0.isVideo }
                    : selectedPhotos
                if !bulkTargets.isEmpty {
                    Button {
                        app.sheet = .bulkEdit(bulkTargets)
                    } label: {
                        Label(selectedPhotos.isEmpty
                              ? "Schnellbearbeitung (\(bulkTargets.count))"
                              : "Schnellbearbeitung (\(selectedPhotos.count))",
                              systemImage: "wand.and.stars")
                    }
                    .controlSize(.small)
                    .tip(tr("Schnelle Bulk-Bearbeitung mit Bildanalyse & Presets (Radiant-/ON1-Prinzip)"))
                }
            }
            if lib.selection.count > 1 {
                Menu {
                    Button("Variante erstellen", systemImage: "plus.square.on.square") {
                        if let s = lib.seriesFromSelection() { app.createProject(from: s) }
                    }
                    if lib.selection.count >= 4 {
                        Button("Als Time-Blend (mit Vorselektion)", systemImage: "clock.arrow.circlepath") {
                            if let s = lib.seriesFromSelection() { app.createTimeBlendProject(from: s) }
                        }
                    }
                } label: {
                    Label("Variante aus Auswahl (\(lib.selection.count))", systemImage: "plus.square.on.square")
                } primaryAction: {
                    if let s = lib.seriesFromSelection() { app.createProject(from: s) }
                }
                .controlSize(.small)
            }
            Toggle("Nach Bewertung weiter", isOn: Bindable(lib).autoAdvance)
                .tip(SettingHelp.tooltip(tr("Nach Bewertung weiter")))
                .font(.caption)
            Text(keyHint)
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
    }

}

/// EXIF einer Aufnahme (Sichten und Aufnahmedaten in Entwickeln): oben Kacheln, darunter Zeilen.
struct PhotoInfoGrid: View {
    let p: PhotoInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExifTiles(p: p)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                row(loc("Aufnahme", context: "Zeit"), p.date.map { Series.timeFormatter.string(from: $0) } ?? "–")
                row(tr("Kamera"), p.camera ?? "–")
                row(tr("Objektiv"), p.lens ?? "–")
                row(tr("Größe"), "\(p.width) × \(p.height)")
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
        let cardVolume = CardRatings.cardRoot(of: root)
        let isCard = cardVolume != nil
        let isAllSelected: Bool = {
            if case .folder(let u, let rec) = app.library.source {
                return u.standardizedFileURL == root.standardizedFileURL && rec
            }
            return false
        }()
        let headerTitle: String = {
            if let vol = cardVolume {
                let name = (try? vol.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? vol.lastPathComponent
                return tr("Karte „\(name)“")
            }
            return tr("Ordner „\(root.lastPathComponent)“")
        }()

        Section {
            Button {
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
            .listRowBackground(isAllSelected ? Color.accentColor.opacity(0.2) : Color.clear)
            .contextMenu {
                Button("Importieren …") {
                    app.library.cullFolder = root
                    app.show(.folder(root, recursive: true))
                    app.sheet = .importImages
                }
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
            }

            ForEach(tree) { node in
                OutlineGroup(node, children: \.children) { n in
                    folderRow(n)
                        .padding(.leading, 8)
                }
            }
        } header: {
            HStack {
                Text(headerTitle)
                Spacer()
                if let vol = cardVolume {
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
        }
        .task(id: "\(root.path)-\(app.sessionRevision)") {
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
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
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

    private static func counts(in url: URL, recursive: Bool) -> (photos: Int, videos: Int) {
        let files = recursive ? Session.imagesRecursive(in: url) : Library.imageFiles(in: url)
        let vids = files.filter(ImageLoader.isVideo).count
        return (files.count - vids, vids)
    }
}

/// Klickbares Varianten-Badge an einem Thumbnail: öffnet ein Popover mit allen Varianten, die dieses Foto enthalten.
private struct VariantBadge: View {
    @Bindable var app: AppModel
    let variants: [URL]
    @State private var show = false

    var body: some View {
        Button {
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
        .tip(tr("\(variants.count) \(variants.count == 1 ? tr("Variante") : tr("Varianten")) – Klick zum Öffnen"))
        .popover(isPresented: $show) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Varianten mit diesem Foto")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(variants, id: \.self) { url in
                    Button {
                        show = false
                        app.load(url)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.stack.3d.up")
                                .foregroundStyle(.secondary)
                            Text(url.deletingPathExtension().lastPathComponent)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.right.circle")
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .frame(minWidth: 220)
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
        Menu("Kombinieren (\(count) Aufnahmen)") {
            ForEach(CombineMethod.allCases.filter { $0 != .mixed }) { m in
                Button { app.combine(clicked, as: m) } label: {
                    Label(m == .montage ? tr("Montage – dieses Bild als Hintergrund") : m.title, systemImage: m.symbol)
                }
            }
        }
        .disabled(count < 2)
    }
}
