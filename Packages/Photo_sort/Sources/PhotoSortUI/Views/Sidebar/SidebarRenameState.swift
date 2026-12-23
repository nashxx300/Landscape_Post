import Foundation
import Observation
import PhotoSortCore

/// Reine Prüf- und Namenslogik des Inline-Umbenennens in der Seitenleiste (ohne UI, testbar).
enum SidebarRenameLogic {
    enum Kind {
        /// Dateisystem-Ordner: zusätzlich Zeichen- und Punkt-Regeln.
        case folder
        /// Sammlung, Album, Projekt: beliebiger, nur nicht leerer und eindeutiger Name.
        case name
    }

    enum Issue: Error, Equatable {
        case empty
        case invalidCharacters
        case duplicate(String)

        var message: String {
            switch self {
            case .empty: L("Der Name darf nicht leer sein.")
            case .invalidCharacters: L("Nicht erlaubt: / : \\ sowie ein Punkt am Anfang oder Ende.")
            case .duplicate(let name): L("„\(name)“ gibt es hier bereits.")
            }
        }
    }

    /// Prüft den eingegebenen Namen. `current` ist der bisherige Name (darf unverändert bleiben und sich nur in der
    /// Groß-/Kleinschreibung ändern), `others` sind die Namen der Nachbarn (ohne den umbenannten Eintrag).
    /// Erfolg liefert den bereinigten Namen.
    static func validate(_ input: String, current: String, others: [String], kind: Kind) -> Result<String, Issue> {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .failure(.empty) }
        if name == current { return .success(name) }
        if kind == .folder, NameTemplate.safe(name) != name { return .failure(.invalidCharacters) }
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if others.contains(where: { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == folded }) {
            return .failure(.duplicate(name))
        }
        return .success(name)
    }

    /// Freier Vorgabename für neue Einträge: „Neue Sammlung“, „Neue Sammlung 2“, …
    static func uniqueName(base: String, existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }
}

/// Zustand des Inline-Umbenennens: welche Zeile, Textfeld-Inhalt, Hinweis. Genau eine Zeile gleichzeitig.
@Observable @MainActor
final class SidebarRenameState {
    enum Target: Hashable {
        case folder(URL)
        case collection(UUID)
        case album(UUID)
        case group(String)
    }

    struct Commit: Equatable {
        var target: Target
        var name: String
    }

    private(set) var target: Target?
    var text = ""
    private(set) var issue: String?
    /// Hinweis, der nach einem verworfenen Fokusverlust als Toast gezeigt wird.
    private(set) var discardedIssue: String?

    func isEditing(_ t: Target) -> Bool { target == t }

    func begin(_ t: Target, name: String) {
        target = t
        text = name
        issue = nil
        discardedIssue = nil
    }

    func cancel() {
        target = nil
        issue = nil
    }

    /// Übernimmt den Text. ⏎ mit ungültigem Namen bleibt im Feld und zeigt den Hinweis; bei Fokusverlust
    /// (`fromFocusLoss`) wird ein ungültiger Name verworfen. Unveränderter Name beendet nur das Umbenennen.
    func commit(current: String, others: [String], kind: SidebarRenameLogic.Kind, fromFocusLoss: Bool = false) -> Commit? {
        guard let t = target else { return nil }
        switch SidebarRenameLogic.validate(text, current: current, others: others, kind: kind) {
        case .success(let name):
            cancel()
            return name == current ? nil : Commit(target: t, name: name)
        case .failure(let problem):
            if fromFocusLoss {
                discardedIssue = problem.message
                cancel()
            } else {
                issue = problem.message
            }
            return nil
        }
    }

    func clearDiscardedIssue() { discardedIssue = nil }
}
