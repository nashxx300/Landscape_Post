import AppKit
import PhotoExport
import PhotoSortCore
import SwiftUI

/// Export-Dialog zum Exportieren markierter Fotos mit frei kombinierbaren Export-Rezepten.
/// Wiederverwendbar in Photo_sort und Landscape Post.
public struct PhotoExportSheet: View {
    public let photoURLs: [URL]
    public let defaultDestination: URL?
    public let sessionMetadata: [MetaField: String]
    public let developFor: @Sendable (URL) -> QuickDevelopSettings?
    public let onFinished: (BatchExportResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var book = ExportRecipeBook.load()
    @State private var destination: URL?
    @State private var isExporting = false
    @State private var cancelFlag = ExportCancelFlag()
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var currentFile = ""
    @State private var statusMessage = ""
    @State private var writtenURLs: [URL] = []

    public init(
        photoURLs: [URL],
        defaultDestination: URL? = nil,
        sessionMetadata: [MetaField: String] = [:],
        developFor: @escaping @Sendable (URL) -> QuickDevelopSettings? = { _ in nil },
        onFinished: @escaping (BatchExportResult) -> Void = { _ in }
    ) {
        self.photoURLs = photoURLs
        self.defaultDestination = defaultDestination
        self.sessionMetadata = sessionMetadata
        self.developFor = developFor
        self.onFinished = onFinished
        self._destination = State(initialValue: defaultDestination)
    }

    private var activeRecipes: [ExportRecipe] { book.activeRecipes }
    private var totalFilesToWrite: Int { photoURLs.count * activeRecipes.count }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ExportRecipeEditorView(book: $book)
                .padding(14)
                .disabled(isExporting)
            Divider()
            destinationBar
            Divider()
            footer
        }
        .frame(minWidth: 700, idealWidth: 760, minHeight: 490, idealHeight: 540)
        .onChange(of: book) { _, _ in
            try? book.save()
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Fotos exportieren").font(.title3.bold())
                Text("\(photoURLs.count) \(photoURLs.count == 1 ? L("Foto") : L("Fotos")) · \(activeRecipes.count == 1 ? L("1 Rezept") : L("\(activeRecipes.count) Rezepte")) → \(totalFilesToWrite) \(totalFilesToWrite == 1 ? L("Datei") : L("Dateien"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var destinationBar: some View {
        HStack(spacing: 10) {
            Text("Zielordner:").font(.callout).foregroundStyle(.secondary)
            Text(destination?.path ?? L("Noch kein Zielordner gewählt"))
                .font(.callout)
                .foregroundStyle(destination == nil ? .red : .primary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Button("Ordner wählen …") { chooseDestination() }
                .disabled(isExporting)
            Toggle("Im Finder zeigen", isOn: $book.revealAfterExport)
                .onChange(of: book.revealAfterExport) { _, _ in try? book.save() }
                .disabled(isExporting)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if isExporting {
                ProgressView(value: Double(progressDone), total: Double(max(progressTotal, 1)))
                    .frame(width: 160)
                Text("\(progressDone)/\(progressTotal) · \(currentFile)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !writtenURLs.isEmpty {
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting(writtenURLs)
                    }
                    .controlSize(.small)
                }
            }
            Spacer()
            if isExporting {
                Button("Abbrechen") { cancelFlag.cancel() }
            } else {
                Button("Schließen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Exportieren") { startExport() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(photoURLs.isEmpty || activeRecipes.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func chooseDestination() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = L("Auswählen")
        p.message = L("Zielordner für den Export wählen")
        if let d = destination { p.directoryURL = d }
        if p.runModal() == .OK, let u = p.url {
            destination = u
        }
    }

    private func startExport() {
        if destination == nil {
            chooseDestination()
        }
        guard let dest = destination else { return }
        try? book.save()

        let photos = photoURLs
        let recipes = activeRecipes
        let meta = sessionMetadata
        let develop = developFor
        let reveal = book.revealAfterExport
        let flag = ExportCancelFlag()
        cancelFlag = flag

        isExporting = true
        progressDone = 0
        progressTotal = photos.count
        currentFile = ""
        statusMessage = ""
        writtenURLs = []

        Task.detached(priority: .userInitiated) {
            let result = ImageExporter.batchExport(
                photos: photos,
                recipes: recipes,
                destinationFolder: dest,
                developFor: develop,
                sessionMetadata: meta,
                isCancelled: { flag.isCancelled },
                onProgress: { done, total, name in
                    Task { @MainActor in
                        progressDone = done
                        progressTotal = total
                        currentFile = name
                    }
                }
            )
            await MainActor.run {
                isExporting = false
                writtenURLs = result.written
                if result.cancelled {
                    statusMessage = L("Abgebrochen (\(result.written.count) Dateien geschrieben)")
                } else if !result.failed.isEmpty {
                    statusMessage = L("\(result.written.count) exportiert, \(result.failed.count) fehlgeschlagen")
                } else {
                    statusMessage = L("\(result.written.count) \(result.written.count == 1 ? L("Datei") : L("Dateien")) exportiert")
                }
                if reveal && !result.written.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(result.written)
                }
                onFinished(result)
            }
        }
    }
}

private final class ExportCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
