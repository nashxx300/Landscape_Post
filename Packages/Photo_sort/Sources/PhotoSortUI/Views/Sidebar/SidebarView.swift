import AppKit
import PhotoSortCore
import SwiftUI
import UniformTypeIdentifiers

/// Linke Navigationsleiste: Sitzung, Sitzungsordner, Alben, Favoriten, Fotobuch-Projekte,
/// Sammlungen, Ordner, darunter Filter und Schlüsselwörter. Aufgebaut aus `DKSidebarSection`/`DKSidebarRow`;
/// die Abschnitte liegen als Erweiterungen in den Nachbardateien (`Sidebar*.swift`). Verhalten (Drag & Drop auf Ordner
/// und Sammlungen, Umbenennen, Kontextmenüs, Undo) ist unverändert zur früheren Seitenleiste.
public struct PhotoSortSidebarView: View {
    @Environment(BrowserModel.self) var browser
    @Environment(SelectionModel.self) var selectionModel
    @Environment(FilterState.self) var filter

    var session: Session? {
        get { browser.session }
        nonmutating set { browser.session = newValue }
    }
    var activeSource: LibrarySource? {
        get { browser.activeSource }
        nonmutating set { browser.activeSource = newValue }
    }
    var starsFilter: Set<Int> {
        get { filter.starsFilter }
        nonmutating set { filter.starsFilter = newValue }
    }
    var fileTypes: SessionImport.FileTypes {
        get { filter.fileTypes }
        nonmutating set { filter.fileTypes = newValue }
    }
    var labelFilter: String? {
        get { filter.labelFilter }
        nonmutating set { filter.labelFilter = newValue }
    }
    var collectionStore: VirtualCollectionStore { browser.collectionStore }
    var recentSessions: [URL] { browser.recentSessions }
    var allPhotosCount: Int { browser.photos.count }
    var starCounts: [Int: Int] { browser.starCounts }
    var selectedPhotoURLs: [URL] { selectionModel.targets }

    func onSessionChanged(_ s: Session) { browser.session = s }
    func onCollectionsChanged(_ store: VirtualCollectionStore) { browser.saveCollections(store) }
    func onKeywordsChanged() { browser.status = L("Schlüsselwörter gespeichert") }
    func onStatusMessage(_ m: String) { browser.status = m }

    // Aufgeklappte Projekt-Gruppen, Ordnerbäume & Drop-Ziel (Auf-/Zuklappen der Abschnitte speichert `DKSidebarSection`)
    @State var collapsedCollectionGroups: Set<String> = []
    @State var expandedSessionFolders: Set<URL> = []
    @State var expandedSystemFolders: Set<URL> = [URL(fileURLWithPath: "/")]
    @State var subfolderCache: [URL: [URL]] = [:]
    @State var hoveredDropFolder: URL?
    @State var hoveredDropCollection: UUID?

    // Dialoge
    @State var showNewSessionSheet = false
    @State var newSessionName = ""
    @State var newSessionParent: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")

    /// Inline-Umbenennen (Ordner, Sammlungen, Alben, Projekte) und Neuanlage mit sofortigem Umbenennen.
    @State var rename = SidebarRenameState()
    @FocusState var sidebarFocused: Bool
    /// Sammlung einer Projekt-Gruppe, für die „−“ gedrückt wurde (Rückfrage: Stufe oder ganzes Projekt).
    @State var pendingGroupedDelete: VirtualCollection?

    /// Projekt, das über das Kontextmenü gelöscht werden soll (Rückfrage).
    @State var pendingProjectDelete: String?

    @State var showTrashFolderConfirm = false
    @State var trashFolderTarget: URL?
    @State var trashFolderItemCount = 0

    // Schlüsselwörter
    @State var currentKeywords: [String] = []
    @State var newKeywordInput = ""
    @State var keywordLoad: Task<Void, Never>?

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DK.Space.s) {
                    sessionSection
                    if let s = session {
                        sessionFoldersSection(s)
                        albumsSection(s)
                        favoritesSection(s)
                    }
                    projectsSection
                    collectionsSection
                    systemFoldersSection
                }
                .padding(.vertical, DK.Space.s)
            }
            // ⏎ bei markierter Zeile startet das Umbenennen (Finder-Verhalten); ein Klick in die Leiste gibt ihr den Fokus.
            .focusable()
            .focused($sidebarFocused)
            .focusEffectDisabled()
            .simultaneousGesture(TapGesture().onEnded { sidebarFocused = true })
            .onKeyPress(.return) { handleReturnKey() }

            Divider().overlay(DK.Line.separator)

            VStack(spacing: 0) {
                filterSection
                Divider().overlay(DK.Line.separator)
                keywordsSection
            }
            .background(DK.Surface.raised)
        }
        .background(DK.Surface.panel)
        .onChange(of: selectedPhotoURLs) { _, _ in reloadKeywords() }
        .onAppear { reloadKeywords() }
        .sheet(isPresented: $showNewSessionSheet) { newSessionSheet }
        .confirmationDialog(
            "Was soll gelöscht werden?",
            isPresented: Binding(
                get: { pendingGroupedDelete != nil },
                set: { if !$0 { pendingGroupedDelete = nil } }
            ),
            presenting: pendingGroupedDelete
        ) { col in
            if let group = col.groupName {
                Button("Ganzes Projekt „\(group)“ löschen", role: .destructive) {
                    deleteCollectionGroup(group)
                }
            }
            Button("Nur Stufe „\(col.shortDisplayName)“ löschen", role: .destructive) {
                deleteCollection(id: col.id)
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Die Originaldateien bleiben unverändert.")
        }
        .confirmationDialog(
            "Ganzes Projekt „\(pendingProjectDelete ?? "")“ löschen?",
            isPresented: Binding(
                get: { pendingProjectDelete != nil },
                set: { if !$0 { pendingProjectDelete = nil } }
            ),
            presenting: pendingProjectDelete
        ) { group in
            Button("Projekt löschen", role: .destructive) { deleteCollectionGroup(group) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Alle vier Stufen und die Einteilung der Fotos verschwinden. Die Fotos selbst bleiben erhalten; ⌘Z holt das Projekt zurück.")
        }
        .confirmationDialog(
            "Ordner in den Papierkorb legen?",
            isPresented: $showTrashFolderConfirm,
            presenting: trashFolderTarget
        ) { target in
            Button("In den Papierkorb", role: .destructive) {
                performTrashFolder(target)
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { target in
            if trashFolderItemCount > 0 {
                Text("„\(target.lastPathComponent)“ enthält \(trashFolderItemCount) Dateien und wird in den macOS-Papierkorb verschoben.")
            } else {
                Text("„\(target.lastPathComponent)“ wird in den macOS-Papierkorb verschoben.")
            }
        }
    }
}

/// Verlauf zuletzt geöffneter Sessions (gespeichert in UserDefaults).
enum RecentSessionsStore {
    private static let key = "PhotoSort.recentSessions"

    static func load() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        let fm = FileManager.default
        return paths.compactMap { p in
            guard fm.fileExists(atPath: p) else { return nil }
            return URL(fileURLWithPath: p)
        }
    }

    static func record(_ root: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        let p = root.standardizedFileURL.path
        paths.removeAll { $0 == p }
        paths.insert(p, at: 0)
        if paths.count > 12 { paths = Array(paths.prefix(12)) }
        UserDefaults.standard.set(paths, forKey: key)
    }
}
