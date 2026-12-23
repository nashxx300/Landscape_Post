import Foundation
import os

/// Zentrale Stelle für Fehler: schreibt sie ins Protokoll und zeigt dem Nutzer einen kurzen Hinweis.
/// Die App setzt `handler` beim Start (Statuszeile); aus jedem Thread aufrufbar.
public enum ErrorReporter {
    /// Zeigt die Meldung in der Oberfläche. Wird von der App gesetzt.
    @MainActor public static var handler: ((String) -> Void)?

    /// Logger je Bereich (Subsystem „LandscapePost“).
    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: "LandscapePost", category: category)
    }

    /// Meldet einen Fehler: Protokoll plus Hinweis an den Nutzer. Gibt den Hinweistext zurück.
    @discardableResult
    public static func report(_ error: Error, _ context: String, category: String = "Fehler") -> String {
        logger(category).error("\(context, privacy: .public): \(String(describing: error), privacy: .public)")
        let text = message(for: error, context)
        show(text)
        return text
    }

    /// Zeigt einen fertigen Hinweistext in der Oberfläche (aus jedem Thread).
    public static func show(_ text: String) {
        Task { @MainActor in handler?(text) }
    }

    /// Kurzer, verständlicher Text: was ging nicht, und was kann man tun.
    public static func message(for error: Error, _ context: String) -> String {
        tr("\(context) ging nicht: \(reason(error))")
    }

    static func reason(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return tr("keine Schreibrechte für diesen Ordner. Bitte Rechte oder Laufwerk prüfen.")
            case NSFileWriteOutOfSpaceError:
                return tr("der Speicher ist voll. Bitte Platz schaffen.")
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return tr("Ordner oder Datei fehlt. Ist das Laufwerk angeschlossen?")
            default: break
            }
        }
        if let lp = error as? LPError { return lp.description }
        return error.localizedDescription
    }
}
