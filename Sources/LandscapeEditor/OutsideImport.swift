import Foundation
import LandscapeCore

/// Öffnen einer Aufnahme von außerhalb der Session (Karte, anderer Ordner): Vor dem Kopieren fragt die App.
public enum OutsideImport {
    /// Einstellung „Nicht mehr fragen“.
    public static let suppressKey = "copyIntoSessionWithoutAsking"

    /// Fragen nur, wenn wirklich etwas kopiert wird. Automatische Abläufe (`--do`) kann niemand beantworten,
    /// dort wird ohne Rückfrage kopiert.
    public static func shouldAsk(newCopies: Int, arguments: [String], suppressed: Bool) -> Bool {
        newCopies > 0 && !suppressed && !arguments.contains("--do")
    }
}

extension OutsideImport {
    /// Nach dem Kopieren: dieselben Aufnahmen mit ihrem Ort in der Session. `copies` = Quelle → Ziel aus dem Plan (auch
    /// für übersprungene Duplikate: die vorhandene Datei); mehrere mit demselben Ziel stehen einmal da.
    /// nil = eine Aufnahme aus `outside` ist nicht angekommen.
    public static func relocated(_ photos: [PhotoInfo], outside: [URL], copies: [URL: URL]) -> [PhotoInfo]? {
        let missing = Set(outside.map(\.standardizedFileURL))
        var seen = Set<URL>(), result: [PhotoInfo] = []
        for var p in photos {
            let source = p.url.standardizedFileURL
            if let target = copies[source] { p.url = target } else if missing.contains(source) { return nil }
            if seen.insert(p.url.standardizedFileURL).inserted { result.append(p) }
        }
        return result
    }
}

/// Blätter nacheinander: Solange eines zu sehen ist (auch während es zugeht), wartet das nächste, bis die
/// Oberfläche meldet, dass es weg ist. Sonst ginge es beim Schließen des ersten verloren.
public struct SheetChain<Sheet> {
    private var onScreen = false
    private var waiting: Sheet?

    public init() {}

    /// true: jetzt zeigen; false: gemerkt, `dismissed` gibt es heraus.
    public mutating func request(_ sheet: Sheet) -> Bool {
        guard onScreen else { return true }
        waiting = sheet
        return false
    }

    public mutating func appeared() { onScreen = true }

    /// Das sichtbare Blatt ist weg: das wartende, falls es eines gibt.
    public mutating func dismissed() -> Sheet? {
        defer { onScreen = false; waiting = nil }
        return waiting
    }
}
