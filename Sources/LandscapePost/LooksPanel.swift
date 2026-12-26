import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Eigene Looks aller Fenster; jede Änderung wird sofort gespeichert.
@MainActor @Observable
final class LookStore {
    static let shared = LookStore()
    private(set) var library = LookLibrary()
    /// Datei vorhanden, aber unlesbar: nichts überschreiben.
    private(set) var unreadable = false

    init() {
        do { library = try LookLibrary.load() } catch {
            unreadable = true
            ErrorReporter.report(error, tr("Looks laden"), category: "Looks")
        }
    }

    func change(_ f: (inout LookLibrary) -> Void) {
        guard !unreadable else { return }
        var lib = library
        f(&lib)
        guard lib != library else { return }
        do {
            try lib.save()
            library = lib
        } catch { ErrorReporter.report(error, tr("Looks speichern"), category: "Looks") }
    }
}

/// Werkzeug „Looks“: Klick legt den Look als Ebenengruppe über das Bild, ein weiterer Klick nimmt ihn weg.
struct LooksPanel: View {
    @Bindable var app: AppModel
    @Bindable var light: LightModel
    private var store: LookStore { .shared }

    private var layers: [Adjustment] { app.project?[edits: light.scope] ?? [] }

    var body: some View {
        let active = layers.lookGroup
        Panel(tr("Looks"), icon: "camera.filters", id: "tool.looks",
              help: tr("Fertige Bearbeitungen als Ebenengruppe über deiner Entwicklung. Die Stärke ist die Deckkraft der Gruppe; in „Ebenen & Masken“ lässt sich jede Ebene darin ändern. Eigene Looks nehmen alle Ebenen des Bildes mit, außer gemalten Masken, Malebenen und Reparaturen."),
              expanded: false,
              modified: active != nil,
              reset: { edit { $0.removeLook() } },
              summary: active.map { store.library.look($0.lookID)?.name ?? Adjustment.shownName($0.name) },
              accessory: {
            IconButton("plus", tr("Ebenen dieses Bildes als Look sichern …")) { saveOwn() }
                .disabled(store.unreadable || !canSave)
        }) {
            ForEach(LookCategory.allCases) { c in
                let looks = store.library.all.filter { $0.category == c }
                if !looks.isEmpty {
                    Text(c.title).font(.system(size: 10.5)).foregroundStyle(.secondary).padding(.top, 2)
                    ForEach(looks) { row($0, active) }
                }
            }
            if let g = active {
                ProSlider(title: tr("Stärke"), value: Binding { g.opacity * 100 } set: { v in
                    guard let i = app.project?[edits: light.scope].firstIndex(where: { $0.id == g.id }) else { return }
                    app.project?[edits: light.scope][i].opacity = v / 100
                }, range: 0...100, step: 1, text: String(format: "%.0f %%", g.opacity * 100), typed: { $0 },
                          reset: { setStrength(g) },
                          onEditing: { if $0 { app.checkpoint() } },
                          help: tr("Deckkraft der Look-Gruppe. Doppelklick: Vorgabe des Looks."))
                .padding(.top, 4)
            }
            if light.subjectMissing, active.flatMap({ store.library.look($0.lookID) })?.needsSubject == true {
                Hint(tr("Kein Tier erkannt: Ebenen für Tier und Hintergrund wirken in diesem Bild nicht."))
            }
            if store.unreadable { Hint(tr("Looks.json ist nicht lesbar. Eigene Looks sind gesperrt, damit nichts überschrieben wird.")) }
        }
        .disabled(app.project == nil)
    }

    private func row(_ look: Look, _ active: Adjustment?) -> some View {
        let on = active?.lookID == look.id
        return Button {
            edit { if on { $0.removeLook() } else { $0.applyLook(look) } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                Text(look.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5))
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .tip(look.info.isEmpty ? look.name : look.info)
        .contextMenu {
            if !look.isBuiltIn {
                Button("Umbenennen …") {
                    if let n = askName(tr("Look umbenennen"), value: look.name) { store.change { $0.rename(look.id, to: n) } }
                }
                Button("Löschen …", role: .destructive) { delete(look) }
            }
        }
    }

    /// Ein Schritt zum Rückgängigmachen; eine verschwundene Ebene bleibt nicht gewählt.
    private func edit(_ change: (inout [Adjustment]) -> Void) {
        guard app.project != nil else { return }
        app.checkpoint()
        change(&app.project![edits: light.scope])
        if light.selected != nil, light.index(app) == nil { light.selected = nil }
    }

    private func setStrength(_ g: Adjustment) {
        guard let i = app.project?[edits: light.scope].firstIndex(where: { $0.id == g.id }) else { return }
        app.project?[edits: light.scope][i].opacity = store.library.look(g.lookID)?.strength ?? 1
    }

    /// Farbbalance, Kurve und Tonwerte des Hintergrunds gehören zum fertigen Bild.
    private var background: Adjustment? { app.project?.backgroundLook }

    private var canSave: Bool { Look.from(layers, background: background, name: "") != nil }

    private func saveOwn() {
        guard let made = Look.from(layers, background: background, name: "") else { return }
        let info = made.skipped.isEmpty ? tr("Alle Ebenen dieses Bildes werden übernommen.")
            : tr("Nicht übernommen, weil nur für dieses Bild gemalt: ") + made.skipped.joined(separator: ", ") + "."
        guard let n = askName(tr("Als Look sichern"), info: info) else { return }
        var look = made.look
        look.name = n
        store.change { $0.add(look) }
    }

    private func delete(_ look: Look) {
        let a = NSAlert()
        a.messageText = tr("Look „\(look.name)“ löschen?")
        a.informativeText = tr("Bilder, auf denen er liegt, behalten ihre Ebenen.")
        a.addButton(withTitle: tr("Löschen")).hasDestructiveAction = true
        a.addButton(withTitle: tr("Abbrechen"))
        if a.runModal() == .alertFirstButtonReturn { store.change { $0.delete(look.id) } }
    }
}
