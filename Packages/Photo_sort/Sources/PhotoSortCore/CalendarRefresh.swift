import Foundation

/// „Aktualisieren“ eines Kalenderprojekts: neue Suche einarbeiten, ohne eine Entscheidung zu ändern
/// (docs/Konzept-Jahreskalender.md, Kapitel 7). Reine Funktionen, kein Dateizugriff.
public enum CalendarRefresh {
    public struct Outcome: Sendable {
        public var tiers: [CurationTier: [String]]
        public var settings: CalendarSettings
        /// Gezeigter Pfad alt → neu, z. B. für `groupReview`.
        public var pathChanges: [String: String]
        /// Neue Fotos (liegen im Rest).
        public var added: Int
        /// Auf eine größere oder die erste fertige Fassung umgestellt.
        public var upgraded: Int
        /// Im Projekt, aber nicht gefunden (Platte fehlt, Datei gelöscht).
        public var missing: Int
        /// Aus dem Projekt genommen, weil ihr Ordner ausgeschlossen ist.
        public var excluded = 0

        public init(tiers: [CurationTier: [String]], settings: CalendarSettings, pathChanges: [String: String] = [:],
                    added: Int = 0, upgraded: Int = 0, missing: Int = 0) {
            self.tiers = tiers
            self.settings = settings
            self.pathChanges = pathChanges
            self.added = added
            self.upgraded = upgraded
            self.missing = missing
        }
    }

    /// Nimmt Fotos aus ausgeschlossenen Ordnern aus dem Projekt. Ihre Angaben verschwinden mit, damit sie als neu
    /// wiederkommen, wenn der Ordner wieder zählt. Gibt es noch eine andere Fassung, wechselt `merge` auf diese.
    private static func withoutExcluded(scan: [FinishedPhoto], tiers: [CurationTier: [String]], settings: CalendarSettings)
        -> (tiers: [CurationTier: [String]], settings: CalendarSettings, count: Int) {
        guard let folders = settings.excludedFolders, !folders.isEmpty else { return (tiers, settings, 0) }
        func isExcluded(_ path: String) -> Bool { folders.contains { FinishedPhotoScanner.isInside(path, $0) } }
        let found = Set(scan.map(\.key))
        var s = settings
        var dropped = Set<String>()
        for path in Set(tiers.values.joined()) {
            let photo = settings.photos[path]
            if photo?.originalPath.map(isExcluded) ?? false || (isExcluded(path) && !(photo.map { found.contains($0.key) } ?? false)) {
                dropped.insert(path)
                s.photos[path] = nil
            } else if isExcluded(path) {
                s.photos[path]?.versionPinned = false
            }
        }
        s.assignedSlots = s.assignedSlots.filter { !dropped.contains($0.key) }
        return (tiers.mapValues { $0.filter { !dropped.contains($0) } }, s, dropped.count)
    }

    /// Wiedererkannt wird ein Foto am gezeigten Pfad, am Schlüssel oder an einer gemeinsamen Datei. Das letzte zählt, wenn
    /// eine Aufnahme dazukam oder fehlt und sich der Schlüssel deshalb geändert hat.
    /// Fotos in `settings.photos`, die in keiner Stufe liegen, hat der Nutzer entfernt: Sie kommen nicht wieder.
    public static func merge(scan: [FinishedPhoto], tiers: [CurationTier: [String]], settings: CalendarSettings) -> Outcome {
        let allowed = withoutExcluded(scan: scan, tiers: tiers, settings: settings)
        let tiers = allowed.tiers, settings = allowed.settings
        // Rang im Projekt: Stufe, dann mit Feld vor ohne, dann Platz. Entfernte Fotos haben keinen.
        let slotPaths = Set(settings.assignedSlots.keys)
        var place: [String: (Int, Int, Int)] = [:]
        for tier in CurationTier.allCases {
            for (i, p) in (tiers[tier] ?? []).enumerated() where place[p] == nil {
                place[p] = (tier.rank, slotPaths.contains(p) ? 0 : 1, i)
            }
        }
        // Von Hand ins Projekt gelegte Dateien haben noch keine Angaben, werden aber genauso wiedererkannt.
        var known = settings.photos
        for p in place.keys where known[p] == nil {
            known[p] = CalendarPhoto(FinishedPhoto(key: p, originalPath: nil, versions: [], date: nil, hasEXIFDate: false, stars: 0))
        }

        var scanByKey: [String: Int] = [:]
        var scanByFile: [String: Int] = [:]
        for (i, p) in scan.enumerated() {
            if scanByKey[p.key] == nil { scanByKey[p.key] = i }
            for f in files(p.originalPath, p.versions) where scanByFile[f] == nil { scanByFile[f] = i }
        }

        // Jeder Eintrag gehört zu höchstens einem Treffer; das sichtbare Bild geht vor.
        var hitOf: [String: Int] = [:]
        var owners: [Int: [String]] = [:]
        for (path, photo) in known {
            let shared = files(photo.originalPath, photo.versions).lazy.compactMap { scanByFile[$0] }.first
            guard let hit = scanByFile[path] ?? scanByKey[photo.key] ?? shared else { continue }
            hitOf[path] = hit
            owners[hit, default: []].append(path)
        }
        // Zerfällt ein Foto, weil seine Aufnahme fehlt, bleiben die übrigen Fassungen bei ihm statt als neu zu gelten.
        var parts: [Int: [Int]] = [:]
        var absorbed = Set<Int>()
        for path in hitOf.keys.sorted() {
            guard let hit = hitOf[path], let photo = known[path] else { continue }
            for f in files(photo.originalPath, photo.versions) {
                guard let i = scanByFile[f], i != hit, owners[i] == nil,
                      scan[i].originalPath == nil || scan[i].originalPath == photo.originalPath,
                      absorbed.insert(i).inserted else { continue }
                parts[hit, default: []].append(i)
            }
        }

        var out = Outcome(tiers: [:], settings: settings)
        out.excluded = allowed.count
        var photos: [String: CalendarPhoto] = [:]
        // Nicht gefunden: unverändert stehen lassen.
        for (path, photo) in settings.photos where hitOf[path] == nil {
            photos[path] = photo
            photos[path]?.isNew = false
        }
        out.missing = place.keys.filter { hitOf[$0] == nil }.count

        var newPath: [String: String] = [:]
        var dropped = Set<String>()
        var fresh: [String] = []
        for (i, first) in scan.enumerated() where !absorbed.contains(i) {
            guard let entries = owners[i] else {
                // Datei, die schon zu einem anderen Treffer gehört: nicht noch einmal.
                guard let path = first.displayPath, scanByFile[path] == i else { continue }
                fresh.append(path)
                photos[path] = CalendarPhoto(first, isNew: true)
                continue
            }
            let found = (parts[i] ?? []).reduce(first) { join($0, scan[$1]) }
            // Gehören mehrere Einträge zu einem Foto, bleibt der in der höchsten Stufe.
            let removed = (Int.max, 0, 0)
            let sorted = entries.sorted().sorted { (place[$0] ?? removed) < (place[$1] ?? removed) }
            let path = sorted[0]
            guard let old = known[path] else { continue }
            let inProject = place[path] != nil
            var photo = CalendarPhoto(found, versionPinned: old.versionPinned)
            photo.date = photo.date ?? old.date
            var shown = path
            if old.versionPinned {
                // Die gewählte Fassung bleibt auch stehen, wenn ihre Datei fehlt.
                if !files(found.originalPath, found.versions).contains(path) {
                    if let v = old.versions.first(where: { $0.path == path }) { photo.versions = bySize(photo.versions + [v]) }
                    if inProject { out.missing += 1 }
                }
            } else if let largest = found.versions.first {
                let current = found.versions.first { $0.path == path }
                if current.map({ pixels(largest) > pixels($0) }) ?? true { shown = largest.path }
                let before = current ?? old.versions.first { $0.path == path }
                if inProject, shown != path, before.map({ pixels(largest) > pixels($0) }) ?? true { out.upgraded += 1 }
            } else if let original = found.originalPath {
                shown = original
            }
            photos[shown] = photo
            for p in sorted where p != shown { newPath[p] = shown }
            dropped.formUnion(sorted.dropFirst())
        }

        // Reihenfolge behalten; `seen` schließt doppelte Pfade in jedem Fall aus.
        var seen = Set<String>()
        for tier in CurationTier.allCases {
            out.tiers[tier] = (tiers[tier] ?? []).filter { !dropped.contains($0) }.map { newPath[$0] ?? $0 }
                .filter { seen.insert($0).inserted }
        }
        for path in fresh where seen.insert(path).inserted {
            out.tiers[.rest]?.append(path)
            out.added += 1
        }
        out.settings.assignedSlots = Dictionary(settings.assignedSlots.filter { !dropped.contains($0.key) }.map { (newPath[$0.key] ?? $0.key, $0.value) },
                                                uniquingKeysWith: { a, _ in a })
        out.settings.photos = photos
        out.pathChanges = newPath
        return out
    }

    private static func files(_ original: String?, _ versions: [FinishedVersion]) -> [String] {
        versions.map(\.path) + (original.map { [$0] } ?? [])
    }

    private static func pixels(_ v: FinishedVersion) -> Int { v.width * v.height }

    private static func bySize(_ versions: [FinishedVersion]) -> [FinishedVersion] {
        versions.sorted { pixels($0) != pixels($1) ? pixels($0) > pixels($1) : $0.path < $1.path }
    }

    /// Zwei Treffer, die zum selben Foto gehören.
    private static func join(_ a: FinishedPhoto, _ b: FinishedPhoto) -> FinishedPhoto {
        var r = a.originalPath == nil && b.originalPath != nil ? b : a
        r.versions = bySize(a.versions + b.versions)
        r.date = r.date ?? a.date ?? b.date
        return r
    }
}
