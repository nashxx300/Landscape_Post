import AppKit
import PhotoSortCore
import SwiftUI

/// Dialog zum Batch-Export einer Sammlung oder Auswahl als sRGB-JPEGs fürs Fotobuch (auf `DKSheet`).
/// Die Einstellungen lassen sich als benannte Rezepte speichern (`ExportRecipeStore`).
public struct PhotobookExportSheet: View {
    public let title: String
    public let urls: [URL]
    public let developStore: QuickDevelopStore
    public let onFinished: ((PhotobookExportResult) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var destinationFolder: URL?
    @State private var maxLongEdge: Int = PhotobookExportRecipe.standard.maxLongEdge
    @State private var jpegQuality: Double = PhotobookExportRecipe.standard.jpegQuality
    @State private var chronologicalNumbering: Bool = PhotobookExportRecipe.standard.chronologicalNumbering
    @State private var preferExternalOutput: Bool = PhotobookExportRecipe.standard.preferExternalOutput
    @State private var applyQuickDevelop: Bool = PhotobookExportRecipe.standard.applyQuickDevelop

    @State private var recipes: [PhotobookExportRecipe] = []
    @State private var recipeName = PhotobookExportRecipe.standard.name
    @State private var askRecipeName = false
    @State private var newRecipeName = ""

    /// Fotos mit passender fertiger Datei; `nil` = wird gesucht.
    @State private var externalOutputCount: Int?

    @State private var running = false
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var currentFile = ""
    @State private var exportTask: Task<Void, Never>?
    @State private var result: PhotobookExportResult?

    private let store = ExportRecipeStore()

    public init(
        title: String,
        urls: [URL],
        developStore: QuickDevelopStore,
        onFinished: ((PhotobookExportResult) -> Void)? = nil
    ) {
        self.title = title
        self.urls = urls
        self.developStore = developStore
        self.onFinished = onFinished
    }

    private var imageURLs: [URL] {
        urls.filter { !MediaTypes.isVideo($0) }
    }

    private var adjustedCount: Int {
        imageURLs.filter { developStore.hasAdjustments(for: $0) }.count
    }

    /// Grobe Schätzung für die Vorschau: Dateien und Speicherbedarf der JPEGs bei 3:2-Fotos.
    /// Bei „Originalgröße“ ist keine seriöse Schätzung möglich.
    private var exportPreview: String {
        let n = imageURLs.count
        let files = n == 1 ? L("1 Datei") : L("\(n) Dateien")
        guard maxLongEdge > 0 else { return L("\(files) · Größe wie das Original") }
        let long = Double(maxLongEdge)
        let pixels = long * long * 2.0 / 3.0
        // Bytes je Pixel steigen mit der Qualität (0,75 … 1,0). Grobe Faustformel für sRGB-JPEG.
        let t = (jpegQuality - 0.75) / 0.25
        let bytesPerPixel = 0.15 + 0.35 * t
        let megabytes = Double(n) * pixels * bytesPerPixel / 1_000_000
        let text = megabytes >= 1000
            ? String(format: "%.1f GB", megabytes / 1000)
            : "\(Int(megabytes.rounded())) MB"
        return L("\(files) · ca. \(text)")
    }

    private struct OutputQuery: Equatable {
        var urls: [URL]
        var maxLongEdge: Int
    }

    /// Sucht im Hintergrund, wie viele Fotos eine fertige Datei in ausreichender Größe haben; `nil` = abgebrochen.
    nonisolated static func countExternalOutput(_ urls: [URL], maxLongEdge: Int) async -> Int? {
        let work = Task.detached(priority: .utility) { () -> Int? in
            var n = 0
            for u in urls {
                if Task.isCancelled { return nil }
                if PhotobookExporter.findExternalOutput(for: u, maxLongEdge: maxLongEdge) != nil { n += 1 }
            }
            return n
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    private var selectedRecipe: PhotobookExportRecipe? { recipes.first { $0.name == recipeName } }

    /// Aktuelle Werte als Rezept (mit dem Namen des gewählten Rezepts).
    private func currentValues(named name: String) -> PhotobookExportRecipe {
        PhotobookExportRecipe(
            name: name, maxLongEdge: maxLongEdge, jpegQuality: jpegQuality,
            chronologicalNumbering: chronologicalNumbering,
            preferExternalOutput: preferExternalOutput, applyQuickDevelop: applyQuickDevelop
        )
    }

    private var isModified: Bool {
        guard let r = selectedRecipe else { return false }
        return currentValues(named: r.name) != r
    }

    private func apply(_ r: PhotobookExportRecipe) {
        maxLongEdge = r.maxLongEdge
        jpegQuality = r.jpegQuality
        chronologicalNumbering = r.chronologicalNumbering
        preferExternalOutput = r.preferExternalOutput
        applyQuickDevelop = r.applyQuickDevelop
    }

    public var body: some View {
        DKSheet(
            title: L("Fotobuch-JPEG-Export"),
            help: { HelpCenter.open(.export) },
            primary: primary,
            cancelTitle: running ? L("Export abbrechen") : L("Abbrechen"),
            cancelHelp: running ? Tip.Export.cancel : nil,
            showsCancel: result == nil,
            footerLeading: footerLeading,
            cancel: {
                if running { exportTask?.cancel() } else { dismiss() }
            }
        ) {
            content
        }
        .onAppear {
            recipes = store.all()
            let last = store.lastUsed()
            recipeName = last.name
            apply(last)
        }
        .task(id: OutputQuery(urls: imageURLs, maxLongEdge: maxLongEdge)) {
            externalOutputCount = nil
            let n = await Self.countExternalOutput(imageURLs, maxLongEdge: maxLongEdge)
            if !Task.isCancelled, let n { externalOutputCount = n }
        }
        .onDisappear { exportTask?.cancel() }
        .sheet(isPresented: $askRecipeName) {
            TextPromptSheet(
                title: L("Rezept sichern"), fieldLabel: L("Name"), prompt: L("z. B. Fotobuch Großformat"),
                message: L("Größe, Qualität, Nummerierung und Entwicklung. Der Zielordner gehört nicht zum Rezept."),
                confirmTitle: L("Sichern"), help: { HelpCenter.open(.export) },
                text: $newRecipeName,
                onConfirm: saveRecipe,
                onCancel: { askRecipeName = false }
            )
        }
    }

    private var primary: DKSheetPrimary {
        if result != nil {
            return .init(L("Schließen"), help: L("Dialog schließen"), run: { dismiss() })
        }
        return .init(L("Export starten"), isWorking: running, help: Tip.Export.start,
                     disabledReason: running ? nil : startBlockReason, run: startExport)
    }

    private var footerLeading: AnyView? {
        guard let res = result, !res.exported.isEmpty, let dest = destinationFolder else { return nil }
        return AnyView(
            Button("Ordner im Finder öffnen", systemImage: "folder") { NSWorkspace.shared.open(dest) }
                .help(Tip.Export.openFinder)
        )
    }

    private var content: some View {
        Form {
            Section {
                Text("\(title) · \(imageURLs.count) Fotos").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                Text(exportPreview).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .accessibilityLabel("Vorschau: \(exportPreview)")
                Picker("Rezept", selection: $recipeName) {
                    ForEach(recipes) { Text($0.name).tag($0.name) }
                }
                .help(Tip.Export.recipe)
                .onChange(of: recipeName) { _, name in
                    guard let r = recipes.first(where: { $0.name == name }) else { return }
                    apply(r)
                    store.lastUsedName = name
                }
                HStack {
                    if isModified {
                        Text("Geändert gegenüber dem Rezept").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    }
                    Spacer()
                    Button("Als Rezept sichern …") { newRecipeName = ""; askRecipeName = true }
                        .controlSize(.small)
                        .help(Tip.Export.saveRecipe)
                    Button("Löschen") { deleteRecipe() }
                        .controlSize(.small)
                        .help(Tip.Export.deleteRecipe, disabledReason: (selectedRecipe?.isStandard ?? true) ? Tip.Export.deleteStandardRecipe : nil)
                }
            }
            .disabled(running)

            Section("Zielordner") {
                LabeledContent("Speicherort") {
                    HStack {
                        Text(destinationFolder?.path ?? L("nicht gewählt"))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(DK.Text.secondary)
                        Button("Wählen …", action: chooseDestination)
                            .controlSize(.small)
                            .help(Tip.Export.chooseFolder)
                    }
                }
            }
            .disabled(running)

            Section("Format & Qualität (sRGB JPEG)") {
                Picker("Größe (lange Kante)", selection: $maxLongEdge) {
                    Text("Originalgröße").tag(0)
                    Text("4500 px (Großformat / Doppelseite)").tag(4500)
                    Text("3600 px (Fotobuch 300 DPI · Empfohlen)").tag(3600)
                    Text("2400 px (Kompakt / Web)").tag(2400)
                }
                .help(Tip.Export.longEdge)

                HStack {
                    Text("JPEG-Qualität")
                    Spacer()
                    Slider(value: $jpegQuality, in: 0.75...1.0, step: 0.01)
                        .frame(width: 180)
                        .help(Tip.Export.quality)
                    Text("\(Int((jpegQuality * 100).rounded())) %")
                        .font(DK.Font.meta)
                        .frame(width: 44, alignment: .trailing)
                }

                Toggle("Chronologisch nummerieren (001_…, 002_…)", isOn: $chronologicalNumbering)
                    .help(Tip.Export.chronological)
            }
            .disabled(running)

            Section("Entwicklung") {
                Toggle("Schnell-Entwicklung aus Photo_sort anwenden (\(adjustedCount) angepasst)", isOn: $applyQuickDevelop)
                    .help(Tip.Export.applyDevelop)
                Toggle("Fertige Exporte aus Output/ (Landscape Post) vorziehen (\(externalOutputCount.map { L("\($0) gefunden") } ?? L("wird gesucht …")))", isOn: $preferExternalOutput)
                    .help(Tip.Export.preferOutput)
            }
            .disabled(running)

            if running {
                Section("Fortschritt") {
                    VStack(alignment: .leading, spacing: DK.Space.xs) {
                        ProgressView(value: Double(progressDone), total: Double(max(progressTotal, 1)))
                        Text("\(progressDone) von \(progressTotal) · \(currentFile)")
                            .font(DK.Font.micro)
                            .foregroundStyle(DK.Text.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } else if let res = result {
                Section("Ergebnis") {
                    Label(
                        L("\(res.exported.count) JPEGs erfolgreich exportiert")
                            + (res.usedExternalCount > 0 ? L(" (\(res.usedExternalCount) aus Output/)") : ""),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(DK.Feedback.success)

                    if !res.errors.isEmpty {
                        DKBanner(.warning, L("\(res.errors.count) Fehler: \(res.errors.prefix(3).joined(separator: "; "))"))
                    }
                }
            }
        }
        .frame(height: 560)
    }

    /// Grund, warum „Export starten“ gesperrt ist; `nil` = Start möglich.
    private var startBlockReason: String? {
        if running { return Tip.Export.running }
        if destinationFolder == nil { return Tip.Export.needFolder }
        if imageURLs.isEmpty { return Tip.Export.noPhotos }
        return nil
    }

    private func saveRecipe() {
        let name = newRecipeName.trimmingCharacters(in: .whitespacesAndNewlines)
        askRecipeName = false
        guard store.save(currentValues(named: name)) else { return }
        recipes = store.all()
        recipeName = name
        store.lastUsedName = name
    }

    private func deleteRecipe() {
        guard let r = selectedRecipe, !r.isStandard else { return }
        store.delete(name: r.name)
        recipes = store.all()
        recipeName = PhotobookExportRecipe.standard.name
        apply(.standard)
    }

    private func chooseDestination() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.message = L("Zielordner für die Fotobuch-JPEGs wählen")
        if p.runModal() == .OK, let u = p.url {
            destinationFolder = u
        }
    }

    private func startExport() {
        guard let dest = destinationFolder else { return }
        var opts = PhotobookExportOptions(destinationFolder: dest)
        currentValues(named: recipeName).apply(to: &opts)

        running = true
        progressDone = 0
        progressTotal = imageURLs.count
        let store = developStore
        let sourceURLs = imageURLs

        exportTask = Task.detached(priority: .userInitiated) {
            let res = await PhotobookExporter.export(urls: sourceURLs, developStore: store, options: opts) { done, total, name in
                Task { @MainActor in
                    self.progressDone = done
                    self.progressTotal = total
                    self.currentFile = name
                }
            }
            await MainActor.run {
                self.running = false
                self.result = res
                self.onFinished?(res)
            }
        }
    }
}
