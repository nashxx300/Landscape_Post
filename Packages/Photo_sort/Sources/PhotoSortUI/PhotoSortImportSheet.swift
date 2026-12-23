import PhotoSortCore
import SwiftUI

/// Import als Dialog für Host-Apps (Landscape Post). Dünne Hülle um `ImportModel` und dieselben Bausteine wie im
/// Arbeitsbereich Import, damit es nur einen Importweg gibt. Photo_sort selbst benutzt den Arbeitsbereich.
///
/// Öffentliche Schnittstelle wie in Version 1.0.0: Landscape Post hängt davon ab.
public struct PhotoSortImportSheet: View {
    private let context: ImportModel.Context
    private let onShowCard: ((URL) -> Void)?
    private let onStarsChanged: ((Set<Int>) -> Void)?
    private let onImportFinished: ((PhotoSortImportResult) -> Void)?
    private let makeModel: @MainActor (ImportModel.Context) -> ImportModel

    @Environment(\.dismiss) private var dismiss
    /// Erst beim Erscheinen angelegt: Das Modell liest Einstellungen von der Platte.
    @State private var model: ImportModel?
    @State private var showMeta = false

    public init(
        initialSource: URL? = nil,
        preloadedPhotos: [PhotoInfo]? = nil,
        initialSelection: Set<URL> = [],
        preferOnlySelection: Bool = false,
        activeSession: Session? = nil,
        initialCardRatings: CardRatings? = nil,
        onShowCard: ((URL) -> Void)? = nil,
        onStarsChanged: ((Set<Int>) -> Void)? = nil,
        onImportFinished: ((PhotoSortImportResult) -> Void)? = nil
    ) {
        self.init(
            context: ImportModel.Context(
                initialSource: initialSource, preloadedPhotos: preloadedPhotos, initialSelection: initialSelection,
                preferOnlySelection: preferOnlySelection, activeSession: activeSession, initialCardRatings: initialCardRatings
            ),
            onShowCard: onShowCard, onStarsChanged: onStarsChanged, onImportFinished: onImportFinished
        )
    }

    /// Für Tests: eigenes Modell.
    init(context: ImportModel.Context, onShowCard: ((URL) -> Void)? = nil, onStarsChanged: ((Set<Int>) -> Void)? = nil,
         onImportFinished: ((PhotoSortImportResult) -> Void)? = nil,
         makeModel: @escaping @MainActor (ImportModel.Context) -> ImportModel = { ImportModel(context: $0) }) {
        self.context = context
        self.onShowCard = onShowCard
        self.onStarsChanged = onStarsChanged
        self.onImportFinished = onImportFinished
        self.makeModel = makeModel
    }

    /// Eingehängte Volumes mit DCIM-Ordner.
    public static func cardCandidates() -> [URL] { ImportModel.detectCards() }

    public var body: some View {
        Group {
            if let model { content(model) } else { ProgressView() }
        }
        .frame(minWidth: 980, idealWidth: 1100, maxWidth: .infinity, minHeight: 640, idealHeight: 740, maxHeight: .infinity)
        .background(DK.Surface.panel)
        .task {
            guard model == nil else { return }
            let m = makeModel(context)
            m.onStarsChanged = onStarsChanged
            m.onFinished = { [weak m] result in
                onImportFinished?(result)
                // Mit Fehlern offen bleiben: Sonst verschwindet der Hinweis, dass Fotos auf der Karte fehlen.
                if let m, !m.error.isEmpty { m.reload() } else { dismiss() }
            }
            model = m
            await m.begin()
        }
    }

    private func content(_ model: ImportModel) -> some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack(spacing: DK.Space.m) {
                Text("Importieren").font(DK.Font.title)
                ImportSourceBar(model: model, onShowCard: onShowCard.map { show in { url in dismiss(); show(url) } })
                    .disabled(model.running)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.m)
            Divider()
            ImportBanners(model: model)
                .padding(.horizontal, model.hasBanners ? DK.Space.m : 0)
                .padding(.vertical, model.hasBanners ? DK.Space.s : 0)
            HStack(spacing: 0) {
                ImportSourceGrid(model: model)
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                ScrollView { ImportOptionsForm(model: model, showMetaSheet: $showMeta) }
                    .frame(width: 380)
            }
            Divider()
            footer(model)
        }
        .importAutoPlan(model)
        .interactiveDismissDisabled(model.running)
        .sheet(isPresented: $showMeta) { MetadataSheet(meta: $model.meta) }
    }

    private func footer(_ model: ImportModel) -> some View {
        VStack(spacing: DK.Space.s) {
            if model.running { ImportProgressRow(model: model) }
            HStack(spacing: DK.Space.s) {
                ImportPresetTools(model: model)
                Text(model.summaryLine ?? L("Quelle wählen")).font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                Spacer()
                Button(model.running ? "Import abbrechen" : "Schließen") {
                    if model.running { model.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                ImportRunButton(model: model).keyboardShortcut(.defaultAction)
            }
        }
        .padding(DK.Space.m)
    }
}
