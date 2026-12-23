import PhotoSortCore
import SwiftUI

/// Filmstreifen unten (Taste F) der Lupe. Liest die Fotos selbst aus dem Modell, damit Zoom und
/// Verschieben der Lupe die Elementliste nicht jedes Mal neu aufbauen.
struct LoupeFilmstripBar: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        let photos = browser.loupePhotos
        Filmstrip(
            items: photos.map { browser.compareItem(for: $0) },
            focusedID: selection.focus?.path,
            pinnedID: nil,
            onSelect: { id in
                guard let p = photos.first(where: { $0.url.path == id }) else { return }
                selection.select(only: p.url)
                browser.loadProjectLoupeInfo(for: p.url)
                // Ein Klick in den Filmstreifen darf den Pfeiltasten den Fokus nicht nehmen.
                browser.requestGridFocus()
            }
        )
    }
}
