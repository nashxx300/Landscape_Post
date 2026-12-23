import AppKit
import PhotoSortCore
import SwiftUI

/// Bausteine des Arbeitsbereichs Import (Quelle, Optionen, Hinweise, Fortschritt, Vorgaben).
/// Alle lesen und schreiben nur das `ImportModel`.

// MARK: - Auto-Planung

/// Plant neu, sobald sich Einstellungen, Vorlage, Ziel oder Auswahl ändern.
struct ImportAutoPlan: ViewModifier {
    let model: ImportModel
    func body(content: Content) -> some View {
        content
            .onChange(of: model.planInputs) { model.replan() }
            .onChange(of: model.settings.stars) { old, new in model.starsChanged(old: old, new: new) }
    }
}

extension View {
    func importAutoPlan(_ model: ImportModel) -> some View { modifier(ImportAutoPlan(model: model)) }
}

// MARK: - Auswahldialoge (NSOpenPanel; vom Benutzer ausgelöst)

@MainActor
enum ImportPanels {
    static func chooseSource(_ model: ImportModel) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.message = L("Speicherkarte (DCIM) oder Ordner mit Aufnahmen")
        if let s = model.source { p.directoryURL = s }
        if p.runModal() == .OK, let u = p.url { model.selectSource(u) }
    }

    static func chooseFolder(_ model: ImportModel, _ key: WritableKeyPath<IngestSettings, String?>, _ message: String) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.message = message
        if let s = model.settings[keyPath: key] { p.directoryURL = URL(fileURLWithPath: s) }
        if p.runModal() == .OK, let u = p.url { model.settings[keyPath: key] = u.path }
    }
}

// MARK: - Quelle

/// Quelle: Pfad, erkannte Karten, „Wählen …“, optional „Erst sichten …“.
struct ImportSourceBar: View {
    @Bindable var model: ImportModel
    var onShowCard: ((URL) -> Void)?

    var body: some View {
        HStack(spacing: DK.Space.s) {
            Text("Quelle:").font(DK.Font.body).foregroundStyle(DK.Text.secondary)
            Text(model.source?.path ?? "–")
                .font(DK.Font.body).foregroundStyle(DK.Text.primary)
                .lineLimit(1).truncationMode(.head)

            if !model.availableCards.isEmpty {
                Menu("Karten") {
                    ForEach(model.availableCards, id: \.self) { card in
                        let volName = card.deletingLastPathComponent().lastPathComponent
                        Button {
                            model.selectSource(card)
                        } label: {
                            Label("\(volName) (DCIM)",
                                  systemImage: model.source?.standardizedFileURL == card.standardizedFileURL ? "checkmark" : "sdcard")
                        }
                    }
                    Divider()
                    Button("Karten neu suchen") { Task { await model.refreshCards() } }
                }
                .controlSize(.small).fixedSize()
                .help(Tip.Import.cards)
            }

            Button("Wählen …") { ImportPanels.chooseSource(model) }
                .controlSize(.small)
                .help(Tip.Import.chooseSource)

            if let source = model.source, let onShowCard {
                Button("Erst sichten …") { onShowCard(source) }
                    .controlSize(.small)
                    .help(Tip.Import.browseFirst)
            }
        }
        .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
        .background(DK.Surface.sunken, in: RoundedRectangle(cornerRadius: DK.Radius.control))
    }
}

// MARK: - Hinweise

/// Hinweise zum aktuellen Importzustand (statt Statustext): doppelte Auswahl, fehlendes Ziel, schreibgeschützte Karte, Fehler.
struct ImportBanners: View {
    @Bindable var model: ImportModel

    var body: some View {
        VStack(spacing: DK.Space.xs) {
            if !model.running, !model.settings.onlyNew, !model.selectedAlreadyImported.isEmpty {
                let n = model.selectedAlreadyImported.count
                DKBanner(.warning,
                         n == 1 ? L("1 ausgewählte Aufnahme wurde bereits importiert und würde erneut kopiert.")
                             : L("\(n) ausgewählte Aufnahmen wurden bereits importiert und würden erneut kopiert."),
                         action: (L("Bereits importierte abwählen"), { model.deselectAlreadyImported() }),
                         actionHelp: Tip.Import.deselectImported)
            }
            if model.source != nil, model.newSession, model.settings.primary == nil {
                DKBanner(.warning, Tip.Import.needPrimary,
                         action: (L("Wählen …"), { ImportPanels.chooseFolder(model, \.primary, L("Ordner, in dem neue Sitzungen entstehen")) }))
            }
            if model.settings.useSecondary, model.settings.secondary == nil {
                DKBanner(.warning, Tip.Import.needSecondary,
                         action: (L("Wählen …"), { ImportPanels.chooseFolder(model, \.secondary, L("Ordner für die Sicherungskopie")) }))
            }
            if !model.running, model.filteredCount > 0 {
                let n = model.filteredCount
                DKBanner(model.plan?.toCopy == 0 ? .warning : .info, n == 1 ? L("1 ausgewählte Aufnahme fällt durch den Filter für Sterne oder Dateityp heraus und wird nicht importiert.")
                             : L("\(n) ausgewählte Aufnahmen fallen durch den Filter für Sterne oder Dateityp heraus und werden nicht importiert."),
                         action: (L("Trotzdem importieren"), { model.takeAll() }), actionHelp: Tip.Import.takeAll)
            }
            if model.sourceReadOnly {
                DKBanner(.info, L("Die Karte ist schreibgeschützt. Importieren ist möglich; die Originale bleiben unverändert."))
            }
            if !model.error.isEmpty {
                DKBanner(.error, model.error, action: (L("Schließen"), { model.error = "" }))
            }
        }
    }
}

// MARK: - Optionen

/// Oben das Nötige: Ziel, was importiert wird, Vorschau. Alles Übrige hinter „Weitere Optionen“; zugeklappt nennt die
/// Zeile, was davon eingeschaltet ist.
struct ImportOptionsForm: View {
    @Bindable var model: ImportModel
    @Binding var showMetaSheet: Bool
    @AppStorage("import.moreOptions") private var showMore = false

    var body: some View {
        Form {
            targetSection
            filterSection
            Section("Vorschau") { ImportPreview(model: model) }
            Section {
                Button { showMore.toggle() } label: {
                    HStack(spacing: DK.Space.s) {
                        Image(systemName: showMore ? "chevron.down" : "chevron.right").frame(width: DK.Size.chevron)
                        VStack(alignment: .leading, spacing: DK.Space.xs) {
                            Text("Weitere Optionen")
                            if !showMore {
                                Text(model.optionsSummary).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Tip.Import.moreOptions)
            }
            if showMore {
                if model.newSession { sessionNameSection }
                fileNameSection
                metadataSection
                backupSection
                cardSection
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .disabled(model.running)
    }

    // MARK: Das Nötige

    private var targetSection: some View {
        Section("Wohin") {
            if model.hasSession, let session = model.context.activeSession {
                Picker("Importieren in", selection: $model.newSession) {
                    Text("Neue Sitzung").tag(true)
                    Text("„\(session.name)“").tag(false)
                }
                .pickerStyle(.radioGroup)
                .help(Tip.Import.importInto)
            }
            if model.newSession {
                if model.usedFields.contains(.event) {
                    TextField("Anlass", text: Binding(
                        get: { model.meta[.event] },
                        set: { model.meta[.event] = $0; if !$0.isEmpty { model.meta.enabled.insert(.event) } }),
                              prompt: Text("z. B. Madeira"))
                        .help(Tip.Import.occasion)
                }
                if SessionImport.nameContainsDay(model.settings.sessionName) {
                    Picker("Sitzungen", selection: $model.settings.sessionPerDay) {
                        Text("Eine für alles").tag(false)
                        Text("Eine je Tag").tag(true)
                    }
                    .help(Tip.Import.sessionPerDay)
                }
                LabeledContent("Ablegen in") {
                    HStack {
                        Text(model.settings.primary ?? L("nicht festgelegt")).lineLimit(1).truncationMode(.head)
                            .foregroundStyle(DK.Text.secondary)
                        Button("Wählen …") { ImportPanels.chooseFolder(model, \.primary, L("Ordner, in dem neue Sitzungen entstehen")) }
                            .help(Tip.Import.primaryTarget)
                    }
                }
            } else {
                TextField("Unterordner in Capture (leer = direkt)", text: $model.folder)
                    .help(Tip.Import.subfolder)
            }
        }
    }

    private var filterSection: some View {
        Section("Was") {
            if model.cardSelection > 1 {
                Picker("Auswahl", selection: Binding(get: { model.onlySelection }, set: { model.setOnlySelection($0) })) {
                    Text("Alle der Karte").tag(false)
                    Text("Nur die \(model.cardSelection) ausgewählten").tag(true)
                }
                .pickerStyle(.radioGroup)
                .help(Tip.Import.selectionMode)
            }
            VStack(alignment: .leading, spacing: DK.Space.s) {
                Text("Sterne")
                StarFilterPicker(stars: $model.settings.stars)
            }
            .help(Tip.Import.stars)
            if model.cardRatings != nil {
                Text("Sterne aus dem Sichten (in der App gespeichert)").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            Picker("Dateityp", selection: $model.settings.fileTypes) {
                ForEach(SessionImport.FileTypes.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .help(Tip.Import.fileTypes)
            Toggle("Nur neue (schon importierte überspringen)", isOn: $model.settings.onlyNew)
                .help(Tip.Import.onlyNew)
        }
    }

    // MARK: Weitere Optionen

    private var sessionNameSection: some View {
        Section("Name der Sitzung") {
            TextField("Muster", text: $model.settings.sessionName)
                .help(Tip.Import.sessionName)
            TextField("Nächste Importnummer {iseq}", text: $model.settings.iseq)
                .help(Tip.Import.importNumber)
        }
    }

    private var fileNameSection: some View {
        Section {
            Toggle("Umbenennen", isOn: $model.settings.rename)
                .help(Tip.Import.rename)
            if model.settings.rename {
                TextField("Name", text: $model.settings.fileName)
                    .help(Tip.Import.fileName)
                LabeledContent("Nächste Nummer {seqn}") {
                    HStack(spacing: DK.Space.xs) {
                        TextField("Nächste Nummer {seqn}", text: $model.settings.seqn)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                        Button {
                            model.resetSeqn()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.settings.seqn == model.resetSeqnValue)
                        .help("Bildzähler auf \(model.resetSeqnValue) zurücksetzen")
                        .accessibilityLabel("Bildzähler zurücksetzen")
                    }
                }
            }
            Toggle("Umlaute in Namen ersetzen (ü → ue)", isOn: $model.settings.transliterate)
                .help(Tip.Import.transliterate)
        } header: {
            HStack {
                Text("Dateiname")
                Spacer()
                ImportVariablesButton()
            }
        }
    }

    private var metadataSection: some View {
        Section {
            MetadataFields(meta: $model.meta, used: model.usedFields)
            Toggle("In die Dateien schreiben (XMP)", isOn: $model.settings.applyMetadata)
                .help(Tip.Import.writeXMP)
        } header: {
            HStack {
                Text("Metadaten (IPTC)")
                Spacer()
                Button("Vorlage …") { showMetaSheet = true }.controlSize(.small)
                    .help(Tip.Import.metaTemplate)
            }
        } footer: {
            if !model.usedFields.isEmpty {
                Text("Fett: kommt im Sitzungs- oder Dateinamen vor.").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
        }
    }

    private var backupSection: some View {
        Section("Sicherung") {
            Toggle("Zweite Kopie anlegen", isOn: $model.settings.useSecondary)
                .help(Tip.Import.secondary)
            if model.settings.useSecondary {
                LabeledContent("Speicherort") {
                    HStack {
                        Text(model.settings.secondary ?? L("nicht festgelegt")).lineLimit(1).truncationMode(.head)
                            .foregroundStyle(DK.Text.secondary)
                        Button("Wählen …") { ImportPanels.chooseFolder(model, \.secondary, L("Ordner für die Sicherungskopie")) }
                            .help(Tip.Import.secondaryFolder)
                    }
                }
            }
        }
    }

    private var cardSection: some View {
        Section("Karte") {
            // Beides ist noch nicht umgesetzt: sichtbar gesperrt, damit niemand die Karte für gelöscht oder ausgeworfen hält.
            Toggle("Importierte Dateien von der Karte löschen", isOn: .constant(false))
                .help(Tip.Import.deleteAfter, disabledReason: Tip.Import.cardActionMissing)
            if model.source.flatMap(CardRatings.cardRoot(of:)) != nil {
                Toggle("Karte danach auswerfen", isOn: .constant(false))
                    .help(Tip.Import.eject, disabledReason: Tip.Import.cardActionMissing)
            }
            Text(Tip.Import.cardActionMissing).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        }
    }
}

/// „Variablen …“: Liste der Platzhalter für Datei- und Sitzungsnamen.
struct ImportVariablesButton: View {
    @State private var shown = false

    var body: some View {
        Button("Variablen …") { shown.toggle() }
            .controlSize(.small)
            .help(Tip.Import.variables)
            .popover(isPresented: $shown, arrowEdge: .bottom) { VariablesList() }
    }
}

/// Zusammenfassung des Plans: Anzahl, Größe, Session, erstes/letztes Ziel.
struct ImportPreview: View {
    let model: ImportModel

    var body: some View {
        if model.planning {
            ProgressView().controlSize(.small)
        } else if let plan = model.plan {
            let vids = plan.videoToCopy
            let pics = plan.photoToCopy
            let mediaSummary = vids > 0
                ? L("\(plan.toCopy) Dateien (\(BrowserModel.fotos(pics)), \(vids) → Videos/)")
                : L("\(plan.toCopy) Aufnahmen")
            Text("\(mediaSummary) · \(plan.bytes.formatted(.byteCount(style: .file)))"
                 + (plan.filtered > 0 ? " · " + L("\(plan.filtered) weggelassen") : "")
                 + (plan.items.count > plan.toCopy ? " · " + L("\(plan.items.count - plan.toCopy) schon importiert") : ""))
            if !plan.joinedSessionRoots.isEmpty {
                let names = plan.joinedSessionRoots.map(\.lastPathComponent).joined(separator: ", ")
                let fresh = plan.newSessionRoots.count
                Text((fresh == 0 ? "" : (fresh == 1 ? L("1 neue Sitzung") : L("\(fresh) neue Sitzungen")) + " · ")
                     + L("Nachzügler in die Sitzung ihres Tages: \(names)"))
                    .font(DK.Font.section)
            } else if plan.newSessionRoots.count > 1 {
                let first = plan.newSessionRoots.first!.lastPathComponent
                let last = plan.newSessionRoots.last!.lastPathComponent
                Text("\(plan.newSessionRoots.count) Sitzungen (je Tag): \(first) … \(last)")
                    .font(DK.Font.section)
                if plan.sessionNameTaken {
                    Text("Mindestens ein Ordner gab es schon, deshalb mit Nummer.")
                        .font(DK.Font.micro).foregroundStyle(DK.Feedback.warning)
                }
            } else if let root = plan.newSessionRoot {
                Text("Sitzung: \(root.lastPathComponent)").font(DK.Font.section)
                if plan.sessionNameTaken {
                    Text("Ordner gab es schon, deshalb mit Nummer.")
                        .font(DK.Font.micro).foregroundStyle(DK.Feedback.warning)
                }
            }
            let todo = plan.items.filter { !$0.skip }
            if let first = todo.first {
                Text("\(first.source.lastPathComponent) → \(first.target.lastPathComponent)")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            if todo.count > 1, let last = todo.last {
                Text("… \(last.source.lastPathComponent) → \(last.target.lastPathComponent)")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            let empty = model.emptyFields
            if !empty.isEmpty {
                Text("Nicht ausgefüllt: \(empty.joined(separator: ", ")). Fehlt dann im Namen.")
                    .font(DK.Font.micro).foregroundStyle(DK.Feedback.warning)
            }
        } else {
            Text("Quelle wählen").foregroundStyle(DK.Text.secondary)
        }
    }
}

// MARK: - Fortschritt, Vorgaben

/// Fortschrittsbalken des laufenden Imports (für die Dialog-Fußzeile und den Inspektor).
struct ImportProgressRow: View {
    let model: ImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            ProgressView(value: Double(model.progress.0), total: Double(max(model.progress.1, 1)))
            Text(model.cancelRequested ? "Wird abgebrochen …" : "\(model.progress.0) von \(model.progress.1) kopiert")
                .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        }
    }
}

/// „Vorgaben“ (Import-Vorgaben sichern/laden/löschen).
struct ImportPresetTools: View {
    @Bindable var model: ImportModel
    @State private var askPreset = false
    @State private var presetName = ""

    var body: some View {
        HStack(spacing: DK.Space.s) {
            Menu("Vorgaben") {
                ForEach(IngestPreset.names(), id: \.self) { n in
                    Button(n) { IngestPreset.load(n)?.apply(to: &model.settings, &model.meta) }
                }
                if !IngestPreset.names().isEmpty { Divider() }
                Button("Sichern …") { presetName = ""; askPreset = true }
                Menu("Löschen") {
                    ForEach(IngestPreset.names(), id: \.self) { n in Button(n) { IngestPreset.delete(n) } }
                }
                .disabled(IngestPreset.names().isEmpty)
            }
            .fixedSize()
            .help(Tip.Import.presets)
        }
        .sheet(isPresented: $askPreset) {
            TextPromptSheet(
                title: L("Vorgabe sichern"), fieldLabel: L("Name"), prompt: L("z. B. Reise"),
                message: L("Ziel, Benennung, Filter und Metadatenvorlage. Die Zähler laufen unabhängig weiter."),
                confirmTitle: L("Sichern"), help: { HelpCenter.open(.importieren) },
                text: $presetName,
                onConfirm: {
                    let n = presetName.trimmingCharacters(in: .whitespaces)
                    askPreset = false
                    guard !n.isEmpty else { return }
                    do { try IngestPreset(settings: model.settings, metadata: model.meta).save(as: n) } catch { model.error = "\(error)" }
                },
                onCancel: { askPreset = false }
            )
        }
    }
}
