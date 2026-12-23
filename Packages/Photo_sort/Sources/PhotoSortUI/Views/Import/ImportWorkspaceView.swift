import PhotoSortCore
import SwiftUI

/// Arbeitsbereich Import (⌘1; Spez. 7.4): Quelle oben, Raster der Aufnahmen in der Mitte,
/// Ziel und Optionen im Inspektor (`ImportInspector`). Der Import läuft im Hintergrund weiter, wenn man den
/// Arbeitsbereich wechselt: Fortschritt in der Statusleiste (`ActivityCenter`), Abbrechen dort oder hier, Toast am Ende.
/// Die Fachlogik liegt im `ImportModel` (`browser.importer`).
struct ImportWorkspaceView: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let model = browser.importer
        VStack(spacing: 0) {
            sourceBar(model)
            Divider().overlay(DK.Line.separator)
            ImportBanners(model: model)
                .padding(.horizontal, model.hasBanners ? DK.Space.m : 0)
                .padding(.vertical, model.hasBanners ? DK.Space.s : 0)
            ImportSourceGrid(model: model)
            if model.running {
                Divider().overlay(DK.Line.separator)
                runningBar(model)
            }
        }
        .background(DK.Surface.panel)
        .importAutoPlan(model)
        .task { await browser.prepareImportWorkspace() }
    }

    private func sourceBar(_ model: ImportModel) -> some View {
        HStack(spacing: DK.Space.m) {
            ImportSourceBar(model: model, onShowCard: { url in
                browser.switchWorkspace(.library)
                browser.selectSource(.folder(url.standardizedFileURL))
            })
            Spacer(minLength: 0)
            if !browser.showInspector {
                // Inspektor ausgeblendet: Hauptknopf bleibt erreichbar.
                ImportRunButton(model: model)
            }
        }
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
    }

    private func runningBar(_ model: ImportModel) -> some View {
        HStack(spacing: DK.Space.m) {
            ImportProgressRow(model: model)
            Button("Abbrechen") { model.cancel() }
                .controlSize(.small)
                .help(Tip.Import.cancelRunning)
        }
        .padding(DK.Space.m)
    }
}

/// Raster der Quelle mit Leer- und Ladezuständen (Arbeitsbereich Import und `PhotoSortImportSheet`).
struct ImportSourceGrid: View {
    @Bindable var model: ImportModel

    var body: some View {
        if model.source == nil {
            if model.cardsLoaded {
                DKEmptyState(
                    symbol: "sdcard", title: L("Keine Speicherkarte gefunden"),
                    message: L("Karte einlegen und neu suchen oder einen Ordner mit Aufnahmen wählen."),
                    action: (L("Karten neu suchen"), { Task { await model.searchCards() } }),
                    secondAction: (L("Ordner wählen …"), { ImportPanels.chooseSource(model) })
                )
            } else {
                ProgressView("Suche Speicherkarten …").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if model.cachedInfos == nil {
            ProgressView("Lese Aufnahmen …").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.cachedInfos?.isEmpty == true {
            DKEmptyState(
                symbol: "photo.on.rectangle", title: L("Keine Aufnahmen auf der Quelle"),
                message: L("In diesem Ordner liegen keine Fotos oder Videos."),
                action: (L("Andere Quelle wählen …"), { ImportPanels.chooseSource(model) })
            )
        } else {
            ImportGridView(
                photos: model.cachedInfos ?? [],
                selectedURLs: $model.selectedURLs,
                alreadyImportedURLs: model.alreadyImportedURLs,
                importedTargets: model.importedTargets,
                cardRatings: model.cardRatings,
                fileTypes: $model.settings.fileTypes,
                starsFilter: $model.settings.stars,
                onlyNew: $model.settings.onlyNew
            )
        }
    }
}

/// Hauptknopf „N Aufnahmen importieren“ mit Sperr-Grund als Tooltip.
struct ImportRunButton: View {
    let model: ImportModel

    var body: some View {
        Button(model.importButtonTitle) { model.start() }
            .buttonStyle(.borderedProminent)
            .help(Tip.Import.run, disabledReason: model.importBlockReason)
    }
}

/// Inspektor des Arbeitsbereichs Import: Optionen oben, darunter fest Zusammenfassung und Hauptknopf.
struct ImportInspector: View {
    @Environment(BrowserModel.self) private var browser
    @State private var showMeta = false

    var body: some View {
        @Bindable var model = browser.importer
        VStack(spacing: 0) {
            ScrollView { ImportOptionsForm(model: model, showMetaSheet: $showMeta) }
            Divider().overlay(DK.Line.separator)
            VStack(alignment: .leading, spacing: DK.Space.s) {
                if model.running { ImportProgressRow(model: model) }
                HStack {
                    Text(model.summaryLine ?? L("Quelle wählen"))
                        .font(DK.Font.meta).foregroundStyle(DK.Text.primary)
                    Spacer()
                    ImportPresetTools(model: model)
                }
                HStack(spacing: DK.Space.s) {
                    Spacer()
                    if model.running {
                        Button("Import abbrechen") { model.cancel() }
                            .help(Tip.Import.cancelRunning)
                    }
                    ImportRunButton(model: model)
                }
            }
            .padding(DK.Space.m)
        }
        .background(DK.Surface.panel)
        .sheet(isPresented: $showMeta) { MetadataSheet(meta: $model.meta) }
    }
}
