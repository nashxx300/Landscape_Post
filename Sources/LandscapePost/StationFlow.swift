import LandscapeCore
import LandscapeEditor
import SwiftUI

// Der rote Faden durch die Stationen: „Weiter“ in der Titelleiste, Zeichen in der Stationsleiste, Abschluss nach dem
// Export, Rückweg aus dem Zuschnitt und die gemeinsamen leeren Zustände.

/// Ergebnis eines Exports für den Abschlussblock, mit dem Stand, zu dem es gehört.
struct ExportResult: Equatable {
    var files: [URL]
    var variant: URL?
    var project: Project?
    var extras: [URL]
}

extension AppModel {
    // MARK: Fortschritt

    /// Name in der Stationsleiste mit Zeichen dahinter: ✓ bearbeitet, ◦ braucht Aufmerksamkeit. Ohne Zeichen steht
    /// ein Leerraum gleicher Art, damit die Leiste nicht springt.
    func segmentTitle(_ s: Station) -> String {
        guard s != .library else { return title(s) }
        let exported = projectURL.flatMap { exportedStates[$0.standardizedFileURL] }
        let mark = switch project.map({ StationProgress.of(s.stationID, in: $0, exported: exported) }) ?? .open {
        case .done: "✓"
        case .attention: "◦"
        case .open: "\u{2007}"   // Ziffernbreiter Leerraum
        }
        return title(s) + " " + mark
    }

    // MARK: Export-Abschluss

    /// Abschluss des letzten Exports, solange Variante, Projekt und Bilderauswahl unverändert sind.
    var currentExportResult: ExportResult? {
        guard let r = exportResult, r.variant == projectURL, r.project == project, r.extras == exportExtras.map(\.url) else { return nil }
        return r
    }

    /// Nächstes Bild nach den exportierten, außerhalb der offenen Variante, in der gefilterten Reihenfolge.
    var nextPhotoAfterExport: PhotoInfo? {
        let open = Set((project?.frames ?? []).map { SessionStrip.key($0.url) })
        let extras = Set(exportExtras.map { SessionStrip.key($0.url) })
        let exported = exportOpen ? open.union(extras) : extras
        let all = library.photos
        guard let last = all.lastIndex(where: { exported.contains(SessionStrip.key($0.url)) }) else { return nil }
        let shown = Set(library.filteredPhotos.map { SessionStrip.key($0.url) })
        return all[(last + 1)...].first {
            let k = SessionStrip.key($0.url)
            return !$0.isVideo && shown.contains(k) && !open.contains(k) && !extras.contains(k)
        }
    }

    var nextAfterExportTitle: String { nextPhotoAfterExport == nil ? tr("Zurück zu Sichten") : tr("Nächstes Bild") }

    /// „Nächstes Bild“: öffnen und in Entwickeln weiterarbeiten; am Ende der Liste zurück nach Sichten.
    func openNextAfterExport() {
        guard let photo = nextPhotoAfterExport else { station = .library; return }
        stripMarked = []
        library.selection = [photo.url]
        library.focused = photo.url
        open(photo)
        let k = SessionStrip.key(photo.url)
        if project?.frames.contains(where: { SessionStrip.key($0.url) == k }) == true { station = .develop }
    }

    // MARK: Ebenen aufbauen und Zuschnitt

    /// Zu Kombinieren wechseln und die Ebenen gleich aufbauen.
    func buildLayersNow() {
        CombineModel.buildOnAppear = true
        station = .combine
    }

    /// Zuschnitt aus dem Export heraus: nach „Fertig“ geht es wieder dorthin zurück.
    func cropFromExport() {
        guard let p = project else { return }
        let back = (extras: exportExtras, open: exportOpen)
        station = ExportModel.cropStation(p)
        cropUI.activate(self, straighten: false)
        if cropUI.active { cropUI.exportReturn = back }
    }

    /// Der Zuschnitt wurde beendet. Zurück nur nach „Fertig“ bzw. Esc: nicht, wenn man die Station verlassen oder ein
    /// anderes Werkzeug gewählt hat.
    func cropEnded() {
        guard !cropUI.active, let back = cropUI.exportReturn else { return }
        cropUI.exportReturn = nil
        guard let p = project, station == ExportModel.cropStation(p), lightUI.tool == .hand else { return }
        station = .export
        // Der Wechsel hat die Bilder neu aus dem Streifen bestimmt: die vom Export wiederherstellen.
        exportExtras = back.extras
        exportOpen = back.open
    }

    /// Wer beim Zuschneiden die Station wechselt, will nicht mehr zurück.
    func forgetCropReturn() {
        if let p = project, station != ExportModel.cropStation(p) { cropUI.exportReturn = nil }
    }
}

// MARK: - Weiter

/// Nächster Schritt der gezeigten Station.
private struct NextStep {
    var title: String
    var help: String
    var action: (() -> Void)?

    init(_ title: String, _ help: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.help = help ?? title
        self.action = action
    }

    @MainActor
    static func of(_ app: AppModel) -> NextStep? {
        if app.station == .library { return library(app) }
        guard let p = app.project else {
            return NextStep(tr("Weiter"), tr("Erst eine Variante öffnen"))
        }
        switch app.station {
        case .library: return nil
        case .develop:
            return app.stations.contains(.combine)
                ? NextStep(tr("Weiter: Kombinieren")) { app.station = .combine }
                : NextStep(tr("Weiter: Export")) { app.station = .export }
        case .combine:
            return p.layers.isEmpty
                ? NextStep(tr("Ebenen aufbauen")) { app.buildRequest += 1 }
                : NextStep(tr("Weiter: Licht & Farbe")) { app.station = .light }
        case .light:
            return p.layers.isEmpty
                ? NextStep(tr("Zu Kombinieren")) { app.station = .combine }
                : NextStep(tr("Weiter: Export")) { app.station = .export }
        case .export:
            // Vor dem Export sitzt der Export-Knopf unten; hier erst danach.
            guard app.currentExportResult != nil else { return nil }
            return NextStep(app.nextAfterExportTitle) { app.openNextAfterExport() }
        }
    }

    @MainActor
    private static func library(_ app: AppModel) -> NextStep? {
        let lib = app.library
        if lib.card != nil {
            guard !lib.photos.isEmpty else { return nil }
            let selected = lib.selection.count
            return NextStep(selected > 1 ? tr("Die \(selected) ausgewählten importieren …") : tr("Importieren …")) {
                app.importSelection = selected > 1
                app.sheet = .importImages
            }
        }
        let urls = Set(lib.source == .projects ? [] : lib.targets)
        let chosen = lib.photos.filter { urls.contains($0.url) && !$0.isVideo }
        guard let first = chosen.first else {
            return NextStep(tr("Weiter"), tr("Erst ein Bild oder eine Serie wählen"))
        }
        let keys = Set(chosen.map { SessionStrip.key($0.url) })
        let frames = Set((app.project?.frames ?? []).map { SessionStrip.key($0.url) })
        if !frames.isEmpty, keys == frames || (keys.count == 1 && keys.isSubset(of: frames)) {
            return NextStep(tr("Weiter: Entwickeln")) { app.station = .develop }
        }
        if chosen.count == 1 {
            // `open` wechselt selbst nach Entwickeln.
            return NextStep(tr("Entwickeln")) { app.open(first) }
        }
        // Erkannte Serie mit genau dieser Wahl behält Art und Rollen, sonst entsteht eine aus der Auswahl.
        let recognized = lib.series.first { s in s.kind != .single && Set(s.photos.map { SessionStrip.key($0.url) }) == keys }
        guard let series = recognized ?? lib.seriesFromSelection() else {
            return NextStep(tr("Weiter"), tr("Erst ein Bild oder eine Serie wählen"))
        }
        if let existing = app.existingVariant(for: series) {
            let name = existing.deletingPathExtension().lastPathComponent
            return NextStep(tr("Öffnen: \(name)")) { app.load(existing) }
        }
        return NextStep(tr("Variante erstellen")) {
            if series.kind == .timeBlend { app.createTimeBlendProject(from: series) } else { app.createProject(from: series) }
        }
    }
}

/// „Weiter“ ganz rechts in der Titelleiste, in jeder Station am selben Platz.
struct StationNextButton: View {
    let app: AppModel

    var body: some View {
        if let step = NextStep.of(app) {
            Button { step.action?() } label: {
                Text(step.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .disabled(step.action == nil)
            .tip(step.help)
        }
    }
}

// MARK: - Leere Zustände

/// Gleicher Aufbau in allen Stationen: was fehlt, warum, und die Knöpfe, die weiterführen.
struct StationEmptyState<Actions: View>: View {
    let title: String
    let text: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 12) {
            Text(title).font(.title2).foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 8) { actions() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
