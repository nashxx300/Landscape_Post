import AppKit
import PhotoSortCore
import SwiftUI
import UniformTypeIdentifiers

// Abschnitte „Projekte“ (Fotobücher und Jahreskalender mit Stufen-Füllständen) und „Sammlungen“ (freie Sammlungen).
extension PhotoSortSidebarView {

    private var hasActiveCollection: Bool {
        if case .collection = activeSource { return true }
        return false
    }

    /// „−“: löscht die aktive Sammlung; bei einem Projekt erst Rückfrage (Stufe oder ganzes Projekt).
    private func deleteActiveCollection() {
        guard case .collection(let id) = activeSource else { return }
        if let col = collectionStore.collection(id: id), col.groupName != nil {
            pendingGroupedDelete = col
        } else {
            deleteCollection(id: id)
        }
    }

    // MARK: Projekte

    var projectsSection: some View {
        let groups = collectionStore.groupNames
        return DKSidebarSection(L("Projekte"), id: "projects", count: groups.isEmpty ? nil : groups.count, trailing: {
            HStack(spacing: DK.Space.xs) {
                Menu {
                    NewProjectButtons(browser: browser)
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(DK.Font.micro.weight(.semibold))
                        .frame(width: DK.Size.icon, height: DK.Size.icon)
                        .foregroundStyle(DK.State.accent)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help(Tip.Sidebar.openWizard)
                .accessibilityLabel("Neues Projekt")
                DKSidebarIconButton("minus", help: Tip.Sidebar.deleteCollection,
                                    disabledReason: hasActiveCollection ? nil : Tip.Sidebar.noCollectionSelected) {
                    deleteActiveCollection()
                }
            }
        }) {
            if groups.isEmpty {
                Menu {
                    NewProjectButtons(browser: browser)
                } label: {
                    Text("Mit ✨ ein Fotobuch oder einen Jahreskalender anlegen")
                        .multilineTextAlignment(.leading)
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.tertiary)
                        .padding(.horizontal, DK.Space.m)
                        .padding(.vertical, DK.Space.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help(Tip.Sidebar.openWizard)
            }
            ForEach(groups, id: \.self) { group in
                projectGroup(group)
            }
        }
    }

    @ViewBuilder
    private func projectGroup(_ group: String) -> some View {
        let groupItems = SidebarProjectLogic.ordered(collectionStore.collections(inGroup: group))
        let isExpanded = !collapsedCollectionGroups.contains(group)
        let settings = collectionStore.settings(forGroup: group)
        let isCalendar = settings?.calendar != nil
        let toggle = {
            if isExpanded { collapsedCollectionGroups.insert(group) } else { collapsedCollectionGroups.remove(group) }
        }

        DKSidebarRow(icon: collectionStore.projectSymbol(group), title: group, count: SidebarProjectLogic.total(groupItems),
                     renaming: renaming(.group(group)), onBeginRename: { beginRename(.group(group)) },
                     chevron: .button(isExpanded: isExpanded, action: toggle), action: toggle)
            .help(isCalendar ? Tip.Sidebar.calendarGroup : Tip.Sidebar.projectGroup)
            .contextMenu {
                Button(isCalendar ? "Kalender durchsehen" : "Fotobuch durchsehen") { browser.startReview(group) }
                Button(isCalendar ? "Projekt bearbeiten (Ordner, Jahr, Format) …" : "Projekt bearbeiten (Ordner, Zeitraum, Zielgrößen) …") {
                    browser.editPhotobookProject(group)
                }
                Button("Projekt umbenennen") { beginRename(.group(group)) }
                if isCalendar {
                    Button("Kalender ausgeben …") { browser.exportCalendar(group) }
                } else if let must = groupItems.first(where: { $0.tier == .mustHave }), !must.items.isEmpty {
                    Button("„\(CurationTier.mustHave.title)“ als Fotobuch-JPEG exportieren …") {
                        browser.exportPhotobook(collection: must)
                    }
                }
                Divider()
                OfflineMenuToggle(browser: browser, group: group)
                Divider()
                Button("Ganzes Projekt „\(group)“ löschen …", role: .destructive) {
                    pendingProjectDelete = group
                }
            }

        if isExpanded {
            DKSidebarRow(icon: "play.circle.fill", title: L("Durchsehen"), level: 1, action: { browser.startReview(group) })
                .help(isCalendar ? Tip.Calendar.review : Tip.Photobook.review)
            ForEach(groupItems) { col in
                if let tier = col.tier {
                    tierRow(col, tier: tier, target: SidebarProjectLogic.target(for: tier, in: settings))
                } else {
                    collectionRow(col, level: 1)
                }
            }
        }
    }

    /// Stufen-Zeile mit Füllstand; Klick öffnet die Sammlung, Fotos lassen sich darauf ablegen.
    private func tierRow(_ col: VirtualCollection, tier: CurationTier, target: Int?) -> some View {
        let selected = activeSource == .collection(col.id)
        let isDrop = hoveredDropCollection == col.id
        return DKTierFillRow(tier: tier, count: col.items.count, target: target)
            .padding(.leading, DK.Size.sidebarIndent)
            .background(isDrop ? DK.State.dropTarget : (selected ? DK.State.selectedFill : Color.clear),
                        in: RoundedRectangle(cornerRadius: DK.Radius.control))
            .overlay {
                if isDrop {
                    RoundedRectangle(cornerRadius: DK.Radius.control)
                        .strokeBorder(DK.State.accent, style: StrokeStyle(lineWidth: DK.Size.borderThick, dash: DK.Dash.drop))
                }
            }
            .contentShape(Rectangle())
            .dkClick({ browser.selectSourceFromSidebar(.collection(col.id)) },
                     double: { browser.openInNewTabFromSidebar(.collection(col.id)) })
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .help(Tip.Sidebar.tierRow(tier: tier, count: col.items.count))
            .modifier(CollectionDropModifier(col: col, side: self))
            .contextMenu { collectionContextMenu(col) }
    }

    // MARK: Sammlungen

    var collectionsSection: some View {
        let free = collectionStore.ungroupedCollections
        return DKSidebarSection(L("Sammlungen"), id: "collections", count: free.isEmpty ? nil : free.count, trailing: {
            HStack(spacing: DK.Space.xs) {
                DKSidebarIconButton("plus", help: Tip.Sidebar.newCollection) { createCollectionAndRename() }
                DKSidebarIconButton("minus", help: Tip.Sidebar.deleteCollection,
                                    disabledReason: hasActiveCollection ? nil : Tip.Sidebar.noCollectionSelected) {
                    deleteActiveCollection()
                }
            }
        }) {
            if free.isEmpty {
                Text("Mit + eine Sammlung anlegen")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Text.tertiary)
                    .padding(.horizontal, DK.Space.m)
                    .padding(.vertical, DK.Space.xs)
            }
            ForEach(free) { col in
                collectionRow(col, level: 0)
            }
        }
    }

    @ViewBuilder
    private func collectionRow(_ col: VirtualCollection, level: Int) -> some View {
        let selected = activeSource == .collection(col.id)
        let isTarget = collectionStore.targetCollectionID == col.id
        let isDrop = hoveredDropCollection == col.id

        let row = DKSidebarRow(icon: isTarget ? "bookmark.fill" : "bookmark", title: col.shortDisplayName,
                               count: col.items.isEmpty ? nil : col.items.count, level: level,
                               isSelected: selected, isDropTarget: isDrop,
                               renaming: renaming(.collection(col.id)),
                               onBeginRename: { beginRename(.collection(col.id)) },
                               onOpenInNewTab: { browser.openInNewTabFromSidebar(.collection(col.id)) }) {
            browser.selectSourceFromSidebar(.collection(col.id))
        }
        Group {
            if isTarget {
                row.help(Tip.Sidebar.targetCollection(count: col.items.count),
                         action: .toggleTargetCollection, settings: browser.shortcutSettings)
            } else {
                row.help(Tip.Sidebar.collection(name: col.name, count: col.items.count))
            }
        }
        .modifier(CollectionDropModifier(col: col, side: self))
        .contextMenu { collectionContextMenu(col) }
    }

    @ViewBuilder
    func collectionContextMenu(_ col: VirtualCollection) -> some View {
        let isTarget = collectionStore.targetCollectionID == col.id
        // Kein Dateisystem-Zugriff beim Aufbau des Menüs (wird bei jedem Neuzeichnen ausgewertet);
        // die Existenz der Ordner wird erst beim Klick geprüft.
        let srcFolders = col.sourceFolders
        let existingFolders: () -> [URL] = {
            srcFolders.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        Button("In neuem Tab öffnen") {
            openTab(.collection(col.id))
        }
        if !srcFolders.isEmpty {
            Button(
                srcFolders.count == 1
                    ? "Quellordner in neuem Tab öffnen"
                    : "Alle \(srcFolders.count) Quellordner in neuem Tab öffnen"
            ) {
                if let combined = LibrarySource.fromFolders(existingFolders()) {
                    openTab(combined)
                } else {
                    onStatusMessage(L("Quellordner nicht erreichbar (Laufwerk getrennt?)"))
                }
            }
        }
        if srcFolders.count > 1 {
            Button("Alle \(srcFolders.count) Quellordner als eigene Tabs öffnen") {
                openTabs(existingFolders())
            }
        }
        if !selectedPhotoURLs.isEmpty {
            Button("Auswahl hinzufügen (\(selectedPhotoURLs.count))") {
                browser.addPhotos(selectedPhotoURLs, toCollection: col.id)
            }
        }
        if let group = col.groupName {
            Divider()
            OfflineMenuToggle(browser: browser, group: group, title: L("Projekt „\(group)“ offline verfügbar"))
        }
        Divider()
        if !col.items.isEmpty {
            if let group = col.groupName, collectionStore.isCalendar(group: group) {
                Button("Kalender ausgeben …") { browser.exportCalendar(group) }
            } else {
                Button("Als Fotobuch-JPEG exportieren …") {
                    browser.exportPhotobook(collection: col)
                }
            }
            Button("Originaldateien kopieren nach …") {
                browser.files.exportCollection(col)
            }
            Divider()
        }
        Button(isTarget ? "✓ Zielsammlung" : "Als Zielsammlung festlegen") {
            var store = collectionStore
            store.targetCollectionID = col.id
            onCollectionsChanged(store)
            onStatusMessage(L("Zielsammlung: „\(col.name)“"))
        }
        if let group = col.groupName, col.tier != nil {
            // Stufen heißen „<Projekt> – <Stufe>“; umbenannt wird das ganze Projekt.
            Button("Projekt umbenennen") { beginRename(.group(group)) }
        } else {
            Button("Umbenennen") { beginRename(.collection(col.id)) }
        }
        Divider()
        if let group = col.groupName {
            Button("Ganzes Projekt „\(group)“ löschen …", role: .destructive) {
                pendingProjectDelete = group
            }
            Button("Nur Stufe „\(col.shortDisplayName)“ löschen", role: .destructive) {
                deleteCollection(id: col.id)
            }
        } else {
            Button("Sammlung löschen", role: .destructive) {
                deleteCollection(id: col.id)
            }
        }
    }

    func deleteCollectionGroup(_ group: String) {
        collapsedCollectionGroups.remove(group)
        browser.deleteProject(group)
    }

    func deleteCollection(id: UUID) { browser.deleteCollection(id: id) }
}

/// Ablageziel „Sammlung“: Fotos aus dem Raster auf eine Sammlungs- oder Stufen-Zeile ziehen fügt sie hinzu.
private struct CollectionDropModifier: ViewModifier {
    let col: VirtualCollection
    let side: PhotoSortSidebarView

    func body(content: Content) -> some View {
        content.onDrop(of: [.fileURL], isTargeted: Binding(
            get: { side.hoveredDropCollection == col.id },
            set: { over in
                if over { side.hoveredDropCollection = col.id }
                else if side.hoveredDropCollection == col.id { side.hoveredDropCollection = nil }
            }
        )) { providers in
            let browser = side.browser
            let id = col.id
            extractFileURLs(from: providers) { urls in
                guard !urls.isEmpty else { return }
                browser.addPhotos(urls, toCollection: id)
            }
            return true
        }
    }
}
