import AppKit
import PhotoSortCore
import SwiftUI

/// Einzelansicht (Lupe): Filmstreifen unten (F), Info-Einblendung (I), Zoom an der Mausposition (Z, Pinch),
/// Vorschau sofort aus dem Cache, volle Auflösung asynchron, Nachbarbilder werden vorgeladen.
/// Doppelklick zurück ins Raster. Tasten bearbeitet ausschließlich der `KeyRouter`.
struct PhotoSortLoupeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let photo: PhotoInfo
    let photos: [PhotoInfo]
    let ratingFor: (PhotoInfo) -> Rating
    let colorForLabel: (String?) -> Color?
    var developSettings: QuickDevelopSettings = QuickDevelopSettings()

    @Binding var zoomScale: CGFloat
    @Binding var showFilmstrip: Bool
    @Binding var showOriginal: Bool
    let zoomToggleToken: Int
    /// ⌘+ / ⌘− / Zurücksetzen vom KeyRouter (Auswertung hier, weil nur die Lupe die Mausposition kennt).
    var zoomCommand = LoupeZoomCommand()
    /// Leertaste gedrückt: Hand-Werkzeug (Cursor, Ziehen verschiebt den Ausschnitt).
    var handHeld = false
    /// Info-Einblendung: 0 aus, 1 Name + Bewertung, 2 volle Belichtungsdaten.
    var infoLevel = 0
    /// Für die Kürzel in den Tooltips.
    var shortcuts = ShortcutSettings()

    let onSelectPhoto: (URL) -> Void
    let onExitLoupe: () -> Void
    /// Meldet, dass bei gehaltener Leertaste gezogen wurde (damit das Loslassen nicht als Antippen zählt).
    var onHandDrag: () -> Void = {}
    /// Info-Einblendung weiterschalten (Taste I).
    var onCycleInfo: () -> Void = {}
    let onSetStars: (Int) -> Void
    let onSetColorLabel: (String?) -> Void

    @State private var baseImage: CGImage?
    @State private var displayImage: CGImage?
    @State private var renderTask: Task<Void, Never>?
    @State private var isFullResolution = false
    @State private var loadingFullRes = false
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var pinchStartScale: CGFloat?
    @State private var viewportSize: CGSize = .zero
    /// Mausposition in der Bildfläche (für Zoom an der Maus).
    @State private var hoverPoint: CGPoint?
    @State private var preloadTask: Task<Void, Never>?
    @State private var fullResTask: Task<Void, Never>?

    /// Bildschirm-Vorschaugröße für die Lupe (Retina-scharf beim Einpassen, ~14 MB statt 180 MB Voll-RAW).
    private static let previewSize = 2400

    private var currentRating: Rating { ratingFor(photo) }

    /// Faktor für echte 100-%-Ansicht (1 Bildpixel ≈ 1 Punkt/Retina-Pixel, mindestens 2× zum Einpassen).
    private var scaleFor100Percent: CGFloat {
        guard let img = displayImage, viewportSize.width > 10, viewportSize.height > 10 else {
            return 2.5
        }
        let imgW = CGFloat(img.width)
        let imgH = CGFloat(img.height)
        let fitFactor = min(viewportSize.width / max(imgW, 1), viewportSize.height / max(imgH, 1))
        guard fitFactor > 0 else { return 2.5 }
        let backing = NSScreen.main?.backingScaleFactor ?? 2.0
        // 1:1 Pixel-Darstellung auf dem Bildschirm (mit sinnvoller Unter-/Obergrenze)
        let raw = (1.0 / fitFactor) / max(backing * 0.5, 1.0)
        return min(max(raw, 2.0), 8.0)
    }

    private var zoomPercentLabel: String {
        if zoomScale <= 1.01 { return L("Einpassen") }
        let pct = Int(round((zoomScale / scaleFor100Percent) * 100))
        return "\(max(pct, 10)) %"
    }

    var body: some View {
        VStack(spacing: 0) {
            canvasView
            if showFilmstrip { LoupeFilmstripBar() }
            Divider()
            footerBar
        }
        .onAppear { showOriginal = false }
        .onChange(of: photo.url) { _, _ in
            fullResTask?.cancel()
            loadingFullRes = false
            showOriginal = false
            zoomScale = 1.0
            panOffset = .zero
            dragStartOffset = .zero
        }
        .onChange(of: zoomScale) { _, newScale in
            if newScale <= 1.01 {
                panOffset = .zero
                dragStartOffset = .zero
            } else if !isFullResolution && !loadingFullRes {
                loadFullResolutionOnDemand(for: photo.url)
            }
        }
        .onChange(of: zoomToggleToken) { _, _ in
            toggle100PercentZoom()
        }
        .onChange(of: zoomCommand) { _, cmd in
            switch cmd.kind {
            case .zoomIn: zoomStep(in: true)
            case .zoomOut: zoomStep(in: false)
            case .reset:
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                    zoomScale = 1.0
                    panOffset = .zero
                    dragStartOffset = .zero
                }
            }
        }
        .onChange(of: handHeld) { _, held in updateHandCursor(held: held, dragging: false) }
        .onDisappear { updateHandCursor(held: false, dragging: false) }
    }

    // MARK: - Bildfläche mit Zoom & Panning

    private var canvasView: some View {
        GeometryReader { geo in
            ZStack {
                DK.Surface.canvas

                if let img = shownImage {
                    Image(decorative: img, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .accessibilityElement()
                        .accessibilityLabel("\(photo.url.lastPathComponent), Lupe, Zoom \(Int((zoomScale * 100).rounded())) Prozent")
                        .accessibilityAddTraits(.isImage)
                } else {
                    ProgressView()
                        .controlSize(.large)
                }

                if infoLevel > 0 {
                    VStack {
                        HStack {
                            LoupeInfoOverlay(photo: photo, rating: currentRating,
                                             labelColor: colorForLabel(currentRating.label), level: infoLevel)
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(DK.Space.m)
                    .allowsHitTesting(false)
                }

                // Schwebende Zoom-Anzeige oben rechts (wenn gezoomt oder Vollauflösung lädt)
                VStack {
                    HStack {
                        Spacer()
                        if zoomScale > 1.01 || loadingFullRes {
                            HStack(spacing: 6) {
                                if loadingFullRes && zoomScale > 1.01 {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(zoomPercentLabel)
                                    .font(DK.Font.micro.weight(.semibold))
                                    .foregroundStyle(DK.Text.onPhoto)
                                if zoomScale > 1.01 {
                                    Button("Einpassen") {
                                        withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
                                            zoomScale = 1.0
                                            panOffset = .zero
                                        }
                                    }
                                    .font(DK.Font.micro)
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(DK.State.scrimSolid))
                            .padding(12)
                        }
                    }
                    Spacer()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { hoverPoint = p } else { hoverPoint = nil }
            }
            .onAppear { viewportSize = geo.size }
            .onChange(of: geo.size) { _, newSize in viewportSize = newSize }
            .onTapGesture(count: 2) {
                onExitLoupe()
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        guard zoomScale > 1.01 else { return }
                        if handHeld {
                            onHandDrag()
                            updateHandCursor(held: true, dragging: true)
                        }
                        let proposed = CGSize(
                            width: dragStartOffset.width + value.translation.width,
                            height: dragStartOffset.height + value.translation.height
                        )
                        panOffset = clampedOffset(proposed, in: geo.size, scale: zoomScale)
                    }
                    .onEnded { _ in
                        dragStartOffset = panOffset
                        if handHeld { updateHandCursor(held: true, dragging: false) }
                    }
            )
            .gesture(
                MagnificationGesture()
                    .onChanged { mag in
                        let base = pinchStartScale ?? zoomScale
                        if pinchStartScale == nil { pinchStartScale = base }
                        let clamped = min(max(base * mag, 1.0), 8.0)
                        let anchored = anchoredOffset(panOffset, from: zoomScale, to: clamped)
                        zoomScale = clamped
                        panOffset = clampedOffset(anchored, in: geo.size, scale: clamped)
                    }
                    .onEnded { _ in
                        pinchStartScale = nil
                        dragStartOffset = panOffset
                    }
            )
        }
        .task(id: photo.url) {
            await loadLoupeImages(for: photo.url)
        }
        .onChange(of: developSettings) { _, newSettings in
            showOriginal = false   // beim Regeln das Ergebnis zeigen, nicht das Original
            applyDevelopSettings(newSettings)
        }
        .onDisappear {
            renderTask?.cancel()
            preloadTask?.cancel()
            fullResTask?.cancel()
        }
    }

    // MARK: - Fußzeile mit Bewertungen, Farben, EXIF & Zoom-Steuerung

    /// Bild für die Anzeige: die entwickelte Fassung, oder beim Vorher/Nachher das Original.
    private var shownImage: CGImage? {
        if showOriginal, let base = baseImage { return base }
        return displayImage
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if !developSettings.isIdentity {
                Button {
                    showOriginal.toggle()
                } label: {
                    Image(systemName: showOriginal ? "circle.lefthalf.filled" : "circle.lefthalf.filled.inverse")
                        .foregroundStyle(showOriginal ? DK.State.accent : DK.Text.secondary)
                }
                .buttonStyle(.plain)
                .help(showOriginal ? L("Zurück zur entwickelten Fassung") : L("Vorher/Nachher: Original zeigen"),
                      action: .toggleBeforeAfter, settings: shortcuts)
            }

            Button {
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) { showFilmstrip.toggle() }
            } label: {
                Image(systemName: "rectangle.bottomthird.inset.filled")
                    .foregroundStyle(showFilmstrip ? DK.State.accent : DK.Text.secondary)
            }
            .buttonStyle(.plain)
            .help(Tip.Compare.filmstrip, action: .toggleFilmstrip, settings: shortcuts)

            Button(action: onCycleInfo) {
                Image(systemName: infoLevel > 0 ? "info.circle.fill" : "info.circle")
                    .foregroundStyle(infoLevel > 0 ? DK.State.accent : DK.Text.secondary)
            }
            .buttonStyle(.plain)
            .help(Tip.Compare.infoLevel, action: .toggleInfo, settings: shortcuts)
            .accessibilityLabel("Info-Einblendung wechseln")

            Divider().frame(height: 14)

            Text(photo.fileName)
                .font(DK.Font.meta.bold())
                .lineLimit(1)
                .truncationMode(.middle)

            // Anklickbare Sterne
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        let newVal = (currentRating.stars == star) ? 0 : star
                        onSetStars(newVal)
                    } label: {
                        Image(systemName: star <= currentRating.stars ? "star.fill" : "star")
                            .font(DK.Font.micro)
                            .foregroundStyle(star <= currentRating.stars ? DK.Rating.starOnPanel : DK.Rating.starEmptyOnPanel)
                    }
                    .buttonStyle(.plain)
                    .help("\(star) Stern(e)")
                }
            }

            // Anklickbare Farbetiketten
            HStack(spacing: 5) {
                ForEach(Rating.labels, id: \.self) { lbl in
                    let isActive = currentRating.label == lbl
                    Button {
                        onSetColorLabel(isActive ? nil : lbl)
                    } label: {
                        Circle()
                            .fill(colorForLabel(lbl) ?? DK.Text.tertiary)
                            .frame(width: 11, height: 11)
                            .overlay {
                                if isActive {
                                    Circle().stroke(Color.primary, lineWidth: 1.5).frame(width: 15, height: 15)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help("Farbetikett \(Rating.title(ofLabel: lbl))")
                }
            }

            if let cam = photo.camera { Text(cam).foregroundStyle(DK.Text.secondary).font(DK.Font.micro).lineLimit(1) }
            if let iso = photo.iso.flatMap({ Int(exactly: $0.rounded(.towardZero)) }) { Text("ISO \(iso)").foregroundStyle(DK.Text.secondary).font(DK.Font.micro) }
            if let f = photo.fNumber { Text(String(format: "f/%.1f", f)).foregroundStyle(DK.Text.secondary).font(DK.Font.micro) }

            Spacer()

            // Zoom-Kontrollen
            HStack(spacing: 4) {
                Button {
                    zoomStep(in: false)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(zoomScale <= 1.01)
                .help(L("Verkleinern"), action: .zoomOut, settings: shortcuts)

                Button(zoomScale > 1.01 ? "Einpassen" : "100 %") {
                    toggle100PercentZoom()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("Zwischen Einpassen und 100 % umschalten (an der Mausposition)"), action: .toggleZoom, settings: shortcuts)

                Button {
                    zoomStep(in: true)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(zoomScale >= 7.9)
                .help(L("Vergrößern"), action: .zoomIn, settings: shortcuts)
            }

            Text("Doppelklick Raster · \(shortcuts.shortcut(for: .toggleZoom).displayString) 100 % · ←→ blättern")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }

    // MARK: - Hilfsfunktionen

    private func toggle100PercentZoom() {
        withAnimation(DK.Motion.fast(reduce: reduceMotion)) {
            if zoomScale > 1.01 {
                zoomScale = 1.0
                panOffset = .zero
                dragStartOffset = .zero
            } else {
                applyZoom(to: scaleFor100Percent)
            }
        }
    }

    /// ⌘+ / ⌘− und die Zoom-Knöpfe: ein Schritt um die Mausposition (Mitte, wenn die Maus nicht über dem Bild ist).
    private func zoomStep(in zoomIn: Bool) {
        let target = LoupeZoomMath.steppedScale(zoomScale, zoomIn: zoomIn)
        guard target != zoomScale else { return }
        withAnimation(DK.Motion.fast(reduce: reduceMotion)) { applyZoom(to: target) }
    }

    /// Zoomt auf `target`; der Bildpunkt unter der Maus bleibt unter der Maus.
    private func applyZoom(to target: CGFloat) {
        let imageSize = displayImage.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        let anchor = LoupeZoomMath.anchor(hover: hoverPoint, viewport: viewportSize, image: imageSize,
                                          scale: zoomScale, offset: panOffset)
        let r = LoupeZoomMath.zoom(to: target, from: zoomScale, offset: panOffset, anchor: anchor, viewport: viewportSize)
        panOffset = r.offset
        dragStartOffset = r.offset
        zoomScale = r.scale
    }

    /// Hand-Cursor solange die Leertaste gehalten wird (geschlossene Hand beim Ziehen).
    private func updateHandCursor(held: Bool, dragging: Bool) {
        if held && zoomScale > 1.01 {
            (dragging ? NSCursor.closedHand : NSCursor.openHand).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    /// Mausposition relativ zur Bildmitte (für Pinch).
    private var hoverFromCenter: CGPoint {
        guard let p = hoverPoint, viewportSize.width > 0 else { return .zero }
        return CGPoint(x: p.x - viewportSize.width / 2, y: p.y - viewportSize.height / 2)
    }

    /// Verschiebung, bei der der Bildpunkt unter der Maus beim Wechsel von `old` auf `new` stehen bleibt.
    private func anchoredOffset(_ offset: CGSize, from old: CGFloat, to new: CGFloat) -> CGSize {
        LoupeZoomMath.anchoredOffset(offset, from: old, to: new, anchor: hoverFromCenter)
    }

    /// Lädt die Nachbarbilder (je 3 rechts/links) parallel mit niedriger Priorität in den Cache.
    private func startPreload(around url: URL) {
        preloadTask?.cancel()
        guard let i = photos.firstIndex(where: { $0.url == url }) else { return }
        let neighbours = [1, -1, 2, -2, 3, -3].compactMap { d -> URL? in
            photos.indices.contains(i + d) && !photos[i + d].isVideo ? photos[i + d].url : nil
        }
        preloadTask = Task(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                for u in neighbours {
                    group.addTask {
                        guard !Task.isCancelled else { return }
                        _ = await ThumbnailCache.shared.load(u, size: Self.previewSize, priority: .low)
                    }
                }
            }
        }
    }

    /// Lädt die 100-%-Vollauflösung erst bei Bedarf (Zoom > 100 %), damit schnelles Blättern im Filmstreifen
    /// keine 180-MB-RAW-Dekodierungen anstößt.
    private func loadFullResolutionOnDemand(for url: URL) {
        fullResTask?.cancel()
        loadingFullRes = true
        fullResTask = Task {
            if let full = await ThumbnailCache.shared.loadFullResolution(url) {
                guard !Task.isCancelled, photo.url == url else { return }
                baseImage = full
                applyDevelopSettings(developSettings)
                isFullResolution = true
            }
            if photo.url == url { loadingFullRes = false }
        }
    }

    private func clampedOffset(_ offset: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        LoupeZoomMath.clampedOffset(offset, viewport: size, scale: scale)
    }

    private func applyDevelopSettings(_ settings: QuickDevelopSettings) {
        renderTask?.cancel()
        guard let base = baseImage else {
            displayImage = nil
            return
        }
        if settings.isIdentity {
            displayImage = base
            return
        }
        let url = photo.url, long = min(max(base.width, base.height), 3000)
        renderTask = Task.detached(priority: .userInitiated) {
            // Aus der Originaldatei: Nur dort stecken die Lichter, die das 8-Bit-Vorschaubild schon abgeschnitten hat.
            let rendered = QuickDevelopRenderer.renderPreview(url: url, maxLongEdge: long, settings: settings)
                ?? QuickDevelopRenderer.renderPreview(from: base, settings: settings)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if let rendered {
                    self.displayImage = rendered
                }
            }
        }
    }

    private func loadLoupeImages(for url: URL) async {
        // 1. Vollauflösung schon im Cache? Sofort zeigen.
        if let fullCached = ThumbnailCache.shared.cached(url, size: 0) {
            baseImage = fullCached
            applyDevelopSettings(developSettings)
            isFullResolution = true
            loadingFullRes = false
            startPreload(around: url)
            return
        }

        // 2. Scharfe Bildschirm-Vorschau (2400 px) schon im Cache (z. B. durch Vorladen)? Sofort zeigen.
        if let sharp = ThumbnailCache.shared.cached(url, size: Self.previewSize) {
            baseImage = sharp
            applyDevelopSettings(developSettings)
            isFullResolution = false
            loadingFullRes = false
            startPreload(around: url)
            if zoomScale > 1.01 { loadFullResolutionOnDemand(for: url) }
            return
        }

        // 3. Kleinere Miniatur als sofortigen Übergang zeigen (kein schwarzes Flackern), dann mit höchster
        //    Priorität auf 2400 px hochziehen – überholt alle Filmstreifen- und Vorlade-Aufträge.
        if let small = ThumbnailCache.shared.cached(url, size: 1600)
            ?? ThumbnailCache.shared.cached(url, size: 800)
            ?? ThumbnailCache.shared.cached(url, size: 400) {
            baseImage = small
            applyDevelopSettings(developSettings)
            isFullResolution = false
        } else {
            baseImage = nil
            displayImage = nil
            isFullResolution = false
        }

        if let loadedPreview = await ThumbnailCache.shared.load(url, size: Self.previewSize, priority: .veryHigh) {
            guard !Task.isCancelled else { return }
            // Beim Hineinzoomen kann die Vollauflösung schneller da sein: nicht wieder überschreiben.
            if !isFullResolution {
                baseImage = loadedPreview
                applyDevelopSettings(developSettings)
            }
        }

        // 4. Nachbarn parallel vorladen; Vollauflösung erst beim Hineinzoomen.
        startPreload(around: url)
        if zoomScale > 1.01, !isFullResolution, !loadingFullRes { loadFullResolutionOnDemand(for: url) }
    }
}
