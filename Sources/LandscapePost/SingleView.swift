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

    var body: some View {
        let picks = lib.importCandidates
        let bytes = picks.reduce(0) { $0 + ((try? $1.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        let isCard = lib.folder.flatMap(CardRatings.cardRoot(of:)) != nil
        let videoCount = lib.photos.filter(\.isVideo).count
        let photoCount = lib.photos.count - videoCount
        VStack(alignment: .leading, spacing: 6) {
            fittingRow { topRow(picks: picks, bytes: bytes, isCard: isCard, photoCount: photoCount, videoCount: videoCount) }
            fittingRow { filterRow }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    @ViewBuilder
    private func fittingRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            content()
            OverflowScroller {
                content()
            }
        }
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
            Button("Importieren …") { app.sheet = .importImages }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .disabled(picks.isEmpty && lib.selection.count < 2)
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
            if !lib.targets.isEmpty {
                Button(role: .destructive) {
                    app.confirmDeleteFromCard()
                    refocus?()
                } label: {
                    Label(DeletionPlace.label(lib.targets, folder: lib.folder),
                          systemImage: "trash")
                }
                .labelStyle(.titleAndIcon)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .fixedSize()
                .tip(DeletionPlace.help(lib.targets))
            }
        }
    }
}

// `StarFilterPicker` kommt aus dem ausgelagerten Modul `PhotoSortUI`.
