import AppKit
import PhotoSortCore
import SwiftUI

// Abschnitte „Alben“ und „Favoriten“ der Sitzung.
extension PhotoSortSidebarView {

    // MARK: Alben

    func albumsSection(_ s: Session) -> some View {
        DKSidebarSection(L("Alben"), id: "albums", trailing: {
            HStack(spacing: DK.Space.xs) {
                Menu {
                    Button("Neues Album") { createAlbumAndRename() }
                    Divider()
                    Button("Intelligentes Album: Fünf Sterne") {
                        var r = SmartRule()
                        r.minStars = 5
                        addSmartAlbum(name: L("Fünf Sterne"), rule: r)
                    }
                    Button("Intelligentes Album: Picks (4+ Sterne)") {
                        var r = SmartRule()
                        r.minStars = 4
                        addSmartAlbum(name: "Picks 4+", rule: r)
                    }
                    Button("Intelligentes Album: Abgelehnt") {
                        var r = SmartRule()
                        r.rejected = .only
                        addSmartAlbum(name: L("Abgelehnt"), rule: r)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(DK.Font.micro.weight(.semibold))
                        .foregroundStyle(DK.Text.secondary)
                        .frame(width: DK.Size.icon, height: DK.Size.icon)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Tip.Sidebar.addAlbum)
                .accessibilityLabel("Album hinzufügen")

                DKSidebarIconButton("minus", help: Tip.Sidebar.removeAlbum,
                                    disabledReason: canDeleteSelectedAlbum ? nil : Tip.Sidebar.noAlbumSelected) {
                    deleteSelectedAlbum()
                }
            }
        }) {
            ForEach(s.manifest.smartAlbums) { album in
                DKSidebarRow(icon: "photo.badge.checkmark", title: album.name,
                             isSelected: activeSource == .smartAlbum(album.id),
                             renaming: renaming(.album(album.id)), onBeginRename: { beginRename(.album(album.id)) },
                             onOpenInNewTab: { browser.openInNewTabFromSidebar(.smartAlbum(album.id)) }) {
                    browser.selectSourceFromSidebar(.smartAlbum(album.id))
                }
                .contextMenu {
                    Button("In neuem Tab öffnen") { openTab(.smartAlbum(album.id)) }
                    Button("Umbenennen") { beginRename(.album(album.id)) }
                    Divider()
                    Button("Album löschen", role: .destructive) { deleteAlbum(id: album.id) }
                }
            }

            DKSidebarRow(icon: "photo.on.rectangle.angled", title: L("Alle Bilder"),
                         isSelected: activeSource == .allSessionImages,
                         onOpenInNewTab: { browser.openInNewTabFromSidebar(.allSessionImages) }) {
                browser.selectSourceFromSidebar(.allSessionImages)
            }
            .contextMenu {
                Button("In neuem Tab öffnen") { openTab(.allSessionImages) }
            }

            ForEach(s.manifest.albums) { album in
                DKSidebarRow(icon: "rectangle.stack", title: album.name,
                             count: album.files.isEmpty ? nil : album.files.count,
                             isSelected: activeSource == .album(album.id),
                             renaming: renaming(.album(album.id)), onBeginRename: { beginRename(.album(album.id)) },
                             onOpenInNewTab: { browser.openInNewTabFromSidebar(.album(album.id)) }) {
                    browser.selectSourceFromSidebar(.album(album.id))
                }
                .contextMenu {
                    Button("In neuem Tab öffnen") { openTab(.album(album.id)) }
                    Button("Umbenennen") { beginRename(.album(album.id)) }
                    if !selectedPhotoURLs.isEmpty {
                        Button("Auswahl zu „\(album.name)“ hinzufügen") { addSelection(toAlbum: album.id) }
                    }
                    Divider()
                    Button("Album löschen", role: .destructive) { deleteAlbum(id: album.id) }
                }
            }
        }
    }

    var canDeleteSelectedAlbum: Bool {
        switch activeSource {
        case .album, .smartAlbum: true
        default: false
        }
    }

    // MARK: Favoriten

    func favoritesSection(_ s: Session) -> some View {
        DKSidebarSection(L("Favoriten"), id: "favorites", trailing: {
            HStack(spacing: DK.Space.xs) {
                DKSidebarIconButton("plus", help: Tip.Sidebar.addFavorite) { chooseFavoriteFolder() }
                DKSidebarIconButton("minus", help: Tip.Sidebar.removeFavorite,
                                    disabledReason: selectedFavoriteURL(in: s) == nil ? Tip.Sidebar.noFavoriteSelected : nil) {
                    removeSelectedFavorite()
                }
            }
        }) {
            if s.favoriteURLs.isEmpty {
                Text("Mit + Favoritenordner hinzufügen")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Text.tertiary)
                    .padding(.horizontal, DK.Space.m)
                    .padding(.vertical, DK.Space.xs)
            } else {
                ForEach(s.favoriteURLs, id: \.self) { fav in
                    let std = fav.standardizedFileURL
                    DKSidebarRow(icon: activeSource?.contains(folder: std) == true ? "heart.circle" : "heart",
                                 title: std.lastPathComponent,
                                 isSelected: activeSource?.contains(folder: std) == true,
                                 isDropTarget: hoveredDropFolder == std,
                                 renaming: renaming(.folder(std)), onBeginRename: { beginRename(.folder(std)) },
                                 onOpenInNewTab: { doubleClickFolder(std) }) {
                        clickFolder(std)
                    }
                    .onDrag { NSItemProvider(object: std as NSURL) }
                    .onDrop(of: [.fileURL], isTargeted: dropTargetBinding(for: std)) { providers in
                        handleDrop(providers: providers, onto: std)
                    }
                    .contextMenu { folderContextMenu(for: std, isFavorite: true) }
                }
            }
        }
    }

    // MARK: - Alben & Favoriten

    func addSmartAlbum(name: String, rule: SmartRule) {
        guard var s = session else { return }
        let a = SmartAlbum(name: name, rule: rule)
        try? s.setSmartAlbum(a)
        onSessionChanged(s)
        browser.selectSource(.smartAlbum(a.id))
    }

    func deleteSelectedAlbum() {
        switch activeSource {
        case .album(let id), .smartAlbum(let id):
            deleteAlbum(id: id)
        default:
            break
        }
    }

    func deleteAlbum(id: UUID) {
        guard var s = session else { return }
        try? s.deleteAlbum(id)
        onSessionChanged(s)
        if activeSource == .album(id) || activeSource == .smartAlbum(id) {
            browser.selectSource(.folder(s.url(.capture).standardizedFileURL))
        }
    }

    func addSelection(toAlbum id: UUID) {
        guard var s = session, !selectedPhotoURLs.isEmpty else { return }
        try? s.add(selectedPhotoURLs, toAlbum: id)
        onSessionChanged(s)
    }

    func chooseFavoriteFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = L("Ordner als Sitzungsfavorit hinzufügen")
        if let root = session?.root { p.directoryURL = root }
        if p.runModal() == .OK, let u = p.url {
            addFavorite(u)
        }
    }

    func addFavorite(_ url: URL) {
        guard var s = session else { return }
        try? s.addFavorite(url)
        onSessionChanged(s)
    }

    func removeFavorite(_ url: URL) {
        guard var s = session else { return }
        try? s.removeFavorite(url)
        onSessionChanged(s)
    }

    func selectedFavoriteURL(in s: Session) -> URL? {
        guard let f = activeSource?.folderURL?.standardizedFileURL else { return nil }
        return s.favoriteURLs.first { $0.standardizedFileURL == f }
    }

    func removeSelectedFavorite() {
        guard let s = session, let fav = selectedFavoriteURL(in: s) else { return }
        removeFavorite(fav)
    }

    func selectedSessionSubfolder(in s: Session) -> URL? {
        guard let f = activeSource?.folderURL?.standardizedFileURL else { return nil }
        let roots = [s.url(.capture), s.url(.output), s.url(.selects), s.url(.trash)].map(\.standardizedFileURL)
        return roots.contains(where: { f == $0 || f.path.hasPrefix($0.path + "/") }) ? f : nil
    }

    func canDeleteSessionSubfolder(in s: Session) -> Bool {
        guard let f = activeSource?.folderURL?.standardizedFileURL else { return false }
        return !PhotoFileOperations.isProtectedFolder(f, session: s)
    }

    func chooseSystemFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = L("Systemordner zum Sichten öffnen")
        if p.runModal() == .OK, let u = p.url {
            browser.selectSource(.folder(u.standardizedFileURL))
        }
    }

}
