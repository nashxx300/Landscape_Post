import Foundation
import LandscapeCore

/// Wohin „Löschen“ beim Sichten führt; gemeinsame Quelle für Rückfrage und Beschriftungen.
enum DeletionPlace {
    case card, folder, mixed

    /// Geprüft je Ordner, nicht je Datei: Die Menüs fragen oft und bei großer Auswahl.
    init(_ urls: [URL]) {
        let check = CardDeletion()
        let onCard = Set(Set(urls.map { $0.deletingLastPathComponent() }).map { check.isInDCIM(folder: $0) })
        self = onCard.count > 1 ? .mixed : onCard.contains(true) ? .card : .folder
    }

    /// Menü- und Knopftext; ohne Auswahl richtet er sich nach dem gezeigten Ordner.
    static func label(_ targets: [URL], folder: URL?) -> String {
        let n = targets.count
        let place = n > 0 ? DeletionPlace(targets)
            : folder.map(CardDeletion().isInDCIM(folder:)) == true ? .card : .folder
        switch place {
        case .card: return n > 1 ? tr("\(n) von Karte löschen …") : tr("Von Karte löschen …")
        case .folder: return n > 1 ? tr("\(n) in den Papierkorb …") : tr("In den Papierkorb …")
        case .mixed: return tr("\(n) löschen …")
        }
    }

    static func help(_ targets: [URL]) -> String {
        switch DeletionPlace(targets) {
        case .card: tr("Ausgewählte Dateien unwiderruflich von der Speicherkarte löschen (⌫)")
        case .folder: tr("Ausgewählte Dateien in den Papierkorb von macOS legen (⌫)")
        case .mixed: tr("Ausgewählte Dateien löschen (⌫)")
        }
    }
}
