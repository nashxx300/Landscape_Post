import LandscapeCore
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
                ("B / E", tr("Maske malen / Maske radieren")),
                ("L / R", tr("Linearer Verlauf / Radialverlauf")),
                ("H", tr("Hand-Werkzeug (Verschieben)")),
                ("C", tr("Zuschnitt & Drehen (↩ zum Übernehmen)")),
                ("X", tr("Zwischen Malen und Radieren wechseln")),
                ("[ / ]", tr("Pinselgröße verkleinern / vergrößern")),
                (tr("Rechtsklick + Zug"), tr("↔ Pinselgröße · ↕ Härte direkt im Bild")),
                ("J", tr("Beschnittwarnung (Lichter/Tiefen) ein/aus")),
                ("M / ⌥M", tr("Maske der gewählten Ebene ein/aus · schwarz-weiß")),
                ("Y / ⇧Y", tr("Vorher/Nachher · Geteilte Ansicht")),
                ("G", tr("Galerie-Streifen ein/aus")),
                (tr("Leertaste (halten)"), tr("Bild verschieben")),
                (tr("⌥ + Regler ziehen"), tr("Feinjustierung · Doppelklick = Zurücksetzen")),
            ]
        case .combine:
            [
                ("M / ⌥M", tr("Maske der gewählten Ebene ein/aus · schwarz-weiß")),
                ("C", tr("Zuschnitt prüfen / anpassen")),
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
