import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Kontextbezogene Tastenkürzel-Übersicht (⌘/), aufgeteilt nach aktueller Station + globalen Kürzeln.
struct ShortcutsSheet: View {
    let station: Station
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Tastenkürzel · \(station.name)", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section(tr("Aktuelle Station: \(station.name)"), items: stationShortcuts)
                    section(tr("Allgemein & Navigation"), items: globalShortcuts)
                }
            }
            .frame(maxHeight: 420)
        }
        .padding(18)
        .frame(width: 480)
    }

    private func section(_ title: String, items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items, id: \.0) { key, desc in
                HStack(alignment: .firstTextBaseline) {
                    Text(key)
                        .font(.caption.monospaced().weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .frame(minWidth: 110, alignment: .leading)
                    Text(desc)
                        .font(.callout)
                    Spacer()
                }
            }
        }
    }

    /// Tasten aus dem Befehlskatalog, damit die Übersicht nie etwas anderes nennt, als die App tut.
    private func keys(_ commands: CommandID...) -> String {
        commands.compactMap { $0.shortcuts.first?.display }.joined(separator: " / ")
    }

    private var stationShortcuts: [(String, String)] {
        switch station {
        case .library:
            [
                ("0 – 5", tr("Sterne vergeben (und automatisch weiter)")),
                ("X", tr("Als abgelehnt markieren")),
                ("6 – 9", tr("Farbmarkierung setzen")),
                ("G", tr("Zwischen Raster und Einzelbild wechseln")),
                (tr("Z / Doppelklick"), tr("Im Einzelbild zwischen Einpassen und 100 % wechseln")),
                ("I", tr("Seitenleiste / Info-Spalte ein- oder ausblenden")),
                ("+ / −", tr("Vorschaugröße im Raster anpassen")),
                ("⌫", tr("In Papierkorb legen bzw. von Karte löschen")),
            ]
        case .develop, .light:
            [
                (keys(.toolBrush, .toolErase), tr("Maske malen / Maske radieren")),
                (keys(.toolLinear, .toolRadial), tr("Linearer Verlauf / Radialverlauf")),
                (keys(.toolPipette, .toolSelect, .toolRepair), tr("Farbbereich / Objekt auswählen / Reparieren")),
                (keys(.toolHand), tr("Hand-Werkzeug (Verschieben)")),
                (keys(.toolCrop, .toolStraighten), tr("Zuschnitt / Gerade ausrichten (↩ zum Übernehmen)")),
                (keys(.swapColor), tr("Zwischen Malen und Radieren wechseln")),
                (keys(.brushSmaller, .brushLarger), tr("Pinselgröße verkleinern / vergrößern")),
                (tr("Rechtsklick + Zug"), tr("↔ Pinselgröße · ↕ Härte direkt im Bild")),
                (keys(.toggleClipping), tr("Beschnittwarnung (Lichter/Tiefen) ein/aus")),
                (keys(.toggleMask, .toggleMaskBlackWhite), tr("Maske der gewählten Ebene ein/aus · schwarz-weiß")),
                (keys(.toggleBefore, .toggleSplit), tr("Vorher/Nachher · Geteilte Ansicht")),
                (keys(.toggleGallery), tr("Galerie-Streifen ein/aus")),
                (tr("Leertaste (halten)"), tr("Bild verschieben")),
                (tr("⌥ + Regler ziehen"), tr("Feinjustierung · Doppelklick = Zurücksetzen")),
            ]
        case .combine:
            [
                (keys(.toolBrush, .toolErase), tr("Maske malen / Pinsel zum Ausblenden")),
                (keys(.swapColor), tr("Zwischen Einblenden und Ausblenden wechseln")),
                (keys(.toolHand), tr("Hand-Werkzeug (Verschieben)")),
                (keys(.brushSmaller, .brushLarger), tr("Pinselgröße verkleinern / vergrößern")),
                (keys(.toggleMask, .toggleMaskBlackWhite), tr("Maske der gewählten Ebene ein/aus · schwarz-weiß")),
                (keys(.toggleBefore), tr("Vorher (nur Basis) ein/aus")),
                (keys(.toggleDifference, .toggleSource), tr("Differenz / gewählte Ebene allein")),
                (keys(.toggleAlign), tr("Ausrichten prüfen")),
                (tr("Leertaste (halten)"), tr("Vorschau verschieben")),
                (tr("Doppelklick im Bild"), tr("Zwischen Einpassen und 100 % wechseln")),
            ]
        case .export:
            [
                ("⌘E", tr("Mit aktivem Rezept exportieren")),
                ("⇧⌘E", tr("Exportieren unter … (Sichern-Dialog)")),
            ]
        }
    }

    private var globalShortcuts: [(String, String)] {
        [
            ("⌘1 – ⌘5", tr("Zwischen den Stationen wechseln")),
            ("⇧⌘B", tr("Session-Streifen ein-/ausblenden")),
            ("⌘Z / ⇧⌘Z", tr("Rückgängig / Wiederholen")),
            ("⌘/", tr("Diese Tastenkürzel-Übersicht anzeigen")),
        ]
    }
}
