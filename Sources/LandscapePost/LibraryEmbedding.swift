import AppKit
import LandscapeCore
import LandscapeEditor
import PhotoSortUI
import SwiftUI

/// Rückweg von der eingebetteten Sichten-Ansicht zu Fenster und Zustand; schwach, damit nichts festhält.
@MainActor
final class LibraryHost {
    weak var library: LibraryModel?
    weak var app: AppModel?
}

/// Die Anschlüsse, mit denen Landscape Post die Ansicht aus Photo_sort erweitert.
@MainActor
enum LibraryEmbedding {
    static func make(_ host: LibraryHost) -> BrowserEmbedding {
        var e = BrowserEmbedding()
        e.openPhotos = { urls in
            guard let app = host.app, let lib = host.library else { return }
            let url = lib.focused.flatMap { urls.contains($0) ? $0 : nil } ?? urls.first
            guard let photo = lib.photos.first(where: { $0.url == url }) else { return }
            lib.autoFocused = nil
            lib.focused = photo.url
            app.open(photo)
        }
        e.photoMenu = { photo, targets in
            AnyView(Group { if let app = host.app { SichtenPhotoMenu(app: app, photo: photo, targets: targets) } })
        }
        e.cellBadge = { url in host.app.map { AnyView(SichtenCellBadge(app: $0, url: url)) } }
        e.seriesAccessory = { series in
            AnyView(Group {
                if let app = host.app, series.kind != .single { SeriesVariantButton(app: app, series: series) }
            })
        }
        e.inspectorExtra = { url in AnyView(Group { if let app = host.app { SichtenInspector(app: app, url: url) } }) }
        e.sidebarExtra = { AnyView(Group { if let app = host.app { SichtenSidebar(app: app) } }) }
        e.folderMenu = { url in AnyView(Group { if let app = host.app { SichtenFolderMenu(app: app, folder: url) } }) }
        e.smartAlbumMenu = { album in
            AnyView(Button("Bearbeiten …") { host.app?.sheet = .newSmartAlbum(album) })
        }
        e.contentOverride = {
            guard let app = host.app, let lib = host.library else { return nil }
            if lib.showsProjects, let session = app.session { return AnyView(ProjectsBrowser(app: app, session: session)) }
            if lib.browser.activeSource == nil { return AnyView(SichtenStartView(app: app)) }
            return nil
        }
        e.loupeOverride = { photo in
            guard photo.isVideo else { return nil }
            return AnyView(VideoPlayerView(url: photo.url).id(photo.url))
        }
        e.keepsLoupeZoom = true
        e.doubleClickZooms = true
        e.loupeFullImage = { url in
            await Task.detached(priority: .userInitiated) { Thumbnail.developedFullResolution(url) }.value
        }
        e.keyHint = { action in SichtenKey.hintCommand(action).map { $0.shortcut?.display ?? "" } }
        e.selectsFolderName = tr("Beste")
        e.routeKey = { press, view in route(press, view: view, host: host) }
        e.cardRatings = { host.library?.cardRatings(for: $0) }
        e.recursiveFolder = { host.library?.isRecursive($0) == true }
        e.hidesPhoto = { host.library?.hides($0) == true }
        e.isDimmed = { host.library?.belowImport($0) == true }
        e.recentSessions = { Workspace.shared.recentSessions }
        // Eine Session gehört in ihr eigenes Fenster (bzw. in dieses, wenn es leer ist).
        e.interceptSession = { session in
            guard let app = host.app else { return false }
            app.showSession(at: session.root)
            return true
        }
        e.importFromCard = { photos, folder in host.app?.importFromCard(photos, onto: folder) ?? false }
        e.onFilesMoved = { host.app?.filesMoved($0) }
        e.onSourceChanged = { _ in host.app?.noteState() }
        e.onLoadSource = { host.library?.willLoad($0) }
        e.onApplied = { host.library?.didApply($0) }
        e.onLoaded = { host.library?.didLoad($0) }
        return e
    }

    private static func route(_ press: KeyPress, view: KeyView, host: LibraryHost) -> KeyRouting {
        guard let app = host.app, let lib = host.library else { return .standard }
        // Die Variantenübersicht hat keine Fotos, auf die eine Taste wirken dürfte.
        if lib.showsProjects { return .unhandled }
        let plain = press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
        let special = plain ? specialKey(press.key) : nil
        let fallback: ShortcutAction? = press.modifiers.contains(.command) ? nil
            : KeyRouter(settings: ShortcutSettings()).route(
                key: press.characters, modifiers: press.modifiers.contains(.shift) ? .shift : [],
                context: KeyContext(view: view))
        let stars = Set(lib.targets.map { lib.rating($0).stars })
        let context = SichtenKey.Context(
            view: view, zoomed: lib.browser.loupeZoom > 1.01, hasCard: lib.card != nil, hasSession: app.session != nil,
            showingTrash: app.isShowingTrash, isCollection: isCollection(lib), autoAdvance: lib.autoAdvance,
            commonStars: stars.count == 1 ? stars.first : nil)
        let commands = CommandID.matching(press, in: .library)
        switch SichtenKey.route(commands: commands, special: special, fallback: fallback, context: context) {
        case .run(let action): return .action(action)
        case .standard: return .standard
        case .ignore: return commands.isEmpty ? .unhandled : .handled
        case .label(let l):
            if press.phase == .down { lib.setLabel(l) }
            return .handled
        case .thumbs(let f):
            lib.scaleThumbs(f)
            return .handled
        case .deleteFromSource:
            if press.phase == .down { app.confirmDeleteFromCard() }
            return .handled
        case .moveToTrash:
            if press.phase == .down { app.moveToTrash() }
            return .handled
        }
    }

    private static func specialKey(_ key: KeyEquivalent) -> SichtenKey.Special? {
        switch key {
        case .space: .space
        case .return: .enter
        case .escape: .escape
        case .delete, .deleteForward: .delete
        default: nil
        }
    }

    private static func isCollection(_ lib: LibraryModel) -> Bool {
        if case .collection = lib.browser.activeSource { return true }
        return false
    }
}
