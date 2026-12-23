import Foundation
import PhotoSortCore

/// Befehl an die Lupe (Tastatur ⌘+ / ⌘− / Zurücksetzen); die Lupe kennt Mausposition und Bildgröße.
public struct LoupeZoomCommand: Equatable, Sendable {
    public enum Kind: Sendable { case zoomIn, zoomOut, reset }
    public var kind: Kind = .reset
    public var token = 0
    public init() {}

    public mutating func send(_ kind: Kind) {
        self.kind = kind
        token += 1
    }
}

/// Bildfolge der Lupe, die nicht dem Raster entspricht: die Fotos eines Fotobuch-Projekts in Bandreihenfolge.
public struct ProjectLoupeSequence: Equatable, Sendable {
    public var urls: [URL]
    /// Reihenfolge der Auswahl vor dem Öffnen (wird beim Schließen wiederhergestellt).
    var savedOrder: [URL]

    /// Nachbar von `url` (`step` = ±1), an den Enden begrenzt; `nil`, wenn `url` nicht enthalten ist.
    public func neighbour(of url: URL, step: Int) -> URL? {
        guard let i = urls.firstIndex(of: url), !urls.isEmpty else { return nil }
        return urls[min(max(i + step, 0), urls.count - 1)]
    }
}

extension BrowserModel {
    /// Ansicht, die für Tastatur und Anzeige gilt: die Projekt-Lupe überlagert den Fotobuch-Arbeitsbereich.
    public var effectiveViewMode: BrowserViewMode { projectLoupe != nil ? .loupe : viewMode }

    /// Fotos, zwischen denen die Lupe blättert.
    public var loupePhotos: [PhotoInfo] {
        guard let seq = projectLoupe else { return visiblePhotos }
        return seq.urls.map { projectLoupeInfo(for: $0) }
    }

    /// Aufnahmedaten: gelesen (Cache) → bekannt aus dem Raster → Platzhalter (wird nachgeladen).
    func projectLoupeInfo(for url: URL) -> PhotoInfo {
        if let i = projectLoupeInfos[url] { return i }
        if let i = visibleByPath[url.path] { return i }
        return PhotoInfo.stub(url)!
    }

    /// Doppelklick im Fotobuch-Arbeitsbereich: Lupe über den Bändern, nur mit den Fotos des Projekts.
    public func openProjectLoupe(at url: URL, in urls: [URL]) {
        guard urls.contains(url) else { return }
        if projectLoupe == nil {
            projectLoupe = ProjectLoupeSequence(urls: urls, savedOrder: selection.order)
        } else {
            projectLoupe?.urls = urls
        }
        selection.order = urls
        selection.select(only: url)
        loupeZoom = 1.0
        loadProjectLoupeInfo(for: url)
        requestGridFocus()
    }

    /// Esc / Doppelklick / Arbeitsbereichswechsel: zurück in den Fotobuch-Arbeitsbereich.
    public func closeProjectLoupe() {
        guard let seq = projectLoupe else { return }
        selection.order = seq.savedOrder
        projectLoupe = nil
        projectLoupeInfos = [:]
        loupeZoom = 1.0
        requestGridFocus()
    }

    /// Liest Aufnahmedaten im Hintergrund (nie auf dem Main-Thread).
    func loadProjectLoupeInfo(for url: URL) {
        guard projectLoupe != nil, projectLoupeInfos[url] == nil, visibleByPath[url.path] == nil else { return }
        Task { [weak self] in
            let info = await Task.detached(priority: .userInitiated) {
                PhotoInfo.read(url) ?? PhotoMetadataCache.shared.lookup(path: url.standardizedFileURL.path)?.info
            }.value
            guard let self, let info, self.projectLoupe != nil else { return }
            self.projectLoupeInfos[url] = info
        }
    }
}
