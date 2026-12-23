import PhotoSortCore
import SwiftUI

// Zentraler Katalog aller Tooltip-Texte (Konzept Teil A, Kap. 3 und 4).
// Regeln: ein Satz, ca. 100 Zeichen, Kürzel am Ende in Klammern (zur Laufzeit via `help(_:action:settings:)`),
// gesperrt = Grund nennen, Anrede neutral.

enum Tip {

    enum Grid {
        static let info = L("Bildinformationen und Pfad anzeigen")
        static let folderInNewTab = L("Diesen Ordner in einem eigenen Tab öffnen")
        static let density = L("Info-Dichte der Miniaturen: nur Bild, Standard oder ausführlich")
    }

    enum Inspector {
        static let stars = L("Sterne für alle ausgewählten Fotos setzen; erneuter Klick entfernt sie, ⊘ lehnt ab")
        static let label = L("Farbetikett für alle ausgewählten Fotos setzen; erneuter Klick entfernt es")
        static let tier = L("Ausgewählte Fotos in diese Stufe des Fotobuch-Projekts verschieben")
        static let noSelection = L("Zuerst ein Foto auswählen")
    }

    enum Sidebar {
        static let sessionMenu = L("Sitzung öffnen, neu anlegen, im Finder zeigen oder schließen")
        static let sessionPicker = L("Sitzung wählen oder zuletzt geöffnete Sitzung öffnen")
        static let openSession = L("Bestehende Sitzung (Ordner mit Aufnahme-, Auswahl- und Ausgabeordner) öffnen")
        static let newSession = L("Neue Sitzung mit Aufnahme-, Auswahl-, Ausgabe- und Papierkorb-Ordner anlegen")
        static let sessionLocation = L("Ordner wählen, in dem die Sitzung angelegt wird")
        static let newSubfolder = L("Neuen Unterordner im gewählten Sitzungsordner erstellen")
        static let trashSubfolder = L("Ausgewählten Unterordner in den Papierkorb legen")
        static let noSubfolderSelected = L("Zuerst einen Unterordner der Sitzung auswählen (Sitzungsordner selbst sind geschützt)")
        static let addAlbum = L("Album oder intelligentes Album hinzufügen")
        static let removeAlbum = L("Ausgewähltes Album entfernen; die Fotos bleiben unverändert")
        static let noAlbumSelected = L("Zuerst ein Album auswählen")
        static let addFavorite = L("Ordner zu den Sitzungsfavoriten hinzufügen")
        static let removeFavorite = L("Ausgewählten Favoriten entfernen; der Ordner bleibt erhalten")
        static let noFavoriteSelected = L("Zuerst einen Favoriten auswählen")
        static let openSystemFolder = L("Beliebigen Ordner zum Sichten öffnen")
        static let openWizard = L("Vorauswahl- und Fotobuch-Assistent: legt die 4 Stufen-Sammlungen automatisch an")
        static let newCollection = L("Neue, leere Sammlung anlegen")
        static let deleteCollection = L("Ausgewählte Sammlung löschen; die Originaldateien bleiben erhalten")
        static let noCollectionSelected = L("Zuerst eine Sammlung oder Stufe auswählen")
        static let calendarGroup = L("Jahreskalender mit seinen vier Stufen; Rechtsklick für Bearbeiten und Ausgabe")
        static let projectGroup = L("Fotobuch-Projekt mit seinen vier Stufen; Rechtsklick für Bearbeiten und Export")
        static func tierRow(tier: CurationTier, count: Int) -> String {
            L("Stufe „\(tier.title)“ öffnen (\(count) Fotos); Fotos hierher ziehen, um sie einzuordnen")
        }
        static let addKeyword = L("Schlüsselwort zu den ausgewählten Fotos hinzufügen")
        /// Zielsammlung: das Kürzel (Standard B, im Buchstaben-Vorrat ⇧B) hängt `help(_:action:settings:)` an.
        static func targetCollection(count: Int) -> String {
            L("Zielsammlung mit \(count) Bildern: das Kürzel fügt das Foto hinzu oder entfernt es")
        }
        static func collection(name: String, count: Int) -> String { L("\(name) · \(count) Bilder") }
    }

    enum Browser {
        static let viewOnlyInLibrary = L("Raster, Lupe, Vergleich und Übersicht gibt es im Arbeitsbereich „Sichten“ (⌘2)")
        static let startImport = L("Aufnahmen von Speicherkarte oder Ordner in eine neue Sitzung kopieren")
        static let startProject = L("Aus vorhandenen Ordnern die besten Fotos für ein Fotobuch oder einen Jahreskalender aussuchen")
        static let startHelp = L("Kurze Einführung in der Hilfe öffnen")
        static let openFolder = L("Beliebigen Ordner oder eine Speicherkarte zum Sichten öffnen")
        static let fileTypes = L("Nur RAW, nur JPEG/HEIC oder auch Videos anzeigen")
        static let thumbSize = L("Größe der Miniaturen im Raster")
        static let starPresets = L("Schnellauswahl für den Sternfilter: alle, ab n ★ oder keine")
        static func starFilter(_ stars: Int) -> String {
            L("Fotos mit \(stars) ★ ein- oder ausblenden")
        }
        static let tierUp = L("Foto eine Stufe höher einordnen")
        static let tierDown = L("Foto eine Stufe niedriger einordnen")
        static let tierMenu = L("Foto direkt in eine Stufe verschieben")

        // Neues Layout: Werkzeugleiste, Filterleiste, Statusleiste, Toasts
        static let sidebar = L("Navigationsleiste mit Sitzungen, Ordnern und Sammlungen ein- oder ausblenden")
        static let workspace = L("Arbeitsbereich wechseln: Import, Sichten oder Fotobuch & Kalender")
        static let inspector = L("Inspektor mit Info, Bewertung und Schnell-Entwicklung ein- oder ausblenden")
        static let landscapePost = L("Ausgewählte Fotos zur ausführlichen Bearbeitung in Landscape Post öffnen")
        static let asTabs = L("Jeden ausgewählten Ordner in einem eigenen Tab öffnen")
        static let importPhotos = L("Aufnahmen von Speicherkarte oder Ordner importieren")
        static let wizard = L("Vorauswahl- und Fotobuch-Assistent: legt die 4 Stufen-Sammlungen automatisch an")
        static let autoAdvance = L("Nach einer Bewertung (1–5) automatisch zum nächsten Foto weiter")
        static let sortOrder = L("Sortierung: Aufnahmezeit, Dateiname oder nach Ordner gruppiert")
        static let subfolders = L("Unterordner mit einlesen (bei großen Archiven langsamer)")
        static func labelFilter(_ name: String) -> String { L("Nur Fotos mit Etikett „\(Rating.title(ofLabel: name))“ zeigen; erneuter Klick hebt den Filter auf") }
        static let resetFilter = L("Alle Filter zurücksetzen: Sterne, Etikett, Dateityp, Suche und Zeitraum")
        static let timeline = L("Zeitleiste auf- oder zuklappen: die Fotos nach Tagen oder, bei längeren Zeiträumen, nach Monaten")
        static let timelineField = L("Klicken zeigt nur diese Fotos, erneut klicken wieder alle")
        static let activity = L("Laufende Aufgaben anzeigen")
        static let cancelTask = L("Diese Aufgabe abbrechen")
        static let toastUndo = L("Die letzte Aktion rückgängig machen")
    }

    /// Ansichtsumschalter, Lupe, Vergleich und Übersicht.
    enum Compare {
        static let viewGrid = L("Raster: alle Fotos als Miniaturen")
        static let viewLoupe = L("Lupe: ein Foto groß, mit Zoom und Filmstreifen")
        static let viewCompare = L("Vergleich: links das fixierte Foto, rechts der Kandidat zum Durchblättern")
        static let viewOverview = L("Übersicht: die ausgewählten Fotos (2 bis 12) gleich groß nebeneinander")
        static let previous = L("Vorheriger Kandidat (das fixierte Foto bleibt stehen)")
        static let next = L("Nächster Kandidat (das fixierte Foto bleibt stehen)")
        static func stars(_ n: Int) -> String { L("\(n) \(n == 1 ? L("Stern") : L("Sterne")) für das aktive Foto vergeben; erneuter Klick entfernt sie") }
        static let fit = L("Beide Fotos einpassen")
        static let hundred = L("Beide Fotos in 100 % zeigen (Zoom folgt der Maus)")
        static let sync = L("Zoom und Verschieben beider Fotos koppeln (⌥ beim Ziehen entkoppelt kurz)")
        static let promote = L("Den Kandidaten zum fixierten Foto machen; das nächste Foto wird Kandidat")
        static let swapTiers = L("Die Stufen der beiden Fotos tauschen (nur in einer Fotobuch-Sammlung, rückgängig mit ⌘Z)")
        static let filmstrip = L("Filmstreifen ein- oder ausblenden")
        static let infoLevel = L("Info-Einblendung wechseln: aus, Name und Bewertung, alle Belichtungsdaten")
        static let removeFromSurvey = L("Foto aus der Übersicht entfernen; Datei, Sammlung und Auswahl bleiben unverändert")
        static let surveyClose = L("Zurück zum Raster")
    }

    enum Wizard {
        static let replaceExisting = L("Die vorhandenen 4 Sammlungen dieses Projekts werden überschrieben. Manuelle Verschiebungen gehen verloren (⌘Z stellt sie wieder her).")
        static let clearSources = L("Alle Quellordner aus der Liste entfernen; die Ordner selbst bleiben unverändert")
        static let includeSubfolders = L("Auch Fotos in Unterordnern der gewählten Ordner berücksichtigen")
        static let skipTrashOutput = L("Sitzungs-Papierkorb und exportierte Bilder in Output/ nicht mit einbeziehen")
        static let excludeVideos = L("Nur Fotos auswählen; Videos landen in keiner Stufe")
        static func preset(name: String, must: Int, nice: Int, additional: Int) -> String {
            L("\(name): Zielgrößen \(must) / \(nice) / \(additional) setzen")
        }
        static let tierTarget = L("Gewünschte Anzahl Fotos in dieser Stufe; der Rest landet in „Rest“")
        static let coverDays = L("Jeder Tag bekommt Plätze im Verhältnis zu seinen Motiven, damit kein Tag fehlt")
        static let bundleSimilar = L("Serien und fast gleiche Bilder als ein Motiv zählen")
        static let bundleSimilarInfo = L("Serien (Belichtungs- und Fokusreihen, Serienbilder) und sehr ähnliche Aufnahmen werden zu einem Motiv zusammengefasst. In die Auswahl kommt je Motiv nur das beste Foto, damit das Fotobuch nicht mehrfach dasselbe zeigt.")
        static let respectStars = L("5★ bevorzugen, 1★ und Abgelehnte in Rest")
        static let respectStarsInfo = L("Sterne-Schema: 3★ gilt als Standard, 2★ und 4★ kennzeichnen Fokus- und Belichtungsreihen, 5★ sind die besten Aufnahmen, 1★ ist Ausschuss. 5★ werden bevorzugt, 1★ und abgelehnte Fotos landen in „Rest“.")
        static let preferFaces = L("Fotos mit erkannten Gesichtern bekommen einen kleinen Bonus")
        static let excludeJunk = L("Erkannte Screenshots, Dokumente und Fehlaufnahmen nie in die Auswahl übernehmen")
        static let dateRange = L("Nur Fotos verwenden, deren EXIF-Aufnahmedatum im Zeitraum liegt")
        static let keepUndated = L("Z. B. Screenshots oder Messenger-Bilder, deren Aufnahmedatum unbekannt ist, trotzdem berücksichtigen")
        static let fullRange = L("Zeitraum auf das erste und letzte gefundene Aufnahmedatum setzen")
        static let phoneShare = L("Anteil der Handyfotos je Stufe; 0 % = nur Kamera")
        static let createCollections = L("Sammlungen Must Have, Nice, Additional und Rest anlegen; Originale bleiben, wo sie sind")
        static let updateProject = L("Sammlungen des Projekts neu berechnen; Originale bleiben, wo sie sind")
        static let createDisabledNoAnalysis = L("Zuerst Fotos analysieren")
    }

    enum Import {
        static let cards = L("Erkannte Speicherkarten und Kameras auswählen")
        static let chooseSource = L("Ordner oder Speicherkarte als Quelle wählen")
        static let browseFirst = L("Karte zuerst im Raster ansehen, bewerten und auswählen; danach importieren")
        static let sessionPerDay = L("Alle Fotos in eine gemeinsame Sitzung legen oder für jeden Aufnahmetag eine eigene anlegen")
        static let selectionMode = L("Alles importieren oder nur die beim Sichten ausgewählten Aufnahmen")
        static let stars = L("Nur Aufnahmen mit diesen Sternen aus dem Sichten importieren")
        static let fileTypes = L("Nur RAW, nur JPEG/HEIC oder auch Videos importieren")
        static let writeXMP = L("Bewertungen und IPTC-Daten als XMP-Sidecar neben die Dateien schreiben")
        static let metaTemplate = L("IPTC-Felder wie Urheber, Ort und Stichwörter bearbeiten")
        static let importInto = L("Neue Sitzung anlegen oder in die gerade geöffnete Sitzung importieren")
        static let primaryTarget = L("Ordner, in dem neue Sitzungen entstehen")
        static let rename = L("Dateien beim Import nach dem Namensmuster unten umbenennen")
        static let variables = L("Verfügbare Platzhalter für das Namensmuster anzeigen")
        static let transliterate = L("ä → ae, ü → ue, ß → ss in Datei- und Ordnernamen, für NAS und Windows")
        static let onlyNew = L("Schon importierte Aufnahmen auf der Karte erkennen und überspringen")
        static let deleteAfter = L("Nach erfolgreichem Kopieren werden die Originale auf der Karte gelöscht. Nicht rückgängig zu machen.")
        static let occasion = L("Wozu gehören die Fotos? Das Wort kommt in den Namen der Sitzung, z. B. Madeira")
        static let moreOptions = L("Namen, Metadaten, Umbenennen und Sicherungskopie ein- oder ausblenden; ausgeblendet gelten sie weiter")
        static let takeAll = L("Filter für Sterne und Dateityp aufheben, damit alle ausgewählten Aufnahmen importiert werden")
        static let cardActionMissing = L("Löschen und Auswerfen sind noch nicht eingebaut; die Karte bitte im Finder leeren und auswerfen")
        static let sessionName = L("Name des Ordners, der für diesen Import angelegt wird, z. B. Datum und Anlass")
        static let importNumber = L("Laufende Nummer dieses Imports; nur nötig, wenn der Name {iseq} enthält")
        static let subfolder = L("Ordner innerhalb der Sitzung, in den die Aufnahmen kommen; leer lassen, wenn keiner nötig ist")
        static let fileName = L("Muster für die neuen Dateinamen; „Variablen …“ zeigt alle Platzhalter")
        static let findCards = L("Noch einmal nach eingelegten Speicherkarten suchen")
        static let statusPill = L("Nur diese Aufnahmen anzeigen; ein erneuter Klick zeigt wieder alle")
        static let selectNone = L("Auswahl aufheben; importiert wird dann nichts")
        static let camera = L("Nur Aufnahmen bestimmter Kameras anzeigen")
        static let search = L("Aufnahmen nach Dateiname suchen")
        static let thumbSize = L("Größe der Miniaturen")
        static let eject = L("Speicherkarte nach dem Import automatisch auswerfen")
        static let secondary = L("Zusätzlich eine Sicherungskopie in einen zweiten Ordner schreiben, z. B. auf das NAS")
        static let secondaryFolder = L("Ordner für die Sicherungskopie wählen")
        static let presets = L("Import-Einstellungen als Vorgabe sichern oder laden")
        static let deselectImported = L("Aufnahmen, die schon einmal importiert wurden, aus der Auswahl nehmen")
        static let run = L("Ausgewählte Aufnahmen in das Ziel kopieren")
        static let cancelRunning = L("Laufenden Import abbrechen; bereits kopierte Dateien bleiben erhalten")
        // Gesperrt: Gründe
        static let selectPhoto = L("Aufnahme für den Import auswählen")
        static let deselectPhoto = L("Aufnahme vom Import ausnehmen")
        static let previousPhoto = L("Vorherige Aufnahme der Karte zeigen (←)")
        static let nextPhoto = L("Nächste Aufnahme der Karte zeigen (→)")
        static let needSource = L("Zuerst eine Quelle wählen")
        static let needPrimary = L("Kein Zielordner festgelegt")
        static let needSecondary = L("Kein Ordner für die Sicherungskopie festgelegt")
        static let nothingSelected = L("Keine Aufnahmen ausgewählt")
        static let planning = L("Aufnahmen werden noch ermittelt")
        static let running = L("Import läuft bereits")
    }

    enum Export {
        static let chooseFolder = L("Zielordner für die JPEGs wählen")
        static let longEdge = L("Längste Bildseite in Pixel; 3600 px entsprechen 300 DPI bei etwa 30 cm")
        static let quality = L("Höher = bessere Qualität, größere Dateien; 0,9 ist für Fotobücher meist ideal")
        static let chronological = L("Dateinamen 001_, 002_ … nach Aufnahmezeit, damit der Fotobuch-Editor richtig sortiert")
        static let applyDevelop = L("Belichtung, Farbe und Beschnitt aus Photo_sort in die JPEGs übernehmen")
        static let preferOutput = L("Gibt es schon ein fertiges Bild in Output/, wird es statt des RAWs exportiert")
        static let start = L("JPEGs in den Zielordner exportieren; Originale bleiben unverändert")
        static let openFinder = L("Exportierte Dateien im Finder zeigen")
        static let cancel = L("Export abbrechen")
        static let recipe = L("Gespeicherte Export-Einstellungen wählen; das Standard-Rezept entspricht den Vorgaben")
        static let saveRecipe = L("Die aktuellen Einstellungen (ohne Zielordner) unter einem Namen als Rezept speichern")
        static let deleteRecipe = L("Das gewählte Rezept löschen")
        static let deleteStandardRecipe = L("Das Standard-Rezept lässt sich nicht löschen")
        // Gesperrt: Gründe
        static let needFolder = L("Zuerst einen Zielordner wählen")
        static let noPhotos = L("Keine Fotos ausgewählt")
        static let running = L("Export läuft bereits")
    }

    enum EditWith {
        static let menu = L("Foto in einem anderen Bildprogramm öffnen. Dort in den Ordner Output exportieren: ")
            + L("Photo_sort legt das Ergebnis als Variante zum Original")
        static let stack = L("Original mit seinen Bearbeitungen aus anderen Bildprogrammen; klicken zum Auf- oder Zuklappen")
        static func notInstalled(_ name: String) -> String { L("\(name) ist auf diesem Mac nicht installiert") }
    }

    enum Develop {
        static let autoOptimize = L("Belichtung, Kontrast und Farbe automatisch verbessern; die Regler wirken zusätzlich")
        static let sliders = L("Doppelklick setzt zurück")
        static let exposure = L("Belichtung in Blendenstufen · Doppelklick setzt zurück")
        static let crop = L("Seitenverhältnis für den Beschnitt (z. B. 4:3 oder 1:1 für das Fotobuch)")
        static let copy = L("Einstellungen dieses Fotos merken")
        static let paste = L("Gemerkte Einstellungen auf das aktuelle Foto übertragen")
        static let pasteDisabled = L("Zuerst Einstellungen kopieren")
        static func applyToSelected(_ count: Int) -> String {
            L("Kopierte Einstellungen auf \(count == 1 ? L("das ausgewählte Foto") : L("alle \(count) ausgewählten Fotos")) übertragen")
        }
        static let reset = L("Alle Anpassungen dieses Fotos entfernen; das Original ist nie verändert")
        static let openLandscapePost = L("Foto zur ausführlichen Bearbeitung in Landscape Post öffnen")
        static let exportJPEG = L("Foto mit diesen Anpassungen als JPEG für das Fotobuch speichern")
    }

    enum Settings {
        static let language = L("Sprache der Oberfläche; „Wie der Mac“ folgt den Systemeinstellungen")
        static let restart = L("Photo_sort beenden und gleich wieder öffnen")
        static let presetNumbers = L("Etiketten auf Zifferntasten legen (Sterne 1–5, Etiketten 6–9 und L)")
        static let reset = L("Alle Tastenkürzel auf die Standardbelegung zurücksetzen")
        static let recorder = L("Klicken und neue Taste drücken; Esc bricht ab, Rücktaste entfernt die Belegung")
        static let presetLetters = L("Etiketten auf Buchstaben und Zeichen legen (Zielsammlung auf ⇧B)")
    }

    enum Calendar {
        static let month = L("Klick zeigt nur Fotos aus diesem Monat, erneuter Klick alle; ein hierher gezogenes Foto kommt zu diesem Monat dazu")
        static let title = L("Titelbild des Kalenders; ein hierher gezogenes Foto ersetzt das bisherige, das in seinen Monat zurückgeht")
        static let openPhoto = L("Doppelklick öffnet die Fotos")
        static let fieldWarning = L("Mindestens ein Foto ist für den Druck zu klein oder noch nicht ausgegeben")
        static let undated = L("Fotos ohne Aufnahmedatum gehören zu keinem Monat, lassen sich aber auf jedes Feld ziehen")
        static let projectName = L("Name des Kalenders; die vier Stufen-Sammlungen tragen ihn im Namen")
        static let year = L("Nur Fotos aus diesem Aufnahmejahr verwenden; „Alle Jahre“ nimmt auch ältere")
        static let paper = L("Größe des Kalenderblatts; das Titelbild füllt es ganz, Monatsfotos höchstens die halbe Breite. Danach richtet sich, welche Dateien zu klein sind")
        static let addSource = L("Ordner mit bearbeiteten Fotos wählen; Ordner lassen sich auch hierher ziehen")
        static let allFinished = L("Einschalten, wenn in diesem Ordner nur fertige Fotos liegen; sonst zählen nur Output und grünes Etikett")
        static let showAllSources = L("Alle Quellordner anzeigen")
        static let showFewerSources = L("Nur die ersten Quellordner anzeigen")
        static let unreachable = L("Ordner nicht erreichbar, z. B. weil das Laufwerk nicht angeschlossen ist")
        static let includeMarked = L("Auch Fotos mit grünem Etikett aufnehmen, die noch nicht ausgegeben sind")
        static let target = L("Gewünschte Anzahl Fotos in dieser Stufe")
        static let targetMust = L("Fotos im Kalender: ein Titelbild und 3 bis 6 je Monat, also 37 bis 73")
        static let newProject = L("Neuen Jahreskalender anlegen: bearbeitete Fotos suchen, auf Stufen und Monate verteilen, ausgeben")
        static let propose = L("Alle Fotos neu auf Stufen und Monate verteilen; gespeichert wird erst mit „Vorschlag übernehmen“")
        static let adopt = L("Den Vorschlag speichern; er ersetzt Stufen und Monate des Projekts (⌘Z stellt sie wieder her)")
        static let review = L("Foto für Foto entscheiden, was in den Kalender kommt: erst Must Have, dann Nice, Additional und Rest")
        static let reviewTarget = L("Wie viele Fotos in den Kalender sollen. Jederzeit änderbar; es werden keine Fotos verschoben")
        static let export = L("Titelbild und Monatsbilder als JPEG ausgeben, nach Monaten benannt")
        static let monthFilterChip = L("Monatsfilter aufheben")
        static let assignMonth = L("Foto zu einem Monat dazulegen oder als Titelbild nehmen; es kommt damit auch nach „Must Have“")
        static let ratingNote = L("Im Kalender gelten Sterne und Etikett für die gezeigte Datei, nicht für die Aufnahme.")
        static let versions = L("Andere fertige Datei dieses Fotos verwenden; Stufe und Monat bleiben")
        static let search = L("Bearbeitete Fotos in den Quellordnern suchen; Originale bleiben unverändert")
        static let cancelSearch = L("Laufende Suche abbrechen")
        static let create = L("Sammlungen Must Have, Nice, Additional und Rest anlegen; Originale bleiben, wo sie sind")
        static let refresh = L("Neu suchen: Neue Fotos kommen in den Rest, vorhandene behalten Stufe und Monat")
        static let showHint = L("Betroffene Fotos oder Monate anzeigen")
        static let help = L("Hilfe zum Jahreskalender öffnen")
        static let noteNew = L("Beim letzten Aktualisieren dazugekommen")
        static let noteNotExported = L("Nur als fertig markiert; zuerst in Landscape Post ausgeben, sonst fehlt das Foto in der Ausgabe")
        static let exportFolder = L("Zielordner für die Kalenderbilder wählen")
        static let exportSize = L("Größte erlaubte lange Seite; kleinere Dateien werden nie vergrößert")
        static let exportQuality = L("Höher = bessere Qualität, größere Dateien")
        static let exportNice = L("Fotos der Stufe „Nice“ zusätzlich in einen eigenen Unterordner ausgeben")
        static let exportStart = L("Kalenderbilder in den Zielordner ausgeben; Originale bleiben unverändert")
        static let exportCancel = L("Ausgabe abbrechen; schon ausgegebene Dateien bleiben erhalten")
        static let exportReveal = L("Ausgegebene Dateien im Finder zeigen")
        // Gesperrt: Gründe
        static let searching = L("Die Suche läuft noch")
        static let needSource = L("Zuerst mindestens einen Quellordner hinzufügen")
        static let needSearch = L("Zuerst Fotos suchen")
        static let nameTaken = L("Ein anderes Projekt heißt schon so – anderen Namen wählen oder „Bestehendes Projekt ersetzen“ einschalten")
        static let searchOutdated = L("Quellen, Jahr oder Merkmale wurden geändert – zuerst neu suchen")
        static let projectChanged = L("Das Projekt wurde inzwischen geändert – Vorschlag verwerfen oder neu vorschlagen")
        static let exportNeedsProject = L("Zuerst die Sammlungen anlegen")
        static let exportInSource = L("Der Zielordner wird beim Aktualisieren mit durchsucht; die Kalenderbilder kämen als neue Fotos ins Projekt. Bitte einen Ordner außerhalb der Quellen wählen.")
        static let noStacks = L("Stapel gibt es im Jahreskalender nicht")
        static let exportNothing = L("Kein belegtes Feld mit fertiger Datei")
        static let exportNoNice = L("Keine fertigen Fotos in der Stufe „Nice“")
    }

    enum Common {
        static let moreInfo = L("Mehr erfahren")
    }
}

extension View {
    /// Zeigt im gesperrten Zustand den Grund statt der normalen Erklärung und sperrt das Element.
    ///
    /// Tooltips auf deaktivierten Elementen: `.help` wird bewusst NACH `.disabled` gesetzt, also am
    /// umschließenden Modifier und nicht am gesperrten Knopf selbst. Der Tooltip hängt damit an einer
    /// Ansicht, die nicht selbst „deaktiviert“ ist. Das ist eine Überlegung aus dem Code, kein Test im
    /// laufenden Fenster (in der Entwicklungsumgebung ist kein GUI-Zugriff möglich); ob macOS 26 den
    /// Tooltip eines gesperrten Knopfes zeigt, muss daher manuell nachgeprüft werden.
    func help(_ text: String, disabledReason: String?) -> some View {
        self.disabled(disabledReason != nil)
            .help(disabledReason ?? text)
    }

    /// Tooltip mit dem aktuell belegten Kürzel, z. B. „In Stufe Must Have verschieben (⌥1)“.
    /// `settings` ist der `@State shortcutSettings` der jeweiligen Ansicht, damit Änderungen sofort greifen.
    func help(_ text: String, action: RatingAction, settings: ShortcutSettings) -> some View {
        let sc = settings.shortcut(for: action)
        return self.help(sc.isAssigned ? "\(text) (\(sc.displayString))" : text)
    }
}

/// Kleines ⓘ neben einem Toggle; Klick öffnet ein Popover mit der ausführlichen Erklärung
/// und optional einem Link ins Handbuch (`onMore`, die Anbindung erfolgt an anderer Stelle).
struct InfoButton: View {
    let text: String
    var onMore: (() -> Void)?
    @State private var shown = false

    init(_ text: String, onMore: (() -> Void)? = nil) {
        self.text = text
        self.onMore = onMore
    }

    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "info.circle") }
            .buttonStyle(.borderless)
            .help(Tip.Common.moreInfo)
            .accessibilityLabel(Tip.Common.moreInfo)
            .popover(isPresented: $shown) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let onMore {
                        Button("Im Handbuch lesen …") { shown = false; onMore() }
                            .buttonStyle(.link)
                    }
                }
                .padding()
                .frame(width: 320)
            }
    }
}
