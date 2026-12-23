import Foundation

/// Alle Sprungziele der Hilfe an einem Ort.
/// Die rawValues sind dieselben Kennungen wie `{#…}` in `docs/Benutzerhandbuch.md`
/// und die Zeilen in `scripts/help-anchors.txt` (build-help.sh prüft das Handbuch dagegen).
public enum HelpAnchor: String, CaseIterable, Sendable {
    case start = "start"
    case kurzanleitung = "kurzanleitung"
    case importieren = "importieren"
    case bewerten = "bewerten"
    case sammlungen = "sammlungen"
    case assistent = "assistent"
    case assistentHandyfotos = "assistent-handyfotos"
    case assistentZeitraum = "assistent-zeitraum"
    case feinschliff = "feinschliff"
    case schnellEntwicklung = "schnell-entwicklung"
    case export = "export"
    case einstellungen = "einstellungen"
    case tastenkuerzel = "tastenkuerzel"
    case faq = "faq"
    case arbeitsbereiche = "arbeitsbereiche"
    case importArbeitsbereich = "import-arbeitsbereich"
    case vergleich = "vergleich"
    case fotobuchArbeitsbereich = "fotobuch-arbeitsbereich"
    case exportRezepte = "export-rezepte"
    case erscheinungsbild = "erscheinungsbild"
    case jahreskalender = "jahreskalender"
    case kalenderAusgabe = "kalender-ausgabe"
}
