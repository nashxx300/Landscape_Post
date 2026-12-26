import LandscapeCore
import Foundation

/// Erklärungen für die Tooltips der Einstellungen (Regler, Auswahlmenüs): Name in der ersten Zeile,
/// darunter in einem Satz, was die Einstellung bewirkt. Knöpfe zeigen weiterhin nur ihren Namen.
enum SettingHelp {
    /// Tooltip für eine Einstellung; `explanation` ersetzt den Eintrag aus der Tabelle (für mehrdeutige Namen).
    static func tooltip(_ title: String, _ explanation: String? = nil, resettable: Bool = false) -> String {
        var lines = [title]
        if let e = explanation ?? texts[title] { lines.append(e) }
        if resettable { lines.append(tr("Doppelklick setzt zurück.")) }
        return lines.joined(separator: "\n")
    }

    // Mehrdeutige Namen, die je nach Ort etwas anderes bedeuten.
    static let brushOpacity = tr("Wie stark ein einzelner Strich deckt. Niedrig (10–30 %) und mehrfach überstreichen ergibt weiche Übergänge.")
    static let glowSize = tr("Durchmesser des innersten Lichtkreises, bezogen auf die Bildbreite.")
    static let hueShift = tr("Dreht alle Farben im Farbkreis, z. B. Grün Richtung Gelb.")
    static let tintHue = tr("Farbe der Tönung: 30–40° warm (Sepia), 200–220° kühl (Blau).")
    static let tintSaturation = tr("Wie kräftig die Tönung ist.")

    /// Schwarzweiß: Erklärung je Farbe.
    static func blackWhite(_ name: String) -> String {
        tr("Wie hell die \(name) im Schwarzweißbild werden.")
    }

    /// Farbmischer: Erklärung je Farbband und Modus (0 = Farbton, 1 = Sättigung, 2 = Luminanz).
    static func hsl(_ band: String, mode: Int) -> String {
        switch mode {
        case 0: tr("Verschiebt den Farbton der \(band)töne zu den Nachbarfarben.")
        case 1: tr("Macht die \(band)töne kräftiger oder blasser.")
        default: tr("Hellt die \(band)töne auf oder dunkelt sie ab.")
        }
    }

    /// Nach der Übersetzung können zwei Namen gleich lauten – dann gilt der erste.
    private static let texts = Dictionary(entries.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })

    private static let entries: KeyValuePairs<String, String> = [
        // Weißabgleich
        tr("Temperatur"): tr("Bildfarbe kühler (blau) oder wärmer (gelb)."),
        tr("Tönung"): tr("Gleicht einen Grün- oder Magentastich aus."),
        // Belichtung
        tr("Belichtung"): tr("Gesamthelligkeit in Blendenstufen."),
        tr("Kontrast"): tr("Abstand zwischen hellen und dunklen Tönen."),
        tr("Lichter"): tr("Zieht helle Töne herunter und holt Zeichnung aus der Reserve der RAW-Datei, Weiß bleibt weiß; Plus hellt auf."),
        tr("Tiefen"): tr("Hellt dunkle Bereiche auf oder dunkelt sie ab; tiefstes Schwarz ändert sich weniger, die Lichter bleiben."),
        tr("Weiß"): tr("Verschiebt nur den hellsten Punkt: mehr Brillanz oder Schutz vor ausgefressenen Stellen."),
        tr("Schwarz"): tr("Verschiebt nur den dunkelsten Punkt: tieferes Schwarz oder mehr Zeichnung darin."),
        // Präsenz
        tr("Klarheit"): tr("Kontrast in den Mitteltönen: Strukturen in Fels und Wolken treten hervor."),
        tr("Dunst entfernen"): tr("Löst Schleier in Ferne und Nebel und gibt flauen Bildern Tiefe; negativ macht das Bild duftiger."),
        tr("Dynamik"): tr("Sättigt blasse Farben stärker als kräftige und schont Hauttöne; mit Sättigung zusammen gilt eine weiche Grenze."),
        tr("Sättigung"): tr("Sättigt alle Farben gleichmäßig; mit Dynamik zusammen gilt eine weiche Grenze."),
        // Farbbalance
        tr("Cyan – Rot"): tr("Verschiebt den gewählten Tonbereich zu Cyan oder Rot."),
        tr("Magenta – Grün"): tr("Verschiebt den gewählten Tonbereich zu Magenta oder Grün."),
        tr("Gelb – Blau"): tr("Verschiebt den gewählten Tonbereich zu Gelb oder Blau."),
        // Tonwerte
        tr("Schwarz ein"): tr("Tonwert, der zu Schwarz wird – alles darunter wird abgeschnitten."),
        tr("Gamma"): tr("Helligkeit der Mitteltöne, ohne Schwarz und Weiß zu verschieben."),
        tr("Weiß ein"): tr("Tonwert, der zu Weiß wird – alles darüber wird abgeschnitten."),
        tr("Schwarz aus"): tr("Hebt das Schwarz an: matte, ausgeblichene Schatten."),
        tr("Weiß aus"): tr("Senkt das Weiß ab: gedämpfte Lichter."),
        // Schärfen
        tr("Betrag"): tr("Stärke der Schärfung."),
        tr("Radius"): tr("Breite der Kanten, die geschärft werden, bis 3 Pixel. Für Landschaft meist 0,8–1,2."),
        tr("Detail"): tr("Niedrig lässt Rauschen und feinste Struktur weitgehend aus, hoch schärft alles mit."),
        tr("Maskieren"): tr("Ab 0 nimmt die Schärfung ruhige Flächen wie Himmel allmählich aus, bei 100 bleiben nur die Kanten."),
        // Optik
        tr("Vignette"): tr("Ränder abdunkeln (negativ) oder aufhellen (positiv)."),
        tr("Rauschreduzierung"): tr("Glättet Helligkeitsrauschen; zu viel lässt feine Details verschwinden."),
        tr("Farbrauschen"): tr("Entfernt bunte Flecken in dunklen Flächen; die Zeichnung bleibt."),
        // Ebene und Maske
        tr("Deckkraft"): tr("Wie stark die Ebene wirkt – 0 % unsichtbar, 100 % volle Wirkung."),
        tr("Schwarzpunkt"): tr("Maskenwerte bis hier werden schwarz – die Maske zieht sich aus den Übergängen zurück."),
        tr("Weißpunkt"): tr("Maskenwerte ab hier werden weiß – die Maske wird in den Übergängen voller."),
        tr("Dichte"): tr("Maximale Stärke der Maske; unter 100 % schimmert das Darunterliegende überall durch."),
        tr("Verkleinern"): tr("Plus zieht die Maskenkante nach innen (gegen helle Säume), Minus erweitert sie."),
        tr("Weiche Kante"): tr("Weicher Übergang am Rand der Maske."),
        tr("Drehung"): tr("Dreht die Ellipse der radialen Maske."),
        tr("Von"): tr("Untere Helligkeit des Luminanzbereichs – dunklere Töne fallen aus der Maske."),
        tr("Bis"): tr("Obere Helligkeit des Luminanzbereichs – hellere Töne fallen aus der Maske."),
        tr("Glättung"): tr("Weicher Übergang an den Grenzen des Luminanzbereichs."),
        tr("Farbton"): tr("Mitte des Farbbereichs, der maskiert wird."),
        tr("Breite"): tr("Wie viele Nachbarfarben zum Farbbereich gehören."),
        // Pinsel
        tr("Größe"): tr("Durchmesser des Pinsels in Pixeln."),
        tr("Härte"): tr("Kante des Pinsels: 0 % weich auslaufend, 100 % scharf begrenzt."),
        // Glow
        tr("Wachstum"): tr("Wie viel größer jeder weitere Lichtkreis ist als der vorige."),
        tr("Anzahl Kreise"): tr("Wie viele weiche Lichtkreise übereinanderliegen."),
        // Sterne
        tr("Weichzeichnen"): tr("Wie stark der Himmel weichgezeichnet wird, bis kein Rauschen mehr zu sehen ist."),
        tr("Rauschen"): tr("Feines monochromes Korn, damit der weichgezeichnete Himmel natürlich wirkt."),
        tr("Sterne ab"): tr("Ab welcher Helligkeit ein Punkt als Stern gilt und scharf bleibt."),
        tr("Aufhellen"): tr("Hebt die erkannten Sterne zusätzlich an."),
        // Lichtverschmutzung, Sterne verkleinern
        tr("Verlauf entfernen"): tr("Wie viel des geschätzten Himmelsverlaufs (Lichtglocken, Aufhellung zum Horizont) abgezogen wird."),
        tr("Farbstich entfernen"): tr("Macht den Himmelshintergrund neutral grau statt orange oder grün."),
        tr("Feinheit"): tr("Form des Hintergrunds: Ebene für einfache Verläufe, Gewölbt für Lichtglocken, Frei für unregelmäßige."),
        tr("Wirkung"): tr("Wie stark die Sterne verkleinert werden."),
        tr("Sterngröße"): tr("Um wie viele Pixel die Sterne schrumpfen; größere Werte auch für helle Sterne."),
        tr("Empfindlichkeit"): tr("Ab welchem Helligkeitsvorsprung ein Punkt als Stern gilt; höher = nur helle Sterne."),
        // Zuschnitt und Export
        tr("Drehen"): tr("Dreht das Bild im Zuschnitt, z. B. um den Horizont gerade zu richten."),
        tr("Seitenverhältnis"): tr("Verhältnis von Breite zu Höhe des Zuschnitts."),
        tr("Format"): tr("TIFF oder PNG mit 16 Bit zum Weiterbearbeiten, JPEG oder HEIC zum Zeigen."),
        tr("Farbraum"): tr("sRGB für Web und Bildschirm, Display P3 oder Adobe RGB für große Farbräume und Druck."),
        tr("Größe (lange Seite)"): tr("Verkleinert das Bild auf diese Länge der langen Seite."),
        tr("Qualität"): tr("Kompression: höher = bessere Qualität, größere Datei."),
        tr("Füllmethode"): tr("Wie die Ebene mit dem Darunterliegenden verrechnet wird."),
        tr("Kanal"): tr("Grau wertet die Helligkeit aus, Rot, Grün und Blau den einzelnen Farbkanal; alle verstellten Kanäle wirken zusammen."),
        tr("Helligkeit"): tr("Hellt Richtung Weiß auf oder dunkelt Richtung Schwarz ab."),
        tr("Färben"): tr("Tönt das Bild einfarbig, die Helligkeit bleibt."),
        tr("Mitte"): tr("Bei welcher Helligkeit die Mittenfarbe des Verlaufs liegt."),
        tr("Unterordner"): tr("Ordner in der Ausgabe für diesen Durchgang, z. B. ein Auftrag oder Event; leer = direkt in der Ausgabe, Platzhalter sind erlaubt."),
        tr("Rezeptname"): tr("Name des Rezepts in der Liste, auch als Platzhalter {rezept} verwendbar."),
        tr("Rezept-Ordner"): tr("Eigener Ordner des Rezepts im Ziel, damit z. B. Web und Druck getrennt liegen; leer = direkt ins Ziel."),
        tr("Danach im Finder zeigen"): tr("Öffnet nach dem Export ein Finder-Fenster mit den neuen Dateien."),
        tr("Dateiname"): tr("Name der exportierten Datei, Platzhalter sind erlaubt."),
        tr("Ausgabeschärfung"): tr("Für Bildschirm oder Druck schärfen; wirkt nur auf die Helligkeit und erst nach dem Verkleinern."),
        // Import
        tr("Importieren"): tr("Alle Bilder mit den gewählten Sternen oder nur die in der Übersicht markierten."),
        tr("Sterne"): tr("Nur Bilder mit diesen Bewertungen werden übernommen."),
        tr("Dateien"): tr("Welche Dateitypen kopiert werden."),
        tr("Importieren in"): tr("Neue Session anlegen oder in die geöffnete Session übernehmen."),
        tr("Primärziel"): tr("Ordner, in dem neue Sessions angelegt werden."),
        tr("Session-Name"): tr("Name der neuen Session, Platzhalter sind erlaubt."),
        tr("Nächste Importnummer {iseq}"): tr("Zähler für den Platzhalter {iseq}, steigt mit jedem Import."),
        tr("Unterordner in Capture"): tr("Ordner innerhalb von Capture, in den die Bilder kommen."),
        tr("Umbenennen"): tr("Dateien beim Kopieren nach der Vorlage umbenennen."),
        tr("Name"): tr("Vorlage für den Dateinamen, Platzhalter sind erlaubt."),
        tr("Nächste Nummer {seqn}"): tr("Zähler für den Platzhalter {seqn}, steigt mit jeder Datei."),
        tr("Umlaute ersetzen"): tr("Schreibt ä, ö, ü, ß als ae, oe, ue, ss – sicherer für andere Systeme und das Web."),
        tr("Metadatenvorlage"): tr("Schreibt Urheber, Copyright, Stichwörter usw. aus der Vorlage in jede Datei."),
        tr("Nur neue"): tr("Bilder, die schon einmal importiert wurden, werden übersprungen."),
        tr("Karte auswerfen"): tr("Wirft die Speicherkarte nach erfolgreichem Import aus."),
        tr("Sekundärziel"): tr("Legt beim Import gleichzeitig eine Sicherungskopie in einem zweiten Ordner an."),
        tr("Stichwörter"): tr("Ergänzen hängt die Stichwörter an vorhandene an, Ersetzen überschreibt sie."),
        // Session und Alben
        tr("Vorlage"): tr("Ordnerstruktur und Benennung der neuen Session."),
        tr("In neuem Fenster öffnen"): tr("Öffnet die Session in einem eigenen Fenster statt im aktuellen."),
        tr("Farbetikett"): tr("Nur Bilder mit diesem Farbetikett."),
        tr("Abgelehnte"): tr("Ob abgelehnte Bilder ausgeblendet, mitgezeigt oder allein gezeigt werden."),
        tr("Dateiname enthält"): tr("Nur Bilder, deren Dateiname diesen Text enthält."),
        tr("Nur RAW-Dateien"): tr("Blendet JPEG, TIFF und andere Nicht-RAW-Dateien aus."),
        tr("Filter"): tr("Zeigt nur Aufnahmen mit mindestens dieser Bewertung."),
        tr("Nach Bewertung weiter"): tr("Springt nach dem Vergeben von Sternen automatisch zum nächsten Bild."),
        tr("Dateiname suchen"): tr("Zeigt nur Aufnahmen, deren Dateiname diesen Text enthält."),
        tr("Vorschaugröße"): tr("Größe der Vorschaubilder in der Galerie (auch mit + und − auf der Tastatur)."),
    ]
}
