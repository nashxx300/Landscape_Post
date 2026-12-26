import LandscapeCore
import LandscapeEditor
import SwiftUI

extension VariantEntry {
    /// „Einzelbild“ bzw. „Serie · 3 Aufnahmen“.
    var kindText: String { kind == .single ? tr("Einzelbild") : tr("Serie · \(photos.count) Aufnahmen") }
    /// Letzte Änderung, Datum und Uhrzeit.
    var changedText: String { modified.formatted(date: .abbreviated, time: .shortened) }
    /// Eintrag in Menüs.
    var menuTitle: String { "\(name) · \(kindText) · \(changedText)" }
}

extension LibraryModel {
    /// Gespeicherte Varianten aus genau diesen Aufnahmen, zuletzt geänderte zuerst (aus dem Zwischenspeicher).
    func variants(exactly photos: [PhotoInfo]) -> [VariantEntry] {
        variantSets[Set(photos.map(\.url.standardizedFileURL))] ?? []
    }
}

/// Umschalter in der Titelleiste, in jeder Station gleich: welche Variante offen ist, die anderen Fassungen
/// desselben Bildes und die Wege zu einer neuen. Liest nur den Zwischenspeicher der Varianten; der wird bei jeder
/// Änderung an der Session und jedem Wechsel der Variante erneuert.
struct VariantSwitcher: View {
    @Bindable var app: AppModel

    var body: some View {
        Menu {
            content
        } label: {
            Label(Self.shortened(title), systemImage: "square.stack.3d.up")
                .labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .disabled(app.session == nil && app.project == nil)
        .tip(tip)
    }

    private var title: String {
        guard let p = app.project else { return tr("Keine Variante") }
        return app.isDraft ? tr("\(p.name) – Entwurf") : p.name
    }

    private var tip: String {
        guard app.project != nil else { return tr("Keine Variante offen") }
        return app.isDraft ? tr("\(title): wird mit der ersten Änderung gespeichert") : tr("Offene Variante: \(title)")
    }

    /// Lange Namen in der Mitte kürzen (Anfang und Nummer am Ende bleiben lesbar).
    static func shortened(_ s: String, max: Int = 26) -> String {
        s.count <= max ? s : "\(s.prefix(max / 2))…\(s.suffix(max - max / 2 - 1))"
    }

    /// Andere gespeicherte Fassungen mit gemeinsamen Aufnahmen.
    private func siblings(_ p: Project) -> [VariantEntry] {
        var seen: Set<URL> = []
        if let u = app.projectURL { seen.insert(u.standardizedFileURL) }
        var out: [VariantEntry] = []
        for f in p.frames {
            for e in app.library.photoVariants[f.url.standardizedFileURL] ?? []
            where seen.insert(e.url.standardizedFileURL).inserted {
                out.append(e)
            }
        }
        return out.sorted { $0.modified > $1.modified }
    }

    @ViewBuilder private var content: some View {
        let previous = app.previousVariant
        if let p = app.project {
            Section("Fassungen dieses Bildes") {
                Toggle(title, isOn: .constant(true))
                ForEach(siblings(p)) { e in
                    Button(e.menuTitle) { app.load(e.url) }
                }
            }
        }
        if let previous {
            Button("Zurück zu „\(previous.deletingPathExtension().lastPathComponent)“") { app.load(previous) }
        }
        if let p = app.project, let u = app.projectURL {
            Divider()
            Button("Neue Variante (von vorn)") {
                // Dieselben Aufnahmen und Rollen, ohne Entwicklung und Ebenen.
                app.createProject(from: Series(photos: p.frames.map(\.info), kind: p.frames.count == 1 ? .single : .focus,
                                               roles: p.frames.map(\.role)))
            }
            .disabled(app.session == nil)
            Button("Duplizieren (jetziger Stand)") { app.duplicateVariant(u) }
                .disabled(app.session == nil)
            Button("Umbenennen …") { app.sheet = .renameVariant(u) }
                .disabled(app.session == nil)
            Button(app.isDraft ? tr("Entwurf verwerfen") : tr("In den Papierkorb …"), role: .destructive) {
                app.deleteVariant(u)
            }
        }
        Divider()
        Button("Alle Varianten …") {
            app.station = .library
            app.show(.projects)
        }
        .disabled(app.session == nil)
    }
}
