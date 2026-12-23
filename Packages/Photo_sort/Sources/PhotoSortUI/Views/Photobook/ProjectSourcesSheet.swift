import AppKit
import PhotoSortCore
import SwiftUI

/// Wie das Fenster „Sitzungen & Ordner“ Unterordner liest und zeigt; je Projektart verschieden.
struct SourceFolderRules: Sendable {
    /// Fotos aus Unterordnern zählen mit.
    var includesSubfolders = true
    /// Ordnernamen (klein), die Suche bzw. Analyse ohnehin auslässt.
    var skippedNames: Set<String> = []
    var subfolders: @Sendable (URL) -> [URL]

    static let calendar = SourceFolderRules(subfolders: { FinishedPhotoScanner.subfolders(of: $0) })

    static func photobook(includesSubfolders: Bool, skipTrashAndOutput: Bool) -> SourceFolderRules {
        SourceFolderRules(includesSubfolders: includesSubfolders,
                          skippedNames: skipTrashAndOutput ? ["trash", "output", "captureone"] : [],
                          subfolders: { Session.subfolders(of: $0) })
    }
}

/// „Sitzungen & Ordner …“ für Fotobuch und Jahreskalender.
struct ProjectSourcesSheet: View {
    let model: PhotobookModel
    let close: () -> Void

    var body: some View {
        ProjectSourcesPicker(
            available: model.suggestedFolders, current: model.projectSources, counts: model.folderCounts,
            rules: model.isCalendar ? .calendar : .photobook(includesSubfolders: model.draft.includeSubfolders,
                                                             skipTrashAndOutput: model.skipSessionTrashAndOutput),
            help: model.isCalendar ? .jahreskalender : .assistent,
            onApply: { model.applySources($0); close() }, onCancel: close)
    }
}

/// Links verfügbare Sitzungen, rechts der Ordnerbaum des Projekts und darunter alle ausgeschlossenen Ordner.
/// Mehrfachauswahl mit ⇧/⌘, dazu + / −, Doppelklick und Entf.
struct ProjectSourcesPicker: View {
    let available: [URL]
    /// Beim Öffnen war noch nichts gewählt.
    private let startsEmpty: Bool
    let counts: [String: Int]
    let rules: SourceFolderRules
    let help: HelpAnchor
    let onApply: (ProjectSources) -> Void
    let onCancel: () -> Void

    @State private var working: ProjectSources
    @State private var leftSelection: Set<URL> = []
    @State private var rightSelection: Set<URL> = []
    @State private var searchText = ""
    @State private var isDropTargeted = false

    /// Bis zu so viele Quellen sind beim Öffnen aufgeklappt.
    static let openLimit = 3

    init(available: [URL], current: ProjectSources, counts: [String: Int], rules: SourceFolderRules, help: HelpAnchor,
         onApply: @escaping (ProjectSources) -> Void, onCancel: @escaping () -> Void) {
        self.available = available
        startsEmpty = current.sources.isEmpty
        self.counts = counts
        self.rules = rules
        self.help = help
        self.onApply = onApply
        self.onCancel = onCancel
        _working = State(initialValue: current)
    }

    private var filteredAvailable: [URL] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return available.filter { url in
            // Was schon in einer Quelle liegt, steht rechts im Baum.
            if rules.includesSubfolders ? working.covers(url) : working.isSource(url) { return false }
            return needle.isEmpty || url.path.lowercased().contains(needle)
        }
    }

    var body: some View {
        DKSheet(
            title: L("Sitzungen & Ordner"),
            help: { HelpCenter.open(help) },
            primary: .init(L("Übernehmen"), help: Tip.Photobook.pickApply,
                           disabledReason: startsEmpty && working.sources.isEmpty ? Tip.Photobook.pickNothing : nil, run: { onApply(working) }),
            layout: .wide,
            footerLeading: working.sources.isEmpty ? nil : AnyView(
                Button("Alle entfernen") { working.removeAll(); rightSelection.removeAll() }
                    .help(Tip.Wizard.clearSources)
            ),
            cancel: onCancel
        ) {
            VStack(spacing: 0) {
                Text(intro)
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.s)
                Divider().overlay(DK.Line.separator)
                HStack(spacing: 0) {
                    // Ohne Vorschläge wäre die linke Seite nur leer und das + ohne Wirkung.
                    if !available.isEmpty {
                        availableColumn
                        Divider().overlay(DK.Line.separator)
                        moveButtons
                        Divider().overlay(DK.Line.separator)
                    }
                    VStack(spacing: 0) {
                        includedPane
                        if !working.sources.isEmpty {
                            Divider().overlay(DK.Line.separator)
                            excludedPane
                        }
                    }
                    .frame(minWidth: 320, maxWidth: .infinity)
                }
            }
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard !rightSelection.isEmpty else { return .ignored }
            remove(rightSelection)
            return .handled
        }
    }

    private var intro: String {
        if working.sources.isEmpty { return L("Welche Sitzungen und Ordner gehören ins Projekt? Unterordner zählen mit, ein Überordner genügt.") }
        return L("Häkchen entfernen, wenn die Fotos eines Unterordners nicht ins Projekt sollen.")
            + (available.isEmpty ? "" : L(" Vorschläge links mit + hinzufügen."))
    }

    private func paneTitle(_ text: String) -> some View {
        Text(text).font(DK.Font.micro.bold()).foregroundStyle(DK.Text.secondary).accessibilityAddTraits(.isHeader)
    }

    // MARK: Verfügbar

    private var availableColumn: some View {
        let shown = filteredAvailable
        return VStack(spacing: 0) {
            HStack(spacing: DK.Space.s) {
                paneTitle(L("Vorschläge (\(shown.count))"))
                Spacer()
                if !shown.isEmpty {
                    Button("Alle +") { add(shown) }
                        .controlSize(.mini)
                        .help(Tip.Photobook.pickAddAll)
                }
            }
            .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
            TextField("Filtern (z. B. Madeira) …", text: $searchText)
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .padding(.horizontal, DK.Space.m).padding(.bottom, DK.Space.s)
            Divider().overlay(DK.Line.separator)
            if shown.isEmpty {
                Text("Keine weiteren passenden Vorschläge")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown, id: \.self, selection: $leftSelection) { url in
                    SourceFolderLabel(url: url, peers: available, subtitle: url.deletingLastPathComponent().lastPathComponent,
                                      tint: DK.Text.secondary)
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            add(leftSelection.contains(url) ? Array(leftSelection) : [url])
                        })
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity)
    }

    private var moveButtons: some View {
        VStack(spacing: DK.Space.s) {
            Spacer()
            Button { add(filteredAvailable.filter { leftSelection.contains($0) }) } label: {
                Image(systemName: "plus").frame(width: 24, height: 22)
            }
            .buttonStyle(.bordered)
            .disabled(leftSelection.isEmpty)
            .help(Tip.Photobook.pickAdd)
            .accessibilityLabel("Ausgewählte Ordner hinzufügen")
            Button { remove(rightSelection) } label: {
                Image(systemName: "minus").frame(width: 24, height: 22)
            }
            .buttonStyle(.bordered)
            .disabled(rightSelection.isEmpty)
            .help(Tip.Photobook.pickRemove)
            .accessibilityLabel("Ausgewählte Ordner entfernen oder ausschließen")
            Spacer()
        }
        .padding(.horizontal, DK.Space.s)
    }

    // MARK: Im Projekt

    private var includedPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: DK.Space.s) {
                paneTitle(L("Im Projekt (\(working.sources.count))"))
                Spacer()
                if !working.sources.isEmpty {
                    if available.isEmpty, !rightSelection.isEmpty {
                        Button("Entfernen") { remove(rightSelection) }
                            .controlSize(.small)
                            .help(Tip.Photobook.pickRemove)
                    }
                    Button("Ordner hinzufügen …", systemImage: "folder.badge.plus", action: pickExternalFolders)
                        .controlSize(.small)
                        .help(Tip.Photobook.addSource)
                }
            }
            .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
            Divider().overlay(DK.Line.separator)
            if working.sources.isEmpty {
                DKEmptyState(symbol: "folder.badge.plus", title: L("Noch keine Ordner gewählt"),
                             message: available.isEmpty
                                ? L("Einen oder mehrere Ordner wählen oder aus dem Finder hierher ziehen.")
                                : L("Ordner wählen, aus dem Finder hierher ziehen oder links einen Vorschlag doppelklicken."),
                             action: (L("Ordner wählen …"), pickExternalFolders))
            } else {
                List(selection: $rightSelection) {
                    ForEach(working.sources, id: \.self) { url in
                        SourceRow(url: url, isOpen: rules.includesSubfolders && working.sources.count <= Self.openLimit,
                                  counts: counts, rules: rules, working: $working)
                    }
                }
                .listStyle(.inset)
                .onDeleteCommand { remove(rightSelection) }
            }
        }
        .frame(maxHeight: .infinity)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DK.Radius.control).stroke(DK.State.accent, lineWidth: DK.Size.borderThick)
            }
        }
        .onDrop(of: FolderDrop.types, isTargeted: $isDropTargeted) { providers in
            FolderDrop.load(providers) { add($0) }
        }
    }

    // MARK: Ausgeschlossen

    private var excludedPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: DK.Space.s) {
                paneTitle(L("Ausgeschlossen (\(working.excluded.count))"))
                Spacer()
                if working.excluded.count > 1 {
                    Button("Alle wieder aufnehmen") { working.includeAll() }
                        .controlSize(.mini)
                        .help(Tip.Photobook.excludeReset)
                }
            }
            .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
            Divider().overlay(DK.Line.separator)
            if working.excluded.isEmpty {
                Text("Nichts ausgeschlossen").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .padding(DK.Space.m)
            } else {
                let urls = working.excludedURLs
                List(urls, id: \.self) { url in
                    HStack(spacing: DK.Space.s) {
                        SourceFolderLabel(url: url, peers: urls, subtitle: url.deletingLastPathComponent().path,
                                          tint: DK.Text.tertiary, symbol: "folder.badge.minus")
                        Spacer(minLength: DK.Space.s)
                        SourceFolderCount(count: counts[url.path])
                        Button("Aufnehmen") { working.setExcluded(url.path, false) }
                            .controlSize(.mini)
                            .help(Tip.Photobook.excludeUndo)
                            .accessibilityLabel("\(url.lastPathComponent) wieder aufnehmen")
                    }
                }
                .listStyle(.inset)
                .frame(height: 150)
            }
        }
    }

    // MARK: Aktionen

    private func add(_ urls: [URL]) {
        working.add(urls)
        leftSelection.subtract(urls)
    }

    private func remove(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        working.remove(urls)
        rightSelection.subtract(urls)
    }

    /// Finder-Dialog für beliebige Ordner (z. B. Handyfotos); das Fenster ist modal und liest nichts selbst ein.
    private func pickExternalFolders() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = true
        p.prompt = L("Hinzufügen")
        p.message = L("Sitzungen oder Ordner wählen (⇧/⌘ für mehrere)")
        if p.runModal() == .OK { add(p.urls) }
    }
}

// MARK: - Zeilen

private struct SourceFolderLabel: View {
    let url: URL
    let peers: [URL]
    let subtitle: String
    let tint: Color
    var symbol = "folder.fill"

    var body: some View {
        HStack(spacing: DK.Space.s) {
            Image(systemName: symbol).font(DK.Font.micro).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(FolderDisplayNames.label(for: url, peers: peers)).font(DK.Font.body).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(DK.Font.micro).foregroundStyle(DK.Text.tertiary)
                    .lineLimit(1).truncationMode(.head)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help(url.path)
    }
}

private struct SourceFolderCount: View {
    let count: Int?
    var body: some View {
        if let count {
            Text(verbatim: String(count)).font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                .accessibilityLabel(CalendarUIText.count(count, L("Foto"), L("Fotos")))
        }
    }
}

/// „2 ausgeschlossen“ an einem Ordner, der nur zum Teil zählt.
private struct PartlyExcludedNote: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text("\(count) ausgeschlossen").font(DK.Font.micro).foregroundStyle(DK.Text.secondary).lineLimit(1).fixedSize()
        }
    }
}

/// Eine Quelle des Projekts mit ihren Unterordnern.
private struct SourceRow: View {
    let url: URL
    let counts: [String: Int]
    let rules: SourceFolderRules
    @Binding var working: ProjectSources
    @State private var isOpen: Bool

    init(url: URL, isOpen: Bool, counts: [String: Int], rules: SourceFolderRules, working: Binding<ProjectSources>) {
        self.url = url
        self.counts = counts
        self.rules = rules
        _working = working
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        // Nur wenn sich zwei Quellen überlappen, kann eine ganze Quelle ausgeschlossen sein.
        let isExcluded = working.isExcluded(url.path)
        DisclosureGroup(isExpanded: $isOpen) {
            if isOpen { SubfolderRows(parent: url, parentExcluded: isExcluded, counts: counts, rules: rules, working: $working) }
        } label: {
            HStack(spacing: DK.Space.s) {
                SourceFolderLabel(url: url, peers: working.sources, subtitle: url.path, tint: isExcluded ? DK.Text.tertiary : DK.State.accent)
                Spacer(minLength: DK.Space.s)
                if isExcluded {
                    Text("ausgeschlossen").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                } else {
                    PartlyExcludedNote(count: working.excludedBelow(url.path).count)
                    SourceFolderCount(count: working.includedCount(url.path, counts: counts))
                }
            }
        }
    }
}

/// Unterordner eines Ordners; gelesen wird erst beim Aufklappen und im Hintergrund.
private struct SubfolderRows: View {
    let parent: URL
    let parentExcluded: Bool
    let counts: [String: Int]
    let rules: SourceFolderRules
    @Binding var working: ProjectSources
    @State private var folders: [URL]?
    @State private var isReadable = true

    var body: some View {
        Group {
            if !rules.includesSubfolders {
                note(L("„Unterordner einbeziehen“ ist ausgeschaltet"))
            } else if !isReadable {
                note(L("Ordner nicht erreichbar"))
            } else if let folders {
                if folders.isEmpty { note(L("Keine Unterordner")) }
                ForEach(folders, id: \.self) { url in
                    SubfolderRow(url: url, parentExcluded: parentExcluded, counts: counts, rules: rules, working: $working)
                }
            } else {
                note(L("Ordner werden gelesen …"))
            }
        }
        .task(id: parent) {
            guard rules.includesSubfolders else { return }
            let dir = parent, list = rules.subfolders
            let found = await Task.detached(priority: .userInitiated) {
                FileManager.default.isReadableFile(atPath: dir.path) ? list(dir).map(\.standardizedFileURL) : nil
            }.value
            isReadable = found != nil
            folders = found
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(DK.Font.micro).foregroundStyle(DK.Text.secondary).selectionDisabled()
    }
}

private struct SubfolderRow: View {
    let url: URL
    let parentExcluded: Bool
    let counts: [String: Int]
    let rules: SourceFolderRules
    @Binding var working: ProjectSources
    @State private var isOpen = false

    var body: some View {
        if rules.skippedNames.contains(url.lastPathComponent.lowercased()) {
            HStack(spacing: DK.Space.s) {
                Text(url.lastPathComponent).font(DK.Font.body).foregroundStyle(DK.Text.secondary).lineLimit(1)
                Spacer(minLength: DK.Space.s)
                Text("wird übersprungen").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            .help(Tip.Wizard.skipTrashOutput)
            .selectionDisabled()
        } else {
            let isExcluded = parentExcluded || working.isExcluded(url.path)
            DisclosureGroup(isExpanded: $isOpen) {
                // Erst beim Aufklappen, sonst läse das Fenster den ganzen Baum.
                if isOpen { SubfolderRows(parent: url, parentExcluded: isExcluded, counts: counts, rules: rules, working: $working) }
            } label: {
                HStack(spacing: DK.Space.s) {
                    Toggle(isOn: Binding(get: { !isExcluded }, set: { working.setExcluded(url.path, !$0) })) {
                        Text(url.lastPathComponent).font(DK.Font.body).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(isExcluded ? DK.Text.secondary : DK.Text.primary)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(parentExcluded)
                    .help(Tip.Photobook.excludeToggle)
                    Spacer(minLength: DK.Space.s)
                    if !isExcluded { PartlyExcludedNote(count: working.excludedBelow(url.path).count) }
                    SourceFolderCount(count: isExcluded ? counts[url.path] : working.includedCount(url.path, counts: counts))
                }
            }
        }
    }
}

// MARK: - Inspektor und Kontextmenü

/// Ausgeschlossene Ordner in Kurzform unter den Quellen des Inspektors.
struct ExcludedFoldersNote: View {
    let folders: [URL]
    var body: some View {
        if !folders.isEmpty {
            Text("\(folders.count) ausgeschlossen: \(folders.map(\.lastPathComponent).joined(separator: ", "))")
                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .help(folders.map(\.path).joined(separator: "\n"))
        }
    }
}

/// Eintrag im Kontextmenü eines Projektfotos.
struct ExcludeFolderButton: View {
    let url: URL
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let model: PhotobookModel = browser.photobook
        if let folder = model.excludableFolder(of: url) {
            Button("Ordner „\(folder.lastPathComponent)“ ausschließen") {
                model.setExcludedFolders(model.projectSources.excludedURLs + [folder])
            }
            .help(Tip.Photobook.excludeFolder)
        }
    }
}
