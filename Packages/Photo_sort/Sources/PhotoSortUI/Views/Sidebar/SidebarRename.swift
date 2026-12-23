import PhotoSortCore
import SwiftUI

// Inline-Umbenennen in der Seitenleiste: Zeilen schalten auf ein Textfeld um (⏎ bei markierter Zeile,
// Kontextmenü „Umbenennen“, VoiceOver-Aktion; bei Projekt-Gruppen auch Doppelklick auf den Namen). ⏎ übernimmt, Esc bricht ab. Fokusverlust übernimmt einen gültigen
// Namen (wie im Finder – ein Klick auf eine andere Zeile soll Eingaben nicht wegwerfen); ungültige Namen werden dabei
// verworfen und als Toast gemeldet. Neue Einträge („Neuer Ordner“, „Neue Sammlung“, „Neues Album“) werden sofort angelegt
// und im Umbenennen-Modus gezeigt.
extension PhotoSortSidebarView {

    // MARK: Zeilen-Anbindung

    /// Umbenennen-Zustand für eine Zeile; `nil`, solange sie nicht bearbeitet wird.
    func renaming(_ target: SidebarRenameState.Target) -> DKSidebarRenaming? {
        guard rename.isEditing(target) else { return nil }
        let state = rename
        return DKSidebarRenaming(
            text: Binding(get: { state.text }, set: { state.text = $0 }),
            issue: state.issue,
            commit: { commitRename() },
            cancel: { state.cancel() },
            focusLost: { commitRename(fromFocusLoss: true) }
        )
    }

    // MARK: Start

    func beginRename(_ target: SidebarRenameState.Target) {
        switch target {
        case .folder(let url):
            if let reason = PhotoFileOperations.protectionReason(url, session: session, forRename: true) {
                browser.toasts.show(L("„\(url.lastPathComponent)“ lässt sich nicht umbenennen: \(reason)"))
                return
            }
            rename.begin(target, name: url.lastPathComponent)
        case .collection(let id):
            guard let col = collectionStore.collection(id: id) else { return }
            rename.begin(target, name: col.name)
        case .album(let id):
            guard let name = albumName(id) else { return }
            rename.begin(target, name: name)
        case .group(let name):
            rename.begin(target, name: name)
        }
    }

    /// Zeile, die ⏎ umbenennt: die aktive Quelle (Stufen-Sammlungen benennen ihr Projekt um).
    func activeRenameTarget() -> SidebarRenameState.Target? {
        switch activeSource {
        case .folder(let url): return .folder(url.standardizedFileURL)
        case .collection(let id):
            guard let col = collectionStore.collection(id: id) else { return nil }
            if col.tier != nil, let g = col.groupName { return .group(g) }
            return .collection(id)
        case .album(let id), .smartAlbum(let id): return .album(id)
        default: return nil
        }
    }

    func handleReturnKey() -> KeyPress.Result {
        guard rename.target == nil, let t = activeRenameTarget() else { return .ignored }
        beginRename(t)
        return .handled
    }

    // MARK: Abschluss

    func commitRename(fromFocusLoss: Bool = false) {
        guard let target = rename.target else { return }
        let current: String
        let others: [String]
        let kind: SidebarRenameLogic.Kind
        switch target {
        case .folder(let url):
            current = url.lastPathComponent
            // Nachbarn aus dem bereits geladenen Baum (kein Dateizugriff); der Hintergrund-Lauf meldet echte Kollisionen.
            let parent = url.deletingLastPathComponent().standardizedFileURL
            others = (subfolderCache[parent] ?? []).map(\.lastPathComponent).filter { $0 != current }
            kind = .folder
        case .collection(let id):
            current = collectionStore.collection(id: id)?.name ?? ""
            others = collectionStore.collections.filter { $0.id != id }.map(\.name)
            kind = .name
        case .album(let id):
            current = albumName(id) ?? ""
            others = albumNames().filter { $0.id != id }.map(\.name)
            kind = .name
        case .group(let name):
            current = name
            others = collectionStore.groupNames.filter { $0 != name }
            kind = .name
        }
        guard let done = rename.commit(current: current, others: others, kind: kind, fromFocusLoss: fromFocusLoss) else {
            if let msg = rename.discardedIssue {
                browser.toasts.show(L("Umbenennen verworfen: \(msg)"))
                rename.clearDiscardedIssue()
            }
            return
        }
        apply(done, from: current)
    }

    private func apply(_ commit: SidebarRenameState.Commit, from old: String) {
        switch commit.target {
        case .folder(let url):
            let std = url.standardizedFileURL
            let parent = std.deletingLastPathComponent().standardizedFileURL
            Task {
                guard let renamed = await browser.files.renameFolder(std, to: commit.name) else {
                    reloadSubfolders(of: [parent])
                    return
                }
                if expandedSystemFolders.remove(std) != nil { expandedSystemFolders.insert(renamed.standardizedFileURL) }
                if expandedSessionFolders.remove(std) != nil { expandedSessionFolders.insert(renamed.standardizedFileURL) }
                subfolderCache[std] = nil
                reloadSubfolders(of: [parent, renamed])
            }
        case .collection(let id):
            browser.renameCollection(id: id, to: commit.name)
        case .group(let group):
            if browser.renameCollectionGroup(group, to: commit.name),
               collapsedCollectionGroups.remove(group) != nil {
                collapsedCollectionGroups.insert(commit.name)
            }
        case .album(let id):
            Task { _ = await browser.files.renameAlbum(id: id, from: old, to: commit.name) }
        }
    }

    // MARK: Neue Einträge (wie im Finder: Zeile anlegen und sofort umbenennen)

    /// Neuer Ordner unter `parent`; `createDirectory` läuft im Hintergrund, danach erscheint die Zeile im Umbenennen-Modus.
    func createFolderAndRename(in parent: URL) {
        let std = parent.standardizedFileURL
        Task {
            guard let url = await browser.files.createFolder(in: std, baseName: L("Neuer Ordner")) else { return }
            expandedSessionFolders.insert(std)
            expandedSystemFolders.insert(std)
            subfolderCache[std] = nil
            await loadSubfoldersAsync(of: std)
            browser.selectSource(.folder(url))
            rename.begin(.folder(url), name: url.lastPathComponent)
        }
    }

    func createCollectionAndRename() {
        let name = SidebarRenameLogic.uniqueName(base: L("Neue Sammlung"), existing: collectionStore.collections.map(\.name))
        let created = browser.createCollection(named: name)
        browser.selectSource(.collection(created.id))
        rename.begin(.collection(created.id), name: created.name)
    }

    func createAlbumAndRename() {
        let name = SidebarRenameLogic.uniqueName(base: L("Neues Album"), existing: albumNames().map(\.name))
        Task {
            guard let id = await browser.files.createAlbum(named: name) else { return }
            browser.selectSource(.album(id))
            rename.begin(.album(id), name: name)
        }
    }

    // MARK: Hilfen

    private func albumNames() -> [(id: UUID, name: String)] {
        guard let m = session?.manifest else { return [] }
        return m.albums.map { ($0.id, $0.name) } + m.smartAlbums.map { ($0.id, $0.name) }
    }

    private func albumName(_ id: UUID) -> String? { albumNames().first { $0.id == id }?.name }
}
