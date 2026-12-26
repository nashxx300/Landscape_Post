import Foundation
import PhotoSortCore

/// Schützt Originalaufnahmen davor, beim Export überschrieben zu werden.
///
/// Gesperrt ist ein Ziel nur, wenn dort schon eine Datei liegt und sie eine Aufnahme der exportierten Varianten ist,
/// als Bild oder Video in einem Aufnahmeordner der Session liegt oder eine Kamera-RAW-Datei ist. Frühere Exporte
/// (Ausgabe-Ordner und anderswo) dürfen ersetzt werden.
///
/// Verglichen wird über die Kennung der Datei, nicht über den Pfad: Symlinks, Hardlinks, andere Groß-/Kleinschreibung
/// und `/tmp` gegenüber `/private/tmp` werden so erkannt.
public struct ExportTarget: Sendable {
    public var originals: [URL]
    public var mediaFolders: [URL]
    public var outputFolder: URL?

    public init(originals: [URL] = [], session: Session? = nil) {
        self.originals = originals
        mediaFolders = session.map { s in
            [SessionFolderRole.capture, .selects, .videos, .trash].flatMap { [s.url($0), s.baseURL($0)] }
        } ?? []
        outputFolder = session?.url(.output)
    }

    /// Als `LocalizedError`, damit der Sichern-Dialog die Meldung zeigt.
    public struct Protected: LocalizedError, CustomStringConvertible {
        public let name: String
        public var description: String {
            tr("„\(name)“ ist eine Originalaufnahme. Bitte einen anderen Namen oder Ordner wählen.")
        }
        public var errorDescription: String? { description }
    }

    /// Wirft eine verständliche Meldung, wenn `url` nicht überschrieben werden darf.
    public func check(_ url: URL) throws {
        if isProtected(url) {
            throw Protected(name: url.lastPathComponent)
        }
    }

    public func isProtected(_ url: URL) -> Bool {
        // realpath folgt Symlinks und schlägt fehl, wenn es noch nichts gibt: ein neuer Name ist immer erlaubt.
        guard let c = realpath(url.path, nil) else { return false }
        let real = URL(fileURLWithPath: String(cString: c))
        free(c)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return false }
        let extensions = [url.pathExtension.lowercased(), real.pathExtension.lowercased()]
        if extensions.contains(where: MediaTypes.rawExtensions.contains) { return true }
        // Lässt sich die Datei nicht prüfen, lieber nicht überschreiben.
        guard let id = Self.identifier(real) else { return true }
        if originals.contains(where: { Self.identifier($0.resolvingSymlinksInPath()) == id }) { return true }
        guard extensions.contains(where: MediaTypes.allMediaExtensions.contains) else { return false }

        let media = Set(mediaFolders.compactMap { Self.identifier($0.resolvingSymlinksInPath()) })
        let output = outputFolder.flatMap { Self.identifier($0.resolvingSymlinksInPath()) }
        var folder = real
        while folder.path != "/" {
            folder = folder.deletingLastPathComponent()
            guard let f = Self.identifier(folder) else { continue }
            if media.contains(f) { return true }
            // Ausgabe innerhalb eines Aufnahmeordners: Frühere Exporte bleiben ersetzbar.
            if f == output { break }
        }
        // Ein Hardlink außerhalb der Aufnahmeordner kann trotzdem auf eine Datei darin zeigen.
        let links = (try? FileManager.default.attributesOfItem(atPath: real.path))?[.referenceCount] as? Int ?? 1
        return links > 1 && mediaFolders.contains { Self.contains($0, id) }
    }

    private static func identifier(_ url: URL) -> NSObject? {
        // Neues URL-Objekt: Ressourcenwerte werden sonst je Objekt zwischengespeichert.
        let fresh = URL(fileURLWithPath: url.path)
        return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }

    private static func contains(_ folder: URL, _ id: NSObject) -> Bool {
        guard let all = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)
        else { return false }
        for case let u as URL in all where identifier(u) == id { return true }
        return false
    }
}
