import AppKit
import PhotoSortCore
import WebKit

/// Zeigt die HTML-Seiten der Hilfe in einem eigenen Fenster. Bewusst ohne `openWindow`/Scene.
@MainActor
final class HelpWindow: NSObject, NSWindowDelegate {
    static let shared = HelpWindow()

    private var window: NSWindow?
    private var webView: WKWebView?

    /// Ordner mit den HTML-Seiten innerhalb des App-Bundles.
    static var contentFolder: URL? {
        Bundle.main.resourceURL?
            .appendingPathComponent("PhotoSort.help/Contents/Resources/\(AppLanguage.isEnglish ? "en" : "de").lproj", isDirectory: true)
    }

    /// Seite samt Sprungmarke; `nil`, wenn keine Seite sie enthält.
    /// `Bundle.resourceURL` ist relativ zum Bundle: Ohne Auflösen fehlt `file://`, und WebKit bricht ab.
    static func pageURL(_ anchor: HelpAnchor, in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let page = files.first { file in
            file.pathExtension == "html"
                && (try? String(contentsOf: file, encoding: .utf8))?.contains("name=\"\(anchor.rawValue)\"") == true
        }
        guard let page, var comps = URLComponents(url: page.absoluteURL, resolvingAgainstBaseURL: true) else { return nil }
        comps.fragment = anchor.rawValue
        return comps.url
    }

    func show(_ anchor: HelpAnchor) {
        guard let folder = Self.contentFolder else { NSSound.beep(); return }
        guard let url = Self.pageURL(anchor, in: folder) else { NSSound.beep(); return }

        if window == nil { makeWindow() }
        webView?.loadFileURL(url, allowingReadAccessTo: folder.absoluteURL)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func makeWindow() {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.allowsBackForwardNavigationGestures = true
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = L("Photo_sort-Hilfe")
        win.contentView = web
        // Sonst hängt macOS die Hilfe je nach Systemeinstellung als Tab an das Hauptfenster.
        win.tabbingMode = .disallowed
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("PhotoSortHelpWindow")
        win.center()
        win.delegate = self
        webView = web
        window = win
    }

    func windowWillClose(_ notification: Notification) {
        // Fenster und Webansicht freigeben; beim nächsten Aufruf wird neu aufgebaut.
        window?.delegate = nil
        window?.contentView = nil
        webView = nil
        window = nil
    }
}
