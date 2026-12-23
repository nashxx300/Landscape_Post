import AppKit
import PhotoSortCore
import SwiftUI
import UniformTypeIdentifiers

// Abschnitte „Sitzungsordner“ und „Ordner“ (Systemordner) mit rekursivem Ordnerbaum, Drag & Drop, Kontextmenü.
extension PhotoSortSidebarView {

    // MARK: Sitzungsordner

    func sessionFoldersSection(_ s: Session) -> some View {
        DKSidebarSection(L("Sitzungsordner"), id: "sessionFolders", trailing: {
            HStack(spacing: DK.Space.xs) {
                DKSidebarIconButton("plus", help: Tip.Sidebar.newSubfolder) {
                    createFolderAndRename(in: selectedSessionSubfolder(in: s) ?? s.url(.capture))
                }
                DKSidebarIconButton("minus", help: Tip.Sidebar.trashSubfolder,
                                    disabledReason: canDeleteSessionSubfolder(in: s) ? nil : Tip.Sidebar.noSubfolderSelected) {
                    if let f = activeSource?.folderURL, !PhotoFileOperations.isProtectedFolder(f, session: s) {
                        askTrashFolder(f)
                    }
                }
            }
        }) {
            let items: [(title: String, symbol: String, url: URL)] = [
                (L("Aufnahmeordner"), "camera", s.url(.capture)),
                (L("Auswahlordner"), "tray.and.arrow.down", s.url(.selects)),
                (L("Ausgabeordner"), "gearshape", s.url(.output)),
                (L("Papierkorb"), "trash", s.url(.trash)),
            ]
            ForEach(items, id: \.title) { item in
                folderTreeNode(
                    url: item.url.standardizedFileURL,
                    displayName: item.title,
                    iconName: item.symbol,
                    depth: 0,
                    expandedSet: $expandedSessionFolders
                )
            }
        }
    }

    // MARK: Systemordner

    var systemFoldersSection: some View {
        DKSidebarSection(L("Ordner"), id: "systemFolders", trailing: {
            DKSidebarIconButton("plus", help: Tip.Sidebar.openSystemFolder) { chooseSystemFolder() }
        }) {
            ForEach(systemRoots(), id: \.url) { root in
                folderTreeNode(
                    url: root.url,
                    displayName: root.name,
                    iconName: root.symbol,
                    depth: 0,
                    expandedSet: $expandedSystemFolders
                )
            }
        }
    }

    func systemRoots() -> [(name: String, url: URL, symbol: String)] {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: "/")
        let bootName = fm.displayName(atPath: "/")
        var roots: [(String, URL, String)] = [(bootName, rootURL, "internaldrive")]

        if let vols = try? fm.contentsOfDirectory(
            at: URL(fileURLWithPath: "/Volumes"),
            includingPropertiesForKeys: [.volumeIsRemovableKey],
            options: [.skipsHiddenFiles]
        ) {
            for v in vols.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let resolved = v.resolvingSymlinksInPath()
                if resolved.path == "/" { continue }
                let vals = try? v.resourceValues(forKeys: [.volumeIsRemovableKey])
                let sym = vals?.volumeIsRemovable == true ? "sdcard" : "externaldrive"
                roots.append((v.lastPathComponent, v.standardizedFileURL, sym))
            }
        }
        return roots
    }


    // MARK: Rekursiver Ordnerbaum

    func folderTreeNode(
        url: URL,
        displayName: String? = nil,
        iconName: String = "folder.fill",
        depth: Int,
        expandedSet: Binding<Set<URL>>
    ) -> AnyView {
        let std = url.standardizedFileURL
        let isExpanded = expandedSet.wrappedValue.contains(std)
        let cached = cachedSubfoldersIfLoaded(of: std)
        let children = cached ?? []
        let showDisclosure = cached.map { !$0.isEmpty } ?? true
        let selected = activeSource?.contains(folder: std) == true
        let isDrop = hoveredDropFolder == std
        let label = displayName ?? std.lastPathComponent
        let isFav = session?.favoriteURLs.contains(where: { $0.standardizedFileURL == std }) == true

        return AnyView(
            VStack(alignment: .leading, spacing: 0) {
                DKSidebarRow(
                    icon: iconName, title: label, level: depth,
                    isSelected: selected, isDropTarget: isDrop,
                    renaming: renaming(.folder(std)), onBeginRename: { beginRename(.folder(std)) },
                    onOpenInNewTab: { doubleClickFolder(std) },
                    chevron: showDisclosure
                        ? .button(isExpanded: isExpanded, action: { toggleExpand(std, in: expandedSet) })
                        : .spacer
                ) {
                    clickFolder(std)
                }
                .onDrag { NSItemProvider(object: std as NSURL) }
                .onDrop(of: [.fileURL], isTargeted: dropTargetBinding(for: std)) { providers in
                    handleDrop(providers: providers, onto: std)
                }
                .contextMenu { folderContextMenu(for: std, isFavorite: isFav) }

                if isExpanded && depth < 16 {
                    ForEach(children, id: \.self) { child in
                        folderTreeNode(url: child, depth: depth + 1, expandedSet: expandedSet)
                    }
                }
            }
            .task(id: "\(std.path)|\(isExpanded)") {
                if isExpanded && cached == nil && std.path != "/" {
                    await loadSubfoldersAsync(of: std)
                }
            }
        )
    }

    @ViewBuilder
    func folderContextMenu(for folder: URL, isFavorite: Bool) -> some View {
        let renameReason = PhotoFileOperations.protectionReason(folder, session: session, forRename: true)
        let moveTrashReason = PhotoFileOperations.protectionReason(folder, session: session, forRename: false)
        let multiFolders = activeSource?.folderURLs ?? []

        Button("In neuem Tab öffnen") {
            openTab(.folder(folder))
        }
        if multiFolders.count > 1 && multiFolders.contains(folder) {
            Button("Alle \(multiFolders.count) ausgewählten Ordner als eigene Tabs öffnen") {
                openTabs(multiFolders)
            }
        }
        Divider()
        Button("Neuer Unterordner") {
            createFolderAndRename(in: folder)
        }
        Button(renameReason == nil ? "Umbenennen" : "Umbenennen (\(renameReason!))") {
            beginRename(.folder(folder))
        }
        .disabled(renameReason != nil)

        Button("Duplizieren") {
            duplicateFolder(folder)
        }
        Button("Kopieren nach …") {
            copyFolderWithPanel(folder)
        }
        Button(moveTrashReason == nil ? "Verschieben nach …" : "Verschieben nach … (\(moveTrashReason!))") {
            moveFolderWithPanel(folder)
        }
        .disabled(moveTrashReason != nil)

        Divider()
        if session != nil {
            if isFavorite {
                Button("Aus Sitzungsfavoriten entfernen") {
                    removeFavorite(folder)
                }
            } else {
                Button("Zu Sitzungsfavoriten hinzufügen") {
                    addFavorite(folder)
                }
            }
        }
        Button("Im Finder zeigen") {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
        Divider()
        Button(
            moveTrashReason == nil ? "In den Papierkorb …" : "In den Papierkorb … (\(moveTrashReason!))",
            role: .destructive
        ) {
            askTrashFolder(folder)
        }
        .disabled(moveTrashReason != nil)
    }

    func clickFolder(_ url: URL) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            // ⌘-Klick: Mehrfachauswahl von Ordnern
            var list = activeSource?.folderURLs ?? []
            if let idx = list.firstIndex(of: url) {
                if list.count > 1 { list.remove(at: idx) }
            } else {
                list.append(url)
            }
            if let src = LibrarySource.fromFolders(list) {
                browser.showLibrary()
                browser.selectSource(src)
            }
        } else {
            browser.selectSourceFromSidebar(.folder(url))
        }
    }

    /// „In neuem Tab öffnen“ aus den Kontextmenüs der Seitenleiste.
    func openTab(_ source: LibrarySource) {
        browser.showLibrary()
        browser.openInNewTab(source)
    }

    func openTabs(_ folders: [URL]) {
        browser.showLibrary()
        browser.openFoldersAsTabs(folders)
    }

    /// Doppelklick: zusätzlicher Tab. Mit ⌘ bleibt es bei der Mehrfachauswahl.
    func doubleClickFolder(_ url: URL) {
        guard !NSEvent.modifierFlags.contains(.command) else { return }
        browser.openInNewTabFromSidebar(.folder(url))
    }

    func dropTargetBinding(for folder: URL) -> Binding<Bool> {
        Binding(
            get: { hoveredDropFolder == folder },
            set: { hoveredDropFolder = $0 ? folder : (hoveredDropFolder == folder ? nil : hoveredDropFolder) }
        )
    }

    func handleDrop(providers: [NSItemProvider], onto targetFolder: URL) -> Bool {
        let copy = NSEvent.modifierFlags.contains(.option)
        extractFileURLs(from: providers) { urls in
            guard !urls.isEmpty else { return }
            subfolderCache[targetFolder] = nil
            browser.files.handleDrop(urls: urls, onto: targetFolder, copy: copy)
        }
        return true
    }

    func cachedSubfoldersIfLoaded(of url: URL) -> [URL]? {
        if let hit = subfolderCache[url] { return hit }
        if url.path == "/" {
            return [URL(fileURLWithPath: "/Users"), URL(fileURLWithPath: "/Volumes")]
        }
        return nil
    }

    func loadSubfoldersAsync(of url: URL) async {
        let loaded = await Task.detached(priority: .userInitiated) {
            Session.subfolders(of: url)
        }.value
        await MainActor.run {
            subfolderCache[url] = loaded
        }
    }

    func toggleExpand(_ url: URL, in set: Binding<Set<URL>>) {
        if set.wrappedValue.contains(url) {
            set.wrappedValue.remove(url)
        } else {
            set.wrappedValue.insert(url)
            if subfolderCache[url] == nil && url.path != "/" {
                Task { await loadSubfoldersAsync(of: url) }
            }
        }
    }

    // MARK: - Ordner-Aktionen

    func reloadSubfolders(of urls: [URL]) {
        for raw in urls {
            let u = raw.standardizedFileURL
            subfolderCache[u] = nil
            Task { await loadSubfoldersAsync(of: u) }
        }
    }

    func duplicateFolder(_ folder: URL) {
        let parent = folder.deletingLastPathComponent().standardizedFileURL
        browser.files.copyFolderWithActivity(folder, to: parent) { result in
            switch result {
            case .success(let dup):
                reloadSubfolders(of: [parent])
                onStatusMessage(L("Ordner dupliziert: „\(dup.lastPathComponent)“"))
            case .failure(let error):
                onStatusMessage(FileActionService.message(for: error))
            }
        }
    }

    func copyFolderWithPanel(_ folder: URL) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = L("Hierher kopieren")
        p.message = L("Zielordner für Kopie von „\(folder.lastPathComponent)“ wählen")
        p.directoryURL = folder.deletingLastPathComponent()
        guard p.runModal() == .OK, let dst = p.url else { return }
        browser.files.copyFolderWithActivity(folder, to: dst) { result in
            switch result {
            case .success(let copied):
                reloadSubfolders(of: [dst])
                onStatusMessage(L("Ordner kopiert nach „\(copied.deletingLastPathComponent().lastPathComponent)/\(copied.lastPathComponent)“"))
            case .failure(let error):
                onStatusMessage(FileActionService.message(for: error))
            }
        }
    }

    func moveFolderWithPanel(_ folder: URL) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = L("Hierher verschieben")
        p.message = L("Zielordner zum Verschieben von „\(folder.lastPathComponent)“ wählen")
        p.directoryURL = folder.deletingLastPathComponent()
        guard p.runModal() == .OK, let dst = p.url else { return }
        Task {
            switch await browser.files.moveFolderWithActivity(folder, to: dst) {
            case .success:
                reloadSubfolders(of: [folder.deletingLastPathComponent(), dst])
            case .failure(let error):
                onStatusMessage(FileActionService.message(for: error))
            }
        }
    }

    func askTrashFolder(_ folder: URL) {
        trashFolderTarget = folder
        trashFolderItemCount = 0
        // Dateien zählen abseits des Hauptthreads; die Rückfrage erscheint danach.
        Task {
            let n = await Task.detached(priority: .userInitiated) { PhotoFileOperations.itemCount(in: folder) }.value
            trashFolderItemCount = n
            showTrashFolderConfirm = true
        }
    }

    func performTrashFolder(_ folder: URL) {
        var s = session
        let parent = folder.deletingLastPathComponent().standardizedFileURL
        do {
            try PhotoFileOperations.trashFolder(folder, session: &s)
            if let s { onSessionChanged(s) }
            subfolderCache[folder.standardizedFileURL] = nil
            reloadSubfolders(of: [parent])
            browser.files.handleFolderTrashed(folder, fallbackParent: parent)
        } catch {
            onStatusMessage(error.localizedDescription)
        }
    }

}
