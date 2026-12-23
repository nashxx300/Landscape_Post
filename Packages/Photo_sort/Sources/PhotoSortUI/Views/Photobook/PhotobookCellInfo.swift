import PhotoSortCore
import SwiftUI

/// Inhalt des Info-Popovers einer Band-Zelle (ⓘ beim Hover): das Raster-Popover `PhotoInfoPopoverView`.
/// Die Aufnahmedaten stammen aus dem Raster, falls bekannt, sonst werden sie im Hintergrund gelesen.
struct PhotobookCellInfo: View {
    let url: URL
    @Environment(BrowserModel.self) private var browser
    @State private var info: PhotoInfo?

    var body: some View {
        let photo = info ?? browser.projectLoupeInfo(for: url)
        PhotoInfoPopoverView(photo: photo, rating: browser.rating(for: photo))
            .task(id: url) {
                guard info == nil, browser.visibleByPath[url.path] == nil else { return }
                info = await Task.detached(priority: .userInitiated) { PhotoInfo.read(url) }.value
            }
    }
}
