import Foundation
import UniformTypeIdentifiers

/// Ordner aus Datei-Ablagen (Drag & Drop aus dem Finder). Prüft im Hintergrund, welche davon Ordner sind.
enum FolderDrop {
    static let types: [UTType] = [.fileURL]

    /// Liefert die abgelegten Ordner (Dateien werden ignoriert) auf dem Main-Thread. `false` = keine Datei-Ablage.
    static func load(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        nonisolated(unsafe) var found: [URL] = []
        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let url: URL? = {
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    if let u = item as? URL { return u }
                    if let s = item as? String { return URL(string: s) }
                    return nil
                }()
                guard let std = url?.standardizedFileURL else { return }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue {
                    lock.lock(); found.append(std); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            let result = found
            MainActor.assumeIsolated { completion(result) }
        }
        return true
    }
}
