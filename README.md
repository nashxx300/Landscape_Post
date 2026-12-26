# Landscape Post

[![Prüfung](https://github.com/nashxx300/Landscape_Post/actions/workflows/pruefung.yml/badge.svg)](https://github.com/nashxx300/Landscape_Post/actions/workflows/pruefung.yml)

*A native Mac app for landscape and wildlife photos: develop RAWs, stack focus and exposure series, stitch panoramas,
and finish with layers and masks. The app and the [User Guide](docs/User%20Guide.md) are available in English and German.
[Read this page in English](#english).*

**Landschaftsfotos vom RAW bis zum fertigen Bild in einer Mac-App.** Fokus-Stacking, Belichtungsreihen,
Panoramen, Wellen und Langzeitbelichtungen kombinieren, dann mit Ebenen und Masken
ausarbeiten – ohne zwischen mehreren Programmen zu wechseln.

![Landscape Post – Kombinieren einer Fokusreihe](docs/screenshots/3-kombinieren.jpg)

> **Status: Alpha (Version 0.7).** Die App wird aktiv entwickelt und im Alltag benutzt, ist aber noch nicht
> breit getestet. Bitte mit Kopien der Bilder arbeiten oder ein Backup haben. Die Oberfläche gibt es
> auf Deutsch und Englisch.

## Was die App kann

- **Natives Mac-Programm** in Swift, SwiftUI und Metal, optimiert für Apple Silicon. Keine Cloud, kein Abo,
  kein Katalog.
- **RAW-Entwicklung** mit den Bordmitteln von macOS.
- **Ablage in Ordnern:** Sessions sind normale Ordner (`Capture`, `Selects`, `Variants`, `Output`,
  `Trash`). Sterne und Farbetiketten stehen in XMP-Dateien und sind auch für andere Bildprogramme lesbar.
- **Import:** Karte zuerst sichten und bewerten, dann nur die guten Bilder umbenannt
  kopieren, mit IPTC-Vorlage.
- **Sichten:** Raster, Einzelbild und Vergleich mit Sternen, Farben, Alben und Filtern, gebaut mit
  [Photo_sort](https://github.com/nashxx300/Photo_sort).
- **Serien werden erkannt:** Fokusreihe, Belichtungsreihe, Panorama, Serie. Die Verrechnung ist wählbar.
- **Kombinieren:** Ausrichten, Fokus-Stacking, Himmelsmaske für Belichtungsreihen, HDR, Panorama mit
  Multi-Band-Blending, Stapel (Mittelwert/Median/Max für Wasser und Wolken), Wellen einmalen, Milchstraße. Passt eine
  Ebene nicht genau, lässt sie sich von Hand verschieben, drehen und über ein Gitter verformen.
- **Himmel automatisch erkannt**, auch hinter Bäumen und Bergkanten, mit einem Tiefenmodell, das auf dem Mac rechnet.
- **Ebenen & Masken:** Verlauf, Radial, Pinsel, Luminanz- und Farbbereichsmasken, Blend If,
  26 Füllmethoden, Gruppen, Kurven, Farbbalance, Dodge & Burn, Glow, Vignette, Reparatur.
- **Looks:** fertige Bearbeitungen für Landschaft und Wildlife mit einem Klick, eigene lassen sich sichern. Tiere werden
  automatisch freigestellt.
- **Schnellbearbeitung:** viele Bilder auf einmal, passend zur erkannten Szene entwickelt.
- **Alles bleibt änderbar:** Jede Variante speichert Entwicklung, Ebenen und Masken. Ändert man am Ende die
  Belichtung einer einzelnen Aufnahme, rechnet sich das fertige Bild neu. Autosave und Rückgängig für alles.
- **Fertige Bilder bleiben, wie sie sind:** Verbessert eine neue Version die Entwicklung, gilt das für neue Varianten.
  Vorhandene rechnen weiter wie bisher, bis man sie umstellt.
- **Oberfläche nach Maß:** Werkzeuge verschieben, eigene Reiter anlegen, Werkzeugleiste und Filmstreifen anders anordnen,
  Arbeitsbereiche sichern. Die Tastenbelegung lässt sich anpassen.
- **Deutsch und Englisch:** folgt der Sprache des Mac oder wird unter *Einstellungen* (⌘,) gewählt.
- **Export** als TIFF 16 Bit, JPEG, HEIC oder PNG 16 Bit, mit Ausgabeschärfung für Bildschirm oder Druck.

## So sieht es aus

Die App führt durch fünf Stationen (⌘1 bis ⌘5). Einzelbilder brauchen nur Sichten, Entwickeln und Export.

### 1 Sichten

Aufnahmen bewerten (1–5 Sterne, X = ablehnen, 6–9 = Farbe). Zusammengehörige Aufnahmen werden zu Serien
zusammengefasst; aus einer Serie wird mit einem Klick eine Variante.

![Sichten](docs/screenshots/1-sichten.jpg)

### 2 Entwickeln

Eine Entwicklung für die ganze Serie, danach alle Aufnahmen an die Basis angleichen. Ebenen & Masken gibt
es schon hier, für einzelne Aufnahmen.

![Entwickeln](docs/screenshots/2-entwickeln.jpg)

### 3 Kombinieren

Die App richtet die Aufnahmen aus und berechnet die Masken. Rechts stehen die nächsten Schritte, unter dem
Bild die Ansichten Ergebnis, Vorher, Maske und Ebene.

![Kombinieren](docs/screenshots/3-kombinieren.jpg)

### 4 Licht & Farbe

Lokale Bearbeitung auf dem fertigen Composite: Verlauf, Radialfilter und Pinsel mit Reglern, die nur in der
Maske wirken.

![Licht & Farbe](docs/screenshots/4-licht-farbe.jpg)

### 5 Export

Format, Farbraum und Ausgabeschärfung; der Zuschnitt wird schon beim Bearbeiten gesetzt (Werkzeugleiste über dem Bild) und ist in der Vorschau zu sehen.

![Export](docs/screenshots/5-export.jpg)

Die Beispielfotos stammen von der [NASA](https://images.nasa.gov) (Jim Ross, Bill Ingalls, Ben Smegelsky, Glenn Benson
und andere). Die Fokusreihe ist aus einem einzelnen Foto nachgestellt, Dateinamen und Aufnahmedaten sind erfunden.

## Kameras

Unterstützt werden alle Kameras, deren RAW-Dateien macOS lesen kann. Welche das sind, hängt von der installierten
macOS-Version ab. Kann macOS eine Datei nicht lesen, sagt die App das deutlich.

Dazu kommen DNG-Dateien sowie JPEG, HEIC, TIFF und PNG.

## Voraussetzungen

- Mac mit **Apple Silicon**. Ältere Macs ohne Apple Silicon werden nicht unterstützt.
- **macOS 26** (Tahoe) oder neuer.
- Empfohlen: 16 GB Arbeitsspeicher oder mehr. Die Vorschau-Auflösung passt sich dem Speicher an; exportiert
  wird immer in voller Auflösung.

## Installation

### Fertige App

1. Unter [Releases](../../releases) die Datei `Landscape.Post.zip` laden und entpacken.
2. **Landscape Post** in den Ordner *Programme* ziehen.
3. App öffnen. macOS meldet, dass sie nicht geöffnet werden kann. Den Hinweis mit **„Fertig“** schließen.
4. *Systemeinstellungen → Datenschutz & Sicherheit* öffnen, ganz nach unten gehen und bei Landscape Post
   **„Trotzdem öffnen“** wählen. Das ist nur beim ersten Start nötig.

Die Warnung erscheint, weil die App nicht bei Apple notarisiert ist. Alternativ geht es im Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/Landscape Post.app"
```

### Selbst bauen

Benötigt Xcode 26 oder neuer. Der erste Bau lädt [Photo_sort](https://github.com/nashxx300/Photo_sort) und das
Tiefenmodell (48 MB, feste Fassung mit Prüfsumme).

```sh
git clone https://github.com/nashxx300/Landscape_Post.git
cd Landscape_Post
./scripts/make-app.sh
open "build/Landscape Post.app"
```

Alternativ `Package.swift` in Xcode öffnen und das Schema *LandscapePost* starten.

## Erste Schritte

1. **Neue Session** (⌘N) anlegen, z. B. für eine Tour, oder **Importieren** (⇧⌘I) direkt von der Karte.
2. In **Sichten** (⌘1) eine Serie auswählen und **„Variante erstellen“** klicken.
   Doppelklick auf ein einzelnes Bild öffnet es direkt zum Entwickeln.
3. **Entwickeln** (⌘2), **Kombinieren** (⌘3) mit „Ebenen aufbauen“, **Licht & Farbe** (⌘4).
4. **Export** (⌘5) → **„Exportieren“** (⌘E). Das Bild landet im Ordner `Output` der Session.

Die ausführliche Anleitung mit allen Tastenkürzeln steht in
[docs/Bedienungsanleitung.md](docs/Bedienungsanleitung.md).

## Grenzen

- Nur macOS; eine iPad-Version ist geplant, aber noch nicht da.
- RAW-Formate: alles, was macOS selbst lesen kann. Fehlt eine Kamera dort, fehlt sie auch hier.
- Sehr breite Panorama-DNGs (ab etwa 20.000 Pixeln) öffnet macOS nicht richtig. Solche Bilder besser als TIFF verwenden.
- Bilder mit mehr als 16.384 Pixeln an der langen Seite werden beim Laden auf diese Größe verkleinert, auch beim Export.
- Die Geschwindigkeit ist bisher nur auf einem leistungsstarken Mac gemessen. Auf Geräten mit wenig Speicher sind große
  Stacks deutlich langsamer.

## Dokumentation

| Dokument | Inhalt |
|---|---|
| [Bedienungsanleitung](docs/Bedienungsanleitung.md) | alle Stationen, Werkzeuge und Tastenkürzel |
| [User Guide](docs/User%20Guide.md) | the same guide in English |
| [Ausrichten](docs/Ausrichten.md) | wie Aufnahmen ausgerichtet und geprüft werden |
| [Entwicklung](docs/Entwicklung.md) | Aufbau, bauen, testen, Kommandozeile `lp-cli` |

## Sicherheit und Datenschutz

Eine App, die mit deinen Fotos arbeitet, muss besonders sorgfältig sein. Darauf achte ich:

- **Deine Fotos bleiben auf deinem Mac.** Die App lädt nichts hoch und sammelt keine Daten. Ins Internet geht sie nur, um
  das KI-Modell für *Objekt auswählen* zu holen, und das erst auf deinen Wunsch (von huggingface.co, feste Fassung mit
  Prüfsumme).
- **Originale bleiben unverändert.** Jede Bearbeitung steht in einer eigenen Variante. Gelöschtes kommt in den Papierkorb.
  Einzige Ausnahme sind Dateien auf der Speicherkarte: Löschst du sie dort oder wählst beim Import das Löschen danach,
  sind sie endgültig weg.
- **Dateien von anderen werden geprüft.** Varianten und Sessions aus fremder Hand sollen keine Programme starten, nichts aus
  dem Internet abrufen und an anderen Orten nichts löschen können. Der Quelltext wird gezielt auf solche Lücken durchgesehen,
  Funde werden behoben und mit Tests abgesichert.
- **Offen und nachprüfbar.** Der ganze Quelltext steht hier, und jede Änderung wird automatisch gebaut und getestet. Wer
  der fertigen App nicht vertraut, kann sie selbst bauen.

**Download prüfen (freiwillig):** So siehst du, ob deine `Landscape.Post.zip` genau die Datei von hier ist und unterwegs nicht
beschädigt oder ausgetauscht wurde.

1. Im Terminal eingeben: `shasum -a 256 ~/Downloads/Landscape.Post.zip`
2. Die angezeigte lange Zeichenfolge mit der vergleichen, die unter [Releases](../../releases) neben der Datei steht
   (`sha256:…`). Stimmen beide überein, ist alles in Ordnung.

**Sicherheitslücke gefunden?** Bitte nicht öffentlich als Issue melden, sondern vertraulich, wie in
[SECURITY.md](SECURITY.md) beschrieben.

## Unterstützen

Landscape Post ist kostenlos und bleibt es. Wer sich bedanken möchte, kann mir gerne einen
[Kaffee spendieren](https://ko-fi.com/nashxx300) ☕. Genauso freue ich mich über Wünsche und Fehlermeldungen.

## Lizenz

[MIT](LICENSE) – frei nutzbar, veränderbar und weitergebbar, solange der Copyright-Hinweis erhalten bleibt.

KI-Modelle: Depth Anything V2 Small kommt mit der App, SAM 2.1 wird beim ersten Benutzen geladen.

| Modell | Zweck | Lizenz |
|---|---|---|
| [Depth Anything V2 Small](https://huggingface.co/apple/coreml-depth-anything-v2-small) (Core ML von Apple) | Tiefenmaske (Nähe/Ferne) | Apache-2.0 |
| [SAM 2.1 Small](https://huggingface.co/apple/coreml-sam2.1-small) (Core ML von Apple) | Objekt auswählen | Apache-2.0 |

---

## English

**From RAW to the finished landscape photo in one Mac app.** Combine focus stacks, exposure series, panoramas, waves
and long exposures, then finish the picture with layers and masks.

> **Status: alpha (version 0.7).** The app is in daily use and under active development, but it has not been widely
> tested. Please work with copies of your photos or keep a backup.

![Landscape Post – combining a focus stack](docs/screenshots/en/3-combine.jpg)

### Features

- **Native Mac app** written in Swift, SwiftUI and Metal for Apple Silicon. No cloud, no subscription, no catalog.
- **RAW development** using the tools built into macOS.
- **Sessions are ordinary folders** (`Capture`, `Selects`, `Variants`, `Output`, `Trash`). Star ratings and color labels
  are stored in XMP files that other photo apps can read.
- **Import:** cull and rate on the card first, then copy and rename only the good photos, with an IPTC template.
- **Culling:** grid, single image and compare views with stars, color labels, albums and filters, built with
  [Photo_sort](https://github.com/nashxx300/Photo_sort).
- **Series detection:** focus stacks, exposure series, panoramas and bursts.
- **Combining:** alignment, focus stacking, sky masks for exposure series, HDR, panoramas with multi-band blending,
  stacks (mean, median, maximum), painting in waves, Milky Way. If a layer does not line up, move, rotate or warp it
  by hand.
- **Automatic sky detection**, even behind trees and ridges, with a depth model that runs on your Mac.
- **Layers and masks:** gradient, radial, brush, luminance and color range masks, Blend If, 26 blend modes, groups,
  curves, color balance, dodge & burn, glow, vignette, repair.
- **Looks** for landscape and wildlife with one click; you can save your own.
- **Everything stays editable:** each variant stores its development settings, layers and masks.
- **Finished pictures stay as they are:** when a new version improves the processing, it applies to new variants. Existing
  ones keep their look until you convert them.
- **Customizable interface:** move tools, create your own tabs, rearrange the toolbar and filmstrip, save workspaces,
  change the keyboard shortcuts.
- **Export** as 16-bit TIFF, JPEG, HEIC or 16-bit PNG, with output sharpening for screen or print.

### Screenshots

| Cull | Develop |
|---|---|
| ![Cull](docs/screenshots/en/1-cull.jpg) | ![Develop](docs/screenshots/en/2-develop.jpg) |
| **Light & Color** | **Export** |
| ![Light & Color](docs/screenshots/en/4-light-color.jpg) | ![Export](docs/screenshots/en/5-export.jpg) |

The sample photos are from [NASA](https://images.nasa.gov) (Jim Ross, Bill Ingalls, Ben Smegelsky, Glenn Benson and
others). The focus stack was simulated from a single photo; file names and shooting data are made up.

### Cameras

All cameras whose RAW files macOS can read are supported. Which ones these are depends on the installed version of
macOS. If macOS cannot read a file, the app tells you so clearly.

DNG, JPEG, HEIC, TIFF and PNG work as well.

### Requirements

- A Mac with **Apple Silicon** and **macOS 26** or later. Older Macs without Apple Silicon are not supported.
- 16 GB of memory or more is recommended.

### Installation

1. Download `Landscape.Post.zip` from [Releases](../../releases) and unzip it.
2. Move **Landscape Post** to your *Applications* folder.
3. Open the app. macOS says that it cannot be opened. Close the message with **Done**.
4. Open *System Settings → Privacy & Security*, scroll to the bottom and click **Open Anyway** next to Landscape Post.
   You only need to do this once.

The warning appears because the app is not notarized by Apple. To build the app yourself, you need Xcode 26 or later. The
first build downloads [Photo_sort](https://github.com/nashxx300/Photo_sort) and the depth model (48 MB, a fixed version
with a checksum):

```sh
git clone https://github.com/nashxx300/Landscape_Post.git
cd Landscape_Post
./scripts/make-app.sh
open "build/Landscape Post.app"
```

The app follows the language of your Mac. You can change it in *Settings* (⌘,).

### Limitations

- macOS only.
- RAW formats: whatever macOS can read itself. If macOS does not support a camera, neither does the app.
- macOS does not open very wide panorama DNGs (about 20,000 pixels and up) correctly. Use TIFF for those instead.
- Images with more than 16,384 pixels on the long side are scaled down to that size when loaded, including for export.
- Performance has only been measured on a high-end Mac. Large stacks are much slower on machines with little memory.

### Security and privacy

An app that works with your photos has to be especially careful. This is what I pay attention to:

- **Your photos stay on your Mac.** The app uploads nothing and collects no data. It only goes online to fetch the
  AI model for *Select Object*, and only when you ask for it (from huggingface.co, a fixed version with a checksum).
- **Originals stay unchanged.** Every edit is stored in a variant of its own. Deleted files go to the Trash. The only
  exception is the memory card: files you delete there, or have deleted after an import, are gone for good.
- **Files from other people are checked.** Variants and sessions from elsewhere should not be able to start programs, fetch
  anything from the internet or delete anything in other places. The source code is reviewed specifically for such gaps;
  findings are fixed and covered by tests.
- **Open and verifiable.** The complete source code is here, and every change is built and tested automatically. If you
  don't trust the finished app, you can build it yourself.

**Verify the download (optional):** this shows whether your `Landscape.Post.zip` is exactly the file from here and was not
damaged or replaced on the way.

1. Enter in Terminal: `shasum -a 256 ~/Downloads/Landscape.Post.zip`
2. Compare the long string it shows with the one next to the file on the [Releases](../../releases) page (`sha256:…`).
   If both match, everything is fine.

**Found a security issue?** Please don't report it publicly as an issue, but confidentially as described in
[SECURITY.md](SECURITY.md).

### Support

Landscape Post is free and will stay free. If you would like to say thanks, you are welcome to
[buy me a coffee](https://ko-fi.com/nashxx300) ☕. Ideas and bug reports are just as welcome.

### More

- [User Guide](docs/User%20Guide.md): all stations, tools and keyboard shortcuts
- [MIT License](LICENSE). The depth model comes with the app, the model for selecting objects is downloaded the first
  time it is needed. Both are licensed under Apache-2.0 (see the table above).
