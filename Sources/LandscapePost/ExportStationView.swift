import LandscapeCore
import LandscapeEditor
import Metal
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class ExportModel {
    var output: MTLTexture?
    var isExporting = false
    var message = ""
    var clipping = false
    /// Abbrechen eines Exports mehrerer Bilder (wirkt vor dem nächsten Bild).
    var cancelRequested = false

    /// Vorschau und wofür sie gerechnet wurde: Der Zuschnitt wird in der Ansicht gezeichnet, nicht ins Bild.
    @ObservationIgnored private var base: (key: Project, clipping: Bool, tex: MTLTexture)?

    func invalidate() { base = nil }

    func render(_ app: AppModel) {
        guard let p = app.project, !p.layers.isEmpty else { output = nil; base = nil; return }
        do {
            var key = p
            key.crop = nil
            if let b = base, b.key == key, b.clipping == clipping { output = b.tex; return }
            var r = try app.engine.render(p)
            app.light.fullScale = app.engine.fullScale
            app.light.skyMaskOverride = app.engine.compositeSkyMask(p)
            if !p.lightStack.isEmpty { r = try app.light.apply(r, p.lightStack) }
            if clipping { r = MetalContext.shared.clipWarning(r) }
            base = (key, clipping, r)
            output = r
        } catch {
            message = "\(error)"
        }
    }

    /// Ohne Zuschnitt hätte ein Composite leere Ränder (Ausrichten): dann den größten gültigen nehmen.
    func autoCropIfNeeded(_ app: AppModel) {
        guard let p = app.project, p.crop == nil, p.workflow == .landscape, !p.layers.isEmpty else { return }
        if app.engine.width == 0 { _ = try? app.engine.render(p) }
        app.checkpoint()
        app.project?.crop = app.engine.autoCrop(p, aspect: .original)
    }

    /// Station, in der zugeschnitten wird.
    static func cropStation(_ p: Project) -> Station { p.workflow == .single ? .develop : .light }

    /// Rezepte (app-weit gespeichert) und das gerade bearbeitete.
    var book = ExportRecipeBook.load()
    /// Dateien des letzten Exports, für „Im Finder zeigen“.
    var written: [URL] = []

    var recipe: ExportRecipe {
        get { book.recipes[book.selectedIndex] }
        set { book.recipes[book.selectedIndex] = newValue }
    }

    func saveBook() {
        do { try book.save() } catch { ErrorReporter.report(error, tr("Export-Rezepte speichern"), category: "Export") }
    }

    /// Rezepte eines Exports in den Ausgabe-Ordner: alle angehakten, sonst das gewählte.
    var outputRecipes: [ExportRecipe] { book.enabled.isEmpty ? [recipe] : book.enabled }

    // MARK: Bilder

    /// Einzelbild-Varianten der Session nach Aufnahme, für die weiteren Bilder (einmal beim Öffnen gelesen).
    var variants: [String: URL] = [:]

    func loadVariants(_ app: AppModel) {
        variants = app.exportExtras.isEmpty ? [:] : app.session.map(app.singleVariants) ?? [:]
    }

    /// Weitere Bilder ohne das offene (das kann nach dem Wechsel aus Sichten noch dazugekommen sein).
    func extras(_ app: AppModel) -> [PhotoInfo] {
        guard app.exportOpen, let p = app.project, p.workflow == .single, let f = p.frames.first else { return app.exportExtras }
        let open = SessionStrip.key(f.url)
        return app.exportExtras.filter { SessionStrip.key($0.url) != open }
    }

    /// Anzahl der Bilder, die ein Export schreibt.
    func imageCount(_ app: AppModel) -> Int {
        (app.exportOpen && app.project.map { !$0.layers.isEmpty } == true ? 1 : 0) + extras(app).count
    }

    func hasVariant(_ photo: PhotoInfo, _ app: AppModel) -> Bool {
        app.session.map { variants[$0.store(photo.url)] != nil } ?? false
    }

    /// Ein Bild des Exports: die offene Variante, eine gespeicherte oder eine noch unbearbeitete Aufnahme.
    private struct Item {
        var project: Project
        /// Paket mit Masken; nil = offene Variante (Masken im Speicher) oder unbearbeitet.
        var package: URL?
        var masks: [UUID: MTLTexture]?
        var cutouts: [UUID: MTLTexture] = [:]
        var light: LightEngine
        var meta: [MetaField: String]
        var created: Date?
    }

    private func items(_ app: AppModel) -> [Item] {
        var out: [Item] = []
        if app.exportOpen, let p = app.project, !p.layers.isEmpty {
            let (meta, created) = Self.metadata(p, app.session)
            let (masks, cutouts) = app.engine.withLock { (app.engine.masks, app.engine.cutouts) }
            out.append(Item(project: p, masks: masks, cutouts: cutouts, light: app.light.exportCopy(),
                            meta: meta, created: created))
        }
        for photo in extras(app) {
            var p: Project
            var package: URL?
            let light = LightEngine()
            if let s = app.session, let u = variants[s.store(photo.url)], var q = try? Project.load(from: u) {
                _ = s.relink(&q)
                light.load(q.allAdjustments, from: u)
                p = q
                package = u
            } else {
                p = Project(series: Series(photos: [photo], kind: .single, roles: [.base]))
                p.workflow = .single
                p.ensureSingleLayer()
                p.name = photo.url.deletingPathExtension().lastPathComponent
            }
            // Gemalte Masken der Aufnahme-Ebenen findet die Entwicklung über die registrierten Engines.
            FrameLayerBridge.register(light)
            let (meta, created) = Self.metadata(p, app.session)
            out.append(Item(project: p, package: package, light: light, meta: meta, created: created))
        }
        return out
    }

    /// IPTC aus dem XMP der ersten Aufnahme, fehlende Felder aus der Session (letzter Import).
    private static func metadata(_ p: Project, _ s: Session?) -> ([MetaField: String], Date?) {
        guard let first = p.frames.first?.url else { return ([:], nil) }
        var meta = s?.manifest.metadata ?? [:]
        let side = Library.sidecarURL(for: first)
        for f in MetaField.allCases {
            let v = XMPSidecar.value(f, in: side)
            if !v.isEmpty { meta[f] = v.joined(separator: ", ") }
        }
        return (meta, PhotoInfo.read(first)?.date)
    }

    // MARK: Exportieren

    /// `toOutput`: ohne Dialog mit allen angehakten Rezepten in den Ausgabe-Ordner der Session
    /// (`Output/{Unterordner}/{Rezept-Ordner}/{Name}`); sonst das gewählte Rezept über den Sichern-Dialog
    /// (bei mehreren Bildern: Ordner wählen). Jedes Bild wird einmal gerechnet und je Rezept geschrieben.
    func export(_ app: AppModel, toOutput: Bool = false) {
        guard !isExporting else { return }
        let items = items(app)
        guard !items.isEmpty else { return }
        var jobs: [(item: Int, recipe: ExportRecipe, url: URL)] = []
        // Ziele, die schon vergeben sind: dieselbe Datei nicht zweimal schreiben.
        func claim(_ u: URL) -> URL {
            var c = u, i = 2
            while jobs.contains(where: { $0.url == c }) {
                c = Session.unique(u.deletingLastPathComponent()
                    .appendingPathComponent(u.deletingPathExtension().lastPathComponent + "_\(i)." + u.pathExtension))
                i += 1
            }
            return c
        }
        if toOutput, let s = app.session {
            let now = Date()
            for (k, it) in items.enumerated() {
                for r in outputRecipes {
                    var u = s.outputURL(project: it.project.name, format: r.format.title, ext: r.format.fileExtension,
                                        recipe: r.name, recipeFolder: r.folder, date: now)
                    // Zwei Rezepte mit gleichem Ziel: an den Namen das Rezept hängen.
                    if jobs.contains(where: { $0.item == k && $0.url == u }) {
                        let base = u.deletingPathExtension().lastPathComponent + "_" + NameTemplate.safe(r.name)
                        u = Session.unique(u.deletingLastPathComponent().appendingPathComponent(base + "." + r.format.fileExtension))
                    }
                    jobs.append((k, r, claim(u)))
                }
            }
            do {
                for j in jobs {
                    try FileManager.default.createDirectory(at: j.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                }
            } catch {
                message = "\(error.localizedDescription)"
                return
            }
        } else {
            let r = recipe
            let start = app.session?.outputDirectory(project: items[0].project.name)
                ?? app.projectURL?.deletingLastPathComponent() ?? items[0].project.frames.first?.url.deletingLastPathComponent()
            if items.count == 1 {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [UTType(filenameExtension: r.format.fileExtension) ?? .image]
                panel.nameFieldStringValue = items[0].project.name + "." + r.format.fileExtension
                panel.directoryURL = start
                guard panel.runModal() == .OK, let u = panel.url else { return }
                jobs = [(0, r, u)]
            } else {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.prompt = tr("Exportieren")
                panel.message = tr("Ordner für \(items.count) Bilder (\(r.name))")
                panel.directoryURL = start
                guard panel.runModal() == .OK, let dir = panel.url else { return }
                for (k, it) in items.enumerated() {
                    let u = dir.appendingPathComponent(NameTemplate.safe(it.project.name) + "." + r.format.fileExtension)
                    jobs.append((k, r, claim(Session.unique(u))))
                }
            }
        }
        isExporting = true
        cancelRequested = false
        written = []
        message = tr("Exportiere in voller Auflösung …")
        let reveal = book.revealAfterExport
        Task.detached(priority: .userInitiated) {
            let t0 = Date()
            var done: [URL] = []
            var failed: [String] = []
            var stopped = false
            for (k, it) in items.enumerated() {
                if await MainActor.run(body: { self.cancelRequested }) { stopped = true; break }
                let p = it.project
                let pre = items.count > 1 ? tr("Bild \(k + 1)/\(items.count) · \(p.name): ") : ""
                do {
                    let engine = CompositeEngine(workSide: nil)
                    var masks = it.masks ?? [:]
                    engine.setCutouts(it.cutouts)
                    if let pkg = it.package {
                        engine.loadMasks(p, from: pkg)
                        masks = engine.withLock { engine.masks }
                        it.light.skyMaskOverride = engine.compositeSkyMask(p)
                    }
                    var tex = try engine.renderFull(p, masks: masks) { line in Task { @MainActor in self.message = pre + line } }
                    if !p.lightStack.isEmpty {
                        await MainActor.run { self.message = pre + tr("Licht & Farbe in voller Auflösung …") }
                        it.light.fullScale = 1
                        tex = try it.light.apply(tex, p.lightStack)
                    }
                    let mine = jobs.filter { $0.item == k }
                    for (n, j) in mine.enumerated() {
                        if mine.count > 1 {
                            await MainActor.run { self.message = pre + tr("Schreibe \(j.recipe.name) (\(n + 1)/\(mine.count)) …") }
                        }
                        var opts = j.recipe.options
                        opts.metadata = it.meta
                        opts.created = it.created
                        try MetalContext.shared.export(tex, crop: p.crop, options: opts, to: j.url)
                        done.append(j.url)
                    }
                } catch {
                    failed.append("\(p.name) (\(error.localizedDescription))")
                    // Ein einzelnes Bild: wie bisher abbrechen; mehrere: mit dem nächsten weitermachen.
                    if items.count == 1 { break }
                }
            }
            let secs = Date().timeIntervalSince(t0)
            let files = done, errors = failed, cancelled = stopped
            await MainActor.run {
                let failed = errors, stopped = cancelled
                var msg: String
                if items.count == 1, let f = failed.first {
                    msg = tr("Export fehlgeschlagen: \(f)")
                } else if files.count == 1 {
                    msg = String(format: tr("Exportiert: %@ (%.1f s)"), files[0].lastPathComponent, secs)
                } else {
                    let images = items.count > 1 ? tr(" aus \(items.count - failed.count) Bildern") : ""
                    msg = String(format: tr("%d Dateien%@ exportiert (%.1f s)"), files.count, images, secs)
                }
                if stopped { msg += tr(" · abgebrochen") }
                if items.count > 1, !failed.isEmpty { msg += tr(" · fehlgeschlagen: ") + failed.joined(separator: ", ") }
                self.message = msg
                self.finish(app, files, reveal: reveal && failed.isEmpty)
            }
        }
    }

    private func finish(_ app: AppModel, _ done: [URL], reveal: Bool) {
        isExporting = false
        written = done
        if !done.isEmpty { app.lastExport = done }
        if reveal, !done.isEmpty { app.revealInFinder(done) }
    }
}

/// Station Export: was exportiert wird, Rezepte mit ihren Einstellungen, Ort und Name,
/// unten fest der Export-Knopf. Der Zuschnitt kommt aus der Bearbeitung, die Vorschau zeigt ihn schon.
struct ExportStationView: View {
    @Bindable var app: AppModel
    @State private var model = ExportModel()
    @State private var recipeTab = RecipeTab.format

    enum RecipeTab: String, CaseIterable { case format = "Format", file = "Datei" }

    var body: some View {
        let docks = DockVisibility.shared
        let context = ToolContext(onLayer: false, specialLayer: false)
        let left = docks.dock(.left, of: .export, context: context)
        let right = docks.dock(.right, of: .export, context: context)
        // Der Export-Knopf steht unter der Spalte mit den Rezepten (sonst unter der rechten, notfalls unter dem Bild).
        let footerSide: DockID? = [DockID.left, .right].first { d in
            (d == .left ? left : right)?.tabs.contains { $0.tools.contains(.exportRecipes) } ?? false
        } ?? (right != nil ? .right : left != nil ? .left : nil)
        return HSplitView {
            if let left { column(left, .left, context, footer: footerSide == .left) }
            WithToolbar { toolbar } content: {
                preview
                if footerSide == nil { Divider(); footer }
            }
            .frame(minWidth: 500)
            if let right { column(right, .right, context, footer: footerSide == .right) }
        }
        .dockDropZones(.export, context: context)
        .onAppear {
            model.invalidate()   // Masken können sich in anderen Stationen geändert haben
            model.autoCropIfNeeded(app)
            model.render(app)
            model.loadVariants(app)
        }
        .onChange(of: app.project) { model.render(app) }
        .onChange(of: model.clipping) { model.render(app) }
        .onChange(of: model.book) { model.saveBook() }
    }

    /// Werkzeugspalte aus dem Arbeitsbereich (Standard rechts), auf Wunsch mit dem Export-Knopf unten.
    private func column(_ dock: Dock, _ side: DockID, _ context: ToolContext, footer withFooter: Bool) -> some View {
        VStack(spacing: 0) {
            DockColumn(station: .export, side: side, dock: dock, context: context, content: tool)
                .frame(maxHeight: .infinity, alignment: .top)
            if withFooter {
                Divider()
                footer
            }
        }
        .dockWidth(dock)
    }

    @ViewBuilder
    private func tool(_ t: ToolID) -> some View {
        switch t {
        case .exportImages: images
        case .exportRecipes: recipes
        case .sessionOutput:
            if let s = app.session { target(s) } else {
                Panel(tr("Ort & Name"), icon: "folder", id: "export.target") {
                    Hint(tr("Ohne Session fragt der Export nach dem Ziel."))
                }
            }
        default: EmptyView()
        }
    }

    /// Leiste über dem Bild wie in den anderen Stationen.
    private var toolbar: some View {
        ItemBar(station: .export, hidden: app.project == nil ? [.crop] : [], view: toolbarItem)
    }

    @ViewBuilder
    private func toolbarItem(_ item: ToolbarItemID) -> some View {
        switch item {
        case .crop:
            if let p = app.project {
                IconButton(item.icon, tr("Zuschnitt in \(app.title(ExportModel.cropStation(p))) bearbeiten")) {
                    app.station = ExportModel.cropStation(p)
                    app.cropUI.activate(app, straighten: false)
                }
            }
        case .clipping: IconToggle(item.icon, tr("Clipping anzeigen"), isOn: $model.clipping)
        case .undo: IconButton(item.icon, CommandID.undo.tooltip) { app.undo() }.disabled(!app.canUndo)
        case .redo: IconButton(item.icon, CommandID.redo.tooltip) { app.redo() }.disabled(!app.canRedo)
        default: EmptyView()
        }
    }

    private var preview: some View {
            ZStack(alignment: .bottomLeading) {
                MetalImageView(texture: model.output, cropped: app.project?.crop)
                if !model.message.isEmpty {
                    HStack {
                        if model.isExporting { ProgressView().controlSize(.small) }
                        Text(model.message).font(.caption)
                        if !model.isExporting, !model.written.isEmpty {
                            Button("Im Finder zeigen") { app.revealInFinder(model.written) }
                                .controlSize(.small)
                        }
                    }
                    .padding(6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                }
                if app.project?.layers.isEmpty ?? true {
                    Text("Erst in „Kombinieren“ die Ebenen aufbauen.").font(.title3).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    // MARK: Bilder

    /// Was exportiert wird: das offene Bild und die in Sichten ausgewählten bzw. im Streifen markierten.
    private var images: some View {
        let extras = model.extras(app)
        let n = model.imageCount(app)
        return Panel(n > 1 ? tr("\(n) Bilder") : tr("Bild"), icon: n > 1 ? "photo.on.rectangle" : "photo", id: "export.images",
                     help: tr("Mehrere Bilder exportieren: in Sichten auswählen oder beim Bearbeiten im Streifen mit ⌘-/⇧-Klick markieren, dann nach Export wechseln."),
                     accessory: {
                         if !extras.isEmpty, app.exportOpen, app.project != nil {
                             Button("Nur dieses") { app.exportExtras = [] }
                                 .tip(tr("Nur das offene Bild exportieren"))
                         }
                     }) {
            VStack(alignment: .leading, spacing: 2) {
                if app.exportOpen, let p = app.project {
                    imageRow(p.name, detail: cropText(p), open: true) {
                        Button("Zuschnitt") {
                            app.station = ExportModel.cropStation(p)
                            app.cropUI.activate(app, straighten: false)
                        }
                        .controlSize(.small)
                        .tip(tr("Zuschnitt in \(app.title(ExportModel.cropStation(p))) bearbeiten"))
                    }
                }
                ForEach(extras.prefix(8), id: \.url) { photo in
                    let edited = model.hasVariant(photo, app)
                    imageRow(photo.url.deletingPathExtension().lastPathComponent,
                             detail: edited ? tr("bearbeitet") : tr("unbearbeitet"), open: false) {
                        IconButton("xmark", tr("Nicht exportieren")) {
                            app.exportExtras.removeAll { $0.url == photo.url }
                        }
                    }
                }
                if extras.count > 8 {
                    Hint(tr("+ \(extras.count - 8) weitere"))
                        .padding(.leading, 22)
                }
            }
        }
    }

    private func imageRow(_ name: String, detail: String, open: Bool, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 6) {
            Image(systemName: open ? "photo.fill" : "photo")
                .font(.system(size: 11))
                .foregroundStyle(open ? Color.accentColor : .secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 11.5, weight: open ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .frame(minHeight: 26)
    }

    private func cropText(_ p: Project) -> String {
        p.crop.map { c in
            String(format: tr("Zuschnitt %.0f × %.0f %%"), c.width * 100, c.height * 100)
                + (c.rotation != 0 ? String(format: ", %+.2f°", c.rotation) : "")
        } ?? tr("Kein Zuschnitt")
    }

    // MARK: Rezepte

    /// Rezepte: anhaken = wird exportiert, anklicken = Einstellungen darunter bearbeiten.
    private var recipes: some View {
        Panel(tr("Rezepte"), icon: "list.bullet.rectangle", id: "export.recipes",
              help: tr("Angehakte Rezepte werden in einem Durchgang exportiert; jedes Bild wird dafür nur einmal gerechnet."),
              accessory: {
                  HStack(spacing: 4) {
                      IconButton("plus", tr("Rezept hinzufügen")) { model.book.add() }
                      IconButton("minus", tr("Rezept löschen"), role: .destructive) { model.book.removeSelected() }
                          .disabled(model.book.recipes.count < 2)
                  }
              }) {
            VStack(spacing: 1) {
                ForEach($model.book.recipes) { $r in
                    let selected = r.id == model.recipe.id
                    HStack(spacing: 6) {
                        Toggle("", isOn: $r.enabled).labelsHidden().toggleStyle(.checkbox)
                            .tip(tr("Exportieren"))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(r.name).font(.system(size: 11.5, weight: selected ? .semibold : .regular)).lineLimit(1)
                            Text(r.summary + (r.folder.isEmpty ? "" : " · /" + r.folder))
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let s = app.session {
                            Button { app.openFolder(recipeFolder(s, r)) } label: {
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .tip(tr("Im Finder zeigen"))
                        }
                    }
                    .padding(.horizontal, 4).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(selected ? Color.accentColor.opacity(0.18) : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture { model.book.selected = r.id }
                }
            }
            recipeSettings
        }
    }

    /// Einstellungen des gewählten Rezepts, direkt unter der Liste und in Reitern.
    private var recipeSettings: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("„\(model.recipe.name)“")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Picker("", selection: $recipeTab) {
                    ForEach(RecipeTab.allCases, id: \.self) { Text(loc($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.bottom, 2)
            switch recipeTab {
            case .format:
                Field(tr("Format"), help: tr("Format")) {
                    CompactMenu(selection: $model.recipe.format, values: ExportFormat.allCases) { Text($0.title) }
                }
                if model.recipe.format == .jpeg || model.recipe.format == .heic {
                    Field(tr("Qualität"), help: tr("Qualität")) {
                        Slider(value: $model.recipe.quality, in: 0.5...1)
                        Text(String(format: "%.0f %%", model.recipe.quality * 100))
                            .font(.system(size: 11).monospacedDigit())
                            .frame(width: 34, alignment: .trailing)
                    }
                }
                Field(tr("Farbraum"), help: tr("Farbraum")) {
                    CompactMenu(selection: $model.recipe.colorSpace, values: ExportColorSpace.allCases) { Text($0.title) }
                }
                Field(tr("Größe"), help: tr("Größe (lange Seite)")) {
                    CompactMenu(selection: $model.recipe.longSide, values: Self.sizes(model.recipe.longSide)) { v in
                        Text(v.map { $0 == 3840 ? "3840 px (4K)" : $0 == 2048 ? "2048 px (Web)" : "\($0) px" } ?? "Volle Auflösung")
                    }
                }
                Field(tr("Schärfen"), help: tr("Ausgabeschärfung")) {
                    IconPicker(selection: $model.recipe.sharpening,
                               items: [(.none, "nosign", tr("Keine")), (.screen, "display", tr("Bildschirm / Web")), (.print, "printer", tr("Druck"))])
                    if model.recipe.sharpening != .none {
                        IconPicker(selection: $model.recipe.sharpenAmount,
                                   items: [(0.5, "circle.dotted", tr("Gering")), (1.0, "circle.lefthalf.filled", tr("Normal")), (1.5, "circle.fill", tr("Stark"))])
                    }
                }
            case .file:
                Field(tr("Name"), help: tr("Rezeptname")) {
                    TextField("", text: $model.recipe.name).textFieldStyle(.roundedBorder)
                }
                Field(tr("Ordner"), help: tr("Rezept-Ordner")) {
                    TextField("", text: $model.recipe.folder, prompt: Text("leer = direkt ins Ziel"))
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .padding(.top, 6)
    }

    /// Ordner, in den das Rezept schreibt: `Output/{Unterordner}/{Rezept-Ordner}`.
    private func recipeFolder(_ s: Session, _ r: ExportRecipe) -> URL {
        s.outputURL(project: app.project?.name ?? s.name, format: r.format.title, ext: r.format.fileExtension,
                    recipe: r.name, recipeFolder: r.folder).deletingLastPathComponent()
    }

    /// Größen im Menü; eine anders gespeicherte bleibt wählbar.
    static func sizes(_ current: Int?) -> [Int?] {
        var v: [Int?] = [nil, 3840, 2048, 1080]
        if let c = current, !v.contains(c) { v.append(c) }
        return v
    }

    // MARK: Ort und Name

    /// Ziel: Output der Session, darunter ein Unterordner pro Durchgang,
    /// darunter was herauskommt: je Rezept Pixelmaß, Format und Pfad.
    private func target(_ s: Session) -> some View {
        let name = app.project?.name ?? s.name
        let folder = Binding(get: { s.manifest.naming.outputFolder },
                             set: { v in app.updateSession { $0.manifest.naming.outputFolder = v; try $0.save() } })
        return Panel(tr("Ort & Name"), icon: "folder", id: "export.target",
                     help: tr("Platzhalter: {variante} {rezept} {format} {session} {datum} {zeit} {jahr} {monat}"),
                     accessory: {
                         IconButton("folder", tr("Ziel im Finder öffnen")) { app.openFolder(s.outputDirectory(project: name)) }
                     }) {
            Field(tr("Unterordner"), help: tr("Unterordner")) {
                TextField("", text: folder, prompt: Text("leer = direkt in Output"))
                    .textFieldStyle(.roundedBorder)
                Menu {
                    Button("Direkt in Output") { folder.wrappedValue = "" }
                    let existing = s.outputSubfolders()
                    if !existing.isEmpty {
                        Section("Vorhandene Ordner") {
                            ForEach(existing, id: \.self) { f in Button(f) { folder.wrappedValue = f } }
                        }
                    }
                    Section("Mit Platzhaltern") {
                        Button("{datum} {variante}") { folder.wrappedValue = "{datum} {variante}" }
                        Button("{variante}") { folder.wrappedValue = "{variante}" }
                        Button("{jahr}-{monat}") { folder.wrappedValue = "{jahr}-{monat}" }
                    }
                } label: { Image(systemName: "chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .tip(tr("Unterordner wählen"))
            }
            Field(tr("Dateiname"), help: tr("Dateiname")) {
                TextField("", text: Binding(get: { s.manifest.naming.outputName },
                                            set: { v in app.updateSession { $0.manifest.naming.outputName = v; try $0.save() } }))
                    .textFieldStyle(.roundedBorder)
            }
            summary(s, name)
        }
    }

    /// Was herauskommt: je Rezept Pixelmaß (des offenen Bildes), Format und Zielpfad.
    @ViewBuilder
    private func summary(_ s: Session, _ name: String) -> some View {
        let more = model.imageCount(app) - 1
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.outputRecipes) { r in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(r.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        if let d = dims(r) {
                            Text("· \(d.w) × \(d.h) px").font(.system(size: 11).monospacedDigit())
                        }
                        Text("· " + r.format.title + (r.format == .jpeg || r.format == .heic ? " \(Int((r.quality * 100).rounded())) %" : ""))
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Hint(s.store(s.outputURL(project: name, format: r.format.title, ext: r.format.fileExtension,
                                             recipe: r.name, recipeFolder: r.folder))
                         + (more > 0 ? tr("  + \(more) weitere") : ""))
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .padding(.top, 6)
    }

    /// Pixelmaß der Ausgabe für das offene Bild (nach Zuschnitt und Verkleinern).
    private func dims(_ r: ExportRecipe) -> (w: Int, h: Int)? {
        guard let tex = model.output else { return nil }
        let fullW = app.engine.width > 0 ? app.engine.width : tex.width
        let fullH = app.engine.height > 0 ? app.engine.height : tex.height
        let w = max(1, Int((Double(fullW) * (app.project?.crop?.width ?? 1)).rounded()))
        let h = max(1, Int((Double(fullH) * (app.project?.crop?.height ?? 1)).rounded()))
        guard let longSide = r.longSide, max(w, h) > longSide else { return (w, h) }
        let scale = Double(longSide) / Double(max(w, h))
        return (max(1, Int((Double(w) * scale).rounded())), max(1, Int((Double(h) * scale).rounded())))
    }

    // MARK: Export-Knopf

    /// Fest unter den Einstellungen: Export in den Ausgabe-Ordner (alle angehakten Rezepte) oder „Exportieren unter …“.
    private var footer: some View {
        let n = model.imageCount(app)
        let disabled = model.isExporting || n == 0
        return VStack(alignment: .leading, spacing: 8) {
            Toggle("Danach im Finder zeigen", isOn: $model.book.revealAfterExport)
                .toggleStyle(.checkbox).font(.system(size: 11.5)).controlSize(.small)
                .tip(SettingHelp.tooltip(tr("Danach im Finder zeigen")))
            HStack(spacing: 8) {
                if model.isExporting, n > 1 {
                    Button("Abbrechen") { model.cancelRequested = true }
                        .disabled(model.cancelRequested)
                }
                Button { model.export(app, toOutput: app.session != nil) } label: {
                    Label(model.isExporting ? tr("Exportiere …") : exportTitle(n), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(disabled)
                .keyboardShortcut("e")
                .tip(app.session != nil ? tr("In den Ausgabe-Ordner exportieren") : tr("Exportieren …"))
                if app.session != nil {
                    Button { model.export(app) } label: { Image(systemName: "square.and.arrow.down") }
                        .controlSize(.large)
                        .disabled(disabled)
                        .keyboardShortcut("e", modifiers: [.command, .shift])
                        .tip(tr("Exportieren unter … (\(model.recipe.name))"))
                }
            }
        }
        .padding(12)
    }

    private func exportTitle(_ images: Int) -> String {
        let r = app.session != nil ? model.outputRecipes.count : 1
        let what = images == 1 ? tr("Exportieren") : tr("\(images) Bilder exportieren")
        return r == 1 ? what : tr("\(what) · \(r) Rezepte")
    }
}

/// Beschriftete Zeile: Beschriftung links, Bedienelement rechts.
private struct Field<Content: View>: View {
    let label: String
    let help: String?
    let content: Content

    init(_ label: String, help: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label; self.help = help; self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .trailing)
            content
            Spacer(minLength: 0)
        }
        .tip(help.map { SettingHelp.tooltip($0) } ?? label)
        .font(.system(size: 11.5))
        .controlSize(.small)
        .frame(minHeight: 22)
    }
}
