import Foundation

/// Rangstufe innerhalb eines automatisch erstellten Vorauswahl-/Fotobuch-Projekts.
public enum CurationTier: String, Codable, CaseIterable, Sendable, Comparable {
    case mustHave
    case nice
    case additional
    case rest

    public var rank: Int {
        switch self {
        case .mustHave: 0
        case .nice: 1
        case .additional: 2
        case .rest: 3
        }
    }

    public static func < (lhs: CurationTier, rhs: CurationTier) -> Bool {
        lhs.rank < rhs.rank
    }

    public var title: String {
        switch self {
        case .mustHave: "Must Have"
        case .nice: "Nice"
        case .additional: "Additional"
        case .rest: "Rest"
        }
    }

    /// Deutsche Namen einer Testfassung vom Dezember 2026; sie können in gespeicherten Stufen-Sammlungen stehen.
    var trialTitle: String {
        switch self {
        case .mustHave: "Unbedingt"
        case .nice: "Gut"
        case .additional: "Reserve"
        case .rest: "Rest"
        }
    }

    public var symbol: String {
        switch self {
        case .mustHave: "star.fill"
        case .nice: "hand.thumbsup.fill"
        case .additional: "plus.circle.fill"
        case .rest: "tray.fill"
        }
    }

    /// Nächsthöhere Stufe (z. B. Nice → Must Have), oder `nil` wenn bereits Must Have.
    public var promoted: CurationTier? {
        switch self {
        case .mustHave: nil
        case .nice: .mustHave
        case .additional: .nice
        case .rest: .additional
        }
    }

    /// Nächsttiefere Stufe (z. B. Must Have → Nice), oder `nil` wenn bereits Rest.
    public var demoted: CurationTier? {
        switch self {
        case .mustHave: .nice
        case .nice: .additional
        case .additional: .rest
        case .rest: nil
        }
    }
}

/// Virtuelle Sammlung / Projekt (z. B. „Fotobuch Madeira“).
/// Verweist nur auf bestehende Dateien in beliebigen Ordnern, ohne Originale zu verschieben oder zu kopieren.
public struct VirtualCollection: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var created: Date
    /// Standardisierte Dateipfade in gewählter Reihenfolge.
    public var items: [String]
    /// Optionaler Gruppenname (z. B. „Madeira 2026“) für zusammengehörige Vorauswahl-Sammlungen.
    public var groupName: String?
    /// Optionale Rangstufe (Must Have / Nice / Additional / Rest) innerhalb von `groupName`.
    public var tier: CurationTier?

    public init(
        id: UUID = UUID(),
        name: String,
        created: Date = Date(),
        items: [String] = [],
        groupName: String? = nil,
        tier: CurationTier? = nil
    ) {
        self.id = id
        self.name = name
        self.created = created
        self.items = items
        self.groupName = groupName
        self.tier = tier
    }

    /// Anzeigename innerhalb einer Gruppe (kurz) bzw. eigenständig.
    public var shortDisplayName: String {
        if let tier, groupName != nil {
            return tier.title
        }
        return name
    }

    /// Datei-URLs der Einträge. Ohne Dateisystem-Zugriff (wichtig bei Netzlaufwerken:
    /// `URL(fileURLWithPath:)` würde für jede Datei per `stat` prüfen, ob es ein Ordner ist).
    public var urls: [URL] {
        items.map { URL(filePath: $0, directoryHint: .notDirectory).standardizedFileURL }
    }

    /// ⚠️ Greift für jede Datei aufs Dateisystem zu – nicht auf dem Main-Thread verwenden.
    public var existingURLs: [URL] {
        let fm = FileManager.default
        return urls.filter { fm.fileExists(atPath: $0.path) }
    }

    /// ⚠️ Greift für jede Datei aufs Dateisystem zu – nicht auf dem Main-Thread verwenden.
    public var missingCount: Int {
        let fm = FileManager.default
        return items.filter { !fm.fileExists(atPath: $0) }.count
    }

    /// Eindeutige Quellordner der enthaltenen Aufnahmen (reine String-Operation, kein Dateisystem-Zugriff).
    public var sourceFolders: [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        for p in items {
            let dir = (p as NSString).deletingLastPathComponent
            if seen.insert(dir).inserted {
                out.append(URL(filePath: dir, directoryHint: .isDirectory).standardizedFileURL)
            }
        }
        return out
    }

    public func contains(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return items.contains(p)
    }
}

/// Gespeicherte Assistenten-Einstellungen eines Vorauswahl-Projekts (für „Projekt bearbeiten …“).
public struct CurationGroupSettings: Codable, Equatable, Sendable {
    /// Im Assistenten gewählte Quellordner (Standard-Pfade).
    public var folders: [String]
    public var options: CurationOptions
    public var skipSessionTrashAndOutput: Bool
    /// Nur bei Jahreskalender-Projekten gesetzt (optional, damit ältere `collections.json` lesbar bleiben).
    public var calendar: CalendarSettings?
    /// Fotobuch: Ordner in den Quellen, deren Fotos nicht zählen (Standard-Pfade, optional wie `calendar`).
    /// Beim Jahreskalender stehen sie in `CalendarSettings.excludedFolders`.
    public var excludedFolders: [String]?

    public init(folders: [URL], options: CurationOptions, skipSessionTrashAndOutput: Bool = true, calendar: CalendarSettings? = nil,
                excludedFolders: [URL] = []) {
        self.calendar = calendar
        self.excludedFolders = excludedFolders.isEmpty ? nil : excludedFolders.map { $0.standardizedFileURL.path }
        self.folders = folders.map { $0.standardizedFileURL.path }
        self.options = options
        self.skipSessionTrashAndOutput = skipSessionTrashAndOutput
    }

    public var folderURLs: [URL] {
        folders.map { URL(filePath: $0, directoryHint: .isDirectory).standardizedFileURL }
    }
}

/// Zentraler, sitzungsunabhängiger Speicher für virtuelle Sammlungen (`collections.json`).
public struct VirtualCollectionStore: Codable, Equatable, Sendable {
    public var collections: [VirtualCollection]
    public var targetCollectionID: UUID?
    /// Assistenten-Einstellungen je Projekt-Gruppe (optional, damit ältere `collections.json` lesbar bleiben).
    public var groupSettings: [String: CurationGroupSettings]?
    /// Geführter Durchgang je Projekt: Dateipfad → Stufe, in der das Foto bestätigt wurde. Offen ist ein Foto, solange
    /// hier nicht seine aktuelle Stufe steht (optional wie `groupSettings`).
    public var groupReview: [String: [String: CurationTier]]?
    /// Projekte mit Vorschauen auf dem Mac (optional wie `groupSettings`).
    public var offlineGroups: [String]?

    public init(collections: [VirtualCollection] = [], targetCollectionID: UUID? = nil) {
        self.collections = collections
        self.targetCollectionID = targetCollectionID
    }

    public func settings(forGroup group: String) -> CurationGroupSettings? {
        groupSettings?[group]
    }

    public mutating func setSettings(_ settings: CurationGroupSettings?, forGroup group: String) {
        var all = groupSettings ?? [:]
        all[group] = settings
        groupSettings = all.isEmpty ? nil : all
    }

    public func isOffline(group: String) -> Bool { offlineGroups?.contains(group) == true }

    public mutating func setOffline(_ on: Bool, group: String) {
        var all = Set(offlineGroups ?? [])
        if on { all.insert(group) } else { all.remove(group) }
        offlineGroups = all.isEmpty ? nil : all.sorted()
    }

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Photo_sort", isDirectory: true)
            .appendingPathComponent("collections.json")
    }

    public static func load(from url: URL = defaultURL) -> VirtualCollectionStore {
        guard var store = StoreFile.load(VirtualCollectionStore.self, from: url) else { return VirtualCollectionStore() }
        store.adoptTierTitles()
        return store
    }

    /// Stufen-Sammlungen aus der Testfassung („Reise – Unbedingt“) auf die gültigen Stufennamen umstellen.
    mutating func adoptTierTitles() {
        for i in collections.indices {
            guard let tier = collections[i].tier, let group = collections[i].groupName,
                  collections[i].name == "\(group) – \(tier.trialTitle)" else { continue }
            collections[i].name = "\(group) – \(tier.title)"
        }
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try StoreFile.write(enc.encode(self), to: url)
        NotificationCenter.default.post(name: .photoSortCollectionsChanged, object: nil)
    }

    /// Alle Dateipfade, die in mindestens einer Sammlung enthalten sind (für schnelle Grid-Badges).
    public var allContainedPaths: Set<String> {
        var set = Set<String>()
        for c in collections {
            set.formUnion(c.items)
        }
        return set
    }

    /// Index Dateipfad → Namen der Sammlungen, die ihn enthalten (für O(1)-Lookups im Raster).
    public var membershipIndex: [String: [String]] {
        var index: [String: [String]] = [:]
        for c in collections {
            for p in c.items {
                index[p, default: []].append(c.name)
            }
        }
        return index
    }

    public func collection(id: UUID) -> VirtualCollection? {
        collections.first { $0.id == id }
    }

    public func collections(containing url: URL) -> [VirtualCollection] {
        let p = url.standardizedFileURL.path
        return collections.filter { $0.items.contains(p) }
    }

    public func contains(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return collections.contains { $0.items.contains(p) }
    }

    @discardableResult
    public mutating func create(name: String, initialFiles: [URL] = []) -> VirtualCollection {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = clean.isEmpty ? L("Neue Sammlung") : clean
        var seen = Set<String>()
        let paths = initialFiles.map { $0.standardizedFileURL.path }.filter { seen.insert($0).inserted }
        let c = VirtualCollection(name: finalName, items: paths)
        collections.append(c)
        if targetCollectionID == nil {
            targetCollectionID = c.id
        }
        return c
    }

    public mutating func rename(id: UUID, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[idx].name = clean
    }

    public mutating func delete(id: UUID) {
        collections.removeAll { $0.id == id }
        if targetCollectionID == id {
            targetCollectionID = collections.first?.id
        }
    }

    @discardableResult
    public mutating func add(_ urls: [URL], to id: UUID) -> Int {
        guard let idx = collections.firstIndex(where: { $0.id == id }) else { return 0 }
        var existing = Set(collections[idx].items)
        var added = 0
        for u in urls {
            let p = u.standardizedFileURL.path
            if existing.insert(p).inserted {
                collections[idx].items.append(p)
                added += 1
            }
        }
        return added
    }

    @discardableResult
    public mutating func remove(_ urls: [URL], from id: UUID) -> Int {
        guard let idx = collections.firstIndex(where: { $0.id == id }) else { return 0 }
        let removeSet = Set(urls.map { $0.standardizedFileURL.path })
        let before = collections[idx].items.count
        collections[idx].items.removeAll { removeSet.contains($0) }
        return before - collections[idx].items.count
    }

    /// Fügt das Bild zur Zielsammlung hinzu oder entfernt es, falls bereits enthalten.
    /// Gibt `true` zurück, wenn das Bild danach in der Sammlung enthalten ist.
    public mutating func toggle(_ url: URL, in id: UUID) -> Bool {
        guard let idx = collections.firstIndex(where: { $0.id == id }) else { return false }
        let p = url.standardizedFileURL.path
        if let existingIdx = collections[idx].items.firstIndex(of: p) {
            collections[idx].items.remove(at: existingIdx)
            return false
        } else {
            collections[idx].items.append(p)
            return true
        }
    }

    /// Aktualisiert Dateipfade in allen Sammlungen nach Umbenennen oder Verschieben einzelner Fotos.
    public mutating func remapFiles(_ mapping: [URL: URL]) {
        guard !mapping.isEmpty else { return }
        let pathMap = Dictionary(uniqueKeysWithValues: mapping.map { ($0.key.standardizedFileURL.path, $0.value.standardizedFileURL.path) })
        for i in collections.indices {
            collections[i].items = collections[i].items.map { pathMap[$0] ?? $0 }
        }
        remapReview { pathMap[$0] ?? $0 }
        remapSettings { pathMap[$0] ?? $0 }
    }

    /// Aktualisiert Dateipfade in allen Sammlungen nach Umbenennen oder Verschieben eines Ordners.
    public mutating func remapFolder(from oldURL: URL, to newURL: URL) {
        let oldPrefix = oldURL.standardizedFileURL.path + "/"
        let newPrefix = newURL.standardizedFileURL.path + "/"
        for i in collections.indices {
            collections[i].items = collections[i].items.map { p in
                if p.hasPrefix(oldPrefix) {
                    return newPrefix + String(p.dropFirst(oldPrefix.count))
                }
                return p
            }
        }
        let map: (String) -> String = { $0.hasPrefix(oldPrefix) ? newPrefix + String($0.dropFirst(oldPrefix.count)) : $0 }
        remapReview(map)
        // Quellordner stehen ohne Schrägstrich am Ende in den Einstellungen, der Ordner selbst zählt also mit.
        remapSettings { $0 + "/" == oldPrefix ? String(newPrefix.dropLast()) : map($0) }
    }

    // MARK: - Projekt-Gruppen & Stufen-Triage (Must Have / Nice / Additional / Rest)

    /// Eindeutige Gruppennamen in Reihenfolge ihres ersten Auftretens.
    public var groupNames: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for c in collections {
            if let g = c.groupName, !g.isEmpty, seen.insert(g).inserted {
                out.append(g)
            }
        }
        return out
    }

    /// Sammlungen ohne Projekt-Gruppe.
    public var ungroupedCollections: [VirtualCollection] {
        collections.filter { ($0.groupName ?? "").isEmpty }
    }

    /// Alle Sammlungen einer Projekt-Gruppe, sortiert nach Rangstufe.
    public func collections(inGroup group: String) -> [VirtualCollection] {
        collections
            .filter { $0.groupName == group }
            .sorted { ($0.tier?.rank ?? 99) < ($1.tier?.rank ?? 99) }
    }

    /// Legt die 4 Sammlungen (Must Have, Nice, Additional, Rest) einer Vorauswahl-Gruppe an
    /// (oder ersetzt eine gleichnamige bestehende Gruppe). Gibt die angelegten Sammlungen zurück.
    @discardableResult
    public mutating func createCurationGroup(
        name: String,
        tiers: [CurationTier: [URL]],
        replaceExisting: Bool = false
    ) -> [VirtualCollection] {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = clean.isEmpty ? L("Fotobuch-Vorauswahl") : clean
        if replaceExisting {
            collections.removeAll { $0.groupName == group }
            groupReview?[group] = nil
        }
        var created: [VirtualCollection] = []
        for tier in CurationTier.allCases {
            var seen = Set<String>()
            let paths = (tiers[tier] ?? []).map { $0.standardizedFileURL.path }.filter { seen.insert($0).inserted }
            let col = VirtualCollection(
                name: "\(group) – \(tier.title)",
                items: paths,
                groupName: group,
                tier: tier
            )
            collections.append(col)
            created.append(col)
        }
        if let first = created.first {
            targetCollectionID = first.id
        }
        return created
    }

    /// Benennt eine Projekt-Gruppe um (inkl. der Namen ihrer Stufen-Sammlungen und gespeicherter Einstellungen).
    /// Gibt `false` zurück, wenn der neue Name leer ist oder bereits von einer anderen Gruppe verwendet wird.
    @discardableResult
    public mutating func renameGroup(_ group: String, to newName: String) -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        guard clean != group else { return true }
        guard !groupNames.contains(clean) else { return false }
        for i in collections.indices where collections[i].groupName == group {
            collections[i].groupName = clean
            if let tier = collections[i].tier {
                collections[i].name = "\(clean) – \(tier.title)"
            }
        }
        if let settings = groupSettings?[group] {
            setSettings(nil, forGroup: group)
            setSettings(settings, forGroup: clean)
        }
        if let review = groupReview?.removeValue(forKey: group) { groupReview?[clean] = review }
        if isOffline(group: group) {
            setOffline(false, group: group)
            setOffline(true, group: clean)
        }
        return true
    }

    /// Löscht alle Sammlungen einer Projekt-Gruppe.
    public mutating func deleteGroup(_ group: String) {
        setSettings(nil, forGroup: group)
        groupReview?[group] = nil
        setOffline(false, group: group)
        collections.removeAll { $0.groupName == group }
        if let tid = targetCollectionID, !collections.contains(where: { $0.id == tid }) {
            targetCollectionID = collections.first?.id
        }
    }

    // MARK: Jahreskalender

    public func isCalendar(group: String) -> Bool { groupSettings?[group]?.calendar != nil }

    /// Führt Pfade in Kalenderprojekten und in Fotobüchern mit ausgeschlossenen Ordnern nach. Die Quellordner gehören dazu,
    /// weil `allFinishedFolders` und `excludedFolders` sich auf sie beziehen.
    private mutating func remapSettings(_ map: (String) -> String) {
        groupSettings = groupSettings?.mapValues { settings in
            guard settings.calendar != nil || settings.excludedFolders != nil else { return settings }
            var s = settings
            s.folders = s.folders.map(map)
            s.excludedFolders = s.excludedFolders?.map(map)
            guard var cal = s.calendar else { return s }
            cal.allFinishedFolders = cal.allFinishedFolders.map(map)
            cal.excludedFolders = cal.excludedFolders?.map(map)
            cal.assignedSlots = Dictionary(cal.assignedSlots.map { (map($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
            cal.photos = Dictionary(cal.photos.map { path, photo in
                var p = photo
                p.key = map(p.key)
                p.originalPath = p.originalPath.map(map)
                for i in p.versions.indices { p.versions[i].path = map(p.versions[i].path) }
                return (map(path), p)
            }, uniquingKeysWith: { _, new in new })
            s.calendar = cal
            return s
        }
    }

    /// Legt ein Foto auf ein Feld (0 = Titel, 1…12 = Monat) und nach Must Have; `nil` = wieder auf seinen Aufnahmemonat.
    /// Ein Monat nimmt mehrere Fotos auf; ein neues Titelbild schickt das alte in dessen Monat.
    public mutating func setCalendarSlot(_ slot: Int?, for url: URL, inGroup group: String) {
        guard slot.map(CalendarSlot.all.contains) ?? true, var s = settings(forGroup: group), var cal = s.calendar else { return }
        CalendarSettings.assign(url.standardizedFileURL.path, to: slot, in: &cal.assignedSlots, photos: cal.photos)
        if slot != nil {
            guard collections.contains(where: { $0.groupName == group && $0.tier == .mustHave }) else { return }
            place(url, in: .mustHave, settled: true, inGroup: group)
        }
        s.calendar = cal
        setSettings(s, forGroup: group)
    }

    /// Zeigt eine andere Fassung desselben Fotos; Stufe, Platz, Feld und Durchgang bleiben. Aktualisieren lässt sie stehen.
    /// Ohne Wirkung, wenn die Fassung nicht zum Foto gehört oder schon als eigenes Foto im Projekt steht.
    public mutating func chooseCalendarVersion(of url: URL, version: FinishedVersion, inGroup group: String) {
        let old = url.standardizedFileURL.path
        let new = version.path
        guard var s = settings(forGroup: group), var cal = s.calendar, var photo = cal.photos[old],
              photo.versions.contains(where: { $0.path == new }) else { return }
        if new != old {
            guard cal.photos[new] == nil, tier(of: version.url, inGroup: group) == nil else { return }
            for i in collections.indices where collections[i].groupName == group && collections[i].tier != nil {
                collections[i].items = collections[i].items.map { $0 == old ? new : $0 }
            }
            if let slot = cal.assignedSlots.removeValue(forKey: old) { cal.assignedSlots[new] = slot }
            cal.photos[old] = nil
            if let mark = groupReview?[group]?.removeValue(forKey: old) { groupReview?[group]?[new] = mark }
        }
        photo.versionPinned = true
        cal.photos[new] = photo
        s.calendar = cal
        setSettings(s, forGroup: group)
    }

    /// Übernimmt das Ergebnis von `CalendarRefresh.merge`. Dieses muss auf dem aktuellen Stand berechnet sein (nach der
    /// Suche, nicht davor), sonst gehen zwischenzeitliche Änderungen verloren.
    public mutating func applyCalendarRefresh(_ o: CalendarRefresh.Outcome, inGroup group: String) {
        guard var s = settings(forGroup: group), s.calendar != nil else { return }
        var tierOf: [String: CurationTier] = [:]
        for i in collections.indices where collections[i].groupName == group {
            guard let tier = collections[i].tier, let items = o.tiers[tier] else { continue }
            collections[i].items = items
            for p in items { tierOf[p] = tier }
        }
        if let marks = groupReview?[group] {
            var moved: [String: CurationTier] = [:]
            for (path, mark) in marks {
                let new = o.pathChanges[path] ?? path
                // Wurden zwei Einträge zu einem, gilt die Markierung, die zur Stufe passt.
                if moved[new] == nil || mark == tierOf[new] { moved[new] = mark }
            }
            groupReview?[group] = moved
        }
        s.calendar = o.settings
        setSettings(s, forGroup: group)
    }

    // MARK: Geführter Durchgang

    private mutating func remapReview(_ map: (String) -> String) {
        groupReview = groupReview?.mapValues { marks in
            Dictionary(marks.map { (map($0.key), $0.value) }, uniquingKeysWith: { _, new in new })
        }
    }

    /// Legt ein Foto in genau eine Stufe des Projekts. `settled`: gilt dort als entschieden, sonst wird es noch vorgelegt.
    public mutating func place(_ url: URL, in tier: CurationTier, settled: Bool, inGroup group: String) {
        guard let dst = collections.first(where: { $0.groupName == group && $0.tier == tier }) else { return }
        for c in collections where c.groupName == group && c.tier != nil && c.id != dst.id { remove([url], from: c.id) }
        add([url], to: dst.id)
        var all = groupReview ?? [:]
        all[group, default: [:]][url.standardizedFileURL.path] = settled ? tier : nil
        groupReview = all
    }

    /// Stufe noch einmal ganz vorlegen.
    public mutating func clearReview(tier: CurationTier, inGroup group: String) {
        guard let marks = groupReview?[group] else { return }
        groupReview?[group] = marks.filter { $0.value != tier }
    }

    public func mustHaveTarget(forGroup group: String) -> Int {
        (settings(forGroup: group)?.options ?? CurationOptions()).mustHaveCount
    }

    public mutating func setMustHaveTarget(_ n: Int, forGroup group: String) {
        var s = settings(forGroup: group) ?? CurationGroupSettings(
            folders: Array(Set(collections(inGroup: group).flatMap(\.sourceFolders))).sorted { $0.path < $1.path },
            options: CurationOptions())
        s.options.mustHaveCount = n
        setSettings(s, forGroup: group)
    }

    /// Stufen-Sammlung eines Fotos innerhalb einer Projekt-Gruppe.
    public func tierCollection(of url: URL, inGroup group: String) -> VirtualCollection? {
        collections.first { $0.groupName == group && $0.tier != nil && $0.contains(url) }
    }

    /// Stufe eines Fotos in einer Projekt-Gruppe (`nil`: in keiner Stufe).
    public func tier(of url: URL, inGroup group: String) -> CurationTier? {
        tierCollection(of: url, inGroup: group)?.tier
    }

    /// Tauscht die Stufen zweier Fotos derselben Projekt-Gruppe. `nil`, wenn eines in keiner Stufe liegt
    /// oder beide dieselbe Stufe haben (dann ist nichts zu tauschen).
    @discardableResult
    public mutating func swapTiers(_ a: URL, _ b: URL, inGroup group: String) -> (tierOfA: CurationTier, tierOfB: CurationTier)? {
        guard let ca = tierCollection(of: a, inGroup: group), let cb = tierCollection(of: b, inGroup: group),
              ca.id != cb.id, let ta = ca.tier, let tb = cb.tier else { return nil }
        remove([a], from: ca.id)
        remove([b], from: cb.id)
        add([a], to: cb.id)
        add([b], to: ca.id)
        return (tb, ta)
    }

    /// Verschiebt Fotos innerhalb derselben Projekt-Gruppe direkt in die angegebene Stufe.
    /// Gibt die Zielsammlung und die Anzahl verschobener Fotos zurück (`nil`, wenn nichts zu tun ist).
    @discardableResult
    public mutating func moveToTier(
        _ urls: [URL],
        fromCollectionID sourceID: UUID,
        tier: CurationTier
    ) -> (target: VirtualCollection, moved: Int)? {
        guard let src = collection(id: sourceID),
              let group = src.groupName,
              src.tier != tier,
              let dst = collections.first(where: { $0.groupName == group && $0.tier == tier }) else {
            return nil
        }
        let removed = remove(urls, from: sourceID)
        guard removed > 0 else { return nil }
        _ = add(urls, to: dst.id)
        return (collection(id: dst.id) ?? dst, removed)
    }

    /// Verschiebt Fotos innerhalb derselben Projekt-Gruppe um eine Stufe nach oben (`promote: true`)
    /// oder nach unten (`promote: false`). Gibt die Zielsammlung und die Anzahl verschobener Fotos zurück.
    @discardableResult
    public mutating func moveBetweenTiers(
        _ urls: [URL],
        fromCollectionID sourceID: UUID,
        promote: Bool
    ) -> (target: VirtualCollection, moved: Int)? {
        guard let src = collection(id: sourceID),
              let group = src.groupName,
              let currentTier = src.tier,
              let nextTier = promote ? currentTier.promoted : currentTier.demoted,
              let dst = collections.first(where: { $0.groupName == group && $0.tier == nextTier }) else {
            return nil
        }
        let removed = remove(urls, from: sourceID)
        guard removed > 0 else { return nil }
        _ = add(urls, to: dst.id)
        let updatedTarget = collection(id: dst.id) ?? dst
        return (updatedTarget, removed)
    }
}

public extension Notification.Name {
    static let photoSortCollectionsChanged = Notification.Name("photoSortCollectionsChanged")
}
