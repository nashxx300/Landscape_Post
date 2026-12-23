# Entwicklung

Bauen und Testen. Für Nutzer: [README](../README.md), [Bedienungsanleitung](Bedienungsanleitung.md).

## Aufbau

| Teil | Inhalt |
|---|---|
| `Sources/LandscapeCore` | RAW, Ausrichten, Kombinieren, Ebenen, Metal-Shader |
| `Sources/LandscapeEditor` | Bearbeitungslogik ohne Oberfläche, darunter Befehlskatalog und eigene Tastenbelegung (`ShortcutStore`) |
| `Sources/LandscapePost` | Mac-Oberfläche (SwiftUI), darunter das schwebende Fenster zur Tastenbelegung (`ShortcutPanel`) |
| `Sources/lp-cli` | Kommandozeile zum Testen und Messen |
| `Packages/Photo_sort` | Sichten, Import, Sessions |

Tests: `swift test` im Hauptordner und in `Packages/Photo_sort`; `scripts/check.sh` prüft alles zusammen.

Eine ältere Version nur mit Kopien von Varianten verwenden: Felder, die sie nicht kennt, gehen beim Speichern verloren.

## Bauen und starten

```sh
./scripts/make-app.sh          # → build/Landscape Post.app
open "build/Landscape Post.app"
```

Das App-Icon liegt als Ebenen-Icon in `Design/AppIcon.icon`, gezeichnet von `scripts/make-icon.py`
(mit `--png` auch `Design/AppIcon.png`). `make-app.sh` übersetzt es mit `actool`; ohne Xcode nimmt es das PNG.

Oder `Package.swift` in Xcode öffnen und das Schema *LandscapePost* starten.
Zum Testen: `open "build/Landscape Post.app" --args --session SESSION` bzw. `--folder ORDNER` bzw. `--project PAKET --station 4`;
`--add vignette` hängt einen Baustein an, `--snapshot bild.png` schreibt das Fenster nach 6 s als PNG
(geht auch bei gesperrtem Bildschirm).
Die Metal-Shader werden zur Laufzeit kompiliert; die separate Metal-Toolchain ist nicht nötig.

## Kommandozeile (Tests, Messungen)

```sh
swift build -c release
.build/release/lp-cli stack focus out.tif [--scale 0.5] [--ref 0] [--power 6] Bilder…
.build/release/lp-cli stack mean  out.tif Bilder…
.build/release/lp-cli synth-focus bild.jpg ordner/   # synthetische Fokusreihe zum Testen
.build/release/lp-cli compare a.tif b.tif            # PSNR
.build/release/lp-cli scan ordner/                   # Serien und Rollen
.build/release/lp-cli develop bild.DNG out.png --standard shadows=40
.build/release/lp-cli project test.landscape bilder… # Projekt anlegen
.build/release/lp-cli composite test.landscape out.png
.build/release/lp-cli add-adjust test.landscape local vignette glow   # Bausteine anhängen
.build/release/lp-cli export test.landscape out.tif --sharpen print
.build/release/lp-cli light bild.DNG ordner/ [--max 4096]           # alle Bausteine einzeln + Messung
.build/release/lp-cli selftest bild.DNG              # XMP und Projektformat
.build/release/lp-cli session-test a.DNG b.DNG c.DNG # Sessions: Import, Selects, Papierkorb, Alben, Projekte
.build/release/lp-cli session-new ~/Pictures "Dolomiten" /Volumes/KARTE/DCIM
```

## Übersetzungen

Die Texte im Code sind deutsch und zugleich die Schlüssel; Englisch steht in `Localization/en.lproj/Localizable.strings`.
Texte direkt in SwiftUI-Elementen übersetzt SwiftUI, alle anderen stehen in `tr("…")`. Gespeicherte Namen gehen erst beim
Anzeigen durch `loc(…)`. `scripts/check-localization.py` findet fehlende Übersetzungen. Die Texte des Importfensters
stehen in `Packages/Photo_sort/Localization`; `make-app.sh` führt beide Tabellen zusammen.
