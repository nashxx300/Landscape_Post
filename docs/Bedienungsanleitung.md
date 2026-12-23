# Landscape Post – Bedienungsanleitung

Stand: 22.12.2026 · In der App: Menü *Hilfe* (⌘?), dort auch „Hilfe zu“ der gerade offenen Station.

Landscape Post ersetzt den klassischen Ablauf aus Sichten, RAW-Entwicklung und Ebenenbearbeitung in getrennten Programmen durch **ein Projekt
pro Bild**. Ein Projekt enthält die Aufnahmen einer Serie, ihre Entwicklung, die Ebenen mit Masken und die
Ebenen für Licht und Farbe. Bis zum Export bleibt alles änderbar: Wer am Ende merkt, dass eine Fokusaufnahme
zu dunkel ist, ändert das in „Entwickeln“, und das fertige Bild rechnet sich neu.

Die App führt durch die **Stationen** eines **Ablaufs**. Man wechselt mit ⌘1, ⌘2 … oder über das Menü *Station*
und kann jederzeit zurückspringen. Jede Variante hat ihren Ablauf (Symbol links neben den Stationen oder Menü
*Station → Ablauf*):

- **Landschaft** – alle fünf Stationen (unten), für Serien: Fokus, Belichtung, Wellen, Panorama.
- **Einzelbild** – nur *1 Sichten → 2 Entwickeln → 3 Export*. **Doppelklick auf ein Bild in Sichten** öffnet es
  so direkt in Entwickeln; gibt es dafür schon eine Einzelbild-Variante, geht diese auf. Ebenen & Masken,
  Farbbalance, Kurve und Tonwerte gibt es auch hier, Zuschnitt und Export ohne Kombinieren.
- Später: **Makro**.

```
 1 Sichten  →  2 Entwickeln  →  3 Kombinieren  →  4 Licht & Farbe  →  5 Export
 Serie,        eine Entwicklung   Ebenen, Masken,   lokale Filter,      Zuschnitt,
 Sterne        für alle,          Fokus-Stack,      Farbe, D&B, Glow,   Schärfen,
               angleichen         Stapel, Panorama  Reparatur           Formate
```

---

## Inhalt

1. [Kurzanleitung: vom Shooting zum fertigen Bild](#1-kurzanleitung-vom-shooting-zum-fertigen-bild)
2. [Bildansicht: zoomen, verschieben, malen](#2-bildansicht-zoomen-verschieben-malen)
3. [Sessions: Ablage und Import](#3-sessions-ablage-und-import)
4. [Station 1 – Sichten](#4-station-1--sichten)
5. [Station 2 – Entwickeln](#5-station-2--entwickeln)
6. [Station 3 – Kombinieren](#6-station-3--kombinieren)
7. [Station 4 – Licht & Farbe](#7-station-4--licht--farbe)
8. [Station 5 – Export](#8-station-5--export)
9. [Projekte sichern und Rückgängig](#9-projekte-sichern-und-rückgängig)
10. [Alle Tastenkürzel](#10-alle-tastenkürzel)
11. [Grenzen und Tipps](#11-grenzen-und-tipps)

---

## 1. Kurzanleitung: vom Shooting zum fertigen Bild

Beispiel: eine Fokusreihe vom Stativ mit einer dunkleren Aufnahme für den Himmel, wie in *Drei Zinnen*.

1. **Karte sichten** (⇧⌘K): Karte einstecken, mit Leertaste ins Einzelbild, mit 1–5 bewerten. Nach jeder
   Ziffer kommt das nächste Bild. 1 Stern heißt „nicht importieren“.
   **Importieren** (⇧⌘I oder der Knopf oben): *Neue Session*, Event und
   Ort in der Metadatenvorlage eintragen. Die App legt die Session an, z. B. `Foto-050_2026-10-17_Drei Zinnen`,
   und kopiert die RAWs umbenannt direkt nach `Capture/`. Die Karte bleibt unverändert.
2. Wer lieber zuerst eine leere Session anlegt: **Neue Session** (⌘N), dann importieren in diese Session.
3. **Sichten** (⌘1): Die App fasst zusammengehörige Aufnahmen zu Serien zusammen, etwa „Fokusreihe · 6“.
   Mit den Pfeiltasten durchgehen, mit Leertaste groß ansehen und mit 1–5 Sterne vergeben.
   Bei der passenden Serie oben **„Projekt erstellen“** klicken.
4. **Entwickeln** (⌘2): Die Vorgabe „Standard“ ist schon gesetzt. Belichtung, Lichter und Tiefen für die
   ganze Serie einstellen. Dann in der linken Leiste die Rollen prüfen (Rechtsklick › Rolle) und
   **„Alle an Basis angleichen“** drücken.
5. **Kombinieren** (⌘3): Die Station zeigt, was mit den Rollen passieren wird; **„Ebenen aufbauen“**. Die App
   richtet die Aufnahmen aus, sortiert die Fokusreihe und berechnet Masken. Danach links **Nächste Schritte**
   abarbeiten (z. B. Welle einmalen, Fokusmasken mit M prüfen), mit Y das Ergebnis mit der Basis vergleichen.
6. **Licht & Farbe** (⌘4): Rechts unter **Ebenen & Masken** eine Ebene wählen oder anlegen (Radial T,
   Verlauf L oder Pinsel B direkt im Bild legt eine an). Die Regler darunter wirken dann nur in deren Maske.
   Spezialebenen über **+**: *Dodge & Burn*, *Glow*, *Vignette* …
   Zuschneiden mit **C** (oder dem Zuschnitt-Symbol in der Werkzeugleiste über dem Bild), ↩ übernimmt; danach
   zeigt die Ansicht nur noch den Ausschnitt.
7. **Export** (⌘5): Die Vorschau zeigt den Zuschnitt aus Licht & Farbe; ohne Zuschnitt sitzt er automatisch auf
   dem gültigen Bereich. Rezepte anhaken (z. B. *TIFF 16 Bit* und *Web*), bei Bedarf einen Unterordner für
   diesen Durchgang eintragen und **„In Ausgabe exportieren“** (⌘E). Die Dateien landen in `Output/`;
   **Im Finder zeigen** (⇧⌘R) öffnet sie.
8. **Sichern**: Varianten werden von selbst gesichert, als `Variants/NAME.landscape` in der Session.

---

## 2. Bildansicht: zoomen, verschieben, malen

Diese Bedienung gilt in den Stationen 2 bis 5.

| Aktion | Bedienung |
|---|---|
| Zoomen | Trackpad mit zwei Fingern aufziehen oder Scrollrad. Der Punkt unter dem Mauszeiger bleibt stehen. |
| 100 % / Einpassen | Doppelklick ins Bild |
| Verschieben | Hand-Werkzeug (H) oder **Leertaste halten** und ziehen, auch während der Pinsel aktiv ist |
| Pinsel | B; Größe mit `[` und `]`, Farbe Weiß/Schwarz mit X tauschen |
| Radialfilter drehen | Knopf am Stiel über der Ellipse ziehen oder Trackpad mit zwei Fingern drehen (Station 4) |

**Aufbau aller Stationen:** in der Mitte das Bild, **rechts die Werkzeuge** (Inspektor), links nur, was navigiert
(Ordner in Sichten, Serie in Entwickeln). Das gilt einheitlich in allen fünf Stationen. Wer die Werkzeuge lieber links
hat, schaltet **Darstellung → Werkzeuge links** ein: Alle Stationen werden gespiegelt, auch Sichten.
Über dem Bild steht in jeder Station dieselbe **Werkzeugleiste**: ganz außen die Schalter für die linke und rechte
Spalte (⌥⌘L, ⌥⌘R), links die Werkzeuge im Bild (Hand, Pinsel …), rechts Ansicht, Rückgängig und die Hauptaktion der
Station (in Kombinieren *Aufbauen*). Per Rechtsklick lässt sie sich in jeder Bearbeitungsstation anpassen.

**Elemente ein- und ausschalten:** Im Menü **Darstellung** und im Knopf *Ansicht anpassen* rechts in der Werkzeugleiste stehen
Werkzeugleiste, linke und rechte Spalte, Histogramm, Filmstreifen und Galerie zum An- und Abhaken. Ist die
Werkzeugleiste aus, kommt sie über das Menü Darstellung zurück.

**Position:** An denselben Stellen legt *Position der Werkzeugleiste* fest, ob sie **oben**, **links** oder **rechts** am Bild
steht (seitlich zeigt sie nur Symbole), und *Position des Filmstreifens*, ob er **unten**, **links** oder **rechts** steht.
Beides gilt für alle Bearbeitungsstationen.

**Eigene Reiter:** *Darstellung → Reiter und Werkzeuge einrichten …*, derselbe Eintrag im Knopf *Ansicht anpassen* oder **…**
rechts in der Reiterleiste klappt das Einrichten auf. Oben die Spalte wählen, mit **+** einen Reiter anlegen, Name und
Symbol vergeben, mit den Pfeilen verschieben, mit dem Papierkorb schließen. Darunter die Werkzeuge an- und abhaken und
durch Ziehen ordnen. Dasselbe Werkzeug darf in mehreren Reitern stehen. Alles wirkt sofort und wird je Station gemerkt.

**Werkzeuge anordnen** (in Entwickeln, Kombinieren, Licht & Farbe und Export gleich): Rechtsklick auf die Kopfzeile
eines Werkzeugs › *Ausblenden*, *Verschieben nach* (andere Spalte, Reiter, neuer Reiter), *Nach oben/unten*; oder die
Kopfzeile an eine andere Stelle ziehen. Steht an einer Seite gerade keine Spalte, erscheint dort beim Ziehen eine
Ablagefläche. **Darstellung → Werkzeuge** blendet Werkzeuge ein und aus, **Darstellung →
Arbeitsbereich** wählt *Standard*, *Laptop* (eine Spalte mit Reitern) oder *Großer Bildschirm* (zwei Spalten) und sichert
eigene Anordnungen. Beim Wechsel fragt die App, ob ungesicherte Änderungen gesichert werden sollen. Der Filter *Alle / Basis /
Farbe / Detail* über den Werkzeugen erscheint nur, solange die Spalte keine Reiter hat.

**Inspektoren** sind in Sektionen gegliedert. Ein Klick auf
die Kopfzeile klappt eine Sektion auf oder zu; die App merkt sich das. In der Kopfzeile sitzen Symbolknöpfe für die
Sektion, etwa ↺ zum Zurücksetzen, und ⓘ mit einer Erklärung beim Darüberfahren.

Die meisten Knöpfe und Schalter zeigen nur ein **Symbol**. Hält man die Maus darüber, erscheint der Name. Die
Namen in dieser Anleitung (z. B. „Fein ausrichten“, „Horizont ausrichten“, „Luminanz erhalten“) sind diese Tooltips.
Eingeschaltete Schalter sind blau hinterlegt.

**Regler** bedienen:

| Aktion | Bedienung |
|---|---|
| Wert ändern | Knopf ziehen; ein Klick auf die Spur springt dorthin |
| Fein einstellen | beim Ziehen ⌥ halten (zehnmal feiner) |
| Wert eintippen | auf die Zahl rechts klicken, Wert eingeben (Komma oder Punkt), ↩; Esc bricht ab |
| Zurücksetzen | Doppelklick auf den Namen oder den Knopf |

Bei Reglern um null zeigt eine Mittelmarke den Nullpunkt, ein heller Balken die Abweichung. Temperatur, Tönung,
Dynamik, Sättigung, HSL und Farbbalance zeigen in der Spur die Farbe, in die der Regler verschiebt.

Einstellungen des Pinsels (Größe, Härte, Deckkraft) öffnet der Knopf mit der Anzeige „… px · … %“ in der
Symbolleiste. Dort gibt es auch Schnellwahlen wie *Hart (Fokus)* und *Weich (Himmel)*.

Die Vorschau rechnet mit einer **Arbeitsauflösung** (je nach Mac bis 4096 px an der langen Seite). Der Export
verwendet immer die volle Auflösung.

**Sprache:** *Landscape Post → Einstellungen …* (⌘,) wählt die Sprache: *Wie das System*, *Deutsch* oder *English*. Sie gilt
nach einem Neustart; der Knopf *Jetzt neu starten* sichert offene Varianten und öffnet die App wieder. Selbst vergebene
Namen und Namen in vorhandenen Projekten bleiben, wie sie sind. Platzhalter wie `{datum}` heißen in jeder Sprache gleich.

---

## 3. Sessions: Ablage und Import

Eine **Session** ist ein normaler Ordner im Finder für eine Tour oder einen Ort:

```
Dolomiten 2026-10/
├── Dolomiten 2026-10.lpsession   Steuerdatei (Alben, Favoriten, Benennung)
├── Capture/                      RAWs, direkt oder in Unterordnern
├── Selects/                      die besten Aufnahmen (⌘J)
├── Variants/                     Projekte (.landscape)
├── Output/                       fertige Bilder
└── Trash/                        Papierkorb der Session
```

Es gibt keinen Katalog und keine Datenbank. Alles lässt sich im Finder ansehen, verschieben und sichern.
Sterne und Farbetiketten stehen in XMP-Dateien neben den RAWs. Andere Bildprogramme lesen sie ebenfalls.

### Session anlegen und öffnen

| Befehl | Taste |
|---|---|
| Neue Session | ⌘N |
| Session öffnen (Datei `.lpsession` oder den Ordner) | ⌥⌘O |
| Ordner ohne Session sichten, z. B. direkt die Karte | ⇧⌘O |
| Zuletzt geöffnete Sessions | Menü *Session* bzw. Startbildschirm |

Beim Start öffnet die App die letzte Session wieder. Einen Session-Ordner aus einem anderen Programm mit
derselben Ordnerstruktur kann man direkt öffnen: Landscape Post übernimmt dessen Ordner und legt eine eigene Steuerdatei
daneben. An den Daten des anderen Programms ändert sich nichts.

### Karte sichten (⇧⌘K)

Man sichtet die Speicherkarte, bevor etwas kopiert wird. Steckt man eine Karte ein,
erscheint oben im Fenster ein Banner *Karte „KARTE 1“ · 212 Bilder · Sichten*. *Karte sichten* öffnet die
eingelegte Karte (bei mehreren oder keiner fragt die App). Das Fenster ist Station 1 mit allen Unterordnern
von `DCIM`, dazu eine Leiste oben:

`Speicherkarte · Importieren: ab 2 ★ · 143 von 212 · 7,9 GB · [Importieren …]`

- **Die Karte bleibt unverändert.** Die Sterne merkt sich die App
  (`~/Library/Application Support/Landscape Post/Karten/`). Steckt man die Karte später wieder ein, sind
  sie noch da. Beim Import kommen sie ins XMP der Kopien. Sterne aus der Kamera gelten als Startwert.
- Auf der Karte gibt es nur Sterne, keine Farbetiketten.
- Bewertete Bilder unter der Import-Grenze sind abgeblendet. Unbewertete bleiben hell, kommen aber bei
  *ab 2 ★* nicht mit.
- RAW und JPEG desselben Bilds teilen sich die Sterne.
- Ein Doppelklick zeigt das Einzelbild (auf der Karte gibt es nichts zu bearbeiten).
- **Schon importierte Bilder** tragen ein grünes Häkchen und zählen beim nächsten Import nicht mit (*Nur
  neue*). Die App merkt sich jede Kopie, auch wenn sie umbenannt wurde. Löscht man die Kopie, gilt das Bild
  wieder als neu.
- *Importieren …* öffnet das Import-Blatt mit dieser Karte als Quelle. Sind mehrere Bilder ausgewählt,
  bietet es *Nur die n ausgewählten Aufnahmen* an.

### Importieren (⇧⌘I)

Der Import geht aus jedem Fenster, auch ohne offene Session.

| Feld | Bedeutung |
|---|---|
| Quelle | Karte (wird vorgeschlagen, wenn eine mit `DCIM` steckt) oder Ordner; Unterordner werden mit durchsucht |
| Sterne | *Alle* oder *ab n ★*. Ab 2 ★ bleiben 1-Stern- und unbewertete Bilder auf der Karte. Gelesen wird das XMP neben der RAW, sonst die Bewertung aus der Kamera. |
| Dateien | Alle, nur RAW oder nur JPEG/TIFF/HEIF |
| Importieren in | **Neue Session** oder die offene Session |
| Primärziel | Ordner, in dem neue Sessions entstehen. Die App merkt es sich. Ohne Primärziel lässt sich nicht importieren. |
| Session-Name | Vorlage, z. B. `Foto-{iseq}_{datesortdash}_{event}` → `Foto-050_2026-10-03_Gruenfink`. Das Datum ist das der ersten Aufnahme. Gibt es den Ordner schon, kommt `_2` dazu. |
| Nächste Importnummer | Wert von `{iseq}`, zählt nach jedem Import in eine neue Session um 1 weiter |
| Umbenennen / Name | z. B. `Foto_{event}_{datesortdash}_{seqn}` → `Foto_Gruenfink_2026-10-03_0030.DNG` |
| Nächste Nummer | Wert von `{seqn}`, läuft über alle Importe weiter. Führende Nullen legen die Stellen fest (`0030`). RAW und JPEG desselben Bilds bekommen dieselbe Nummer. |
| Umlaute ersetzen | ü → ue usw., nur in Ordner- und Dateinamen |
| Metadatenvorlage | Event, Stichwörter, Beschreibung, Ort, Stadt, Region, Land, Ländercode, Fotograf, Copyright. Nur angehakte Felder werden ins XMP geschrieben; ▼ zeigt die zuletzt benutzten Werte. *Sichern …* / *Laden …* für benannte Vorlagen. |
| Nur neue | Überspringt, was schon einmal importiert wurde (auch umbenannt); verbraucht keine Nummern |
| Karte danach auswerfen | Nur bei einer Karte als Quelle; wirft sie aus, wenn alles kopiert ist |
| Sekundärziel | Legt dieselbe Session ein zweites Mal an, z. B. auf der externen SSD |
| Unterordner (nur offene Session) | leer = direkt in `Capture/` |
| Bereits importierte überspringen (nur offene Session) | Gleicher Name und gleiche Größe im Ziel → wird nicht noch einmal kopiert |

Die Vorschau zeigt Anzahl, Datenmenge, den Session-Namen, den ersten und letzten Dateinamen und warnt bei
leeren Feldern (z. B. `{event}` ohne Event: das Feld fällt samt Trenner weg). Die Zähler zählen erst weiter,
wenn der Import fertig ist. Danach öffnet sich die neue Session in einem eigenen Fenster.

Ins XMP jeder Kopie schreibt die App die Sterne, die Felder der Vorlage und den ursprünglichen Dateinamen
(`PreservedFileName`). Andere Bildprogramme lesen das.

**Vorgaben** sichert und lädt alle Einstellungen des Blatts samt Metadatenvorlage unter einem Namen, z. B.
„Vögel“ oder „Reise Dolomiten“. Die Zähler laufen davon unabhängig weiter.

Beim **Export** (Station 5) schreibt die App Event, Ort, Stichwörter, Fotograf, Copyright und die
Aufnahmezeit in die fertige Datei. Die Werte kommen aus dem XMP der ersten Aufnahme der Variante, fehlende
aus dem letzten Import der Session.

**Variablen …** zeigt alle Platzhalter. Deutsche und englische Namen bedeuten dasselbe, Groß-
und Kleinschreibung zählt nicht:

| Deutsch | Englisch | Wert |
|---|---|---|
| `{original}` | `{filenamebase}` | Originalname ohne Endung |
| `{datum}` | `{datesortdash}` | Aufnahmetag JJJJ-MM-TT |
| `{datumkurz}` | `{datesort}` | JJJJMMTT |
| `{jahr}` `{monat}` `{tag}` | `{year4}` `{month0}` `{day0}` | |
| `{zeit}` | `{timesort}` | HHMMSS |
| `{nr}` | `{seqn}` | Bildzähler über alle Importe |
| `{importnr}` | `{iseq}` | Importzähler |
| `{bildnr}` | `{frame}` | letzte vier Ziffern des Kameranamens |
| `{event}` `{stadt}` `{ort}` `{region}` `{land}` | `{event}` `{city}` `{location}` `{state}` `{country}` | Felder der Metadatenvorlage |
| `{zähler}` `{session}` `{variante}` `{format}` `{rezept}` | | laufende Nummer im Ordner, Session, Variante, Exportformat, Export-Rezept |

### Seitenleiste in Station 1

- **Aufnahmen, Auswahl, Projekte, Ausgabe, Papierkorb**: die Ordner der Session. Ein Klick zeigt deren Bilder.
- **Alben**: virtuelle Sammlungen. Bilder werden darin nur verknüpft, nicht verschoben, und ein Bild kann in
  mehreren Alben liegen. Neues Album aus der Auswahl: ⇧⌘N.
- **Intelligente Alben**: gespeicherte Suchen, z. B. „≥ 4 ★“, „Grün“, „Abgelehnt“ (⌥⌘N). Die Vorlage „Standard“
  bringt *Picks 4+*, *Grün*, *Gelb – vielleicht* und *Abgelehnt* mit.
- **Favoriten**: weitere Ordner, auch außerhalb der Session, z. B. `~/Pictures/Kamera-Import`.
- **Serien**: die erkannten Serien des gezeigten Ordners. Ein Klick wählt alle Aufnahmen der Serie aus.

### Dateien bewegen

| Befehl | Taste / Ort |
|---|---|
| Nach *Auswahl* (Selects) verschieben | ⌘J |
| In den Session-Papierkorb | ⌘⌫ |
| Aus dem Papierkorb wiederherstellen (an den alten Ort) | Menü *Session* oder Rechtsklick im Papierkorb |
| Papierkorb leeren (Dateien gehen in den Papierkorb von macOS) | Rechtsklick auf *Papierkorb* |
| In einen anderen Ordner, zu einem Album | Rechtsklick auf das Bild |
| Ordner als Capture-, Auswahl- oder Ausgabe-Ordner festlegen, Unterordner anlegen | Rechtsklick auf den Ordner |
| Neu einlesen nach Änderungen im Finder | ⌘R |

XMP-Dateien wandern beim Verschieben mit. Alben und Projekte finden verschobene RAWs wieder.
Dateibewegungen lassen sich **nicht** mit ⌘Z rückgängig machen. Dafür ist der Papierkorb da.

---

## 4. Station 1 – Sichten

Das Raster zeigt die Aufnahmen nach **Serien** gruppiert. Die App erkennt Serien an Aufnahmezeit, Objektiv,
Brennweite und Bildvergleich und unterscheidet *Fokusreihe*, *Belichtungsreihe*, *Serie / Stapel* und *Einzelbild*.

| Taste | Wirkung |
|---|---|
| 1–5 | Sterne, danach zum nächsten Bild |
| 0 | Sterne entfernen, weiter |
| X | ablehnen, weiter |
| 6 / 7 / 8 / 9 | Farbetikett Rot / Gelb / Grün / Blau (springt nicht weiter) |
| Leertaste oder ↩ | Einzelbild an / aus |
| Z | im Einzelbild 100 % an / aus (auch Doppelklick ins Bild, dann an der geklickten Stelle); erst JPEG, dann RAW |
| Esc | 100 % aus, dann Einzelbild aus |
| Doppelklick | Bild als Einzelbild in Entwickeln öffnen (auf der Karte: Einzelbild zeigen) |
| ← → | vorige / nächste Aufnahme |
| ↑ ↓ | eine Zeile (5 Bilder) hoch / runter, im Einzelbild ein Bild |
| ⇧ + Pfeiltaste | Auswahl erweitern |

**Nach Bewertung weiter** (rechts unten, an) springt nach jeder Ziffer zum nächsten Bild.
Sind mehrere Bilder ausgewählt, bekommen alle die Sterne und die Ansicht bleibt stehen.
Ist es aus, setzt dieselbe Ziffer ein zweites Mal die Sterne zurück.

**Einzelbild:** links der Filmstreifen mit Sternen, in der Mitte das eingebettete JPEG der RAW, unten Sterne,
Name und „6 von 66“. Die Bilder davor und danach lädt die App vorab, damit der Wechsel sofort geht. 100 %
zeigt sofort das eingebettete JPEG in voller Größe und kurz danach das entwickelte
RAW (Hinweis „RAW“ oben links). Ohne gewähltes Bild beginnen die Ziffern beim ersten Bild.

Oben in der Seitenleiste filtert **Filter** nach Sternen (≥ 1 ★ … ≥ 5 ★) oder zeigt nur die abgelehnten.
Rechts stehen ein Histogramm, die Aufnahmedaten (Kamera, Objektiv, Belichtung, Größe, Programm, Fokusmodus,
Weißabgleich) und die Sterne bzw.
Etiketten zum Anklicken.

### Projekt anlegen

- **„Projekt erstellen“** im Kopf einer Serie übernimmt alle Aufnahmen der Serie mit vorgeschlagenen Rollen.
- **„Projekt aus Auswahl (n)“** rechts unten übernimmt die markierten Aufnahmen, auch aus verschiedenen Serien.
- **Rechtsklick › „Projekt aus diesem Bild“** legt ein Projekt aus einer einzelnen Aufnahme an.
- **Rechtsklick › „Kombinieren (n Aufnahmen)“** legt aus den ausgewählten Aufnahmen (mindestens zwei) gleich eine
  Variante mit der gewählten Verrechnung an: Panorama, Fokus-Stacking, Belichtungsreihe, HDR, Stapel, Momente,
  Milchstraße, Time-Blend oder **„Montage – dieses Bild als Hintergrund“**. Die angeklickte Aufnahme wird die Basis.
  Die App wechselt nach *Kombinieren* und baut die Ebenen sofort auf.

In einer Session bekommt die Variante einen Namen und landet ohne Rückfrage in `Variants/`.
Die Ansicht *Projekte* in der Seitenleiste listet alle Projekte; ein Doppelklick öffnet eines.

---

## 5. Station 2 – Entwickeln

Hier entsteht **eine** Entwicklung für die ganze Serie.

### Aufbau

- **Links** die Serie. Das Symbol zeigt die Rolle jeder Aufnahme. Eine orange Zahl heißt, dass die Aufnahme
  angeglichen wurde (Belichtungsabweichung in EV).
- **Mitte** die Vorschau der gewählten Aufnahme. In der Symbolleiste schaltet **100 %** auf volle Auflösung, um die
  Schärfe zu beurteilen.
- **Rechts** die Regler. Ein **Doppelklick auf den Namen eines Reglers** setzt ihn zurück. Die Seitenleiste ist
  dieselbe wie in Licht & Farbe (siehe Kapitel 7): Oben steht **Ebenen & Masken**, solange dort **Hintergrund**
  gewählt ist, gelten die Regler für die ganze Serie.
- **Ebenen auf der Aufnahme:** Hier gehören die Ebenen zur **gewählten Aufnahme** (dasselbe Werkzeug wie in
  Licht & Farbe, nur früher im Ablauf). Sie wirken auf diese eine Aufnahme, bevor sie kombiniert wird – z. B. den
  Himmel einer Belichtung abdunkeln, bevor sie in die Belichtungsreihe geht. Für ein einzelnes Bild ohne
  Kombinieren lässt sich damit alles in Entwickeln erledigen. Aufnahmen mit Ebenen tragen im Filmstreifen ein
  Ebenen-Symbol. Die Ebenen in Licht & Farbe sind eine eigene Liste und wirken auf das fertige Composite.
- **Galerie (G):** Beim Bearbeiten (Entwickeln, Licht & Farbe) zeigt **G** die Session-Bilder aus dem Streifen als
  Raster über der Bildfläche (auch über das Rastersymbol im Streifen oder
  *Fenster ▸ Galerie*). Ein Klick bearbeitet das Bild, die Galerie bleibt offen; **Doppelklick**, **G**, **↩** oder
  **Esc** gehen zurück zum Bild. Pfeiltasten blättern, **+ −** ändern die Größe, **8 7 6** setzen den Status,
  ⌘-/⇧-Klick markiert Bilder für *Anpassungen anwenden* wie im Streifen.

### Regler

| Gruppe | Regler |
|---|---|
| Vorgabe | *Standard* (Klarheit 10, Dunst 5, Schärfen 50/1,0/35/40, Blau-Luminanz −35, Blau-Sättigung −10) oder *Neutral* |
| Weißabgleich | Temperatur, Tönung (Doppelklick = wie aufgenommen) |
| Belichtung | Belichtung, Kontrast, Lichter, Tiefen, Weiß, Schwarz (Vorgabe-Menü im Kopf) |
| Präsenz | Klarheit, Dunst entfernen, Dynamik, Sättigung |
| Farbmischer (HSL) | Farbton / Sättigung / Luminanz für acht Farbbereiche |
| Schärfen (Hintergrund oder Ebene) | Betrag, Radius, Detail, Maskieren. Beim Ziehen von *Maskieren* erscheint die Maske: Weiß wird geschärft, Schwarz nicht. Der Himmel soll schwarz sein. |
| Optik und Rauschen | Objektivkorrektur, Vignette, Rauschreduzierung |
| Farbbalance, Kurve, Tonwerte | auf dem Hintergrund: wirken auf das ganze Bild (nach dem Kombinieren) |

Faustregeln: Kontrast nicht global, Struktur nie, Klarheit ≈ 10, Dunst ≈ 5, Sättigung
nicht, morgens eher wärmer.

### Rollen

Rechtsklick auf eine Aufnahme › **Rolle**. Die Rollen bestimmen, was Station 3 daraus baut:

| Rolle | Bedeutung |
|---|---|
| Basis (Fokus vorne) | unterste Ebene, ganz sichtbar; genau eine pro Projekt |
| Fokusschritt | weitere Aufnahme der Fokusreihe |
| Belichtung (Himmel) | andere (meist dunklere) Belichtung, wird über eine Himmelsmaske eingeblendet |
| Wasser, Welle | Momente für den Momentpinsel |
| Sonnenstern | Aufnahme mit f/16–f/22 für den Stern |
| Sterne | Nachtaufnahme für den Himmel |
| Stapel | wird mit den anderen Stapel-Aufnahmen zu **einer** Ebene verrechnet (Mittelwert, Median, Maximum, HDR) |
| Panorama-Teil | wird zu einem Panorama zusammengesetzt |
| Bildelement (Montage) | wird nicht ausgerichtet, sondern freigestellt und frei platziert (siehe *Montage* in Abschnitt 6) |
| Nicht verwenden | bleibt im Projekt, aber nicht im Bild |

Die App schlägt Rollen vor. **Wellen und Panorama-Teile** muss man meist selbst setzen.

### Nur diese Aufnahme / Angleichen

Unten rechts stehen Belichtung, Lichter und Tiefen **nur für die gewählte Aufnahme**.
**„Alle an Basis angleichen“** stellt diese drei Werte für alle anderen Aufnahmen automatisch so ein, dass sie zur
Basis passen. Bei dunkleren Himmelsbelichtungen bleiben die Lichter erhalten. Klarheit, Dunst, Schärfe und Optik
sind absichtlich für die ganze Serie gekoppelt, damit beim Überblenden keine Sprünge entstehen.

### Anpassungen auf andere Bilder übertragen (⇧⌘C / ⇧⌘V)

**⇧⌘C** (Bearbeiten → Anpassungen kopieren, oder der Knopf in der Werkzeugleiste) merkt sich die
Einstellungen des offenen Bildes. Dann mit → zum nächsten Bild und **⇧⌘V** drücken – fertig. Sollen mehrere Bilder
dieselben Einstellungen bekommen, markiert man sie vorher im Session-Streifen mit **⌘-Klick** (einzeln) oder
**⇧-Klick** (alle bis zum offenen Bild); ⇧⌘V wirkt dann auf das offene und alle markierten. In Sichten wirkt ⇧⌘V auf
die ausgewählten Bilder. Bilder ohne Variante bekommen dabei automatisch eine Einzelbild-Variante.

Was übertragen wird, zeigt der kleine Pfeil neben dem Anwenden-Knopf: je ein Häkchen für Weißabgleich, Belichtung,
Präsenz, Farbmischer, Farbbalance, Kurve, Tonwerte, Schärfen, Optik und Zuschnitt sowie für jede Ebene (mit ihrer
gemalten Maske; Ebenen kommen oben dazu). Beim Kopieren ist automatisch alles angehakt, was am Bild verändert wurde –
außer Zuschnitt und Reparaturebenen, weil die an genau diesem Bildaufbau hängen. „Alle“, „Keine“ und „Geänderte“
setzen die Häkchen neu. Auf dem offenen Bild lässt sich das Anwenden mit ⌘Z zurücknehmen.

---

## 6. Station 3 – Kombinieren

Hier entsteht aus der Serie ein Ebenenstapel mit Masken.

### Verrechnung wählen

Oben in der Werkzeugspalte steht immer, **wie die Aufnahmen zu einem Bild werden** (Werkzeug *Verrechnung*):

| Verrechnung | Wann |
|---|---|
| Panorama zusammensetzen | verschiedene Ausschnitte nebeneinander |
| Fokus-Stacking | gleicher Ausschnitt, verschiedene Schärfeebenen |
| Belichtungsreihe (Himmel) | gleicher Ausschnitt, dunklere Aufnahmen für den Himmel |
| Stapel verrechnen | viele Aufnahmen zu einer Ebene (Mittelwert, Median, Maximum, HDR) |
| Momente einmalen (Wellen) | gleicher Ausschnitt, verschiedene Wellen |
| Milchstraße (Himmel + Vordergrund) | Nachthimmel vom Stativ: mehrere Sternaufnahmen, Vordergrund gemittelt oder angeleuchtet |
| Montage (Bildelement einsetzen) | verschiedene Motive: ein Motiv aus einer anderen Aufnahme (z. B. ein Schiff) in die Basis setzen |
| Gemischt (Rollen einzeln) | erscheint, wenn in Station 2 verschiedene Rollen vergeben sind (z. B. Fokus + Himmel + Sterne) |

Die Wahl setzt die Rollen aller verwendeten Aufnahmen; die Basis bleibt Basis. Sind schon Ebenen aufgebaut, fragt
die App nach und baut neu auf (gemalte Masken gehen verloren, ⌘Z stellt die Rollen wieder her).

Beim Anlegen eines Projekts prüft die App am Bildinhalt, ob die Aufnahmen verschiedene Ausschnitte zeigen, und
wählt dann *Panorama*. Aus den EXIF-Daten allein sieht eine Panoramareihe aus wie eine Fokusreihe. Ist ein
Projekt trotzdem anders eingestellt, steht unter der Verrechnung ein Hinweis mit dem Knopf **„Panorama wählen“**.

### Ebenen aufbauen

Vor dem ersten Aufbau zeigt die Station, **was mit der gewählten Verrechnung passieren wird** (z. B. „4 Momente
werden Ebenen mit leerer Maske“).

**„Ebenen aufbauen“** bzw. **„Aufbauen“** in der Symbolleiste erledigt Folgendes:

- alle Aufnahmen entwickeln und ausrichten,
- die Fokusreihe nach Bildwinkel sortieren (größter Bildwinkel = vorne fokussiert = Basis),
- Masken für den Fokus-Stack berechnen,
- für Himmelsbelichtungen eine Himmelsmaske vorschlagen: Von mehreren dunkleren Aufnahmen bekommt nur die hellste,
  deren Himmel nicht ausgefressen ist, den Himmel; Baumwipfel an der Kante bleiben ausgespart. Erkennt die
  Himmelsauswahl den Himmel nicht sicher (z. B. orange Glut bei Sonnenaufgang), gilt wie bisher: helle Bereiche,
  die mit dem oberen Rand verbunden sind (Gischt und Schaum bleiben draußen),
- der Sternenaufnahme den Himmel als Maske geben,
- Stapel und Panoramen zusammenrechnen,
- die Reihenfolge festlegen: Wellen über die Basis, Himmel darüber, Sonnenstern und Sterne nach oben.

Ein zweites „Aufbauen“ („Neu aufbauen“) berechnet alles neu, **gemalte Masken gehen dabei verloren**. Die App
fragt deshalb nach. Das Protokoll des letzten Aufbaus steht unter *Nächste Schritte*.

**Wichtig:** Wellen, Wasser und Stapel bekommen eine **leere Maske**. Nach dem Aufbauen sieht das Ergebnis deshalb
zunächst aus wie die Basis; die gewünschten Stellen malt man selbst ein.

### Nächste Schritte

Eine Liste, was für dieses Projekt noch zu tun ist, etwa „Welle einmalen“ oder „Fokusmasken prüfen“. Erledigtes
bekommt ein grünes Häkchen, ein Klick auf eine Zeile wählt die passende Ebene.

### Ebenenliste

Oben steht die vorderste Ebene. Jede Zeile zeigt Aufnahme, **Maskenvorschau** (weiß = sichtbar) und in einer
dritten Zeile, ob die Ebene im Ergebnis überhaupt zu sehen ist: *ganz sichtbar*, *sichtbar auf 12 % des Bildes*
oder orange *noch nicht eingemalt – im Bild unsichtbar*. Wozu die gewählte Ebene da ist, steht über ihren Einstellungen. Das Auge
blendet eine Ebene aus. Unter der Liste stehen Name, Zweck und die Einstellungen der gewählten Ebene.

**Rolle** (im Abschnitt *Ebene* der gewählten Ebene): legt fest, was die Ebene tut – Fokusschritt, Belichtung
(Himmel), Wasser, Welle, Sonnenstern, Sterne, Bildelement oder Nicht verwenden. Nach einer Änderung wird sofort
neu aufgebaut; gemalte Masken der übrigen Ebenen bleiben, ⌘Z stellt die alte Rolle wieder her. Der Umweg über
Entwickeln ist damit nicht nötig.

**Bilder hinzuziehen:** Auch in Kombinieren steht der Session-Streifen (unten, links oder rechts, wie in Entwickeln). Ein
Bild aus dem Streifen, der Galerie oder dem Finder auf die Werkzeugspalte ziehen – ein blauer Rahmen zeigt das
Ziel – nimmt es als neue Ebene auf. Es wird neu aufgebaut, die neue Ebene ist danach gewählt. Sind im Streifen Bilder
mit ⌘-Klick markiert und zieht man eines davon, kommen alle markierten mit. Neue Aufnahmen bekommen die Rolle der
gewählten Verrechnung (in einer Montage also *Bildelement*); bei *Gemischt* schlägt die App sie nach der Belichtung
vor. Gemalte Masken der vorhandenen Ebenen bleiben, ⌘Z nimmt das Hinzufügen zurück. Ein einfacher Klick in den
Streifen öffnet das Bild dagegen einzeln in Entwickeln.

Weitere Einstellungen der gewählten Ebene:

| Einstellung | Zweck |
|---|---|
| Deckkraft, Füllmethode | Normal, Differenz, Aufhellen, Abdunkeln |
| Maske: Weiß / Schwarz / Umkehren | Maske füllen bzw. umkehren |
| Automatisch: Himmel / Vordergrund | Himmel der Basis als Maske (wie *Auswahl › Himmel*), bzw. alles außer Himmel |
| Reihenfolge: Nach oben / Nach unten | |
| Sonnenstern einsetzen | nur bei Rolle *Sonnenstern*, siehe unten |
| Maske verfeinern | Schwarzpunkt, Weißpunkt, Dichte, Verkleinern/Erweitern, Weiche Kante. Ein positiver Wert bei *Verkleinern / Erweitern* macht die Maske kleiner und hilft gegen helle Säume. |
| Kurve nur für diese Ebene | Gradationskurve, die nur auf diese Ebene wirkt (wie eine Schnittmaske), mit Pipette |
| Lokal ausrichten | verformt die Ebene dort, wo sie sichtbar ist, bis sie zum Bild darunter passt (ersetzt *Verformen* von Hand bei nahem Vordergrund) |
| Fein ausrichten | misst den Restversatz zum Bild darunter subpixelgenau |

### Ansichten

Die Ansicht wählt man in der Leiste **unter dem Bild**; daneben steht in einem Satz, was gerade zu sehen ist.

| Taste | Ansicht |
|---|---|
| | **Ergebnis**: alle sichtbaren Ebenen zusammen |
| Y | **Vorher**: nur die Basis, zum Vergleich mit dem Ergebnis |
| M | **Maske rot** (rot = hier wirkt die Ebene nicht) ein und aus; **⌥M** zeigt sie schwarz-weiß |
| D | **Differenz** zur Ebene darunter: Versatz erscheint als helle Kanten |
| Q | **Ebene allein**: die gewählte Ebene ohne Maske |

**Abgedunkelter, schraffierter Rand:** Dort reicht mindestens eine ausgerichtete Ebene nicht hin, und ohne
Abdunkeln schiene die Basis als heller oder dunkler Rahmen durch. Dieser Rand fällt beim automatischen Zuschnitt
in Station 5 weg; die Leiste nennt, wie viel vom Bild bleibt.

### Ausrichten prüfen und von Hand nachjustieren (A)

**A** oder der Knopf *Ausrichten* in der Symbolleiste schaltet die Ansicht um:

- **Filmstreifen** oben: alle Aufnahmen der Variante. Die Basis ist der Bezug, jede Ebene zeigt Ampel und Restversatz
  („→ Basis · bis 3,2 px“): grün bis 1,5 px, gelb bis 4 px, rot darüber, grau = zu wenig Struktur zum Messen.
  Klick wählt die Ebene.
  - **Häkchen** nimmt eine Aufnahme in die Variante auf oder heraus. Es wird sofort neu aufgebaut; gemalte Masken
    und Einstellungen der übrigen Ebenen bleiben (Fokusmasken werden neu berechnet). Eine wieder aufgenommene
    Aufnahme bekommt ihre frühere Rolle.
  - **Aufnahme hinzufügen …** (letzte Karte) holt weitere Bilder in die Variante, wie das Hineinziehen in die
    Ebenenliste: Sie bekommen die Rolle der gewählten Verrechnung; bei *Gemischt* ergibt sie sich aus der Belichtung
    (deutlich dunkler oder heller als die Basis = *Belichtung (Himmel)*, sonst *Fokusschritt*).
- **Vergleich** in der Leiste unter dem Bild:

  | Vergleich | Was zu sehen ist |
  |---|---|
  | *Kanten* | Basis grün, Ebene magenta – deckungsgleich wird weiß, Versatz zeigt Doppelkanten |
  | *Differenz* | schwarz = deckungsgleich, hell = Versatz |
  | *Überblenden* | beide übereinander, Regler daneben |
  | *Blinken* | Y wechselt Basis ↔ Ebene, Versatz springt |
  | *Geteilt* | links Basis, rechts Ebene, Schieber ziehen |

  Die Belichtung der Ebene wird dabei angeglichen; *Kanten* und *Differenz* hängen nicht von der Helligkeit ab.
- **Lupen** rechts: Ausschnitte 1:1 an den Ecken und in der Mitte. Ein Klick ins Bild setzt einen eigenen
  Prüfpunkt (z. B. auf den Horizont), er erscheint als sechste Lupe.
- **Restfehler** blendet die Messung als farbige Felder ein: Dort passt es nicht.

**Automatik | Manuell** (Leiste unter dem Bild oder Abschnitt *Ausrichten* links) gilt je Ebene. Im Modus
*Manuell* liegt ein gelber Umriss mit Eckanfassern über dem Bild:

- innen ziehen = verschieben, außerhalb = drehen, an einer Ecke = skalieren, **⌘ + Ecke** = nur diese Ecke
  (Perspektive);
- links genaue Werte: *Verschieben x/y*, *Drehung*, *Maßstab*; Pfeiltasten verschieben in 1-px-Schritten
  (⇧ 10 px, ⌥ ¼ px);
- *Neu aufbauen* lässt manuell ausgerichtete Ebenen in Ruhe, solange die Basis dieselbe bleibt.

**Passpunkte** (Knopf in der Leiste, nur bei *Manuell*): erst eine markante Stelle in der **Basis** anklicken (die
Ansicht zeigt dafür die Basis), dann dieselbe Stelle in der **Ebene** (die Ansicht wechselt auf die Ebene; die Lupen
*Basis* und *Ebene* zeigen beide Bilder an der Stelle). Der zweite Klick rastet per Bildvergleich auf den genauen
Punkt ein, auch wenn er gut 100 px daneben liegt. Aus allen Paaren rechnet die App die Lage:

| Paare | Lage |
|---|---|
| 1 | verschieben |
| 2–3 | verschieben, drehen, Maßstab |
| ab 4 | zusätzlich Perspektive |

Esc bricht einen halben Passpunkt ab. Links lassen sich der letzte oder alle Passpunkte entfernen. Im Bild: Basis
grün, Ebene rot – nach dem Rechnen liegen sie aufeinander (grüner Punkt im roten Ring).

**Automatik von hier**: misst den Restversatz an der aktuellen Handlage und gleicht ihn aus – grob von Hand
hinziehen, fein automatisch.

Danach die Fokusmasken neu berechnen lassen (*Neu aufbauen*), denn sie hängen von der Lage ab.

### Masken malen

- **B** = Pinsel, **H** = Hand, **X** tauscht *Einblenden* (weiß) und *Ausblenden* (schwarz); die Symbolleiste
  zeigt, was gerade gilt. Auf der Basis malt der Pinsel nicht (sie hat keine Maske).
- `[` `]` ändern die Größe.
- Für Fokuskanten **hart** malen (*Hart (Fokus)*), für Himmelsübergänge **weich** (*Weich (Himmel)*).
- **Pfeiltasten** verschieben die gewählte Ebene um 1 px, mit ⇧ um 10 px, mit ⌥ um ¼ px. Danach mit D prüfen.

### Montage: ein Bildelement einsetzen

Für Motive aus **verschiedenen** Aufnahmen, z. B. ein Schiff aus einem zweiten Bild zwischen die Palmen.

1. In Sichten beide Aufnahmen auswählen, Rechtsklick auf den **Hintergrund** › *Kombinieren* › **„Montage – dieses
   Bild als Hintergrund“**. (Oder in einer bestehenden Variante die Verrechnung *Montage* wählen, das Bild in die
   Ebenenliste ziehen oder einer Ebene die Rolle *Bildelement* geben.)
2. Beim Aufbau wird das Bildelement **nicht ausgerichtet**, sondern ganz und mittig ins Bild gelegt. Vision stellt das
   Hauptmotiv frei; kleine Motive auf großer Fläche (ein Schiff auf dem Meer) sucht die App zuerst über die
   auffälligsten Stellen. Das Protokoll meldet *Motiv freigestellt* oder *Kein Motiv erkannt*.
3. Ebene wählen › **Platzieren** (Verschieben-Werkzeug) und im Bild ziehen: innen = verschieben, an einer Ecke =
   skalieren, außen = drehen. Genaue Werte stehen darunter (Verschieben x/y, Drehung bis ±180°, Maßstab 2 – 200 %).
4. Was vor dem Element stehen soll (z. B. ein Palmenstamm), mit **schwarzem Pinsel** in der Maske ausmalen.

| Einstellung | Wirkung |
|---|---|
| Motiv freistellen | an: nur das erkannte Motiv; aus: die ganze Aufnahme |
| Neu freistellen | sucht das Motiv neu (z. B. nach geänderter Entwicklung) |

Die Freistellung liegt in Koordinaten der Aufnahme und wandert beim Verschieben und Skalieren mit; die Ebenenmaske
bleibt fest im Bild. *Neu aufbauen* behält die Lage. Helligkeit und Farbe gleicht die App **nicht** an: dafür die
Ebenenkurve oder *Nur diese Aufnahme* in Entwickeln nehmen. Auch Kielwasser oder Schatten außerhalb des erkannten
Motivs fehlen; dann *Motiv freistellen* ausschalten und die Kante mit weichem Pinsel malen.

### Rezepte

**Fokusreihe.** Aufbauen, dann jede Fokusebene mit *Maske rot* (M) prüfen. Wo die falsche Aufnahme scharf
gezeigt wird, mit hartem Pinsel korrigieren. Bei nahem Vordergrund (11–14 mm) und Doppelkanten erst
**Lokal ausrichten**, dann mit D kontrollieren.

**Belichtungsreihe für den Himmel.** Die dunklere Aufnahme bekommt die Rolle *Belichtung (Himmel)*. Nach dem
Aufbauen liegt sie mit Himmelsmaske oben. Bei mehreren dunkleren Aufnahmen hat nur eine die Himmelsmaske, die
übrigen eine schwarze Maske zum Einpinseln. Bleibt am Horizont ein heller Saum:
1. *Maske verfeinern › Verkleinern / Erweitern* ins Plus ziehen,
2. oder *Kurve nur für diese Ebene*: mit der Pipette auf den Saum klicken und den Punkt anheben bzw. absenken,
   bis kein Übergang mehr zu sehen ist,
3. oder in Station 4 *Reparatur* im Modus *Stempel: Abdunkeln*.

**Wellen und Momente (Seascape).** Aufnahmen mit Rolle *Welle* oder *Wasser* erscheinen unten in der Leiste
**Momente einmalen**. Einen Moment anklicken: Die Ebene wird gewählt und der weiche weiße Pinsel ist aktiv. Dann
die gewünschte Welle einmalen. Jede Karte zeigt, ob und wie viel aus diesem Moment schon eingemalt ist. Ist
**Momentpinsel** in der Symbolleiste an, weichen die Ebenen darüber an der Stelle automatisch, damit der gewählte
Moment sichtbar wird. Q zeigt die Aufnahme allein.

**Stapel (simulierte Langzeitbelichtung).** Alle Aufnahmen mit Rolle *Stapel* werden eine Ebene. Modus wählen:

| Modus | Wirkung |
|---|---|
| Mittelwert | Wasser wird weich |
| Median | wie Mittelwert, aber Ausreißer (Möwen, Menschen, einzelne Gischt) verschwinden |
| Maximum | hellster Wert je Pixel: Schaumspuren sammeln sich |
| HDR | Belichtungsreihe zu einem Bild mit großem Umfang, siehe unten |

Jede Aufnahme lässt sich in der Liste einzeln ab- und zuschalten; das Bild rechnet sofort neu.
Besteht das Projekt nur aus dem Stapel, ist der Stapel die Basis. Sonst liegt er mit schwarzer Maske über der
Basis und wird eingemalt.

**HDR.** Belichtungsreihe (3–5 Aufnahmen, 1–2 Blenden Abstand) mit Rolle *Stapel* aufbauen. Bei
unterschiedlichen Belichtungen schlägt die App den Modus *HDR* selbst vor. Danach in Station 2 Lichter
runter, Tiefen hoch. Am besten mit RAW-Dateien.

**Sonnenstern.** Die f/22-Aufnahme bekommt die Rolle *Sonnenstern*. In Station 3 die Ebene wählen und
**„Sonnenstern einsetzen“**: Die Maske wird schwarz, ein weicher Kreis um die Sonne wird weiß, und die Ebene wird
dort automatisch fein ausgerichtet.

**Sterne / anderer Himmel.** Die Aufnahme mit Rolle *Sterne* bekommt beim Aufbauen den Himmel der Basis als
Maske. Für eine andere Ebene: Ebene wählen und **Automatisch › Himmel**. Soll umgekehrt der
Vordergrund über die Sterne, **Vordergrund** nehmen. Kanten mit *Maske verfeinern* anpassen. Das Entrauschen
geschieht in Station 4 (*Sterne entrauschen*).

**Milchstraße.** Mehrere Aufnahmen vom Stativ mit gleicher Belichtung (z. B. 6 × 13 s, f/1.8, ISO 3200), dazu
optional eine Aufnahme mit angeleuchtetem oder länger belichtetem Vordergrund. Beim Anlegen erkennt die App
Nachtserien selbst (alle Aufnahmen ≥ 4 s): Die häufigste Belichtung bekommt die Rolle *Sterne*, länger belichtete
Aufnahmen die Rolle *Basis* (Vordergrund). Beim Aufbauen passiert wie in *Starry Landscape Stacker*:

1. In der mittleren Aufnahme werden die Sterne gesucht; wo Sterne sind, ist Himmel. Daraus entsteht eine
   **Himmelsmaske**, deren Kante Bäumen, Gipfelkreuz und Grat pixelgenau folgt (auch über Lichtglocken von Orten).
2. Jede Aufnahme wird **auf die Sterne ausgerichtet** (die Erde dreht sich zwischen den Aufnahmen weiter);
   typischer Restfehler 0,1 px.
3. **Himmel:** Die Aufnahmen werden gestapelt, Modus *Ohne Ausreißer*: Mittelwert, bei dem Satelliten, Flugzeuge
   und Meteore herausfallen. Jede Aufnahme zählt nur mit ihrem Himmel, deshalb entsteht über dem Horizont kein
   dunkler Saum.
4. **Vordergrund:** die Aufnahme mit Rolle *Basis*. Gibt es keine, prüft die App, ob eine der Aufnahmen
   angeleuchtet ist (unten viel heller, Himmel gleich), und nimmt diese. Sonst werden alle Aufnahmen ohne
   Ausrichtung gemittelt (weniger Rauschen im Vordergrund).
5. **Vordergrund aus anderer Zeit** (z. B. Blaue Stunde, mehr als 2 min oder mehr als 1 Blende Unterschied): Die
   App richtet ihn über die Horizontlinie aus (bzw. per Bildvergleich, wenn die Sterne keinen sicheren Horizont
   ergeben), nimmt bei einer Dämmerungsaufnahme deren eigene Himmelsmaske und verkleinert die Maske leicht gegen
   dunkle Säume (*Maske verfeinern › Verkleinern*, nachjustierbar).

Danach: Mit *Maske rot* den Horizont prüfen; Aufnahmen mit Wolken oder Fehlern im Stapel abwählen. In Station 2
unter *Belichtung › Vorgabe* **„Milchstraße“** wählen (kühler Weißabgleich gegen das orange Streulicht, aufgehellt,
Lichter geschützt, mehr Klarheit und Dunst) und die Belichtung anpassen. In Station 4 verwenden Masken mit
„Himmel“ automatisch die Himmelsmaske aus Station 3, etwa für *Sterne entrauschen* oder um den Himmel getrennt vom
Vordergrund zu entwickeln. Zwei Spezialebenen für Nachtbilder (Ebenen › +):

- **Lichtverschmutzung:** schätzt den Himmelshintergrund als glatte Fläche (Sterne und helle Teile der Milchstraße
  zählen nicht) und zieht ihn ab, wie GradientXTerminator. *Verlauf entfernen* (Standard 80 %; 100 % wirkt am
  Horizont oft unnatürlich), *Farbstich entfernen* (neutral grau), *Feinheit* Ebene / Gewölbt / Frei. Es wird nur
  abgedunkelt. Am besten als erste Ebene. Starke Objektiv-Vignette vorher in Station 2 mit *Vignette* (positiv)
  ausgleichen.
- **Sterne verkleinern:** Sternmaske + Minimumfilter; *Wirkung*, *Sterngröße* (px in voller
  Auflösung), *Empfindlichkeit*. Die Vorschau rechnet in Arbeitsgröße anteilig, das Ergebnis im Export ist etwas
  deutlicher.

**Panorama.** Alle Teilaufnahmen bekommen in Station 2 die Rolle *Panorama-Teil*. Beim Aufbauen setzt die App sie
selbst zusammen: Sie findet die Überlappungen, legt die Nähte in die Mitte und blendet weich über. Projektion:

- **Kugelförmig** (Vorgabe): bei viel Himmel und nahem Vordergrund,
- **Zylindrisch**: Senkrechte bleiben senkrecht, für breite Panoramen.

Den Zuschnitt macht Station 5 automatisch, das Seitenverhältnis ist dort frei. Fokus-Stacks je Position gehen so:
erst je Position ein Projekt stacken und als TIFF exportieren, dann aus den TIFFs das Panorama bauen.

---

## 7. Station 4 – Licht & Farbe

Rechts steht oben die Ebenenliste, darunter **immer dieselben
Werkzeuge an derselben Stelle**: Weißabgleich, Belichtung, Präsenz, Farbmischer, Farbbalance, Kurve, Tonwerte,
Schärfen, Optik. Die Werkzeuge wirken auf die **gewählte Ebene**. Einen eigenen Bereich für lokale Anpassungen
gibt es nicht.

- **Hintergrund** gewählt: Die Regler ändern die Entwicklung der Serie (wie in Station 2). Farbbalance, Kurve
  und Tonwerte wirken auf das ganze Composite.
- **Anpassungsebene** gewählt: Dieselben Regler wirken nur innerhalb ihrer Maske – auch Farbmischer und
  Schärfen. *Optik und Rauschen* zeigt auf einer Ebene **Rauschreduzierung** und **Farbrauschen**; Objektivkorrektur und
  Vignette gibt es nur auf dem Hintergrund.
- **Spezialebene** gewählt (Dodge & Burn, Glow …): Unter der Liste erscheint ihr eigenes Panel, die übrigen
  Werkzeuge sind ausgegraut.

### Werkzeugleiste und Zuschnitt

Über dem Bild steht in Entwickeln und Licht & Farbe eine **Werkzeugleiste**:
links die Werkzeuge im Bild und der Pinsel, dann **Zuschnitt** (C) und **Gerade ausrichten** (R),
rechts Maskenansicht, Clipping, Vorher/Nachher, Vorher/Nachher mit Schieber, in Entwickeln *Volle Auflösung*, und Rückgängig/Wiederholen.
**Rechtsklick** auf die Leiste oder einen Eintrag (oder Darstellung → Einträge der Werkzeugleiste): Einträge ein- und ausblenden,
nach links/rechts schieben, zurücksetzen. Die Leiste gehört zum Arbeitsbereich und wird je Station gemerkt.
Das geht genauso in **Kombinieren** und **Export**. Dort gibt es Einträge, die anfangs aus sind: in Kombinieren
*Vorher/Nachher*, *Maske als Overlay*, *Differenz zur Ebene darunter* und *Aufnahme allein*, im Export *Rückgängig* und
*Wiederholen*. Der *Momentpinsel* erscheint nur, wenn das Bild Wellen- oder Wasser-Aufnahmen hat.

Der Zuschnitt gilt für das **fertige Bild**: im Ablauf *Landschaft* in Licht & Farbe (auf dem Composite), im
Ablauf *Einzelbild* in Entwickeln. Auf den einzelnen Aufnahmen einer Serie vor dem Kombinieren ist er gesperrt.
Ist das Werkzeug aktiv, zeigt die Ansicht das ganze Bild mit Rahmen und die Leiste seine Einstellungen; **↩**,
**Esc**, **Fertig** oder ein anderes Werkzeug beendet es. Danach zeigt die Ansicht nur noch den gedrehten
Ausschnitt, und Pinsel, Verlauf und Radial arbeiten darin weiter. Der Export übernimmt ihn unverändert. Den
Zuschnitt gibt es auch als Werkzeug für eine Spalte (Darstellung → Werkzeuge → Zuschnitt).

Ohne Zuschnitt schlägt das Werkzeug auf einem Composite den **gültigen Bereich** vor, das größte Rechteck, das in
allen Ebenen Bild enthält.

| Einstellung | Wirkung |
|---|---|
| Seitenverhältnis | Original, Frei, 3 : 2, 4 : 5, 1 : 1, 16 : 9 |
| Automatisch zuschneiden | auf den gültigen Bereich im gewählten Seitenverhältnis |
| Drehen | ±20°; der Zuschnitt bleibt dabei so groß wie möglich, ohne leere Ecken |
| **Gerade ausrichten** (R) | Linie entlang des Horizonts oder einer senkrechten Kante ins Bild ziehen; das Bild wird gerade gedreht |
| Doppelklick auf den Winkel | Drehung zurücksetzen |
| Kein Zuschnitt | ganzes Bild |
| Kleiner / Größer | nur im Zuschnitt-Werkzeug der Spalte |

Im Bild: Der Rahmen steht immer gerade, ein gedrehtes Bild dreht sich darunter. Außerhalb
ist das Bild abgedunkelt, beim Ziehen erscheint das Drittel-Raster. Der Mauszeiger zeigt, was ein Klick tut.

| Im Bild | Wirkung |
|---|---|
| **Ecke ziehen** | Größe ändern (bei festem Seitenverhältnis bleibt es erhalten) |
| **Kante ziehen** | nur bei *Frei*: eine Seite verschieben |
| **Innen ziehen** | Zuschnitt verschieben; am Rand des gültigen Bereichs gleitet er entlang |
| **Außerhalb ziehen** oder **⌘ + Ziehen** | Bild drehen (Rahmen bleibt stehen, wird bei Bedarf kleiner); mit ⇧ in 0,1°-Schritten |
| **⇧ + Klicken und Ziehen** | neuen Zuschnitt aufziehen (ohne Zuschnitt genügt Ziehen) |
| **⇧** beim Größe ändern | bei *Frei* das aktuelle Verhältnis halten |
| **⌥** beim Größe ändern | um die Mitte |
| **Leertaste + Ziehen** | Ansicht verschieben |

Über den gültigen Bereich hinaus geht es nicht.

### Ebenen & Masken

| Element | Wirkung |
|---|---|
| Werkzeugreihe | Hand (H), Maske malen (B), Maske radieren (E), Verlauf (L), Radial (T), Farbbereich (I), Objekt auswählen (W), Reparieren (Q). **Radieren** nimmt die Wirkung der gewählten Ebene weg: erst die Ebene in der Liste anklicken. Auf dem Hintergrund gibt es nichts zu radieren. **Malen** auf einer Ebene, die nicht leer ist, holt Wegradiertes zurück; frei gemalt wird auf einer leeren Ebene oder mit *Maske → Nur gemalt*. Kann ein Werkzeug auf der gewählten Ebene nichts bewirken, steht der Grund in Orange über dem Bild |
| Wolke | neue Ebene mit automatischer Maske: *Himmel*, *Alles außer Himmel*, *Tier / Motiv* oder *Hintergrund (alles außer Motiv)* |
| **+** | neue leere Anpassungsebene (erst malen), neue gefüllte Anpassungsebene (ganzes Bild), Reparaturebene, neue Gruppe; *Einstellungs- und Füllebenen* (Farbton/Sättigung, Schwarzweiß, Verlaufsumsetzung, Farbfläche); *Landschaft* (Dodge & Burn, Glow, Vignette …) |
| ↑ ↓ · Ordner · Duplizieren · **−** | nach vorne / hinten (innerhalb der Gruppe), in neue Gruppe (⌘G), Kopie (Gruppe samt Inhalt), löschen (Gruppe samt Inhalt) |
| Häkchen | Ebene ein/aus |
| Maskensymbol | Art der Maske (orange = umgekehrt) |
| Doppelklick auf den Namen | umbenennen; Rechtsklick: Umbenennen, Duplizieren, Duplizieren und Maske umkehren, In neue Gruppe, Gruppe auflösen bzw. Aus Gruppe nehmen (⇧⌘G), In Gruppe verschieben, Löschen |
| Pfeil vor einer Gruppe | auf- und zuklappen; die Ebenen der Gruppe stehen eingerückt darunter |
| Menü **Ebene** | alle Ebenen-Befehle: neue Ebene/Gruppe, In neue Gruppe ⌘G, Gruppe auflösen ⇧⌘G, Duplizieren, Löschen, Nach vorne ⌥⌘↑, Nach hinten ⌥⌘↓, Hintergrund wählen; nur in Entwickeln und Licht & Farbe aktiv |
| Deckkraft, Füllmethode | 26 Füllmethoden in Abschnitten: Normal · Abdunkeln, Multiplizieren, Farbig/Linear nachbelichten, Dunklere Farbe · Aufhellen, Negativ multiplizieren, Farbig/Linear abwedeln, Hellere Farbe · Ineinanderkopieren, Weiches/Hartes/Strahlendes/Lineares Licht, Lichtpunkt, Hart mischen · Differenz, Ausschluss, Subtrahieren, Dividieren · Farbton, Sättigung, Farbe, Luminanz. Weicht sie von der Vorgabe ab, steht sie rechts in der Ebenenzeile |
| **Maske** | Umkehren, Ganzes Bild, Nur gemalt, gemalte Maske füllen/leeren/entfernen, Himmel / Alles außer Himmel, Tier / Alles außer Motiv, Nur Vordergrund / Nur Hintergrund (KI-Tiefe), Duplizieren und umkehren. **Umkehren** ist immer das genaue Gegenteil der sichtbaren Maske, auch bei Himmel, Tier und Bereichen |
| **Verfeinern …** | **Dichte** (bei 50 % wird Schwarz in der Maske zu Grau), weiche Kante und Drehung (Radial), Luminanzbereich, Tiefenmaske, Farbbereich, jeweils *Schneiden* oder *Abziehen* |
| Blend-If-Symbol | Mischen wenn: *Diese Ebene* und *Darunter liegende Ebene*, für **Grau, Rot, Grün und Blau** (Punkt = Kanal verstellt; alle verstellten Kanäle wirken zusammen); Regler teilen durch Ziehen nach innen |

**Objekt auswählen (W):** Ein Klick auf Berg, Baum, Fels oder Wasser legt eine Maske genau um dieses Objekt (KI-Modell
SAM 2.1). Weitere Klicks nehmen mehr dazu, **⌥-Klick** schließt eine Stelle aus, **⇧-Klick** beginnt neu. Ist keine
Ebene gewählt, entsteht eine neue; sonst ersetzt die Auswahl die gemalte Maske der gewählten Ebene (zusammen mit
Radial oder Verlauf wirkt beides). **Ziehen** zieht einen Rahmen um das Objekt und beginnt eine neue Auswahl; das
erfasst große Objekte wie einen ganzen Berg oft auf Anhieb, Klicks verfeinern danach. Gesetzte Punkte (grün = dazu,
rot = ausgeschlossen) und der Rahmen bleiben eingezeichnet, solange das Werkzeug aktiv ist. Danach lässt sich die Maske mit Pinsel und Radiergummi nacharbeiten. Jeder Klick
lässt sich mit ⌘Z zurücknehmen. Beim ersten Mal lädt die App das Modell (90 MB, einmalig); der erste Klick auf ein
Bild braucht knapp eine Sekunde, jeder weitere ist sofort da.

**Tiefenmaske aus Helligkeit oder KI-Tiefe:** Unter *Verfeinern …* → *Tiefenmaske* wählt der linke Schalter die
Quelle. *Aus Helligkeit* ist die klassische Luminanzmaske (Tiefen/Lichter). *KI-Tiefe* schätzt mit dem Modell
Depth Anything V2 echte Entfernung: **Nähe** wählt den Vordergrund, **Ferne** Hintergrund und Himmel; Schwarz- und
Weißpunkt legen fest, wo der Übergang liegt. Schneller geht es über *Maske → Nur Vordergrund (KI-Tiefe)* bzw. *Nur
Hintergrund (KI-Tiefe)*. Beim ersten Mal lädt die App das Modell (48 MB, einmalig, nach
`~/Library/Application Support/Landscape Post/Modelle`). Die Kante wird am Bild verfeinert; Feinheiten wie einzelne
Äste malt man mit dem Pinsel nach.

**Gruppen:** Die Ebenen einer Gruppe werden zuerst miteinander verrechnet; das
Ergebnis mischt die Gruppe dann mit ihrer eigenen **Maske, Deckkraft, Füllmethode und Blend If** ein. So steuert
eine einzige Maske mehrere Ebenen (z. B. Radial über Belichtung + Farbbalance + Verlaufsumsetzung), oder eine
Gruppe auf *Weiches Licht* verstärkt einen ganzen Look. Gruppe gewählt → Pinsel, Verlauf und Radial bearbeiten die
Maske der Gruppe; neue Ebenen aus **+** kommen als oberste in die Gruppe. Gruppen lassen sich verschachteln; das
Häkchen schaltet die Gruppe samt Inhalt aus. Die Pipette (Farbbereich, Kurvenpunkt) misst in einer Gruppe das Bild
innerhalb der Gruppe.

**Einstellungs- und Füllebenen** (eigenes Panel unter der Liste):

| Ebene | Regler |
|---|---|
| Farbton/Sättigung | Farbton (±180°), Sättigung, Helligkeit; **Färben** tönt einfarbig (Farbton 0–360°, Sättigung) |
| Schwarzweiß | Rot-, Gelb-, Grün-, Cyan-, Blau-, Magentatöne (−200…300 %), Vorgaben (Standard, Hoher Kontrast Blau, Rot-/Gelbfilter, Infrarot, Dunkler) |
| Verlaufsumsetzung | Tiefen-, Mitten- und Lichterfarbe, Lage der Mitte, Umkehren; Vorgaben Schwarzweiß, Teal & Orange, Warm, Kühl, Abendrot. Startet auf *Weiches Licht* 50 % |
| Farbfläche | eine Farbe; startet auf *Weiches Licht* 40 % (warmes Licht), mit *Farbe* als Farbfilter, *Multiplizieren* zum Abdunkeln |

**Malen auf dem Hintergrund legt automatisch eine neue Ebene an**: Pinsel → leere Ebene,
Verlauf oder Radial → gefüllte Ebene mit dieser Form, Reparieren → Reparaturebene. Auf einer gewählten Ebene
ersetzt ein neuer Verlauf bzw. Radial deren Form, wenn man neben den Anfassern zieht.

**Anfasser:** Radial und Verlauf zeigen kleine Knöpfe mit Pfeilen; unter der Maus werden sie farbig und der Zeiger
zeigt Hand bzw. Doppelpfeil. Radial: Mitte (vier Pfeile) verschiebt, die Knöpfe auf dem Rand ändern Breite bzw.
Höhe (⇧ = beide gleich). Der Kreispfeil am Stiel über der Ellipse dreht sie (⇧ = in 15°-Schritten), alternativ mit
zwei Fingern auf dem Trackpad. Die gestrichelte innere Ellipse zeigt, wo der Übergang beginnt: innen volle Wirkung,
bis zum äußeren Rand läuft sie aus; ihr Knopf (schräg rechts oben) zieht den Übergang breiter oder schmaler
(= *Weiche Kante*). Eine neu aufgezogene Ellipse beginnt ungedreht. Verlauf: durchgezogene Linie = volle
Wirkung, gestrichelte = keine; deren Knöpfe verschieben Anfang bzw. Ende, der mittlere Knopf den ganzen Verlauf.
Glow: Mitte und ein Knopf für den Radius.

**Maske automatisch anzeigen** (Pfeil neben dem Maskensymbol oben im Panel):

| Einstellung | Verhalten |
|---|---|
| **Beim Maskieren** (Vorgabe) | Malen, Radieren, Verlauf, Radial, Farbbereich, *Maske*, *Verfeinern …* und Blend If blenden das rote Overlay ein; sobald ein Regler oder Knopf bedient wird, verschwindet es, damit man das Bild beurteilen kann (mit M eingeschaltet kommt es danach wieder) |
| **Immer** | Overlay, solange eine Ebene gewählt ist; beim Bedienen der Regler kurz weg |
| **Nie (nur mit M)** | nur von Hand |

Rot zeigt hier, **wo die Ebene wirkt** (in Kombinieren gilt weiter die umgekehrte Anzeige: rot = geschützt).
Ein bloßer Klick ohne Ziehen mit Verlauf oder Radial ändert die Form nicht.

**M** schaltet die Maske der gewählten Ebene **ein und aus**, **⌥M** zeigt sie schwarz-weiß. So eingeschaltet bleibt sie
an, auch beim Wechsel der Ebene, bis M sie wieder ausschaltet. Solange ein Regler bedient wird, tritt sie zurück, damit
die Änderung zu sehen ist, und kommt kurz nach dem Loslassen wieder. **Y** zeigt Vorher/Nachher, **J** die Clipping-Warnung.
**⌥Y** teilt das Bild mit einem **Schieber**: links vorher, rechts nachher; die Linie lässt sich mit der Maus
verschieben, Zoomen, Verschieben und Malen gehen weiter. Vorher ist in Entwickeln die Aufnahme unbearbeitet
(Weißabgleich wie aufgenommen, alle Regler auf null, nicht angeglichen, ohne Ebenen; nur die Objektivkorrektur
bleibt wie eingestellt), in Licht & Farbe das Composite ohne Ebenen.

### Schärfen und Entrauschen je Ebene

Für Tieraufnahmen mit hoher ISO: Im Wolken-Menü *Hintergrund (alles außer Motiv)* anlegen und unter *Optik und Rauschen*
Rauschreduzierung etwa 40, Farbrauschen etwa 50 einstellen. Dann *Tier / Motiv* anlegen und unter *Schärfen* den Betrag
auf 30–50 setzen, *Maskieren* um 30. Beides bei 100 % beurteilen, verkleinert ist es kaum zu sehen. Ab etwa 80 wirkt
Gefieder wachsig. Die Schärfung der Ebene kommt zur Schärfung des Hintergrunds dazu. Die Wildlife-Looks bringen beides
schon mit.

### Looks

Das Werkzeug **Looks** (in Entwickeln und Licht & Farbe) legt eine fertige Bearbeitung als **Ebenengruppe** über das
Bild. Die eigene Entwicklung darunter bleibt unberührt. Ein Klick wendet den Look an, ein weiterer nimmt ihn weg, ein
anderer Look ersetzt ihn. **Stärke** ist die Deckkraft der Gruppe; Doppelklick stellt die Vorgabe wieder her. In
*Ebenen & Masken* lässt sich die Gruppe aufklappen und jede Ebene darin ändern.

| Look | Wofür |
|---|---|
| Goldenes Licht | tief stehende Sonne |
| Sanfter Nebel | Nebel und Dunst, ohne die Stimmung wegzurechnen |
| Dramatischer Himmel | Gewitter und Wolken |
| Ruhiger Wald | grelles Grün und Blaustich im Schatten |
| Wasserfall | Bäche und Wasserfälle im Schatten |
| Wildlife natürlich | Tier heller und klarer, Hintergrund ruhiger |
| Wildlife Low Key | Tier vor dunklem Hintergrund |
| Vogel vor Himmel | Tiere vor freiem Himmel |

**Eigene Looks:** **+** im Kopf sichert alle Ebenen des Bildes samt Farbbalance, Kurve und Tonwerten des Hintergrunds.
Nicht dabei sind gemalte Masken, Malebenen und Reparaturen (sie gehören zu genau einem Bild) sowie die Regler der
Entwicklung; die überträgt ⇧⌘C / ⇧⌘V. Rechtsklick auf einen eigenen Look: *Umbenennen*, *Löschen*. Die Ablage ist
`Application Support/Landscape Post/Looks.json`.

*Dramatischer Himmel* nutzt die automatische Himmelsmaske. An Schleierwolken kann sie eine Kante hinterlassen: mit **M**
prüfen. Die Wildlife-Looks stellen das Tier automatisch frei. Wird keines erkannt, wirken sie nicht, und die App sagt es.

**Tierfotos in der Schnellbearbeitung:** Tiere erkennt die App selbst (Szene *Wildlife*) und legt beim Speichern die
Gruppe **Wildlife (Auto)** an; die Vorschau zeigt sie schon. Liegt die Erkennung daneben, lässt sich die Szene unter
*Vorher / Nachher* je Bild umstellen. Ein selbst gewählter Look im Bild bleibt, wie er ist.

### Farbbalance, Kurve, Tonwerte

- **Farbbalance**: Tiefen kühl, Lichter warm. Bereich Tiefen/Mitteltöne/Lichter, Regler Cyan–Rot, Magenta–Grün,
  Gelb–Blau, *Luminanz erhalten*; Vorgabe *Komplementär*.
- **Kurve**: Kanäle RGB/R/G/B; Klick = Punkt, aus dem Feld ziehen = löschen. Die Pipette im Kopf des Panels setzt
  einen Punkt beim Ton im Bild. Vorgabe *Mystisch*.
- **Tonwerte**: Schwarz-, Weißpunkt, Gamma, Ausgabe.

Frühere Bausteine *Lokale Entwicklung*, *Farbbalance*, *Gradationskurven* und *Tonwertkorrektur* werden beim
Öffnen zu Anpassungsebenen.

### Spezialebenen

| Ebene | Wofür | Hinweise |
|---|---|---|
| **Dodge & Burn** | Licht führen | Farbe Weiß / Warmweiß / Schwarz, Radiergummi; „Weicher Pinsel 10 %“. Klassisch: weicher Pinsel mit 8–11 %, mehrfach überstreichen, nur wo Licht ist und entlang der Führungslinien |
| **Glow** | Falschlicht, Leuchten um die Sonne | Größe, Wachstum, Kreise, Farbe; „Auf hellsten Punkt“; mit Radial (T) die Mitte setzen. Ersetzt die klassischen vier Ebenen „Weiches Licht“ |
| **Vignette** | Ränder abdunkeln | mit Radial (T) Ellipse ziehen, mit dem Trackpad drehen; Blend If schützt die Tiefen |
| **Himmelsverlauf** | Himmel oben abdunkeln oder tönen | mit Verlauf (L) Linie ziehen |
| **Tiefenmaske** | dunkle Felsen aufhellen, ohne Himmel und Wasser | Weiches Licht, Weiß; unter *Verfeinern …* Schwarz- und Weißpunkt zusammenziehen, bis in der Maskenansicht (M) nur die Felsen weiß sind |
| **Sterne entrauschen** | Nachthimmel | Weichzeichnen, Rauschen (≈ 2,5 %), Sterne ab, Sterne aufhellen; Maske steht auf *Himmel*, Felskanten mit dem Radierer (E) nacharbeiten |
| **Reparatur** | Menschen und Gegenstände entfernen, Flares, Äste, Säume | siehe unten |

### Reparatur

Reparieren (Q) wählen und über die Störung malen; auf einer anderen Ebene legt Q eine Reparaturebene an.

**Menschen, Tiere oder Gegenstände entfernen:** Voreingestellt ist *Entfernen (Inhalt)*. Das Objekt samt Schatten in
einem Zug übermalen, ruhig mit etwas Rand. Nach einem Moment ist die Fläche mit echten Stücken der Umgebung gefüllt.
Passt das Ergebnis nicht, zeigt *Anderer Versuch* bis zu acht Fassungen. Bleibt ein Rest stehen, einfach noch einmal
darübermalen. Mit *Objekt* statt *Pinsel* genügt ein Klick auf das Objekt (KI-Modell nötig). Am besten klappt es auf
Wiese, Wasser, Fels und Himmel; schwierig sind Stellen, an denen mehrere Kanten zusammenlaufen.

**Bei den anderen Modi** sucht die App die Quelle automatisch in der Nähe. **⌥-Klick** setzt die Quelle von Hand; der
Versatz gilt dann auch für weitere Striche. „Automatisch“ schaltet zurück.

| Modus | Wirkung |
|---|---|
| Entfernen (Inhalt) | setzt die Fläche aus passenden Stücken der Umgebung neu zusammen |
| Reparieren | Kopie mit angeglichener Helligkeit und Farbe, nahtlos |
| Stempel | reine Kopie |
| Stempel: Abdunkeln | ersetzt nur Pixel, die heller sind als die Quelle: helle Säume am Himmel verschwinden, der Fels bleibt |
| Stempel: Aufhellen | gegen dunkle Säume |

„Letzten Strich entfernen“ nimmt den letzten Strich zurück, ⌘Z geht auch.

---

## 8. Station 5 – Export

In der Mitte die Vorschau, in der Werkzeugspalte von oben nach unten
**Bild(er)**, **Rezepte**, **Ort & Name** und unten fest der Export-Knopf. Die drei Werkzeuge lassen sich wie in den
anderen Stationen verschieben und ausblenden.

### Bilder

Exportiert wird das offene Bild und alles, was beim Wechsel nach Export ausgewählt war:

- in **Sichten** die ausgewählten Aufnahmen (die fokussierte wird geöffnet),
- beim Bearbeiten (Entwickeln, Licht) die im **Session-Streifen** mit ⌘- bzw. ⇧-Klick markierten Bilder.

Der Kopf zeigt dann z. B. *4 Bilder*. Jede Zeile sagt, ob es zum Bild eine Variante gibt (*bearbeitet*: mit allen
Anpassungen, Ebenen und Masken) oder nicht (*unbearbeitet*: RAW mit der Standardentwicklung). **✕** nimmt ein Bild
heraus, **Nur dieses** exportiert nur das offene. Videos werden übersprungen.

### Zuschnitt

Zugeschnitten wird beim Bearbeiten (siehe Abschnitt 7, *Werkzeugleiste und Zuschnitt*), die Vorschau zeigt den
Ausschnitt schon. In der Zeile des offenen Bildes steht, wie groß er ist; **Zuschnitt** springt in die Station, in
der er gesetzt wird. Hat ein Composite noch keinen Zuschnitt, setzt der Export den größten gültigen.

### Rezepte

Ein Rezept fasst Format, Größe, Farbraum, Schärfung und einen eigenen
Ordner zusammen. Eingebaut sind *TIFF 16 Bit* (direkt ins Ziel), *Druck* (JPEG, RGB-Druckfarbraum, Druckschärfung,
Ordner `Druck`), *Web* (JPEG 2048 px, sRGB, Ordner `Web`) und *4K Bildschirm* (JPEG 3840 px, Ordner `4K`).

- **Haken** = wird beim nächsten Export geschrieben. Mehrere Haken exportieren alles in einem Durchgang; jedes Bild
  wird dafür nur einmal in voller Auflösung gerechnet.
- **Anklicken** wählt das Rezept; seine Einstellungen stehen im Kasten darunter, in zwei Reitern:

  | Reiter | Einstellungen |
  |---|---|
  | Format | Format (TIFF 16 Bit, JPEG, HEIC, PNG 16 Bit), Qualität (bei JPEG und HEIC), Farbraum (Display P3, sRGB, RGB-Druckfarbraum), Größe (lange Seite: volle Auflösung, 3840, 2048, 1080 px), Schärfen (Keine, Bildschirm / Web, Druck; Gering / Normal / Stark) |
  | Datei | Name des Rezepts, **Rezept-Ordner** (leer = direkt ins Ziel) |

  Die Ausgabeschärfung wirkt nur auf die Helligkeit und erst nach dem Verkleinern.
- Der **Pfeil** rechts in der Zeile öffnet den Ordner des Rezepts im Finder (`Output/{Unterordner}/{Rezept-Ordner}`;
  gibt es ihn noch nicht, den nächsten darüber).
- **+** legt eine Kopie des gewählten Rezepts an, **−** löscht es.
- Die Rezepte gelten für alle Sessions (`~/Library/Application Support/Landscape Post/Export-Rezepte.json`).

### Ort & Name

Standard ist der Ordner `Output/` der Session. Darunter legt man **pro Durchgang einen Unterordner** an, z. B. `Kalender 2027` oder `Für Anna`: einfach eintragen, er wird beim Export angelegt.
Das Menü **⌄** daneben bietet die vorhandenen Ordner in `Output/` (neueste zuerst), *Direkt in Output* und
Vorschläge mit Platzhaltern. **Dateiname** legt den Namen fest. Platzhalter: `{variante}` `{rezept}` `{format}`
`{session}` `{datum}` `{zeit}` `{jahr}` `{monat}`. Beides wird in der Session gemerkt.

Der Pfad setzt sich so zusammen: `Output/{Unterordner}/{Rezept-Ordner}/{Dateiname}.ext`, z. B.
`Output/Kalender 2027/Web/Seceda.jpg`. Darunter steht für jedes angehakte Rezept Größe, Format und der genaue Pfad.

- **Ordner-Symbol** im Kopf: öffnet den Zielordner im Finder (gibt es ihn noch nicht, den nächsten darüber).
- Nach dem Export steht unten links **Im Finder zeigen**; dasselbe im Menü *Session → Export im Finder zeigen*
  (⇧⌘R, ohne Export öffnet es `Output/`).

### Exportieren

Unten rechts, immer sichtbar:

- **Danach im Finder zeigen**: öffnet nach jedem Export ein Finder-Fenster mit den neuen Dateien markiert.
- **„Exportieren“** bzw. **„4 Bilder exportieren · 2 Rezepte“** (⌘E): in einer Session ohne Dialog in den
  Ausgabe-Ordner, mit allen angehakten Rezepten (ohne Haken: das gewählte). Existiert eine Datei schon, hängt die
  App `_2`, `_3` … an und überschreibt nichts; das gilt auch, wenn zwei Bilder denselben Namen ergäben.
- **Pfeil-Knopf daneben – Exportieren unter …** (⇧⌘E): nur das gewählte Rezept; bei einem Bild mit Sichern-Dialog,
  bei mehreren fragt die App nach einem Ordner. Ohne Session gilt das auch für ⌘E.
- Bei mehreren Bildern zeigt der Fortschritt *Bild 2/4 · Name*; **Abbrechen** beendet den Export, schon geschriebene
  Dateien bleiben. Scheitert ein Bild, geht es mit den übrigen weiter; die Meldung am Ende nennt die fehlgeschlagenen.

Exportiert wird immer in voller Auflösung, mit allen Ebenen. Auch hier zeigt das Warndreieck in der
Symbolleiste das Clipping.

---

## 9. Projekte sichern und Rückgängig

| Befehl | Taste |
|---|---|
| Rückgängig / Wiederholen | ⌘Z / ⇧⌘Z |

- Ein Projekt ist ein Paket `NAME.landscape`. Darin stehen die Verweise auf die RAWs, die Einstellungen und die
  gemalten Masken. Die RAWs selbst werden nicht kopiert.
- **Rückgängig** gilt für Regler, Rollen, Masken und Pinselstriche, nicht für Dateibewegungen in der Session und
  nicht für Masken, die durch ein erneutes „Aufbauen“ verloren gehen.
- Bei ungesicherten Änderungen fragt die App beim Beenden und beim Öffnen eines anderen Projekts nach.

---

## 10. Alle Tastenkürzel

### Tastenbelegung ansehen und ändern

Im Menü *Hilfe* unter *Tastenbelegung*: *Tastenbelegung anzeigen* (⌘/, auf deutschen Tastaturen ⇧⌘7),
*Tasten anpassen …* und *Alle Tastenkürzel (Anleitung)*.

Die Übersicht ist ein schwebendes Fenster: Es liegt über dem Arbeitsfenster, nimmt ihm aber nicht die Tasten weg.
Es zeigt die Tasten der aktuellen Station (umschaltbar auf *Alle Stationen*), sucht nach Befehl oder Taste und merkt
sich Platz und Größe.

Zum Ändern *Anpassen …* im Fenster oder *Tasten anpassen …* im Menü wählen, auf eine Taste klicken und die neue
drücken. ⌫ entfernt die Taste, Esc bricht ab. Gehört die Taste schon einem anderen Befehl, sagt das Fenster welchem:
*Übernehmen* gibt sie dem neuen, der alte verliert sie. Geänderte Tasten sind farbig. Der Pfeil daneben holt
die Vorgabe zurück, *Alle zurücksetzen …* alle Vorgaben.

- Menübefehle (z. B. *Neue Session …*) brauchen ⌘, Werkzeuge im Bild und Bewertungen gehen ohne ⌘ (auch mit ⇧ ⌥ ⌃),
  Befehle der Ebenenliste beides.
- Dieselbe Taste darf in verschiedenen Stationen Verschiedenes tun (Q in Kombinieren und in Licht & Farbe).
- Fest bleiben unter anderem ⌘Z / ⇧⌘Z, ⌘C, ⌘V, ⌘W, ⌘Q, Leertaste, ↩, Esc sowie Pfeiltasten und ⌫ ohne ⌘.

Tooltips, Menüs und Hinweise nennen immer die geltende Taste. Die Belegung gilt für diesen Mac und wird nicht mit
Sessions übertragen. Die Tabellen hier zeigen die Vorgaben.

**Überall**

| Taste | Wirkung |
|---|---|
| ⌘1 – ⌘5 | Station wechseln |
| ⌘N / ⌥⌘O | neue Session / Session öffnen |
| ⇧⌘O | Ordner öffnen (ohne Session) |
| ⇧⌘0 | Sessions verwalten |
| ⌘D | Variante duplizieren |
| ⇧⌘K | Karte sichten |
| ⌘Z / ⇧⌘Z | rückgängig / wiederholen |
| ⇧⌘C / ⇧⌘V | Anpassungen kopieren / anwenden |
| ⌘G / ⇧⌘G | in neue Gruppe / Gruppe auflösen (Entwickeln, Licht & Farbe) |
| ⌥⌘↑ / ⌥⌘↓ | Ebene nach vorne / nach hinten (Entwickeln, Licht & Farbe) |
| ⇧⌘I | importieren |
| ⌘J | nach Auswahl (Selects) verschieben |
| ⌘⌫ | in den Session-Papierkorb |
| ⇧⌘A / ⌥⌘A | Auswahl aufheben / umkehren (nur Sichten) |
| ⇧⌘N / ⌥⌘N | neues Album / neues intelligentes Album |
| ⌘R | neu laden |
| ⌥⌘L / ⌥⌘R | linke / rechte Spalte ein- und ausklappen |
| ⇧⌘B | Filmstreifen ein und aus (Entwickeln, Licht & Farbe) |
| ⌘, | Einstellungen (Sprache) |
| ⌘? | Hilfe (diese Anleitung) |
| ⌘/ | Tastenbelegung anzeigen / ausblenden |

**Station 1 – Sichten**

| Taste | Wirkung |
|---|---|
| 1–5 / 0 | Sterne / keine Sterne, weiter zum nächsten Bild |
| X | ablehnen, weiter |
| 6 7 8 9 | Rot, Gelb, Grün, Blau |
| Leertaste, ↩ / Esc | Einzelbild an / aus |
| Z | 100 % im Einzelbild |
| G | Raster ↔ Einzelbild |
| I | Seitenleiste bzw. Info-Spalte ein und aus |
| + / − | Vorschaubilder größer / kleiner |
| Pfeiltasten, mit ⇧ | navigieren, Auswahl erweitern |

**Bildansicht (Station 2–5)**

| Bedienung | Wirkung |
|---|---|
| Trackpad aufziehen, Scrollrad | zoomen |
| Doppelklick | 100 % ↔ Einpassen |
| Leertaste halten | verschieben |

**Station 3 – Kombinieren**

| Taste | Wirkung |
|---|---|
| B / E / H | Pinsel / Pinsel zum Ausblenden / Hand |
| X | Einblenden (weiß) ↔ Ausblenden (schwarz) |
| [ ] | Pinselgröße (deutsche Tastatur: ⌥5 / ⌥6) |
| Y | Vorher (nur Basis) ↔ Ergebnis |
| M | Maske rot ein und aus (⌥M: schwarz-weiß) |
| D | Differenz |
| Q | gewählte Ebene allein |
| A | Ausrichten prüfen |
| \ | Maske als Overlay (deutsche Tastatur: ⇧⌥7) |
| Pfeiltasten (⇧ = 10 px, ⌥ = ¼ px) | Ebene verschieben |

**Station 4 – Licht & Farbe** (die Tasten gelten auch in Entwickeln)

| Taste | Wirkung |
|---|---|
| H / B / E | Hand / Maske malen / Maske radieren |
| L / T oder F | Verlauf / Radial |
| I / Q | Farbbereich / Reparieren |
| W | Objekt auswählen |
| X | Malen ↔ Radieren (Dodge & Burn: Farbe tauschen) |
| [ ] | Pinselgröße (deutsche Tastatur: ⌥5 / ⌥6) |
| M | Maskenansicht (⌥M: schwarz-weiß) |
| 6 / 7 / 8 | Status: Ausgeschieden (rot) / In Bearbeitung (gelb) / Fertig (grün) |
| Y | Vorher/Nachher |
| ⌥Y | Vorher/Nachher mit Schieber |
| J | Clipping-Warnung |
| C / R | Zuschnitt / Gerade ausrichten (Landschaft hier, Einzelbild in Entwickeln); ↩ oder Esc beendet |
| G | Galerie der Session-Bilder ↔ Bild |
| + / − | Vorschaubilder in der Galerie größer / kleiner |
| ⌥-Klick | Quelle für die Reparatur |
| Trackpad drehen | Radialfilter drehen |

**Station 5 – Export**

| Taste | Wirkung |
|---|---|
| ⌘E | in Ausgabe exportieren (in einer Session), sonst Exportieren … |
| ⇧⌘E | exportieren unter … (gewähltes Rezept) |
| ⇧⌘R | Export im Finder zeigen |

---

## 11. Grenzen und Tipps

**Was noch fehlt oder vereinfacht ist**

- Bisher vor allem mit fremden Beispielbildern geprüft. Eigene Reihen vom Stativ (Fokus, HDR, Sonnenstern,
  Panorama) stehen noch aus. Auffälligkeiten bitte notieren.
- **Fokusreihe** wird nach dem Bildwinkel sortiert, nicht nach dem Fokusabstand (den geben nicht alle
  Kameras lesbar an). Bei einer falschen Reihenfolge die Ebenen mit *Nach oben / Nach unten* tauschen.
- **Himmelsmaske** kommt ohne KI aus. Sie versagt bei bereits zusammengesetzten Nachtbildern und teils bei
  Nebel über fernen Bergen; dann mit dem Pinsel nacharbeiten.
- **HDR** ist nur mit JPEGs getestet (dort heller Hof an Felskanten); mit RAWs sollte es besser sein.
- **Panorama**: kein Helligkeitsausgleich zwischen den Aufnahmen, keine Füllung leerer Ecken, kein HDR-Panorama,
  keine weiteren Ebenen über einem Panorama.
- **Median** hält alle Aufnahmen im Speicher (höchstens 48).
- **Differenz** zeigt auch Belichtungsunterschiede als hell; vorher in Station 2 angleichen.
- Ebenen in Station 4 wirken immer auf das ganze Composite, nicht auf einzelne Ebenen. Für eine einzelne Ebene
  gibt es *Kurve nur für diese Ebene* in Station 3.
- Keine Ebenengruppen, kein PSD-Export, keine KI-Rauschreduzierung.
- Sessions: kein Drag & Drop aus dem Raster (Kontextmenü verwenden), Änderungen im Finder erscheinen erst nach ⌘R.

**Tipps**

- Erst in Station 2 sauber angleichen, dann aufbauen. Die Entwicklung lässt sich später trotzdem noch ändern,
  das Composite rechnet neu, und die gemalten Masken bleiben erhalten.
- „Aufbauen“ nur einmal am Anfang. Danach Masken von Hand korrigieren, weil ein zweites Aufbauen sie überschreibt.
- Säume am Horizont, von leicht nach hart: *Maske verfeinern* (Verkleinern) → *Kurve nur für diese Ebene* →
  *Reparatur / Stempel: Abdunkeln* in Station 4.
- Vor dem Export J drücken (Clipping) und mit Y das Vorher/Nachher prüfen.
