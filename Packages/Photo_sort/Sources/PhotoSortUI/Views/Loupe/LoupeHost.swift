import PhotoSortCore
import SwiftUI

/// Verdrahtet `PhotoSortLoupeView` mit dem `BrowserModel`. Zwei Quellen: das Raster (`visiblePhotos`) und – nach
/// Doppelklick im Fotobuch-Arbeitsbereich – die temporäre Bildfolge des Projekts (`browser.projectLoupe`).
/// Keine eigene Tastatur: alles läuft über den KeyRouter der Wurzel-View.
struct LoupeHost: View {
    let photo: PhotoInfo
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        let isProject = browser.projectLoupe != nil
        PhotoSortLoupeView(
            photo: photo,
            photos: browser.loupePhotos,
            ratingFor: { browser.rating(for: $0) },
            colorForLabel: { browser.colorForLabel($0) },
            developSettings: browser.developStore.settings(for: photo.url),
            zoomScale: Binding(get: { browser.loupeZoom }, set: { browser.loupeZoom = $0 }),
            showFilmstrip: Binding(get: { browser.showLoupeFilmstrip }, set: { browser.showLoupeFilmstrip = $0 }),
            showOriginal: Binding(get: { browser.loupeShowOriginal }, set: { browser.loupeShowOriginal = $0 }),
            zoomToggleToken: browser.loupeZoomToggleToken,
            zoomCommand: browser.loupeZoomCommand,
            handHeld: browser.spaceHand.isHeld,
            infoLevel: browser.loupeInfoLevel,
            shortcuts: browser.shortcutSettings,
            onSelectPhoto: { url in selection.select(only: url) },
            onExitLoupe: {
                if isProject {
                    browser.closeProjectLoupe()
                } else {
                    browser.loupeZoom = 1.0
                    browser.loupe = false
                }
            },
            onHandDrag: { browser.spaceHand.noteDrag() },
            onCycleInfo: { browser.loupeInfoLevel = (browser.loupeInfoLevel + 1) % 3 },
            onSetStars: { stars in browser.ratings.setStars(stars, for: [photo.url], allowAutoAdvance: false) },
            onSetColorLabel: { label in browser.ratings.setColorLabel(label, for: [photo.url], allowAutoAdvance: false) }
        )
        .onChange(of: photo.url, initial: true) { _, url in
            if isProject { browser.loadProjectLoupeInfo(for: url) }
        }
    }
}

/// Lupe über dem Fotobuch-Arbeitsbereich (Doppelklick auf eine Band-Zelle). Esc/Doppelklick schließt sie.
struct ProjectLoupeOverlay: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        Group {
            if let seq = browser.projectLoupe,
               let focus = selection.focus.flatMap({ seq.urls.contains($0) ? $0 : nil }) ?? seq.urls.first {
                LoupeHost(photo: browser.projectLoupeInfo(for: focus))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DK.Surface.canvas)
        .onDisappear { browser.closeProjectLoupe() }
    }
}
