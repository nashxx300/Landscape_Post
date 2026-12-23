import AppKit
import PhotoSortCore
import SwiftUI

/// Raster des Arbeitsbereichs „Sichten“ (inkl. Multi-Ordner-Gruppierung & Drag & Drop). Rendert über `ThumbGrid`/`ThumbCell`;
/// jede Zelle holt ihr Modell selbst (`ThumbCellModel.make`), damit eine Bewertung nur die betroffene Zelle neu zeichnet.
struct PhotoGridView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection
    @Environment(FilterState.self) private var filter

    private var groupedByFolder: [ThumbGridSection] {
        var order: [URL] = []
        var dict: [URL: [String]] = [:]
        for p in browser.visiblePhotos {
            let dir = p.url.deletingLastPathComponent().standardizedFileURL
            if dict[dir] == nil { order.append(dir) }
            dict[dir, default: []].append(p.url.path)
        }
        let peers = order
        return order.map { ThumbGridSection(id: $0.path, title: FolderDisplayNames.label(for: $0, peers: peers), ids: dict[$0] ?? []) }
    }

    var body: some View {
        let multi = browser.activeSource?.isMultiFolder == true || browser.activeSource == .allSessionImages
        let peers = multi ? (browser.activeSource?.folderURLs ?? []) : []
        var cfg = ThumbGridConfig(
            ids: browser.visibleIDs,
            model: { [browser] id in Self.model(for: id, browser: browser, showFolder: multi, peers: peers) },
            cellWidth: browser.thumbSize)
        cfg.spacing = DK.Space.s
        cfg.inset = DK.Space.m
        cfg.selection = Set(selection.selection.map(\.path))
        cfg.focus = selection.focus?.path
        cfg.scrollsToFocus = true
        cfg.onClick = { [browser, selection] id, mods in
            guard let url = browser.visibleByPath[id]?.url else { return }
            browser.requestGridFocus()
            var m: SelectionModel.ClickModifiers = []
            if mods.contains(.command) { m.insert(.command) }
            if mods.contains(.shift) { m.insert(.shift) }
            selection.click(url, modifiers: m)
        }
        cfg.onRectSelect = { [browser, selection] hits, base in
            let urls = hits.compactMap { browser.visibleByPath[$0]?.url }
            browser.requestGridFocus()
            selection.selection = Set(base.compactMap { browser.visibleByPath[$0]?.url }).union(urls)
            // Ohne Treffer bleibt der Fokus, damit der Inspektor nicht springt.
            guard let first = urls.first, let last = urls.last else { return }
            selection.anchor = first
            selection.focus = last
        }
        cfg.onOpen = { [browser, selection] id in
            guard let url = browser.visibleByPath[id]?.url else { return }
            selection.select(only: url)
            browser.loupe = true
            browser.requestGridFocus()
        }
        cfg.dragItem = { [browser, selection] id in
            let url = browser.visibleByPath[id]?.url ?? URL(fileURLWithPath: id)
            if !selection.selection.contains(url) { selection.select(only: url) }
            return NSItemProvider(object: url as NSURL)
        }
        cfg.contextMenu = { [browser] id in
            guard let p = browser.visibleByPath[id] else { return AnyView(EmptyView()) }
            return AnyView(PhotoContextMenu(photo: p))
        }
        cfg.onToggleStack = { [browser] id in
            guard let url = browser.visibleByPath[id]?.url else { return }
            browser.toggleVariantStack(url)
        }
        cfg.infoContent = { [browser] id in
            guard let p = browser.visibleByPath[id] else { return AnyView(EmptyView()) }
            return AnyView(PhotoInfoPopoverView(photo: p, rating: browser.rating(for: p)))
        }
        if filter.sortOrder == .folder && multi {
            cfg.sections = groupedByFolder
            cfg.sectionHeader = { [browser] section in AnyView(FolderSectionHeader(section: section, browser: browser)) }
        }
        return ThumbGrid(config: cfg)
    }

    @MainActor
    private static func model(for id: String, browser: BrowserModel, showFolder: Bool, peers: [URL]) -> ThumbCellModel {
        guard let p = browser.visibleByPath[id] else { return ThumbCellModel(id: id, title: id) }
        return ThumbCellModel.make(
            photo: p,
            rating: browser.rating(for: p),
            inCollection: !(browser.collectionMembership[p.url.path] ?? []).isEmpty,
            hasDevelop: browser.developStore.hasAdjustments(for: p.url),
            isImported: browser.importedURLs.contains(p.url),
            density: browser.thumbDensity,
            pixels: PhotoSortSizing.pixels(browser.thumbSize),
            folderLabel: showFolder ? FolderDisplayNames.label(for: p.url.deletingLastPathComponent(), peers: peers)
                : browser.variantEditorTitle(p.url),
            stackCount: browser.variantStackCounts[p.url] ?? 1,
            stackHelp: Tip.EditWith.stack)
    }
}

/// Kopfzeile einer Ordnergruppe (Sortierung „nach Ordner“).
private struct FolderSectionHeader: View {
    let section: ThumbGridSection
    let browser: BrowserModel

    var body: some View {
        HStack(spacing: DK.Space.s) {
            Image(systemName: "folder.fill").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            Text(section.title).font(DK.Font.section).foregroundStyle(DK.Text.primary)
            Text("(\(section.ids.count))").font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
            Spacer()
            Button("In neuem Tab") {
                browser.openInNewTab(.folder(URL(fileURLWithPath: section.id, isDirectory: true)))
            }
            .font(DK.Font.micro)
            .buttonStyle(.link)
            .help(Tip.Grid.folderInNewTab)
        }
        .padding(.horizontal, DK.Space.xs)
    }
}

extension ThumbCellModel {
    /// Reine Ableitung des Zellmodells aus den Werten eines Fotos (testbar, ohne BrowserModel).
    static func make(photo p: PhotoInfo, rating r: Rating, inCollection: Bool, hasDevelop: Bool, isImported: Bool,
                     density: ThumbDensity, pixels: Int, folderLabel: String? = nil,
                     tier: CurationTier? = nil, stackCount: Int = 1, stackHelp: String? = nil) -> ThumbCellModel {
        var flags: ThumbFlags = []
        if inCollection { flags.insert(.inCollection) }
        if hasDevelop { flags.insert(.developed) }
        if isImported { flags.insert(.imported) }
        var time: String?
        if density == .detailed, let d = p.date { time = d.formatted(date: .omitted, time: .shortened) }
        var m = ThumbCellModel(
            id: p.url.path, title: p.fileName, image: .file(p.url, pixels: pixels), load: .ready,
            rating: r.stars, label: r.label, tier: tier, source: folderLabel, flags: flags, stackCount: stackCount,
            timeText: time, exifText: density == .detailed ? p.exposureText : nil, density: density)
        m.stackHelp = stackHelp
        return m
    }
}

/// Kontextmenü einer Rasterzelle. Wird erst beim Öffnen aufgebaut und liest dann die Modelle.
struct PhotoContextMenu: View {
    let photo: PhotoInfo
    /// Im Fotobuch-Arbeitsbereich: Stufen-Einträge wirken auf das geöffnete Projekt; Einträge der aktiven Sammlung entfallen.
    var inProject = false

    @Environment(BrowserModel.self) private var browser
    @Environment(SelectionModel.self) private var selection

    var body: some View {
        let targets: [URL] = selection.selection.contains(photo.url) ? selection.targets : [photo.url]
        let countLabel = targets.count > 1 ? " (\(targets.count))" : ""
        let currentRating = browser.rating(for: photo)
        let shortcuts = browser.shortcutSettings
        let store = browser.collectionStore
        let session = browser.session

        Menu("Bewertung\(countLabel)") {
            ForEach(RatingAction.starActions) { action in
                if let stars = action.starValue {
                    let sc = shortcuts.shortcut(for: action)
                    let keyHint = sc.isAssigned ? " (\(sc.displayString))" : ""
                    let check = currentRating.stars == stars ? "✓ " : ""
                    let label: String = switch stars {
                    case -1: L("Abgelehnt")
                    case 0: L("Ohne Bewertung")
                    default: String(repeating: "★", count: stars)
                    }
                    Button("\(check)\(label)\(keyHint)") {
                        browser.ratings.setStars(stars, for: targets, allowAutoAdvance: false)
                    }
                }
            }
        }

        Menu("Farbetikett\(countLabel)") {
            ForEach(RatingAction.colorActions) { action in
                if let targetLabel = action.labelValue {
                    let sc = shortcuts.shortcut(for: action)
                    let keyHint = sc.isAssigned ? " (\(sc.displayString))" : ""
                    let check = currentRating.label == targetLabel ? "✓ " : ""
                    let dot = browser.colorEmoji(for: targetLabel)
                    let name = targetLabel.map(Rating.title(ofLabel:)) ?? L("Kein Etikett")
                    Button("\(check)\(dot)\(name)\(keyHint)") {
                        browser.ratings.setColorLabel(targetLabel, for: targets, allowAutoAdvance: false)
                    }
                }
            }
        }

        Menu("In Sammlung\(countLabel)") {
            ForEach(store.collections) { col in
                let allIn = targets.allSatisfy { col.contains($0) }
                let check = allIn ? "✓ " : ""
                let star = store.targetCollectionID == col.id ? browser.keyHint(.toggleTargetCollection) : ""
                Button("\(check)\(col.name)\(star)") {
                    if allIn {
                        browser.removePhotos(targets, fromCollection: col.id)
                    } else {
                        browser.addPhotos(targets, toCollection: col.id)
                    }
                }
            }
            if !store.collections.isEmpty {
                Divider()
            }
            Button("Neue Sammlung anlegen …") {
                browser.requestNewCollection(for: targets)
            }
        }

        Button("Exportieren …\(countLabel)") {
            browser.requestExport(urls: targets)
        }

        if !inProject, case .collection(let activeColID) = browser.activeSource {
            Button("Aus Sammlung entfernen\(browser.keyHint(.removeFromCollection))\(countLabel)") {
                browser.removePhotos(targets, fromCollection: activeColID)
            }
        }

        Divider()

        if targets.count == 1 {
            Button("Umbenennen …") {
                browser.renamePhotoTarget = photo.url
                browser.renamePhotoInput = photo.url.deletingPathExtension().lastPathComponent
                browser.showRenamePhotoAlert = true
            }
        }
        Button("Kopieren nach …\(countLabel)") {
            browser.files.copyPhotosWithPanel(targets)
        }
        Button("Verschieben nach …\(countLabel)") {
            browser.files.movePhotosWithPanel(targets)
        }

        if let s = session {
            Divider()
            if browser.isViewingSessionTrash {
                Button("Aus Papierkorb wiederherstellen\(countLabel)") {
                    Task { await browser.files.restoreFromSessionTrash(targets) }
                }
            } else {
                Button("In Auswahlordner verschieben\(browser.keyHint(.moveToSelects))\(countLabel)") {
                    Task { await browser.files.movePhotos(targets, to: s.url(.selects), copy: false) }
                }
            }

            if !s.favoriteURLs.isEmpty {
                Menu("In Favorit verschieben\(countLabel)") {
                    ForEach(s.favoriteURLs, id: \.self) { fav in
                        Button(fav.lastPathComponent) {
                            Task { await browser.files.movePhotos(targets, to: fav, copy: false) }
                        }
                    }
                }
            }

            if !s.manifest.albums.isEmpty {
                Menu("Zu Album hinzufügen\(countLabel)") {
                    ForEach(s.manifest.albums) { album in
                        Button(album.name) {
                            if var mutS = browser.session {
                                try? mutS.add(targets, toAlbum: album.id)
                                browser.session = mutS
                                browser.status = L("\(targets.count) Foto(s) zu „\(album.name)“ hinzugefügt")
                            }
                        }
                    }
                }
            }
        }

        Divider()
        if inProject, browser.photobook.hasProject, let tier = browser.photobook.tier(of: photo.url) {
            let model: PhotobookModel = browser.photobook
            if targets.count == 1 {
                if model.isCalendar { CalendarPhotoMenu(url: targets[0]) } else { ExcludeFolderButton(url: targets[0]) }
            }
            if let up = tier.promoted {
                Button("Hochstufen → \(up.title)\(browser.keyHint(.tierPromote))\(countLabel)") { model.shift(targets, promote: true) }
                    .help(Tip.Browser.tierUp)
            }
            if let down = tier.demoted {
                Button("Abstufen → \(down.title)\(browser.keyHint(.tierDemote))\(countLabel)") { model.shift(targets, promote: false) }
                    .help(Tip.Browser.tierDown)
            }
            Menu("In Stufe →\(countLabel)") {
                ForEach(RatingAction.tierActions) { action in
                    if let t = action.tierValue, t != tier {
                        let sc = shortcuts.shortcut(for: action)
                        Button(t.title + (sc.isAssigned ? "  (\(sc.displayString))" : "")) {
                            model.moveDisplayed(targets, t)
                        }
                    }
                }
            }
            .help(Tip.Browser.tierMenu)
            Divider()
        }
        if !inProject, case .collection(let activeColID) = browser.activeSource,
           let activeCol = store.collection(id: activeColID),
           let tier = activeCol.tier, activeCol.groupName != nil {
            if let up = tier.promoted {
                Button("Hochstufen → \(up.title)\(browser.keyHint(.tierPromote))\(countLabel)") {
                    browser.ratings.moveTargetsBetweenTiers(targets, fromCollectionID: activeColID, promote: true)
                }
            }
            if let down = tier.demoted {
                Button("Abstufen → \(down.title)\(browser.keyHint(.tierDemote))\(countLabel)") {
                    browser.ratings.moveTargetsBetweenTiers(targets, fromCollectionID: activeColID, promote: false)
                }
            }
            Menu("In Stufe verschieben\(countLabel)") {
                ForEach(RatingAction.tierActions) { action in
                    if let t = action.tierValue, t != tier {
                        let sc = shortcuts.shortcut(for: action)
                        Button(t.title + (sc.isAssigned ? "  (\(sc.displayString))" : "")) {
                            browser.ratings.moveTargetsToTier(t, targets: targets)
                        }
                    }
                }
            }
            Divider()
        }
        if browser.hasLandscapePost {
            Button("In Landscape Post öffnen\(countLabel)") {
                LandscapePostLauncher.open(inProject ? browser.landscapePostURLs(for: targets) : targets) { msg in browser.status = msg }
            }
        }
        EditWithMenu(title: L("Bearbeiten mit\(countLabel)")) { browser.edit(targets, with: $0) }
        if browser.isShowingCalendar {
            // Nie einzelne Fotos: Darunter könnten unbearbeitete Aufnahmen sein.
            Button("Kalender ausgeben …") { browser.exportShownCalendar() }
        } else {
            Button("Als Fotobuch-JPEG exportieren\(countLabel) …") {
                browser.curation.exportPhotobook(
                    title: targets.count == 1 ? targets[0].lastPathComponent : L("\(targets.count) Fotos"),
                    urls: targets
                )
            }
        }
        Button("Im Finder zeigen") {
            NSWorkspace.shared.activateFileViewerSelecting(targets)
        }
        Divider()
        if session != nil && !browser.isViewingSessionTrash {
            Button("In den Sitzungs-Papierkorb\(browser.keyHint(.trashSelection))\(countLabel)", role: .destructive) {
                Task { await browser.files.trashPhotos(targets, preferSessionTrash: true) }
            }
        } else {
            Button("In den macOS-Papierkorb\(browser.keyHint(.trashSelection))\(countLabel)", role: .destructive) {
                Task { await browser.files.trashPhotos(targets, preferSessionTrash: false) }
            }
        }
    }
}
