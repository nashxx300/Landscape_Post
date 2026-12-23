import AppKit
import Foundation
import PhotoSortCore

/// Findet installierte Bildprogramme.
public enum ExternalEditorLauncher {
    /// Neueste passende App im Programme-Ordner, sonst über die App-Kennung.
    public static func locate(_ editor: ExternalEditor) -> URL? {
        let fm = FileManager.default
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let names = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter(editor.matchesAppName)
            // Version 10 vor Version 9.
            if let best = names.max(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                return URL(fileURLWithPath: dir).appending(path: best)
            }
        }
        for id in editor.bundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return nil
    }
}

extension BrowserModel {
    // MARK: Übergeben

    /// Ablage ▸ Bearbeiten mit: Auswahl (sonst das fokussierte Foto) im Programm öffnen und den Export erwarten.
    public func editSelection(with editor: ExternalEditor) {
        var urls = selection.targets
        if urls.isEmpty, let focus = selection.focus { urls = [focus] }
        edit(urls, with: editor)
    }

    public func edit(_ targets: [URL], with editor: ExternalEditor) {
        let originals = landscapePostURLs(for: targets).filter { !MediaTypes.isVideo($0) }
        guard !originals.isEmpty else {
            status = L("Zuerst ein Foto auswählen, dann mit \(editor.title) bearbeiten")
            return
        }
        guard let app = ExternalEditorLauncher.locate(editor) else {
            announce(Tip.EditWith.notInstalled(editor.title))
            return
        }
        let fm = FileManager.default
        let now = Date()
        var store = editVariants
        var outputs: [URL] = []
        for o in originals {
            let out = outputFolder(for: o)
            try? fm.createDirectory(at: out, withIntermediateDirectories: true)
            if !outputs.contains(out) { outputs.append(out) }
            store.begin(o, editor: editor, folders: EditVariantStore.watchFolders(for: o, output: out), at: now)
        }
        editVariants = store
        persistEditVariants(store)
        startEditWatch()

        // Den Zielordner für den Export-Dialog bereitlegen (dort ⌘⇧G, ⌘V).
        if let out = outputs.first {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(out.path, forType: .string)
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(originals, withApplicationAt: app, configuration: cfg) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.announce(L("\(editor.title) konnte nicht geöffnet werden: \(error.localizedDescription)"))
                } else {
                    self.announce(Self.editStartedMessage(editor, count: originals.count, output: outputs.first))
                }
            }
        }
    }

    nonisolated static func editStartedMessage(_ editor: ExternalEditor, count: Int, output: URL?) -> String {
        let what = count == 1 ? L("Foto").capitalized : BrowserModel.fotos(count)
        let folder = output.map { L("„\($0.lastPathComponent)“") } ?? "Output"
        return L("\(what) in \(editor.title) geöffnet. Dort in den Ordner \(folder) exportieren, ")
            + L("Photo_sort legt das Ergebnis dann zum Original. Der Pfad liegt in der Zwischenablage.")
    }

    /// Output der geöffneten Sitzung, wenn das Original darin liegt; sonst ein Output-Ordner beim Original.
    func outputFolder(for original: URL) -> URL {
        if let s = session {
            let root = s.root.standardizedFileURL.path
            if original.standardizedFileURL.path.hasPrefix(root + "/") { return s.url(.output) }
        }
        return EditVariantStore.outputFolder(for: original) { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Beobachten

    /// Sucht nach Exporten: sofort beim Zurückwechseln zu Photo_sort und, solange eine Übergabe jünger als eine Stunde
    /// ist, alle paar Sekunden (falls Photo_sort daneben sichtbar bleibt). Ältere Übergaben nur beim Zurückwechseln,
    /// damit große Ordner auf dem NAS nicht ständig gelesen werden.
    func startEditWatch() {
        if editActivationObserver == nil {
            editActivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scanForEditedVariants() }
            }
        }
        guard editVariants.hasPending else { return }
        scanForEditedVariants()
        guard editWatchTimer == nil, hasRecentEdit else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.hasRecentEdit { self.scanForEditedVariants() } else { self.stopEditWatch() }
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        editWatchTimer = timer
    }

    private var hasRecentEdit: Bool {
        editVariants.pending.contains { Date().timeIntervalSince($0.started) < 3600 }
    }

    func stopEditWatch() {
        editWatchTimer?.invalidate()
        editWatchTimer = nil
    }

    func scanForEditedVariants() {
        guard !editWatchScanning else { return }
        var store = editVariants
        store.expire(now: Date())
        guard store.hasPending else {
            if store != editVariants { editVariants = store; persistEditVariants(store) }
            stopEditWatch()
            return
        }
        editWatchScanning = true
        let folders = Set(store.pending.flatMap(\.folders))
        Task {
            let found = await Task.detached(priority: .utility) { Self.listFiles(in: folders) }.value
            editWatchScanning = false
            adoptEditedVariants(found)
        }
    }

    nonisolated static func listFiles(in folders: Set<String>) -> [EditVariantStore.FoundFile] {
        let fm = FileManager.default
        var out: [EditVariantStore.FoundFile] = []
        for dir in folders {
            let items = (try? fm.contentsOfDirectory(at: URL(filePath: dir, directoryHint: .isDirectory),
                                                     includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                     options: [.skipsHiddenFiles])) ?? []
            for u in items {
                guard EditVariantStore.variantExtensions.contains(u.pathExtension.lowercased()),
                      let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      v.isRegularFile == true, let m = v.contentModificationDate else { continue }
                out.append(.init(url: URL(filePath: u.path), modified: m))
            }
        }
        return out
    }

    /// Nimmt gefundene Exporte als Varianten auf: Sterne und Farbe vom Original, ins Raster unter das Original.
    func adoptEditedVariants(_ found: [EditVariantStore.FoundFile]) {
        var store = editVariants
        store.expire(now: Date())
        // Noch in Arbeit: Programme schreiben große Dateien in Etappen; erst übernehmen, wenn sie 2 s ruht.
        let settled = found.filter { Date().timeIntervalSince($0.modified) > 2 }
        let adopted = store.adopt(settled, at: Date())
        if store != editVariants {
            editVariants = store
            persistEditVariants(store)
        }
        if !store.hasPending { stopEditWatch() }
        guard !adopted.isEmpty else { return }

        let loaded = Dictionary(photos.map { ($0.url.standardizedFileURL.path, $0.url) }, uniquingKeysWith: { a, _ in a })
        var writes: [(Rating, URL)] = []
        var toShow: [URL] = []
        var stacks: [URL] = []
        for (variant, link) in adopted {
            let original = loaded[link.original] ?? URL(filePath: link.original)
            if let r = ratingsByURL[original] ?? Library.fastStubs(for: [original]).first.map(Library.rating(for:)),
               r.stars != 0 || r.label != nil {
                writes.append((r, variant))
            }
            if loaded[link.original] != nil, loaded[variant.standardizedFileURL.path] == nil {
                toShow.append(variant)
                stacks.append(original)
            }
        }
        if !writes.isEmpty { ratings.writeRatings(writes) }
        let newRatings = writes
        Task {
            let infos = toShow.isEmpty ? [] : await Task.detached(priority: .userInitiated) { Library.scan(toShow) }.value
            batch {
                for (r, u) in newRatings { ratingsByURL[u] = r }
                let known = Set(photos.map { $0.url.standardizedFileURL.path })
                photos += infos.filter { !known.contains($0.url.standardizedFileURL.path) }
            }
        }
        let first = adopted[0]
        let message = adopted.count == 1
            ? L("\(first.variant.lastPathComponent) aus \(first.link.editor.title) als Variante übernommen")
            : L("\(adopted.count) Bearbeitungen als Varianten übernommen")
        toasts.show(message, actionTitle: stacks.isEmpty ? nil : L("Zeigen")) { [weak self] in
            guard let self else { return }
            expandedVariantStacks.formUnion(stacks)
            if let v = toShow.first { selection.select(only: v) }
        }
        status = message
    }

    // MARK: Stapel

    /// Einmalige Momentaufnahme für das Laden im Hintergrund: Original (Pfad) → Varianten.
    func variantSnapshot() -> [String: [URL]] {
        Dictionary(editVariants.variantsByOriginal.map { ($0.key.standardizedFileURL.path, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    /// Ergänzt geladene Fotos um ihre Varianten, auch wenn diese in einem anderen Ordner liegen (Output).
    nonisolated static func addingVariants(_ stubs: [PhotoInfo], _ variants: [String: [URL]]) -> [PhotoInfo] {
        guard !variants.isEmpty else { return stubs }
        let fm = FileManager.default
        var seen = Set(stubs.map { $0.url.standardizedFileURL.path })
        var extra: [URL] = []
        for p in stubs {
            for v in variants[p.url.standardizedFileURL.path] ?? []
            where seen.insert(v.standardizedFileURL.path).inserted && fm.fileExists(atPath: v.path) {
                extra.append(v)
            }
        }
        return extra.isEmpty ? stubs : stubs + Library.fastStubs(for: extra)
    }

    /// Varianten hinter ihr Original legen und zugeklappte ausblenden.
    func arrangeVariantStacks(_ list: [PhotoInfo]) -> [PhotoInfo] {
        guard !editVariants.links.isEmpty else {
            if !variantStackCounts.isEmpty { variantStackCounts = [:] }
            return list
        }
        let byPath = Dictionary(list.map { ($0.url.standardizedFileURL.path, $0.url) }, uniquingKeysWith: { a, _ in a })
        var originalOf: [URL: URL] = [:]
        for p in list {
            if let l = editVariants.link(of: p.url), let o = byPath[l.original] { originalOf[p.url] = o }
        }
        let r = VariantStacks.arrange(list.map(\.url), originalOf: originalOf, expanded: expandedVariantStacks)
        if variantStackCounts != r.counts { variantStackCounts = r.counts }
        guard r.order.count != list.count || r.order != list.map(\.url) else { return list }
        let info = Dictionary(list.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        return r.order.compactMap { info[$0] }
    }

    /// Original zu einem Foto im Raster (das Foto selbst, wenn es keine Variante ist).
    func stackOriginal(of url: URL) -> URL {
        guard let l = editVariants.link(of: url) else { return url }
        return photos.first { $0.url.standardizedFileURL.path == l.original }?.url ?? url
    }

    /// Stapel des Fotos auf- oder zuklappen; beim Zuklappen rückt die Auswahl auf das Original.
    public func toggleVariantStack(_ url: URL) {
        let original = stackOriginal(of: url)
        guard variantStackCounts[original] != nil else { return }
        if expandedVariantStacks.contains(original) {
            expandedVariantStacks.remove(original)
            if original != url || selection.focus.map({ editVariants.link(of: $0) != nil }) == true {
                selection.select(only: original)
            }
        } else {
            expandedVariantStacks.insert(original)
        }
    }

    /// Kurztext für die Zelle einer Variante.
    func variantEditorTitle(_ url: URL) -> String? { editVariants.link(of: url)?.editor.title }
}
