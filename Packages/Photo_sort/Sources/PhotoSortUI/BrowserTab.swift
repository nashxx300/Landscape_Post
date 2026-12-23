import AppKit
import PhotoSortCore
import SwiftUI
import UniformTypeIdentifiers

/// Eindeutige, sprechende Ordnernamen (z. B. „Reise-058_2026-05-15_Madeira › Capture“ statt nur „Capture“).
public enum FolderDisplayNames {
    private static let genericNames: Set<String> = [
        "capture", "selects", "output", "trash", "variants", "videos", "dcim", "raw", "jpg", "jpeg", "export",
    ]

    /// Liefert `Elternordner › Ordnername`, wenn der Ordnername generisch ist (z. B. Capture, Selects, Output)
    /// oder unter `peers` mehrfach vorkommt.
    public static func label(for folder: URL, peers: [URL] = []) -> String {
        let std = folder.standardizedFileURL
        let name = std.lastPathComponent
        let parentName = std.deletingLastPathComponent().lastPathComponent

        let hasUsefulParent = !parentName.isEmpty && parentName != "/" && parentName != "Volumes"
        let isGeneric = genericNames.contains(name.lowercased())
        let isDuplicate = peers.contains {
            let p = $0.standardizedFileURL
            return p != std && p.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame
        }

        if hasUsefulParent && (isGeneric || isDuplicate) {
            return "\(parentName) › \(name)"
        }
        return name
    }
}

/// Aktive Quelle, die in der linken Navigationsleiste (Bibliothek) oder einem Tab angezeigt wird.
public enum LibrarySource: Hashable, Sendable {
    case folder(URL)
    case folders([URL])
    case allSessionImages
    case album(UUID)
    case smartAlbum(UUID)
    case collection(UUID)

    /// Einzelner Ordner (wenn genau ein Ordner aktiv ist).
    public var folderURL: URL? {
        switch self {
        case .folder(let u): return u.standardizedFileURL
        case .folders(let list) where list.count == 1: return list[0].standardizedFileURL
        default: return nil
        }
    }

    /// Alle ausgewählten Ordner (bei `.folder` genau einer, bei `.folders` mehrere).
    public var folderURLs: [URL] {
        switch self {
        case .folder(let u): return [u.standardizedFileURL]
        case .folders(let list): return list.map(\.standardizedFileURL)
        default: return []
        }
    }

    public var isMultiFolder: Bool {
        if case .folders(let list) = self { return list.count > 1 }
        return false
    }

    /// Prüft, ob ein bestimmter Ordner aktuell ausgewählt ist.
    public func contains(folder url: URL) -> Bool {
        let std = url.standardizedFileURL
        switch self {
        case .folder(let u): return u.standardizedFileURL == std
        case .folders(let list): return list.contains { $0.standardizedFileURL == std }
        default: return false
        }
    }

    /// Baut eine normalisierte Quelle aus einer Ordnerliste (1 Ordner → `.folder`, mehrere → `.folders`).
    public static func fromFolders(_ urls: [URL]) -> LibrarySource? {
        var seen = Set<String>()
        let unique = urls.map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
        guard !unique.isEmpty else { return nil }
        return unique.count == 1 ? .folder(unique[0]) : .folders(unique)
    }

    /// Ersetzt einen umbenannten/verschobenen Ordnerpfad in der Quelle.
    public func remappingFolder(from oldURL: URL, to newURL: URL) -> LibrarySource {
        let oldPath = oldURL.standardizedFileURL.path
        let newPath = newURL.standardizedFileURL.path
        func map(_ u: URL) -> URL {
            let p = u.standardizedFileURL.path
            if p == oldPath { return newURL.standardizedFileURL }
            if p.hasPrefix(oldPath + "/") {
                let suffix = String(p.dropFirst(oldPath.count + 1))
                return URL(fileURLWithPath: newPath).appendingPathComponent(suffix).standardizedFileURL
            }
            return u.standardizedFileURL
        }
        switch self {
        case .folder(let u): return .folder(map(u))
        case .folders(let list): return .folders(list.map(map))
        default: return self
        }
    }
}

/// Sortierung im Browser-Raster (besonders hilfreich bei Multi-Ordner-Auswahl).
public enum PhotoSortOrder: String, CaseIterable, Identifiable, Sendable {
    case date
    case name
    case folder

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .date: L("Aufnahmezeit")
        case .name: L("Dateiname")
        case .folder: L("Nach Ordner")
        }
    }
}

/// Zustand eines einzelnen Arbeits-Tabs in `PhotoSortBrowserView`.
public struct BrowserTab: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var source: LibrarySource?
    public var starsFilter: Set<Int>
    public var fileTypes: SessionImport.FileTypes
    public var labelFilter: String?
    public var sortOrder: PhotoSortOrder
    public var loupe: Bool
    public var searchText = ""

    public init(
        id: UUID = UUID(),
        source: LibrarySource? = nil,
        starsFilter: Set<Int> = IngestSettings.allStars,
        fileTypes: SessionImport.FileTypes = .all,
        labelFilter: String? = nil,
        sortOrder: PhotoSortOrder = .date,
        loupe: Bool = false
    ) {
        self.id = id
        self.source = source
        self.starsFilter = starsFilter
        self.fileTypes = fileTypes
        self.labelFilter = labelFilter
        self.sortOrder = sortOrder
        self.loupe = loupe
    }

    /// Zielordner für Drag & Drop auf diesen Tab (nur wenn der Tab genau einen Ordner zeigt).
    public var dropTargetFolder: URL? { source?.folderURL }

    /// Ziel-Sammlung für Drag & Drop auf diesen Tab (wenn der Tab eine virtuelle Sammlung zeigt).
    public var dropTargetCollectionID: UUID? {
        if case .collection(let id) = source { return id }
        return nil
    }

    public func title(in session: Session?, collections: [VirtualCollection] = [], allTabs: [BrowserTab] = []) -> String {
        let peerFolders = allTabs.compactMap { $0.source?.folderURL }
        switch source {
        case .folder(let u):
            return FolderDisplayNames.label(for: u, peers: peerFolders)
        case .folders(let list):
            if list.count == 1 { return FolderDisplayNames.label(for: list[0], peers: peerFolders) }
            let first = FolderDisplayNames.label(for: list[0], peers: list)
            return L("\(list.count) Ordner (\(first) …)")
        case .allSessionImages:
            if let s = session { return L("Alle Bilder (\(s.name))") }
            return L("Alle Bilder")
        case .album(let id):
            return session?.manifest.albums.first { $0.id == id }?.name ?? L("Album")
        case .smartAlbum(let id):
            return session?.manifest.smartAlbums.first { $0.id == id }?.name ?? L("Intelligentes Album")
        case .collection(let id):
            return collections.first { $0.id == id }?.name ?? L("Sammlung")
        case nil:
            return L("Neuer Tab")
        }
    }

    public func symbol(in session: Session?) -> String {
        switch source {
        case .folder(let u):
            if let s = session {
                if u.standardizedFileURL == s.url(.capture).standardizedFileURL { return "camera" }
                if u.standardizedFileURL == s.url(.selects).standardizedFileURL { return "tray.and.arrow.down" }
                if u.standardizedFileURL == s.url(.output).standardizedFileURL { return "gearshape" }
                if u.standardizedFileURL == s.url(.trash).standardizedFileURL { return "trash" }
                if s.favoriteURLs.contains(where: { $0.standardizedFileURL == u.standardizedFileURL }) { return "heart" }
            }
            return "folder"
        case .folders:
            return "folder.badge.plus"
        case .allSessionImages:
            return "photo.on.rectangle.angled"
        case .album:
            return "rectangle.stack"
        case .smartAlbum:
            return "photo.badge.checkmark"
        case .collection:
            return "bookmark.square"
        case nil:
            return "square.dashed"
        }
    }

    /// Vollständige Hover-Beschreibung für die Tab-Leiste (kompletter Ordnerpfad bzw. alle Ordner im Tab).
    public func hoverDescription(in session: Session?, collections: [VirtualCollection] = []) -> String {
        switch source {
        case .folder(let u):
            return u.standardizedFileURL.path
        case .folders(let list):
            if list.count == 1 {
                return list[0].standardizedFileURL.path
            }
            let lines = list.map { "• " + $0.standardizedFileURL.path }.joined(separator: "\n")
            return L("\(list.count) Ordner in diesem Tab:\n\(lines)")
        case .allSessionImages:
            if let s = session {
                return L("Alle Bilder der Sitzung „\(s.name)“\n\(s.root.standardizedFileURL.path)")
            }
            return L("Alle Bilder der Sitzung")
        case .album(let id):
            if let a = session?.manifest.albums.first(where: { $0.id == id }) {
                return L("Sitzungsalbum „\(a.name)“ (\(a.files.count) Bilder)")
            }
            return L("Sitzungsalbum")
        case .smartAlbum(let id):
            if let a = session?.manifest.smartAlbums.first(where: { $0.id == id }) {
                return L("Intelligentes Album „\(a.name)“")
            }
            return L("Intelligentes Album")
        case .collection(let id):
            if let c = collections.first(where: { $0.id == id }) {
                let folders = c.sourceFolders
                if folders.isEmpty {
                    return L("Sammlung „\(c.name)“ (\(c.items.count) Bilder)")
                }
                let lines = folders.map { "• " + $0.path }.joined(separator: "\n")
                return L("Sammlung „\(c.name)“ (\(c.items.count) Bilder aus \(folders.count) Ordnern):\n\(lines)")
            }
            return L("Virtuelle Sammlung")
        case nil:
            return L("Neuer Tab")
        }
    }
}

/// Kompakte Tab-Leiste oberhalb der Browser-Toolbar, inkl. Drag & Drop auf Ordner-Tabs
/// und klickbarer Tab-Übersicht (Anzahl Fotos, Gesamtgröße in GB/MB, enthaltene Ordner).
struct BrowserTabBarView: View {
    private static let tabDragPrefix = "photosort-tab:"

    let tabs: [BrowserTab]
    let activeTabID: UUID
    let session: Session?
    let collections: [VirtualCollection]
    let activePhotoCount: Int
    let activeVisibleCount: Int
    let activeTotalBytes: Int64?

    let onSelect: (UUID) -> Void
    let onClose: (UUID) -> Void
    let onAddTab: () -> Void
    let onOpenInNewTab: (LibrarySource) -> Void
    let onMergeTabs: (_ sourceTabID: UUID, _ targetTabID: UUID) -> Void
    let onSplitTab: (_ tabID: UUID) -> Void
    let onMergeAllFolderTabs: () -> Void
    let onCloseOtherTabs: (_ keepTabID: UUID) -> Void
    let onDropURLs: (_ urls: [URL], _ targetFolder: URL, _ copy: Bool) -> Void
    let onDropURLsToCollection: (_ urls: [URL], _ collectionID: UUID) -> Void

    @State private var hoveredDropTab: UUID?
    @State private var infoPopoverTab: UUID?

    private var openFolderTabsCount: Int {
        tabs.filter { !($0.source?.folderURLs.isEmpty ?? true) }.count
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tabs) { tab in
                        let isActive = tab.id == activeTabID
                        let isDropTarget = hoveredDropTab == tab.id
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol(in: session))
                                .font(DK.Font.micro)
                                .foregroundStyle(isActive ? DK.Text.primary : DK.Text.secondary)
                            Text(tab.title(in: session, collections: collections, allTabs: tabs))
                                .font(DK.Font.micro.weight(isActive ? .semibold : .regular))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 230, alignment: .leading)
                            if isActive {
                                Button {
                                    infoPopoverTab = (infoPopoverTab == tab.id) ? nil : tab.id
                                } label: {
                                    Image(systemName: "info.circle")
                                        .font(DK.Font.micro)
                                        .foregroundStyle(DK.Text.secondary)
                                        .frame(width: 14, height: 14)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Tab-Übersicht: Anzahl Fotos, Größe (GB) & Ordner")
                                .popover(
                                    isPresented: Binding(
                                        get: { infoPopoverTab == tab.id },
                                        set: { if !$0 && infoPopoverTab == tab.id { infoPopoverTab = nil } }
                                    ),
                                    arrowEdge: .bottom
                                ) {
                                    TabSummaryPopoverView(
                                        tab: tab,
                                        session: session,
                                        collections: collections,
                                        allTabs: tabs,
                                        photoCount: activePhotoCount,
                                        visibleCount: activeVisibleCount,
                                        totalBytes: activeTotalBytes,
                                        onOpenFoldersInNewTab: { folders in
                                            infoPopoverTab = nil
                                            if let src = LibrarySource.fromFolders(folders) {
                                                onOpenInNewTab(src)
                                            }
                                        },
                                        onSplitTab: {
                                            infoPopoverTab = nil
                                            onSplitTab(tab.id)
                                        }
                                    )
                                }
                            }
                            if tabs.count > 1 {
                                Button {
                                    onClose(tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(DK.Font.micro.weight(.bold))
                                        .foregroundStyle(DK.Text.secondary)
                                        .frame(width: 14, height: 14)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Tab schließen (⌘W)")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: DK.Radius.control)
                                .fill(
                                    isDropTarget
                                        ? DK.State.dropTarget
                                        : (isActive ? DK.Surface.hover : DK.Surface.raised)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DK.Radius.control)
                                .stroke(isDropTarget ? DK.State.accent : Color.clear, lineWidth: 1.5)
                        )
                        .contentShape(Rectangle())
                        .help(tab.hoverDescription(in: session, collections: collections))
                        .onTapGesture {
                            if isActive {
                                infoPopoverTab = (infoPopoverTab == tab.id) ? nil : tab.id
                            } else {
                                infoPopoverTab = nil
                                onSelect(tab.id)
                            }
                        }
                        .onDrag {
                            NSItemProvider(object: (Self.tabDragPrefix + tab.id.uuidString) as NSString)
                        }
                        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(
                            get: { hoveredDropTab == tab.id },
                            set: { hoveredDropTab = $0 ? tab.id : (hoveredDropTab == tab.id ? nil : hoveredDropTab) }
                        )) { providers in
                            // 1. Tab auf Tab ziehen → Zusammenführen (Merge)
                            if let textProvider = providers.first(where: {
                                $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                                && !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                            }) {
                                textProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                                    let str: String?
                                    if let s = item as? String {
                                        str = s
                                    } else if let d = item as? Data {
                                        str = String(data: d, encoding: .utf8)
                                    } else {
                                        str = nil
                                    }
                                    guard let str, str.hasPrefix(Self.tabDragPrefix),
                                          let srcID = UUID(uuidString: String(str.dropFirst(Self.tabDragPrefix.count))),
                                          srcID != tab.id else { return }
                                    Task { @MainActor in
                                        onMergeTabs(srcID, tab.id)
                                    }
                                }
                                return true
                            }

                            // 2. Fotos auf Sammlungs-Tab ziehen
                            if let colID = tab.dropTargetCollectionID {
                                extractFileURLs(from: providers) { urls in
                                    guard !urls.isEmpty else { return }
                                    onDropURLsToCollection(urls, colID)
                                }
                                return true
                            }

                            // 3. Fotos auf Ordner-Tab ziehen
                            guard let target = tab.dropTargetFolder else { return false }
                            let copy = NSEvent.modifierFlags.contains(.option)
                            extractFileURLs(from: providers) { urls in
                                guard !urls.isEmpty else { return }
                                onDropURLs(urls, target, copy)
                            }
                            return true
                        }
                        .contextMenu {
                            if let src = tab.source, src.isMultiFolder {
                                Button("In \(src.folderURLs.count) einzelne Tabs aufteilen") {
                                    onSplitTab(tab.id)
                                }
                            } else if case .collection(let id) = tab.source,
                                      let col = collections.first(where: { $0.id == id }),
                                      col.sourceFolders.count > 1 {
                                Button("Alle \(col.sourceFolders.count) Quellordner als eigene Tabs öffnen") {
                                    onSplitTab(tab.id)
                                }
                            }
                            if openFolderTabsCount >= 2 {
                                Button("Alle \(openFolderTabsCount) Ordner-Tabs in einem Tab zusammenführen") {
                                    onMergeAllFolderTabs()
                                }
                            }
                            if tabs.count > 1 {
                                Divider()
                                Button("Tab schließen (⌘W)") {
                                    onClose(tab.id)
                                }
                                Button("Andere Tabs schließen") {
                                    onCloseOtherTabs(tab.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }

            Divider().frame(height: 18)

            Button(action: onAddTab) {
                Image(systemName: "plus")
                    .font(DK.Font.micro.weight(.medium))
                    .foregroundStyle(DK.Text.secondary)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Neuer Tab (⌘T)")
        }
        .background(.bar)
    }
}

/// Übersichtspopover beim Klick auf den aktiven Tab (Fotos, Speichergröße in GB/MB, enthaltene Ordner).
private struct TabSummaryPopoverView: View {
    let tab: BrowserTab
    let session: Session?
    let collections: [VirtualCollection]
    let allTabs: [BrowserTab]
    let photoCount: Int
    let visibleCount: Int
    let totalBytes: Int64?
    let onOpenFoldersInNewTab: ([URL]) -> Void
    let onSplitTab: () -> Void

    private var formattedSize: String {
        guard let bytes = totalBytes else { return L("Wird berechnet …") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var containedFolders: [URL] {
        switch tab.source {
        case .folder, .folders:
            return tab.source?.folderURLs ?? []
        case .collection(let id):
            return collections.first { $0.id == id }?.sourceFolders ?? []
        default:
            return []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol(in: session))
                    .foregroundStyle(DK.Text.secondary)
                Text(tab.title(in: session, collections: collections, allTabs: allTabs))
                    .font(DK.Font.title)
                    .lineLimit(2)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Aufnahmen")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                    Text(visibleCount == photoCount ? "\(photoCount)" : "\(visibleCount) sichtbar von \(photoCount)")
                        .font(DK.Font.micro.weight(.semibold))
                }
                GridRow {
                    Text("Gesamtgröße")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                    Text(formattedSize)
                        .font(DK.Font.micro.weight(.semibold))
                }
            }

            let folders = containedFolders
            if !folders.isEmpty {
                Divider()
                HStack {
                    Text(folders.count == 1 ? "Ordner" : "Enthaltene Ordner (\(folders.count))")
                        .font(DK.Font.micro.bold())
                        .foregroundStyle(DK.Text.secondary)
                    Spacer()
                    if tab.source?.isMultiFolder == true {
                        Button("In \(folders.count) Tabs aufteilen") {
                            onSplitTab()
                        }
                        .font(DK.Font.micro)
                        .buttonStyle(.link)
                    } else if case .collection = tab.source {
                        let existingFolders = folders.filter { FileManager.default.fileExists(atPath: $0.path) }
                        if !existingFolders.isEmpty {
                            Button("Alle in neuem Tab öffnen") {
                                onOpenFoldersInNewTab(existingFolders)
                            }
                            .font(DK.Font.micro)
                            .buttonStyle(.link)
                        }
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(folders, id: \.self) { folder in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "folder")
                                    .font(DK.Font.micro)
                                    .foregroundStyle(DK.Text.secondary)
                                    .padding(.top, 2)
                                Text(folder.standardizedFileURL.path)
                                    .font(DK.Font.micro)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                                } label: {
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(DK.Font.micro)
                                        .foregroundStyle(DK.Text.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Im Finder zeigen")
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
        }
        .padding(12)
        .frame(width: 360)
    }
}

/// Liest Dateipfade aus macOS Drag-&-Drop-Providern (`.fileURL`).
func extractFileURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
    let group = DispatchGroup()
    let lock = NSLock()
    var urls: [URL] = []

    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            defer { group.leave() }
            if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
                lock.lock(); urls.append(u); lock.unlock()
            } else if let u = item as? URL {
                lock.lock(); urls.append(u); lock.unlock()
            } else if let s = item as? String, let u = URL(string: s) {
                lock.lock(); urls.append(u); lock.unlock()
            }
        }
    }

    group.notify(queue: .main) {
        let result = urls
        Task { @MainActor in
            completion(result)
        }
    }
}
