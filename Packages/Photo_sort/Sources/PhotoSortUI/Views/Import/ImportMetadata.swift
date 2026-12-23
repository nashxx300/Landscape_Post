import AppKit
import PhotoSortCore
import SwiftUI

/// Liste der Platzhalter für „Variablen …“.
public struct VariablesList: View {
    public init() {}
    public var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(NameTemplate.help, id: \.text) { h in
                GridRow {
                    Text(h.tokens.joined(separator: "  ")).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Text(h.text).foregroundStyle(DK.Text.secondary)
                }
            }
        }
        .padding(14)
    }
}

/// Eingabefelder der Metadatenvorlage: Häkchen = Feld wird geschrieben, ▼ = zuletzt benutzt.
public struct MetadataFields: View {
    @Binding public var meta: MetadataTemplate
    public var used: Set<MetaField>

    public init(meta: Binding<MetadataTemplate>, used: Set<MetaField> = []) {
        self._meta = meta
        self.used = used
    }

    public var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(MetaField.allCases, id: \.self) { f in
                GridRow {
                    Toggle(isOn: Binding(
                        get: { meta.enabled.contains(f) },
                        set: { if $0 { meta.enabled.insert(f) } else { meta.enabled.remove(f) } })) {
                        Text(f.title).fontWeight(used.contains(f) ? .bold : .regular)
                    }
                    .toggleStyle(.checkbox)
                    TextField("", text: Binding(
                        get: { meta[f] },
                        set: { meta[f] = $0; if !$0.isEmpty { meta.enabled.insert(f) } }),
                              prompt: Text(prompt(f)))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(minWidth: 160, maxWidth: .infinity)
                    Menu {
                        ForEach(meta.recents[f] ?? [], id: \.self) { v in
                            Button(v) { meta[f] = v; meta.enabled.insert(f) }
                        }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .menuIndicator(.hidden)
                        .disabled((meta.recents[f] ?? []).isEmpty)
                        .help("Zuletzt benutzt")
                        .accessibilityLabel("Zuletzt benutzte Werte für \(f.title)")
                }
            }
        }
    }

    private func prompt(_ f: MetaField) -> String {
        if f == .keywords { return L("durch Komma getrennt") }
        if used.contains(f) { return L("für {\(f.tokens[0])} im Namen") }
        return ""
    }
}


/// Metadatenvorlage (IPTC).
public struct MetadataSheet: View {
    @Binding public var meta: MetadataTemplate
    @Environment(\.dismiss) private var dismiss

    public init(meta: Binding<MetadataTemplate>) {
        self._meta = meta
    }

    public var body: some View {
        DKSheet(
            title: L("Metadatenvorlage (IPTC)"),
            help: { HelpCenter.open(.importieren) },
            primary: .init(L("Fertig"), help: L("Vorlage übernehmen und schließen"), run: { dismiss() }),
            showsCancel: false,
            layout: .medium,
            footerLeading: AnyView(
                HStack(spacing: DK.Space.s) {
                    Button("Leeren") { meta.values = [:]; meta.enabled = [] }
                    Button("Laden …", action: load)
                    Button("Sichern …", action: save)
                }
            ),
            cancel: { dismiss() }
        ) {
            Form {
                Section { MetadataFields(meta: $meta) }
                Section {
                    Picker("Stichwörter", selection: $meta.addKeywords) {
                        Text("ergänzen").tag(true)
                        Text("ersetzen").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .frame(height: 420)
        }
    }

    private func load() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        try? FileManager.default.createDirectory(at: MetadataTemplate.directory, withIntermediateDirectories: true)
        p.directoryURL = MetadataTemplate.directory
        guard p.runModal() == .OK, let u = p.url else { return }
        var t = MetadataTemplate.load(from: u)
        t.recents = meta.recents
        meta = t
    }

    private func save() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        try? FileManager.default.createDirectory(at: MetadataTemplate.directory, withIntermediateDirectories: true)
        p.directoryURL = MetadataTemplate.directory
        p.nameFieldStringValue = (meta.active[.event] ?? L("Vorlage")) + ".json"
        guard p.runModal() == .OK, let u = p.url else { return }
        var t = meta
        t.recents = [:]
        try? t.save(to: u)
    }
}
