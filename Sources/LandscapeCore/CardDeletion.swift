import Foundation
import PhotoSortCore

// Löschen beim Sichten einer Karte oder eines Ordners, ohne unbemerkten Verlust:
// - Endgültig nur unter `<Karte>/DCIM/`, sonst immer in den Papierkorb von macOS.
// - Erst die Aufnahme, dann ihre Sidecars; geteilte Sidecars erst mit der letzten Datei dieses Namens.
// - Nach dem Import nur, was inhaltlich gleich im Ziel liegt.

public struct CardDeletion: Sendable {
    public struct Failure: Sendable {
        public let url: URL
        public let reason: String
    }

    public struct Outcome: Sendable {
        /// Gelöschte oder in den Papierkorb gelegte Aufnahmen; `permanent` ist die endgültig gelöschte Teilmenge.
        public var deleted: [URL] = []
        public var permanent: [URL] = []
        /// Aufnahmen, die schon fehlten (ihre Sidecars bleiben).
        public var missing: [URL] = []
        public var failed: [Failure] = []
        public var sidecarFailed: [Failure] = []
        /// Nach dem Import behalten, weil keine inhaltlich gleiche Kopie gefunden wurde.
        public var kept: [URL] = []

        public var isComplete: Bool { failed.isEmpty && sidecarFailed.isEmpty && kept.isEmpty }
        /// Was nicht mehr da ist und aus der Ansicht kann.
        public var gone: [URL] { deleted + missing }
    }

    /// Kartenordner (mit `DCIM`) zu einer Datei, oder nil.
    var cardRoot: @Sendable (URL) -> URL?
    var remove: @Sendable (URL) throws -> Void
    var trash: @Sendable (URL) throws -> Void

    public init(
        cardRoot: @escaping @Sendable (URL) -> URL? = { CardRatings.cardRoot(of: $0) },
        remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        self.cardRoot = cardRoot
        self.remove = remove
        self.trash = trash
    }

    // MARK: Ort

    /// Nur Dateien unter `<Karte>/DCIM/` dürfen endgültig gelöscht werden. Verknüpfte Ordner werden
    /// aufgelöst, die Datei selbst nicht.
    public func isOnCard(_ url: URL) -> Bool {
        isInDCIM(folder: url.deletingLastPathComponent())
    }

    /// Wie `isOnCard` für alle Dateien in diesem Ordner.
    public func isInDCIM(folder: URL) -> Bool {
        let folder = folder.resolvingSymlinksInPath()
        guard let root = cardRoot(folder) else { return false }
        let dcim = root.resolvingSymlinksInPath().appendingPathComponent("DCIM").pathComponents
        return folder.pathComponents.starts(with: dcim)
    }

    // MARK: Löschen

    public func delete(_ urls: [URL]) -> Outcome {
        var out = Outcome()
        for u in urls { delete(u, keepOwnSidecar: { _ in false }, into: &out) }
        return out
    }

    /// Nach dem Import: löscht nur Quellen, deren Ziel inhaltlich gleich ist. Eigene Sidecars (`NAME.EXT.xmp`,
    /// `NAME.EXT.dop`) kopiert der Import nicht; sie bleiben, wenn neben dem Ziel keine gleiche Datei liegt.
    public func deleteImported(_ pairs: [(source: URL, target: URL)]) -> Outcome {
        var out = Outcome()
        for p in pairs {
            guard Self.sameContent(p.source, p.target) else {
                out.kept.append(p.source)
                continue
            }
            delete(p.source, keepOwnSidecar: { side in
                let ext = side.pathExtension
                return !Self.sameContent(side, p.target.appendingPathExtension(ext))
            }, into: &out)
        }
        return out
    }

    /// Nach dem Import gelöscht wird nur, wenn gewünscht, nicht abgebrochen und alles kopiert ist.
    public static func mayDeleteAfterImport(requested: Bool, stopped: Bool, copied: Int, toCopy: Int) -> Bool {
        requested && !stopped && copied == toCopy
    }

    private static let sidecarExtensions: Set<String> = ["xmp", "thm", "dop"]

    private func delete(_ url: URL, keepOwnSidecar: (URL) -> Bool, into out: inout Outcome) {
        let type: FileAttributeType
        do {
            type = try Self.type(of: url)
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            out.missing.append(url)
            return
        } catch {
            out.failed.append(Failure(url: url, reason: error.localizedDescription))
            return
        }
        guard type != .typeDirectory else {
            out.failed.append(Failure(url: url, reason: tr("Ordner werden nicht gelöscht")))
            return
        }
        let permanent = isOnCard(url)
        do {
            try (permanent ? remove : trash)(url)
        } catch {
            out.failed.append(Failure(url: url, reason: error.localizedDescription))
            return
        }
        out.deleted.append(url)
        if permanent { out.permanent.append(url) }

        // Erst nach der Aufnahme: Ist der Ordner nicht lesbar, bleiben alle Sidecars.
        let folder = url.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        let name = url.lastPathComponent.lowercased()
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        // Auf Datenträgern mit Groß-/Kleinschreibung kann es denselben Namen noch einmal geben.
        let twin = names.contains { $0.lowercased() == name }
        // Alles mit demselben Grundnamen, was kein Sidecar ist, zählt als weitere Aufnahme (auch Unbekanntes).
        let shared = names.contains {
            let other = $0 as NSString
            return other.deletingPathExtension.lowercased() == stem
                && !Self.sidecarExtensions.contains(other.pathExtension.lowercased())
        }
        for n in names {
            let low = n.lowercased()
            let own = low == name + ".xmp" || low == name + ".dop"
            let common = low == stem + ".xmp" || low == stem + ".thm"
            guard (own && !twin) || (common && !shared) else { continue }
            let side = folder.appendingPathComponent(n)
            guard (try? Self.type(of: side)) != .typeDirectory else { continue }
            if own && keepOwnSidecar(side) { continue }
            do {
                try (permanent ? remove : trash)(side)
            } catch {
                out.sidecarFailed.append(Failure(url: side, reason: error.localizedDescription))
            }
        }
    }

    /// Art des Eintrags selbst; einem Symlink wird nicht gefolgt.
    private static func type(of url: URL) throws -> FileAttributeType {
        try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType ?? .typeUnknown
    }

    // MARK: Inhaltsvergleich

    /// Vollständiger Vergleich zweier Dateien. Symlinks werden aufgelöst (der Import kopiert deren Ziel);
    /// dieselbe Datei auf zwei Wegen ist keine Kopie; jeder Lesefehler heißt „nicht gleich“.
    public static func sameContent(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        let pa = a.resolvingSymlinksInPath().path, pb = b.resolvingSymlinksInPath().path
        guard let ia = try? fm.attributesOfItem(atPath: pa), let ib = try? fm.attributesOfItem(atPath: pb),
              ia[.type] as? FileAttributeType == .typeRegular, ib[.type] as? FileAttributeType == .typeRegular,
              ia[.size] as? Int == ib[.size] as? Int
        else { return false }
        // Gleiches Volume und gleiche Dateinummer: derselbe Inhalt auf dem Datenträger (Link, Hardlink).
        if ia[.systemNumber] as? Int == ib[.systemNumber] as? Int,
           ia[.systemFileNumber] as? Int == ib[.systemFileNumber] as? Int { return false }
        guard let fa = FileHandle(forReadingAtPath: pa), let fb = FileHandle(forReadingAtPath: pb) else { return false }
        defer {
            try? fa.close()
            try? fb.close()
        }
        // Möglichst vom Datenträger lesen, nicht aus dem Zwischenspeicher des Systems.
        _ = fcntl(fa.fileDescriptor, F_NOCACHE, 1)
        _ = fcntl(fb.fileDescriptor, F_NOCACHE, 1)
        let block = 4 << 20
        do {
            var done = false, same = true
            while !done && same {
                try autoreleasepool {
                    let x = try read(fa, block), y = try read(fb, block)
                    same = x == y
                    done = x.count < block
                }
            }
            return same
        } catch {
            return false
        }
    }

    /// Liest bis `count` Bytes; weniger nur am Dateiende.
    private static func read(_ f: FileHandle, _ count: Int) throws -> Data {
        var data = Data()
        while data.count < count, let part = try f.read(upToCount: count - data.count), !part.isEmpty {
            data.append(part)
        }
        return data
    }
}
