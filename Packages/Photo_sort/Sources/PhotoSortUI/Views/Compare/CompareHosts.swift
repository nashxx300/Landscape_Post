import PhotoSortCore
import SwiftUI

/// Verdrahtet `CompareView` mit dem `BrowserModel`. Keine eigene Tastatur: alles läuft über den KeyRouter
/// (`PhotoSortBrowserView.perform(_:)`).
struct CompareHostView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        @Bindable var model = browser
        if let pinnedURL = selection.pinned, let pinned = browser.photo(at: pinnedURL),
           let candURL = browser.compareCandidate, let candidate = browser.photo(at: candURL) {
            let inPhotobook = browser.ratings.activePhotobookGroup != nil
            CompareView(
                pinned: browser.compareItem(for: pinned, withTier: true),
                candidate: browser.compareItem(for: candidate, withTier: true),
                activeSide: $model.compareActiveSide,
                zoom: browser.compareZoom,
                filmstrip: browser.showLoupeFilmstrip ? browser.visiblePhotos.map { browser.compareItem(for: $0) } : [],
                showsFilmstrip: browser.showLoupeFilmstrip,
                onSwapTiers: inPhotobook ? { browser.swapCompareTiers() } : nil,
                onPromoteCandidate: { browser.promoteCandidate() },
                onRate: { side, stars in
                    let url = side == .pinned ? pinnedURL : candURL
                    browser.ratings.setStars(stars, for: [url], allowAutoAdvance: false)
                },
                onStep: { browser.stepCandidate($0) },
                onSelectCandidate: { id in
                    if let p = browser.visiblePhotos.first(where: { $0.url.path == id }) { browser.selectCandidate(p.url) }
                },
                shortcuts: browser.shortcutSettings
            )
        } else {
            DKEmptyState(symbol: "rectangle.split.2x1", title: L("Kein Vergleich möglich"),
                         message: L("Für den Vergleich braucht es mindestens zwei sichtbare Fotos."),
                         action: (title: L("Zurück zum Raster"), run: { browser.showGrid() }))
        }
    }
}

/// Verdrahtet `SurveyView` (Taste N) mit dem `BrowserModel`.
struct SurveyHostView: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let items = browser.surveyURLs.compactMap { url in
            browser.photo(at: url).map { browser.compareItem(for: $0, withTier: true) }
        }
        SurveyView(
            items: items,
            focusedID: Binding(
                get: { browser.surveyFocus?.path },
                set: { id in
                    if let id, let url = browser.surveyURLs.first(where: { $0.path == id }) { browser.surveyFocus = url }
                }
            ),
            onRemove: { id in
                if let url = browser.surveyURLs.first(where: { $0.path == id }) { browser.removeFromSurvey(url) }
            },
            onRate: { id, stars in
                if let url = browser.surveyURLs.first(where: { $0.path == id }) {
                    browser.ratings.setStars(stars, for: [url], allowAutoAdvance: false)
                }
            },
            shortcuts: browser.shortcutSettings
        )
    }
}
