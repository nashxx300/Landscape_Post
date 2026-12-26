# Entwicklung

Bauen und Testen. Für Nutzer: [README](../README.md), [Bedienungsanleitung](Bedienungsanleitung.md).

## Aufbau

| Teil | Inhalt |
|---|---|
| `Sources/LandscapeCore` | RAW, Ausrichten, Kombinieren, Ebenen, Himmelserkennung, Metal-Shader |
| `Sources/LandscapeEditor` | Bearbeitungslogik ohne Oberfläche: offene Variante, Rückgängig, Befehlskatalog, Tastenbelegung |
| `Sources/LandscapePost` | Mac-Oberfläche (SwiftUI) mit den fünf Stationen |
| `Sources/lp-cli` | Kommandozeile zum Testen und Messen |
| `Tests/LandscapeCoreTests` | automatische Tests für Kern und Bearbeitungslogik |

Sichten, Import und Sessions kommen aus dem Paket [Photo_sort](https://github.com/nashxx300/Photo_sort).

## Prüfen

`swift test --parallel` führt die Tests aus, `scripts/check.sh` baut dazu Debug und Release, sucht nach unerwünschten
Mustern, prüft die Übersetzungen und probiert `lp-cli` aus. Auf GitHub läuft dieselbe Prüfung bei jeder Änderung.

Eine ältere Version nur mit Kopien von Varianten verwenden: Felder, die sie nicht kennt, gehen beim Speichern verloren.

## Rechenarten der Entwicklung

`DevelopSettings.process` sagt, wie eine Variante gerechnet wird; fehlt der Schlüssel in `project.json`, gilt 1.

- 1 = bis 0.5.6, 2 = Regler ab 0.5.7, 3 = ab 0.5.8 (Farbe um die Sonne, Tiefen, HDR, Sterne, Himmels- und Motivmaske),
  4 = ab 0.5.9 (Himmelsmaske mit Tiefenmodell, sonst wie 3).
- Veröffentlichte Rechenarten werden **nie** geändert: Fertige Bilder sehen für immer gleich aus. Jede künftige Änderung des
  Aussehens bekommt eine neue Nummer (`DevelopSettings.currentProcess`).
- Umgestellt wird nur auf Wunsch (`Document.convertToCurrentProcess`). Wer Einstellungen ersetzt (Vorgabe,
  Zwischenablage, Schnellbearbeitung), behält die Rechenart (`Sources/LandscapeEditor/ProcessVersion.swift`); Vergleiche
  mit `.standard` laufen über `sameValues(as:)`.
- Anpassungsebenen speichern keine Rechenart: Sie bekommen sie erst beim Rendern von ihrer Variante.
- `lp-cli develop … process=1` (oder 2) rechnet wie früher.
- Tests: `Tests/LandscapeCoreTests/ProcessTests.swift` (Modell und Verhalten), `ToneV2Tests.swift` (mit dem Vergleich
  für Rechenart 1) und `ColorV2Tests.swift`. `LegacyGoldenTests`, `Process2GoldenTests` und `Process3GoldenTests` halten
  die Ergebnisse der Rechenarten 1 bis 3 fest: Schlägt einer an, ist die Änderung falsch, nicht der Sollwert.
  Aufgezeichnet wurde auf einem M5 Max mit macOS 27; andere Grafikkarten runden anders. Dort
  `LP_GOLDEN_TOLERANCE=0.005` setzen (etwa eine von 256 Helligkeitsstufen), wie in der automatischen Prüfung auf GitHub.

## Himmelsmaske (Rechenarten 3 und 4)

`MetalContext.skyMask2` rechnet mehrere Masken und wählt eine davon: die alte Maske, die Regelsuche (`SkyMask2.swift`) und drei
Wege durch die Werte eines kleinen gelernten Netzes (`SkyModel.swift`). Die Gewichte in `SkyWeights.swift` erzeugt ein
Lernprogramm aus eingezeichneten Himmelskanten eigener Fotos. Es liegt nicht im Repository, weil es auf privaten Fotos
beruht. Neue Gewichte brauchen eine neue Rechenart.

Rechenart 4 nimmt die Tiefe aus Depth Anything V2 dazu (`skyDepth`):
fünf Werte mehr je Bildpunkt, vier gemittelte Netze (`SkyNets`, Gewichte in `SkyWeightsDepth.swift`), vier Masken aus der
Tiefe und eine eigene Wahl. Die Tiefe irrt bei Milchstraße, Nebel und Wolkenwänden. Dagegen stehen zwei Regeln in
`SkyChoice`: `isDepthWrong` lässt die Masken aus der Tiefe weg, `isNight` nimmt bei sehr dunklen Aufnahmen die Maske der
Rechenart 3. Fehlt das Modell (lp-cli, Tests), gilt immer die Maske der Rechenart 3.

Core ML rechnet auf Prozessor, Grafikkarte und Neural Engine nicht bitgleich. `skyDepth` legt die Recheneinheiten deshalb
fest; auf demselben Mac kommt immer dieselbe Maske heraus, auf anderen Macs oder nach einem Systemupdate kann sie am Rand
minimal abweichen. Beim Messen: ein frisch übersetztes Modell zuerst mit *einem* Prozess laden. Starten mehrere zugleich,
nimmt Core ML in einem davon einen anderen Rechenweg.

## Bauen und starten

```sh
./scripts/make-app.sh          # → build/Landscape Post.app
open "build/Landscape Post.app"
```

Das App-Icon liegt als Ebenen-Icon in `Design/AppIcon.icon`, gezeichnet von `scripts/make-icon.py`
(mit `--png` auch `Design/AppIcon.png`). `make-app.sh` übersetzt es mit `actool`; ohne Xcode nimmt es das PNG.

Das Tiefenmodell kommt mit der App: `make-app.sh` ruft `scripts/fetch-depth-model.sh` auf. Beim ersten Mal lädt das
Skript es (48 MB, feste Revision und SHA-256 aus `AIModels.swift`), übersetzt es und legt es unter `build/modelle/` ab.
Ohne Netz bricht der Bau ab; `OHNE_MODELL=1 ./scripts/make-app.sh` baut ohne Modell (die Himmelserkennung ist dann
schlechter, nicht weitergeben).

Oder `Package.swift` in Xcode öffnen und das Schema *LandscapePost* starten.
Zum Testen: `open "build/Landscape Post.app" --args --session SESSION` bzw. `--folder ORDNER` bzw. `--project PAKET --station 4`;
`--add vignette` hängt einen Baustein an, `--snapshot bild.png` schreibt das Fenster nach 6 s als PNG
(geht auch bei gesperrtem Bildschirm).
Die Metal-Shader werden zur Laufzeit kompiliert; die separate Metal-Toolchain ist nicht nötig.

## Kommandozeile (Tests, Messungen)

Alle Befehle stehen mit ihrem Hilfetext in der Tabelle in `Sources/lp-cli/main.swift`; jeder ist eine Funktion in einer Datei
nach Thema (`DevelopCommands.swift`, `CompositeCommands.swift`, `SessionCommands.swift` …). Ein neuer Befehl braucht nur eine
Funktion und eine Zeile in der Tabelle.

```sh
swift build -c release
.build/release/lp-cli stack focus out.tif [--scale 0.5] [--ref 0] [--power 6] Bilder…
.build/release/lp-cli stack mean  out.tif Bilder…
.build/release/lp-cli synth-focus bild.jpg ordner/   # synthetische Fokusreihe zum Testen
.build/release/lp-cli compare a.tif b.tif            # PSNR
.build/release/lp-cli scan ordner/                   # Serien und Rollen
.build/release/lp-cli develop bild.DNG out.png --standard shadows=40
.build/release/lp-cli project test.landscape bilder… # Variante anlegen
.build/release/lp-cli composite test.landscape out.png
.build/release/lp-cli add-adjust test.landscape local vignette glow   # Bausteine anhängen
.build/release/lp-cli export test.landscape out.tif --sharpen print
.build/release/lp-cli light bild.DNG ordner/ [--max 4096]           # alle Bausteine einzeln + Messung
.build/release/lp-cli selftest bild.DNG              # XMP und Projektformat
.build/release/lp-cli session-test a.DNG b.DNG c.DNG # Sessions: Import, Selects, Papierkorb, Alben, Varianten
.build/release/lp-cli session-new ~/Pictures "Dolomiten" /Volumes/KARTE/DCIM
```

## Serienerkennung

Sie steht in `SeriesGrouping.swift` des Pakets Photo_sort (`PhotoSortCore`). Grundlage bleibt `SeriesDetector` aus Photo_sort. Dessen
Vision-Merkmale hängen von der Helligkeit ab (gleiche Szene mit 3–6 Blenden Abstand: 0,6–0,97, wie ein Motivwechsel).
Wechselt die Belichtung, entscheidet deshalb der örtlich normierte Bildaufbau (`SceneStructure`). Gemessen an gut 50 Ordnern:
Reihen in schneller Folge ab 0,60, andere Ausschnitte unter 0,5. Grenzen und Ausnahmen (Nacht, leere Bilder, Pausen) stehen
im Code. Prüfen mit `lp-cli scan`.

## Übersetzungen

Die Texte im Code sind deutsch und zugleich die Schlüssel; Englisch steht in `Localization/en.lproj/Localizable.strings`.
Texte direkt in SwiftUI-Elementen übersetzt SwiftUI, alle anderen stehen in `tr("…")`. Gespeicherte Namen gehen erst beim
Anzeigen durch `loc(…)`. `scripts/check-localization.py` findet fehlende Übersetzungen. Die Texte für Sichten und Import
liegen in Photo_sort; `make-app.sh` führt beide Tabellen zusammen.
