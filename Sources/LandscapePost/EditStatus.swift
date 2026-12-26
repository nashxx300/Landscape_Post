import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

// Status beim Bearbeiten (Entwickeln bis Export): Grün = fertig, Gelb = in Bearbeitung, Rot = ausgeschieden.
// Gespeichert als Farbetikett der Aufnahmen der offenen Variante (XMP wie in Sichten), damit Sichten, Filter,
// Session-Streifen und andere Programme ihn sehen.

extension AppModel {
    /// Bewertung einer Aufnahme: aus Sichten, sonst aus dem Sidecar.
    private func rating(of info: PhotoInfo) -> Rating {
        let key = SessionStrip.key(info.url)
        if let p = library.photos.first(where: { SessionStrip.key($0.url) == key }) { return library.rating(p.url) }
        return Library.rating(for: info)
    }

    /// Gemeinsames Farbetikett der Aufnahmen der offenen Variante; nil, wenn keins oder unterschiedliche.
    var editLabel: String? {
        _ = statusRevision
        let labels = Set((project?.frames ?? []).map { rating(of: $0.info).label })
        return labels.count == 1 ? labels.first! : nil
    }

    /// Setzt das Etikett für alle Aufnahmen der Variante; hat die Variante es schon, wird es entfernt.
    func setEditLabel(_ l: String) {
        guard let frames = project?.frames, !frames.isEmpty else { return }
        let new: String? = editLabel == l ? nil : l
        for f in frames {
            // Sterne frisch aus der Datei, damit sie nicht überschrieben werden.
            var r = Library.rating(for: f.info)
            r.label = new
            do { try Library.setRating(r, for: f.url) } catch { library.status = error.localizedDescription; continue }
            let key = SessionStrip.key(f.url)
            for p in library.photos where SessionStrip.key(p.url) == key { library.ratings[p.url] = r }
        }
        statusRevision += 1
    }

    /// Statustaste in Kombinieren und Export (in Entwickeln und Licht & Farbe läuft sie über `LightModel`).
    func performStatusKey(_ e: NSEvent) -> Bool {
        guard !e.modifierFlags.contains(.command),
              let label = CommandID.matching(e, in: station.stationID).compactMap(\.statusLabel).first else { return false }
        setEditLabel(label)
        return true
    }
}

/// Drei Punkte in der Werkzeugleiste: Fertig, In Bearbeitung, Ausgeschieden.
struct StatusButtons: View {
    @Bindable var app: AppModel

    var body: some View {
        let current = app.editLabel
        StationBar<EmptyView>.stack {
            ForEach(CommandID.status, id: \.self) { c in
                let l = c.statusLabel!
                let color = Rating.color(l)!
                Button { app.setEditLabel(l) } label: {
                    Image(systemName: current == l ? "circle.fill" : "circle")
                        .foregroundStyle(color)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tip(c.tooltip)
                .accessibilityLabel(accessibilityName(c.tooltip))
                .accessibilityAddTraits(current == l ? .isSelected : [])
            }
        }
        .disabled(app.project == nil)
    }
}
