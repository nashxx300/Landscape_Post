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

/// Einzelbild in Station 1: links die zuklappbare Infoleiste (Bewertung,
/// EXIF), in der Mitte das eingebettete JPEG, darunter Sterne, Name, Position und der Filmstreifen.
/// `Z` oder ein Doppelklick zeigt 100 %, `I` klappt die Infoleiste.
struct SingleView<Info: View>: View {
    @Bindable var lib: LibraryModel
    /// Reihenfolge wie im Raster.
    let order: [URL]
    @Binding var zoom: Bool
    @Binding var zoomAnchor: UnitPoint
    @Binding var showInfo: Bool
    /// Tastaturfokus zurück ans Raster (dort laufen die Tasten).
    var refocus: () -> Void
    var closeLoupe: (() -> Void)? = nil
    @ViewBuilder var info: Info

    var body: some View {
        HStack(spacing: 0) {
            if showInfo {
                info
                    .frame(width: 270)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Color(nsColor: .windowBackgroundColor))
                Divider()
            }
            VStack(spacing: 0) {
                if let u = lib.focused {
                    let isVid = ImageLoader.isVideo(u)
                    GeometryReader { geo in
                        ZStack {
                            Color.black
                            if isVid {
                                VideoPlayerView(url: u)
                                    .padding(12)
                            } else if zoom {
                                ZoomedImage(url: u, anchor: $zoomAnchor)
                            } else {
                                ThumbnailImage(url: u, size: 3000)
                                    .padding(12)
                                    .opacity(lib.belowImport(u) ? 0.45 : 1)
                            }
                        }
                        .contentShape(Rectangle())
                        // Doppelklick wie in den anderen Stationen: Einpassen ↔ 100 % an der geklickten Stelle.
                        .onTapGesture(count: 2, coordinateSpace: .local) { loc in
                            guard !isVid else { return }
                            if !zoom { zoomAnchor = Self.anchor(loc, in: geo.size, url: u) }
                            zoom.toggle()
                            refocus()
                        }
                    }
                    bottomBar(u)
                } else {
                    Color.black
                }
                Divider()
                filmstrip
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: [lib.focused?.path ?? "", zoom ? "100" : ""]) { await prefetch() }
    }

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(order, id: \.self) { u in
                        // Feste Zellen im Format 3:2, damit das Rollen zum Bild genau trifft.
                        ThumbnailImage(url: u, size: 400)
                            .frame(width: 114, height: 76)
                            .opacity(lib.belowImport(u) ? 0.35 : 1)
                            .padding(3)
                            .background(lib.selection.contains(u) && lib.selection.count > 1
                                        ? Color.accentColor.opacity(0.3) : .clear, in: .rect(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .stroke(lib.focused == u ? Color.accentColor : .clear, lineWidth: 3))
                            .overlay(alignment: .bottomLeading) {
                                if ImageLoader.isVideo(u) {
                                    Image(systemName: "video.fill").font(.system(size: 8))
                                        .padding(2).background(.black.opacity(0.6), in: .rect(cornerRadius: 2))
                                        .foregroundStyle(.white).padding(4)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if lib.imported.contains(u) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green).padding(5)
                                }
                            }
                            .overlay(alignment: .bottomTrailing) {
                                let s = lib.rating(u).stars
                                if s != 0 {
                                    Text(s < 0 ? "✕" : "\(s)★").font(.caption2.bold())
                                        .padding(.horizontal, 3).background(.black.opacity(0.6), in: .rect(cornerRadius: 3))
                                        .foregroundStyle(.white).padding(5)
                                }
                            }
                            .id(u)
                            .contentShape(Rectangle())
                            .onTapGesture { click(u) }
                    }
                }
                .padding(6)
            }
            .frame(height: 100)
            .background(Color(nsColor: .underPageBackgroundColor))
            .onAppear { if let f = lib.focused { proxy.scrollTo(f, anchor: .center) } }
            .onChange(of: lib.focused) { _, f in
                if let f { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(f, anchor: .center) } }
            }
        }
    }

    /// Klick wählt ein Bild; ⌘ nimmt es dazu oder heraus, ⇧ wählt bis dorthin (für „Nur Auswahl“ importieren).
    private func click(_ u: URL) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if lib.selection.contains(u), lib.selection.count > 1 { lib.selection.remove(u) } else { lib.selection.insert(u) }
        } else if mods.contains(.shift), let f = lib.focused, let a = order.firstIndex(of: f), let b = order.firstIndex(of: u) {
            lib.selection.formUnion(order[min(a, b)...max(a, b)])
        } else {
            lib.selection = [u]
        }
        lib.focused = u
        refocus()
    }

    private func bottomBar(_ u: URL) -> some View {
        HStack(spacing: 12) {
            Button { showInfo.toggle(); refocus() } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(.borderless)
                .tip(tr("Info- und Ordnerleiste links ein-/ausblenden\(CommandID.toggleInfo.hint)"))
            if let closeLoupe {
                Button { closeLoupe(); refocus() } label: {
                    Label("Raster", systemImage: "square.grid.2x2")
                }
                .controlSize(.small)
                .tip(tr("Zurück zur Rasteransicht (\(CommandID.toggleGallery.keyText) oder Esc)"))
            }
            // Die Serienliste mit ihrem Filter ist im Einzelbild eingeklappt, darum hier.
            StarsFilterPicker(lib: lib).labelsHidden().fixedSize().controlSize(.small)
            StarsView(stars: lib.rating(u).stars).font(.system(size: 12))
            Text(u.lastPathComponent).font(.callout)
            if lib.imported.contains(u) {
                Label("schon importiert", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            } else if lib.belowImport(u) {
                Text("wird nicht importiert").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if lib.selection.count > 1 { Text("\(lib.selection.count) ausgewählt").font(.caption).foregroundStyle(.secondary) }
            if zoom { Text("100 %").font(.caption).foregroundStyle(.secondary) }
            Text("\((order.firstIndex(of: u) ?? 0) + 1) von \(order.count)").font(.callout).monospacedDigit()
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    /// Die nächsten und vorherigen zwei Bilder vorab laden, damit der Wechsel sofort geht (bei 100 % in voller Größe).
    private func prefetch() async {
        guard let f = lib.focused, let i = order.firstIndex(of: f) else { return }
        for d in [1, 2, -1, -2] where order.indices.contains(i + d) {
            _ = await ThumbnailCache.shared.load(order[i + d], size: zoom && abs(d) == 1 ? 20000 : 3000)
        }
    }

    /// Geklickte Stelle relativ zum eingepassten Bild (0…1), damit 100 % dort hinführt.
    static func anchor(_ p: CGPoint, in size: CGSize, url: URL) -> UnitPoint {
        guard let img = ThumbnailCache.shared.cached(url, size: 3000), img.width > 0, img.height > 0 else { return .center }
        let avail = CGSize(width: size.width - 24, height: size.height - 24)
        let s = min(avail.width / CGFloat(img.width), avail.height / CGFloat(img.height))
        let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
        let x0 = (size.width - w) / 2, y0 = (size.height - h) / 2
        return UnitPoint(x: min(max((p.x - x0) / w, 0), 1), y: min(max((p.y - y0) / h, 0), 1))
    }
}

/// 100 %: sofort das eingebettete JPEG in voller Größe, dann das entwickelte RAW (1 Bildpunkt = 1 Bildschirmpunkt).
/// Beim Bildwechsel bleibt der Ausschnitt stehen (Schärfe an derselben Stelle vergleichen).
struct ZoomedImage: View {
    let url: URL
    /// Gezeigte Stelle (0…1); wird beim Scrollen nachgeführt, damit das nächste Bild dort aufgeht.
    @Binding var anchor: UnitPoint
    @State private var image: CGImage?
    /// Bild, zu dem `image` gehört; solange es ein anderes ist, bleibt das alte abgedunkelt stehen.
    @State private var shown: URL?
    @State private var fromRaw = false
    @Environment(\.displayScale) private var scale

    /// Die letzten RAW-Vollbilder, damit Hin- und Herschalten nicht neu entwickelt.
    nonisolated(unsafe) static let rawCache: NSCache<NSURL, CGImage> = {
        let c = NSCache<NSURL, CGImage>()
        c.countLimit = 3
        return c
    }()

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                }
                .defaultScrollAnchor(anchor)
                .onScrollGeometryChange(for: UnitPoint.self) { g in
                    let free = CGSize(width: g.contentSize.width - g.containerSize.width,
                                      height: g.contentSize.height - g.containerSize.height)
                    return UnitPoint(x: free.width > 0 ? min(max(g.contentOffset.x / free.width, 0), 1) : 0.5,
                                     y: free.height > 0 ? min(max(g.contentOffset.y / free.height, 0), 1) : 0.5)
                } action: { _, a in anchor = a }
                .opacity(shown == url ? 1 : 0.5)
                Text(shown != url ? "lädt …" : fromRaw ? "RAW" : "JPEG · RAW wird entwickelt …")
                    .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: .capsule).foregroundStyle(.white).padding(8)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            fromRaw = false
            if let raw = Self.rawCache.object(forKey: url as NSURL) {
                image = raw; shown = url; fromRaw = true; return
            }
            // Das vorige Bild stehen lassen, bis das neue da ist: So bleibt die Scrollposition erhalten.
            if let jpg = ThumbnailCache.shared.cached(url, size: 20000) {
                image = jpg
            } else if let jpg = await ThumbnailCache.shared.load(url, size: 20000) {
                guard !Task.isCancelled else { return }
                image = jpg
            }
            shown = url
            let u = url
            let raw = await Task.detached(priority: .userInitiated) { Thumbnail.fullResolution(u) }.value
            guard !Task.isCancelled, let raw else { return }
            Self.rawCache.setObject(raw, forKey: url as NSURL)
            image = raw
            fromRaw = true
        }
    }
}

/// RGB-Histogramm des Vorschaubilds.
struct HistogramView: View {
    let url: URL
    @State private var bins: [[Float]] = []

    var body: some View {
        Canvas { ctx, size in
            guard bins.count == 3 else { return }
            let peak = max(bins.flatMap { $0 }.max() ?? 1, 1)
            for (c, color) in [Color.red, .green, .blue].enumerated() {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins[c].enumerated() {
                    p.addLine(to: CGPoint(x: CGFloat(i) / 255 * size.width,
                                          y: size.height - CGFloat(v / peak) * size.height))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                ctx.fill(p, with: .color(color.opacity(0.45)))
            }
        }
        .background(Color.black.opacity(0.85), in: .rect(cornerRadius: 4))
        .frame(height: 70)
        .task(id: url) {
            let img = await ThumbnailCache.shared.load(url, size: 400)
            bins = await Task.detached { img.map(Self.histogram) ?? [] }.value
        }
    }

    nonisolated static func histogram(_ img: CGImage) -> [[Float]] {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return [] }
        var bins = [[Float]](repeating: [Float](repeating: 0, count: 256), count: 3)
        for i in stride(from: 0, to: px.count, by: 4) {
            bins[0][Int(px[i])] += 1
            bins[1][Int(px[i + 1])] += 1
            bins[2][Int(px[i + 2])] += 1
        }
        // Spitzen an den Rändern (reines Schwarz/Weiß) nicht alles andere flachdrücken lassen.
        for c in 0..<3 { bins[c] = bins[c].map { sqrt($0) } }
        return bins
    }
}

/// Leiste über dem Raster, wenn eine Speicherkarte gezeigt wird: was der Import mitnimmt.
struct CardImportBar: View {
    @Bindable var app: AppModel
    var showSidebar: Binding<Bool>? = nil
    var loupe: Binding<Bool>? = nil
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
            if let showSidebar {
                Button {
                    showSidebar.wrappedValue.toggle()
                    refocus?()
                } label: {
                    Label("Ordner", systemImage: "sidebar.left")
                }
                .labelStyle(.titleAndIcon)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .fixedSize()
                .tip(tr("Ordner-Panel links ein- oder ausblenden"))
            }
            if let loupe {
                Button {
                    loupe.wrappedValue.toggle()
                    refocus?()
                } label: {
                    Label(loupe.wrappedValue ? "Raster" : "Einzelbild",
                          systemImage: loupe.wrappedValue ? "square.grid.2x2" : "photo")
                }
                .labelStyle(.titleAndIcon)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .fixedSize()
                .tip(tr("Zwischen Rasteransicht und Einzelbild umschalten\(CommandID.toggleGallery.hint)"))
            }
            Image(systemName: isCard ? "sdcard" : "folder")
            Text(isCard ? "Speicherkarte" : "Ordner sichten")
                .font(.headline)
                .lineLimit(1)
                .fixedSize()
            Text(videoCount > 0 ? "\(photoCount) Fotos · \(videoCount) \(videoCount == 1 ? tr("Video") : tr("Videos"))"
                                : "\(photoCount) Fotos")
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
                    Label(lib.targets.count > 1 ? "\(lib.targets.count) löschen …" : "Von Karte löschen …",
                          systemImage: "trash")
                }
                .labelStyle(.titleAndIcon)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .fixedSize()
                .tip(tr("Ausgewählte Dateien unwiderruflich von der Speicherkarte löschen (⌫)"))
            }
        }
    }
}

// `StarFilterPicker` kommt aus dem ausgelagerten Modul `PhotoSortUI`.
