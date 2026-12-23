import Foundation
import Observation
import PhotoSortCore

/// Sterne, Farbetikett und Stufen-Verschiebung (inkl. Auto-Weiter). Schreibzugriffe laufen im Hintergrund.
@Observable @MainActor
public final class RatingService {
    @ObservationIgnored private unowned let browser: BrowserModel

    init(browser: BrowserModel) {
        self.browser = browser
        writeRatings = { [weak browser] items in
            BrowserModel.persistQueue.async {
                var failed: [String] = []
                // Inzwischen gelöschte oder verschobene Fotos: kein verwaistes Sidecar anlegen.
                for (r, u) in items where FileManager.default.fileExists(atPath: u.path) {
                    do { try Library.setRating(r, for: u) } catch { failed.append(u.lastPathComponent) }
                }
                guard let first = failed.first else { return }
                let text = failed.count == 1 ? L("Bewertung von \(first) nicht gespeichert") : L("\(failed.count) Bewertungen nicht gespeichert")
                Task { @MainActor in browser?.announce(L("\(text): Die XMP-Datei ist nicht lesbar oder nicht beschreibbar.")) }
            }
        }
    }

    /// Ersetzbar für Tests (kein Schreiben ins Dateisystem).
    @ObservationIgnored var writeRatings: ([(Rating, URL)]) -> Void = { _ in }
    @ObservationIgnored var writeCardRatings: (CardRatings) -> Void = { cr in
        BrowserModel.persistQueue.async { StoreFile.saveReporting(L("Sterne der Karte")) { try cr.save() } }
    }

    /// Karte, die gerade nicht geöffnet ist: Stand von der Platte lesen, ändern, sichern.
    @ObservationIgnored var updateClosedCard: (_ id: String, _ stars: [String: Int?]) -> Void = { id, stars in
        BrowserModel.persistQueue.async {
            var cr = CardRatings(id: id)
            for (k, v) in stars { cr.restore(v, forKey: k) }
            StoreFile.saveReporting(L("Sterne der Karte")) { try cr.save() }
        }
    }

    /// Bewertungsstand genau der geänderten Fotos für ⌘Z. Vorher und Nachher werden beim Bewerten festgehalten und
    /// nicht erst beim Rückgängigmachen gelesen: Dann kann längst ein anderer Ordner geöffnet sein.
    enum Snapshot {
        case files([URL: Rating])
        /// Sterne je Kartenschlüssel; `nil` = kein Eintrag, es gilt die Kamera-Bewertung.
        case card(id: String, stars: [String: Int?])
    }

    private func infos(_ urls: [URL]) -> [URL: PhotoInfo] {
        let wanted = Set(urls)
        return Dictionary(browser.photos.filter { wanted.contains($0.url) }.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func fileSnapshot(_ urls: [URL]) -> Snapshot {
        let byURL = infos(urls)
        return .files(Dictionary(urls.map { u in
            (u, browser.ratingsByURL[u] ?? Rating(stars: byURL[u]?.embeddedRating ?? 0))
        }, uniquingKeysWith: { a, _ in a }))
    }

    /// Im Fotobuch ist der Ordner der Fotos oft nicht geöffnet: Dann erst den gespeicherten Stand lesen, sonst gingen
    /// Etikett und bisherige Sterne beim Schreiben und bei ⌘Z verloren.
    private func readStored(_ urls: [URL]) {
        let unknown = urls.filter { browser.ratingsByURL[$0] == nil }
        guard !unknown.isEmpty else { return }
        let open = infos(unknown)
        var stored: [URL: Rating] = [:]
        for u in unknown where open[u] == nil {
            stored[u] = Library.rating(for: PhotoInfo.read(u) ?? Library.placeholder(for: u))
        }
        if !stored.isEmpty { browser.ratingsByURL.merge(stored) { old, _ in old } }
    }

    /// Sterne und Etiketten stehen neben dem Foto. Ohne Laufwerk gingen sie still verloren.
    private static let needsVolume = L("Sterne und Etiketten werden neben dem Foto gespeichert und gehen erst wieder mit Laufwerk.")

    private func starsSnapshot(_ urls: [URL]) -> Snapshot {
        guard let cr = browser.cardRatings else { return fileSnapshot(urls) }
        let stars = infos(urls).values.map { (CardRatings.key($0), cr.stars($0)) }
        return .card(id: cr.id, stars: Dictionary(stars, uniquingKeysWith: { a, _ in a }))
    }

    /// Undo stellt `before` her; das Gegenstück (Redo) stellt `after` her.
    private func registerUndo(before: Snapshot, after: Snapshot, name: String) {
        browser.registerUndo(name) { model in
            model.ratings.registerUndo(before: after, after: before, name: name)
            model.ratings.restore(before)
            model.status = "\(model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")): \(name)"
        }
    }

    private func restore(_ snapshot: Snapshot) {
        switch snapshot {
        case .files(let map):
            guard browser.offline.requireVolumes(for: map.keys, Self.needsVolume) else { return }
            // Nur Fotos der geöffneten Quelle in der Anzeige ändern; geschrieben wird immer.
            let shown = infos(Array(map.keys))
            var all = browser.ratingsByURL
            for (u, r) in map where all[u] != nil || shown[u] != nil { all[u] = r }
            browser.ratingsByURL = all
            writeRatings(map.map { ($0.value, $0.key) })
        case .card(let id, let stars):
            if var cr = browser.cardRatings, cr.id == id {
                for (k, v) in stars { cr.restore(v, forKey: k) }
                browser.cardRatings = cr
                writeCardRatings(cr)
            } else {
                updateClosedCard(id, stars)
            }
        }
    }

    public func setStars(_ value: Int, for explicitTargets: [URL]? = nil, allowAutoAdvance: Bool = true) {
        let targets = explicitTargets ?? browser.selection.targets
        guard !targets.isEmpty else { return }
        if browser.cardRatings == nil {
            guard browser.offline.requireVolumes(for: targets, Self.needsVolume) else { return }
            readStored(targets)
        }
        let before = starsSnapshot(targets)
        if var cr = browser.cardRatings {
            let byURL = Dictionary(browser.photos.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
            for u in targets {
                if let info = byURL[u] { cr.set(value, for: info) }
            }
            writeCardRatings(cr)
            browser.cardRatings = cr
        } else {
            var map = browser.ratingsByURL
            var writes: [(Rating, URL)] = []
            for u in targets {
                var r = map[u] ?? Rating()
                r.stars = value
                map[u] = r
                writes.append((r, u))
            }
            browser.ratingsByURL = map
            writeRatings(writes)
        }
        let action = value == 0 ? L("Sterne entfernen") : value == 1 ? L("1 Stern") : L("\(value) Sterne")
        registerUndo(before: before, after: starsSnapshot(targets), name: "\(action) (\(BrowserModel.fotos(targets.count)))")
        if allowAutoAdvance && browser.autoAdvance && targets.count == 1 {
            browser.selection.move(1)
        }
    }

    public func setColorLabel(_ label: String?, for explicitTargets: [URL]? = nil, allowAutoAdvance: Bool = true) {
        let targets = explicitTargets ?? browser.selection.targets
        guard !targets.isEmpty, browser.offline.requireVolumes(for: targets, Self.needsVolume) else { return }
        if browser.cardRatings == nil { readStored(targets) }
        let before = fileSnapshot(targets)   // Etiketten liegen auch bei Karten in `ratingsByURL`
        let byURL = Dictionary(browser.photos.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        var map = browser.ratingsByURL
        var writes: [(Rating, URL)] = []
        for u in targets {
            var r = map[u] ?? Rating(stars: byURL[u]?.embeddedRating ?? 0)
            r.label = label
            map[u] = r
            writes.append((r, u))
        }
        browser.ratingsByURL = map
        writeRatings(writes)
        registerUndo(before: before, after: fileSnapshot(targets),
                     name: "\(label.map { L("Etikett „\(Rating.title(ofLabel: $0))“") } ?? L("Etikett entfernen")) (\(BrowserModel.fotos(targets.count)))")
        if let label {
            browser.status = L("Farbetikett „\(Rating.title(ofLabel: label))“ für \(targets.count) Aufnahme(n) gesetzt")
        } else {
            browser.status = L("Farbetikett für \(targets.count) Aufnahme(n) entfernt")
        }
        if allowAutoAdvance && browser.autoAdvance && targets.count == 1 {
            browser.selection.move(1)
        }
    }

    /// Verschiebt Auswahl bzw. fokussiertes Foto der aktiven Stufen-Sammlung direkt in die Zielstufe.
    public func moveTargetsToTier(_ tier: CurationTier, targets explicitTargets: [URL]? = nil) {
        guard case .collection(let sourceID) = browser.activeSource,
              let src = browser.collectionStore.collection(id: sourceID), src.groupName != nil, src.tier != nil else {
            browser.status = L("Stufen-Kürzel wirken nur in einer Vorauswahl-Sammlung (Must Have / Nice / Additional / Rest)")
            return
        }
        guard src.tier != tier else {
            browser.status = L("Bereits in „\(tier.title)“")
            return
        }
        let targets = explicitTargets ?? browser.selection.targets
        guard !targets.isEmpty else { return }
        let previous = browser.collectionStore
        var store = browser.collectionStore
        guard let result = store.moveToTier(targets, fromCollectionID: sourceID, tier: tier) else { return }
        browser.registerCollectionsUndo(
            previous: previous,
            name: L("\(BrowserModel.fotos(result.moved)) nach „\(tier.title)“ verschieben")
        )
        browser.saveCollections(store)
        browser.removePhotosFromCurrentView(Set(targets))
        browser.recalculateTotalSize(for: browser.photos)
        browser.announce(L("→ \(result.moved) Foto(s) nach „\(tier.title)“ verschoben (⌘Z rückgängig)"), undoable: true)
    }

    public func moveTargetsBetweenTiers(_ urls: [URL], fromCollectionID sourceID: UUID, promote: Bool) {
        let previous = browser.collectionStore
        var store = browser.collectionStore
        guard let result = store.moveBetweenTiers(urls, fromCollectionID: sourceID, promote: promote) else {
            browser.status = promote ? L("Bereits in der höchsten Stufe (Must Have)") : L("Bereits in der niedrigsten Stufe (Rest)")
            return
        }
        browser.registerCollectionsUndo(
            previous: previous,
            name: L("\(BrowserModel.fotos(result.moved)) nach „\(result.target.shortDisplayName)“ verschieben")
        )
        browser.saveCollections(store)
        if browser.activeSource == .collection(sourceID) {
            browser.removePhotosFromCurrentView(Set(urls))
            browser.recalculateTotalSize(for: browser.photos)
        }
        let arrow = promote ? "↑" : "↓"
        browser.announce(L("\(arrow) \(result.moved) Foto(s) nach „\(result.target.shortDisplayName)“ verschoben"), undoable: true)
    }

    /// Gruppenname der aktiven Fotobuch-Sammlung (nur dort ist der Stufentausch aktiv).
    var activePhotobookGroup: String? {
        // Im Arbeitsbereich Fotobuch gilt das geöffnete (gespeicherte) Projekt.
        if browser.workspace == .photobook, let g = browser.photobook?.selectedGroup { return g }
        guard case .collection(let id) = browser.activeSource,
              let c = browser.collectionStore.collection(id: id), c.tier != nil else { return nil }
        return c.groupName
    }

    /// ⌥⏎ im Vergleich: tauscht die Stufen zweier Fotos derselben Projekt-Gruppe (mit Undo „Stufen tauschen“).
    /// - Returns: `true`, wenn getauscht wurde.
    @discardableResult
    public func swapTiers(_ a: URL, _ b: URL) -> Bool {
        guard let group = activePhotobookGroup else {
            browser.status = L("Stufen tauschen gibt es nur in einer Fotobuch-Sammlung")
            return false
        }
        let previous = browser.collectionStore
        var store = browser.collectionStore
        guard let result = store.swapTiers(a, b, inGroup: group) else {
            browser.status = L("Stufen tauschen: beide Fotos müssen in verschiedenen Stufen liegen")
            return false
        }
        browser.registerCollectionsUndo(previous: previous, name: L("Stufen tauschen"))
        browser.saveCollections(store)
        browser.syncActiveCollection()
        browser.announce(L("Stufen getauscht: \(a.lastPathComponent) → \(result.tierOfA.title), ")
                         + "\(b.lastPathComponent) → \(result.tierOfB.title)", undoable: true)
        return true
    }

    /// Verschiebt Fotos eines Projekts (auch aus verschiedenen Stufen) in die Zielstufe – unabhängig von der
    /// aktiven Quelle (Arbeitsbereich Fotobuch, Drag & Drop zwischen Bändern). Ein Undo-Schritt für alles.
    /// Gibt die Anzahl verschobener Fotos zurück.
    @discardableResult
    public func moveToTier(_ tier: CurationTier, urls: [URL], inGroup group: String) -> Int {
        let previous = browser.collectionStore
        var store = browser.collectionStore
        var moved = 0
        for src in store.collections(inGroup: group) where src.tier != nil && src.tier != tier {
            let inSource = urls.filter { src.items.contains($0.standardizedFileURL.path) }
            guard !inSource.isEmpty,
                  let r = store.moveToTier(inSource, fromCollectionID: src.id, tier: tier) else { continue }
            moved += r.moved
        }
        guard moved > 0 else { return 0 }
        browser.registerCollectionsUndo(
            previous: previous,
            name: L("\(BrowserModel.fotos(moved)) nach „\(tier.title)“ verschieben")
        )
        browser.saveCollections(store)
        browser.syncActiveCollection()
        browser.announce(L("→ \(moved) Foto(s) nach „\(tier.title)“ verschoben"), undoable: true)
        return moved
    }

    // MARK: Jahreskalender

    /// Ändert ein gespeichertes Kalenderprojekt als einen Undo-Schritt. `false`, wenn sich nichts geändert hat.
    @discardableResult
    func changeCalendar(_ group: String, name: String, message: String, _ change: (inout VirtualCollectionStore) -> Void) -> Bool {
        let previous = browser.collectionStore
        var store = previous
        change(&store)
        guard store != previous else { return false }
        browser.registerCollectionsUndo(previous: previous, name: name)
        browser.saveCollections(store)
        browser.reloadActiveCollection(inGroup: group, previous: previous)
        browser.announce(message, undoable: true)
        return true
    }
}
