import Foundation
import LandscapeCore

// Kommandozeile zum Testen der Pipeline ohne Oberfläche.

/// Ein Unterbefehl: Name, Ausführung mit den Argumenten hinter dem Namen und sein Teil des Hilfetexts.
struct Command {
    let name: String
    let run: ([String]) throws -> Void
    let help: String?
}

/// Alle Befehle in der Reihenfolge des Hilfetexts; daraus entstehen Aufruf und Hilfe.
enum CommandTable {
    static let commands: [Command] = [
        Command(name: "preview", run: previewCommand, help: """
            lp-cli preview <bild> <out.png> [maßstab]       Entwickeln und verkleinert als PNG speichern
            """),
        Command(name: "align-test", run: alignTestCommand, help: """
            lp-cli align-test <referenz> <bild>             Vision-Konventionen gegeneinander prüfen
            """),
        Command(name: "stack", run: stackCommand, help: """
            lp-cli stack focus|mean <out.tif> [--scale s] [--ref i] [--power p] <bilder…>
            """),
        Command(name: "synth-focus", run: synthFocusCommand, help: """
            lp-cli synth-focus <bild> <ordner> [n]          Synthetische Fokusreihe erzeugen (Test)
            """),
        Command(name: "compare", run: compareCommand, help: """
            lp-cli compare <a> <b>                          PSNR zwischen zwei Bildern (mittlere 90 %)
            """),
        Command(name: "scan", run: scanCommand, help: """
            lp-cli scan <ordner> [--no-features]            Serien und Rollen erkennen
            """),
        Command(name: "develop", run: developCommand, help: """
            lp-cli develop <bild> <out.png> [--max px] [--standard] [--mask] [regler=wert …]
                                                            Entwickeln, z. B. shadows=40 highlights=-60 hsl.lum.5=-35
                                                            process=1 rechnet wie bisher (Varianten aus früheren Versionen)
            """),
        Command(name: "match", run: matchCommand, help: """
            lp-cli match <basis> <bild> [--standard]           Angleichen testen
            """),
        Command(name: "wb-preview", run: wbPreviewCommand, help: """
            lp-cli wb-preview <bild> <kelvin> <kelvin>         Weißabgleich-Vorschau gegen neues Dekodieren messen
            """),
        Command(name: "project", run: projectCommand, help: """
            lp-cli project <out.landscape> <bilder…>        Projekt aus Aufnahmen anlegen (Rollen automatisch)
            """),
        Command(name: "composite", run: compositeCommand, help: """
            lp-cli composite <projekt.landscape> <out.png> [--work px]  Ebenen aufbauen, Masken sichern, rendern
            """),
        Command(name: "pano-check", run: panoCheckCommand, help: """
            lp-cli pano-check <bilder…>                             Panorama am Bildinhalt erkennen (Verschiebung der Nachbarn)
            """),
        Command(name: "layers", run: layersCommand, help: """
            lp-cli layers <projekt.landscape> <ordner/>             jede Ebene einzeln: Quelle, Maske, Ergebnis bis dahin
            """),
        Command(name: "export", run: exportCommand, help: """
            lp-cli export <projekt.landscape> <out.tif|jpg|heic|png> [--aspect original|r3x2|…] [--long px] [--sharpen screen|print]
                                                            Volle Auflösung, automatischer Zuschnitt
            """),
        Command(name: "light", run: lightCommand, help: """
            lp-cli light <bild> <ordner> [--max px]          Bausteine von Station 4 einzeln und als Rezept testen
            """),
        Command(name: "editor-test", run: editorTestCommand, help: """
            lp-cli editor-test [variante.landscape]          LandscapeEditor testen (Ebenen-Befehle, Rückgängig, Speichern);
                                                            ohne Variante mit einem erzeugten Bild
            """),
        Command(name: "clipboard-test", run: clipboardTestCommand, help: """
            lp-cli clipboard-test <bild1> <bild2>            Anpassungen kopieren und anwenden (offen und als Paket)
            """),
        Command(name: "workspace-test", run: workspaceTestCommand, help: """
            lp-cli workspace-test                           Werkzeug-Katalog und Arbeitsbereich (Layout-Datei) prüfen
            """),
        Command(name: "layers-ps", run: layersPsCommand, help: """
            lp-cli layers-ps <bild> <ordner>                 Ebenen testen: Füllmethoden, Gruppen, neue Ebenen
            """),
        Command(name: "add-adjust", run: addAdjustCommand, help: """
            lp-cli add-adjust <projekt.landscape> <art…>    Bausteine anhängen (local, colorBalance, curves, levels, glow, vignette, skyGradient …)
            """),
        Command(name: "roles", run: rolesCommand, help: """
            lp-cli roles <projekt.landscape> <rolle…>         Rollen setzen (base, focus, exposure, water, wave, sunstar, stars, stack, unused)
            """),
        Command(name: "seascape", run: seascapeCommand, help: """
            lp-cli seascape <projekt.landscape> <ordner>     Phase 3 testen: Stapelmodi, Differenz, Feinausrichten, Momentpinsel, Sonnenstern
            """),
        Command(name: "refine", run: refineCommand, help: """
            lp-cli refine <bild> <ordner>                   Phase 3b testen: lokale Verformung, Ebenenkurve, Maske verfeinern, Aufhellen/Abdunkeln, Stempel
            """),
        Command(name: "local-align", run: localAlignCommand, help: """
            lp-cli local-align <projekt.landscape> [ordner] Jede Ebene lokal ausrichten, Abweichung vorher/nachher
            """),
        Command(name: "frames-test", run: framesTestCommand, help: """
            lp-cli frames-test <projekt.landscape> <bild>   Aufnahmen weglassen/wieder verwenden/hinzufügen, gemalte Masken bleiben
            """),
        Command(name: "points-test", run: pointsTestCommand, help: """
            lp-cli points-test <projekt.landscape>          Passpunkte: verstellte Ebene über 1/2/4 Klicks und „Automatik von hier“ zurückholen
            """),
        Command(name: "align-report", run: alignReportCommand, help: """
            lp-cli align-report <projekt.landscape> [ordner] Ausrichtung je Ebene bewerten; mit Ordner: Vergleichsbilder (Überblenden, Kanten, Differenz)
            """),
        Command(name: "look-test", run: lookTestCommand, help: """
            lp-cli look-test <bild> <ordner> [--max N] [--only id,id] [--subject] [--noise hell,farbe] [process=1|2]  Mitgelieferte Looks auf eine Aufnahme rechnen (--subject: auch die Motivmaske)
            """),
        Command(name: "scene", run: sceneCommand, help: """
            lp-cli scene <bild…> [--out <ordner> [preset=0…5] [process=1|2]]  Szenenerkennung der Schnellbearbeitung mit erkannten Begriffen
            """),
        Command(name: "budget", run: budgetCommand, help: """
            lp-cli budget                                   Arbeitsauflösung je RAM-Größe und Aufnahmezahl
            """),
        Command(name: "paint-bench", run: paintBenchCommand, help: """
            lp-cli paint-bench <projekt.landscape>          Renderzeit je Pinselstrich bei vielen Ebenen
            """),
        Command(name: "crop-test", run: cropTestCommand, help: """
            lp-cli crop-test <ordner>                       Gedrehten Zuschnitt prüfen (schiefe Linie wird waagrecht)
            """),
        Command(name: "sky", run: skyCommand, help: """
            lp-cli sky <bild…> <ordner> [process=1|2|3]     Himmelsmaske berechnen und als PNG speichern
            """),
        Command(name: "model-install", run: modelInstallCommand, help: """
            lp-cli model-install [depth|segment]            KI-Modell laden und übersetzen (Application Support/…/Modelle)
            """),
        Command(name: "segment", run: segmentCommand, help: """
            lp-cli segment <bild> <ordner> [box:x0,y0,x1,y1] <x,y[,-]>…
                                                            Objekt auswählen (SAM): Rahmen/Punkte normiert 0…1, „-“ = gehört nicht dazu
            """),
        Command(name: "depth", run: depthCommand, help: """
            lp-cli depth <bild…> <ordner>                   KI-Tiefenkarte berechnen, grob und verfeinert als PNG speichern
            """),
        Command(name: "sky-blend", run: skyBlendCommand, help: """
            lp-cli sky-blend <projekt.landscape> <ordner>   Oberste Ebene mit Himmelsmaske einsetzen, Station-4-Himmel abdunkeln
            """),
        Command(name: "stars", run: starsCommand, help: """
            lp-cli stars <bild> <ordner>                    Baustein „Sterne entrauschen“ testen
            """),
        Command(name: "astro", run: astroCommand, help: """
            lp-cli astro <projekt> <ordner> [--milkyway [--ev N]]  Lichtverschmutzung und Sterne verkleinern testen
            """),
        Command(name: "night", run: nightCommand, help: """
            lp-cli night <bild…> <ordner>                   Milchstraße: Sterne, Nacht-Himmelsmaske, Sternausrichtung auf die mittlere Aufnahme
            """),
        Command(name: "selftest", run: selftestCommand, help: """
            lp-cli selftest <bild>                          XMP-Sterne und Projektformat prüfen (in temporärer Kopie)
            """),
        Command(name: "session-new", run: sessionNewCommand, help: """
            lp-cli session-new <ordner> <name> [importquelle]  Session anlegen und optional importieren
            """),
        Command(name: "session-test", run: sessionTestCommand, help: """
            lp-cli session-test <bilder…>                   Sessions prüfen: anlegen, importieren, Selects, Papierkorb, Alben, Projekte
            """),
        Command(name: "c1-read", run: c1ReadCommand, help: """
            lp-cli c1-read <ordner>                          Fremd-Sessions nur lesen: Sessions darunter, Sterne/Etiketten, Alben
            """),
        Command(name: "ingest", run: ingestCommand, help: """
            lp-cli ingest <quelle> <zielordner> [optionen]   Import in neue Session planen (--run kopiert wirklich, --log protokoll.json)
                     --session T --name T --event E --city C --keywords K --min-stars N --stars -1,0,3 --seqn 0030 --iseq 050
            """),
        Command(name: "ingest-test", run: ingestTestCommand, help: """
            lp-cli ingest-test <bilder…>                    Import prüfen: Variablen, Zähler, Filter, XMP
            """),
        // Ohne Eintrag im Hilfetext.
        Command(name: "drag-bench", run: dragBenchCommand, help: nil),
    ]

    static var usage: String { commands.compactMap(\.help).joined(separator: "\n") }
}

_ = ctx   // Metal vor dem ersten Befehl bereitstellen, damit dessen Zeitmessung es nicht mitzählt.
let args = Array(CommandLine.arguments.dropFirst())
// Tests: Modelle in einem eigenen Ordner, Prüfsumme absichtlich verfälschen (nur lp-cli, nie die App).
if let d = ProcessInfo.processInfo.environment["LP_MODEL_DIR"] { ModelStore.directoryOverride = URL(fileURLWithPath: d, isDirectory: true) }
ModelStore.corruptChecksumForTest = ProcessInfo.processInfo.environment["LP_MODEL_CORRUPT"] != nil

do {
    guard let command = CommandTable.commands.first(where: { $0.name == args.first }) else { fail(usage) }
    try command.run(Array(args.dropFirst()))
} catch {
    fail("Fehler: \(error)")
}
