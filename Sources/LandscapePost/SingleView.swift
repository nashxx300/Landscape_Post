import AppKit
import AVKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// NSViewRepresentable für AVPlayerView zur flüssigen nativen Videowiedergabe.
struct VideoPlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = AVPlayer(url: url)
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if (nsView.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            nsView.player?.pause()
            nsView.player = AVPlayer(url: url)
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

/// Leiste über dem Raster, wenn eine Speicherkarte gezeigt wird: was der Import mitnimmt.
struct CardImportBar: View {
    @Bindable var app: AppModel
    /// Gibt die Tastatur nach einem Klick in der Leiste an das Raster zurück.
    var refocus: (() -> Void)? = nil
    var lib: LibraryModel { app.library }
    /// Größe der Dateien, die der Import mitnimmt; im Hintergrund gelesen.
    @State private var bytes = 0
    @State private var width: CGFloat = 0

    // Hier nicht die Auswahl lesen: Sonst entstünde die ganze Leiste bei jedem Weiterblättern neu.
    var body: some View {
        let picks = lib.importCandidates
        let isCard = lib.folder.flatMap(CardRatings.cardRoot(of:)) != nil
        let videoCount = lib.photos.filter(\.isVideo).count
        let photoCount = lib.photos.count - videoCount
        VStack(alignment: .leading, spacing: 6) {
            fittingRow { topRow(picks: picks, bytes: bytes, isCard: isCard, photoCount: photoCount, videoCount: videoCount) }
            fittingRow { filterRow }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
        .task(id: picks.map(\.url)) {
            let urls = picks.map(\.url)
            let sum = Task.detached(priority: .utility) {
                var total = 0
                for u in urls {
                    if Task.isCancelled { break }
                    total += (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                }
                return total
            }
            let total = await withTaskCancellationHandler { await sum.value } onCancel: { sum.cancel() }
            if !Task.isCancelled { bytes = total }
        }
    }

    @ViewBuilder
    private func fittingRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        // Kein `ViewThatFits`: Das baut beide Fassungen bei jeder Größenabfrage des Fensters neu auf.
        // Der Rollbereich hat je 2 Punkte Rand.
        OverflowScroller { content().frame(minWidth: max(0, width - 4)) }
    }

    private func topRow(picks: [PhotoInfo], bytes: Int, isCard: Bool, photoCount: Int, videoCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isCard ? "sdcard" : "folder")
            Text(isCard ? "Speicherkarte" : "Ordner sichten")
                .font(.headline)
                .lineLimit(1)
                .fixedSize()
            Text((photoCount == 1 ? tr("1 Foto") : tr("\(photoCount) Fotos"))
                 + (videoCount > 0 ? " · \(videoCount) \(videoCount == 1 ? tr("Video") : tr("Videos"))" : ""))
                .font(.caption.bold()).foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            if lib.isScanning {
                ProgressView().controlSize(.small)
                    .tip(tr("Aufnahmedaten werden eingelesen …"))
            }
            Spacer(minLength: 8)
            Text(tr("\(picks.count) von \(lib.photos.count) · \(String(format: "%.1f", Double(bytes) / 1e9)) GB")
                 + (lib.imported.isEmpty ? "" : tr(" · \(lib.imported.count) importiert")))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            CardImportButton(app: app, hasPicks: !picks.isEmpty)
        }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            Text("Importieren:")
                .lineLimit(1)
                .fixedSize()
            StarFilterPicker(stars: Bindable(lib).importStars)
                .controlSize(.small)
                .fixedSize()
            if !lib.imported.isEmpty {
                Toggle(isOn: Bindable(lib).hideImported) {
                    Label("Importierte ausblenden", systemImage: "eye.slash")
                }
                .labelStyle(.titleAndIcon)
                .toggleStyle(.button)
                .controlSize(.small)
                .fixedSize()
                .tip(tr("Bereits in die Session importierte Aufnahmen ausblenden"))
                if lib.firstUnimportedURL != nil {
                    Button {
                        lib.jumpToFirstUnimported()
                        refocus?()
                    } label: {
                        Label("Erstes neues", systemImage: "arrow.right.to.line")
                    }
                    .labelStyle(.titleAndIcon)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .tip(tr("Zum ersten noch nicht importierten Bild springen"))
                }
            }
            Spacer(minLength: 8)
            CardDeleteButton(app: app, refocus: refocus)
        }
    }
}

/// Eigene Ansicht, weil sie von der Auswahl abhängt.
private struct CardImportButton: View {
    let app: AppModel
    let hasPicks: Bool

    var body: some View {
        let n = app.library.selection.count
        // Hervorgehoben ist, was auch der Knopf oben rechts und das Tastenkürzel nehmen.
        if n > 1 {
            all.buttonStyle(.bordered)
            Button("Die \(n) ausgewählten importieren …") { app.openImport(selection: true) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
        } else {
            if n == 1 {
                Button("Nur das ausgewählte …") { app.openImport(selection: true) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .tip(tr("Nur das markierte Foto importieren"))
            }
            all.buttonStyle(.borderedProminent)
        }
    }

    private var all: some View {
        Button("Alle importieren …") { app.openImport(selection: false) }
            .controlSize(.small)
            .fixedSize()
            .disabled(!hasPicks)
    }
}

/// Eigene Ansicht, weil sie von der Auswahl abhängt.
private struct CardDeleteButton: View {
    let app: AppModel
    var refocus: (() -> Void)?

    var body: some View {
        let targets = app.library.targets
        if !targets.isEmpty {
            Button(role: .destructive) {
                app.confirmDeleteFromCard()
                refocus?()
            } label: {
                Label(DeletionPlace.label(targets, folder: app.library.folder), systemImage: "trash")
            }
            .labelStyle(.titleAndIcon)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .fixedSize()
            .tip(DeletionPlace.help(targets))
        }
    }
}

// `StarFilterPicker` kommt aus dem ausgelagerten Modul `PhotoSortUI`.
