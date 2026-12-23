import AppKit
import PhotoSortCore
import SwiftUI

/// Einstellungsfenster (`⌘,`) für konfigurierbare Sterne- und Farbetikett-Tastenkürzel.
public struct PhotoSortSettingsView: View {
    @State private var settings: ShortcutSettings = ShortcutSettings.load()
    @State private var recordingAction: RatingAction?
    @AppStorage(DKAppearance.storageKey) private var appearance = DKAppearance.dark.rawValue

    public init() { LanguageSection.rememberLaunchLanguage() }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("Allgemein", systemImage: "gearshape")
                }
            shortcutsTab
                .tabItem {
                    Label("Tastenkürzel & Bewertungen", systemImage: "keyboard")
                }
        }
        .frame(width: 560, height: 540)
        .onDisappear {
            recordingAction = nil
        }
    }

    private var generalTab: some View {
        Form {
            LanguageSection()
            Section {
                Picker("Erscheinungsbild", selection: $appearance) {
                    ForEach(DKAppearance.allCases) { a in
                        Text(a.title).tag(a.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
                Text("Fotos werden auf neutralem Grund am besten beurteilt – „Dunkel“ ist daher die Empfehlung.")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Text.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(18)
    }

    private static func presetTip(_ preset: ShortcutPreset) -> String {
        switch preset {
        case .numberLabels: Tip.Settings.presetNumbers
        case .letterLabels: Tip.Settings.presetLetters
        }
    }

    private var shortcutsTab: some View {
        let conflicts = settings.conflicts()

        return VStack(alignment: .leading, spacing: 12) {
            // Vorlagen & Auto-Advance
            HStack(spacing: 10) {
                Text("Vorlage:")
                    .font(DK.Font.meta.bold())
                ForEach(ShortcutPreset.allCases) { preset in
                    Button(preset.title) {
                        settings.apply(preset: preset)
                        settings.save()
                    }
                    .controlSize(.small)
                    .help(Self.presetTip(preset))
                }
                Spacer()
                Button("Zurücksetzen") {
                    settings = ShortcutSettings(preset: .numberLabels, autoAdvance: true)
                    settings.save()
                }
                .controlSize(.small)
                .help(Tip.Settings.reset)
            }

            Toggle("Nach Stern- oder Farbbewertung automatisch zum nächsten Bild springen", isOn: Binding(
                get: { settings.autoAdvance },
                set: {
                    settings.autoAdvance = $0
                    settings.save()
                }
            ))
            .font(DK.Font.meta)

            if !conflicts.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DK.Feedback.warning)
                    Text("Hinweis: Einige Tasten sind doppelt belegt. Bitte Konflikte auflösen.")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Feedback.warning)
                }
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Sterne
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sterne-Bewertung")
                            .font(DK.Font.micro.bold())
                            .foregroundStyle(DK.Text.secondary)
                        ForEach(RatingAction.starActions) { action in
                            shortcutRow(action: action, conflicts: conflicts)
                        }
                    }

                    Divider()

                    // Farbetiketten
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Farbetiketten (XMP)")
                            .font(DK.Font.micro.bold())
                            .foregroundStyle(DK.Text.secondary)
                        ForEach(RatingAction.colorActions) { action in
                            shortcutRow(action: action, conflicts: conflicts)
                        }
                    }

                    Divider()

                    // Vorauswahl-Projekte
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Vorauswahl-Projekt: Foto in Stufe verschieben")
                            .font(DK.Font.micro.bold())
                            .foregroundStyle(DK.Text.secondary)
                        ForEach(RatingAction.tierActions) { action in
                            shortcutRow(action: action, conflicts: conflicts)
                        }
                        Text("Wirkt in einer geöffneten Stufen-Sammlung (Must Have / Nice / Additional / Rest). Zusätzlich fest: ⌥↑ hochstufen, ⌥↓ abstufen, ⌘Z rückgängig.")
                            .font(DK.Font.micro)
                            .foregroundStyle(DK.Text.secondary)
                    }
                }
                .padding(.trailing, 8)
            }

            Text("Klicke auf ein Tastenfeld und drücke die gewünschte Taste. Mit Esc abbrechen, mit ⌫ Belegung löschen.")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
        }
        .padding(18)
    }

    private func shortcutRow(action: RatingAction, conflicts: [RatingShortcut: [RatingAction]]) -> some View {
        let sc = settings.shortcut(for: action)
        let isConflicting = sc.isAssigned && (conflicts[sc]?.count ?? 0) > 1
        let isRecording = recordingAction == action

        return HStack(spacing: 10) {
            actionBadge(action)
                .frame(width: 24, alignment: .center)

            Text(action.title)
                .font(DK.Font.meta)

            Spacer()

            if isConflicting {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Feedback.warning)
                    .help("Diese Taste ist mehrfach belegt")
            }

            ShortcutRecorderButton(
                shortcut: sc,
                isRecording: isRecording,
                onStartRecording: { recordingAction = action },
                onCapture: { captured in
                    settings.setShortcut(captured, for: action)
                    settings.save()
                    recordingAction = nil
                },
                onCancel: {
                    recordingAction = nil
                }
            )
            .frame(width: 110)

            if sc.isAssigned {
                Button {
                    settings.setShortcut(.unassigned, for: action)
                    settings.save()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                }
                .buttonStyle(.plain)
                .help("Belegung entfernen")
                .accessibilityLabel("Belegung entfernen")
            } else {
                Spacer().frame(width: 14)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func actionBadge(_ action: RatingAction) -> some View {
        switch action {
        case .labelRed:
            Circle().fill(DK.Label.red).frame(width: 12, height: 12)
        case .labelYellow:
            Circle().fill(DK.Label.yellow).frame(width: 12, height: 12)
        case .labelGreen:
            Circle().fill(DK.Label.green).frame(width: 12, height: 12)
        case .labelBlue:
            Circle().fill(DK.Label.blue).frame(width: 12, height: 12)
        case .labelPurple:
            Circle().fill(DK.Label.purple).frame(width: 12, height: 12)
        case .labelNone:
            Image(systemName: "circle.slash").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        case .reject:
            Image(systemName: "xmark.circle").font(DK.Font.micro).foregroundStyle(DK.Feedback.error)
        case .stars0:
            Image(systemName: "star.slash").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
        case .tierMustHave:
            Image(systemName: CurationTier.mustHave.symbol).font(DK.Font.micro).foregroundStyle(DK.Tier.color(.mustHave))
        case .tierNice:
            Image(systemName: CurationTier.nice.symbol).font(DK.Font.micro).foregroundStyle(DK.Tier.color(.nice))
        case .tierAdditional:
            Image(systemName: CurationTier.additional.symbol).font(DK.Font.micro).foregroundStyle(DK.Tier.color(.additional))
        case .tierRest:
            Image(systemName: CurationTier.rest.symbol).font(DK.Font.micro).foregroundStyle(DK.Tier.color(.rest))
        default:
            Image(systemName: "star.fill").font(DK.Font.micro).foregroundStyle(DK.Rating.starOnPanel)
        }
    }
}

/// Interaktiver Button, der im Aufnahme-Modus den nächsten Tastendruck erfasst.
private struct ShortcutRecorderButton: View {
    let shortcut: RatingShortcut
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onCapture: (RatingShortcut) -> Void
    let onCancel: () -> Void

    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopMonitor()
                onCancel()
            } else {
                onStartRecording()
            }
        } label: {
            Text(isRecording ? L("Taste drücken …") : shortcut.displayString)
                .font(DK.Font.meta.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: DK.Radius.control)
                        .fill(isRecording ? DK.State.dropTarget : DK.Surface.sunken)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DK.Radius.control)
                        .stroke(isRecording ? DK.State.accent : DK.Line.strong, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(Tip.Settings.recorder)
        .onChange(of: isRecording) { _, nowRecording in
            if nowRecording {
                startMonitor()
            } else {
                stopMonitor()
            }
        }
        .onDisappear {
            stopMonitor()
        }
    }

    private func startMonitor() {
        stopMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc bricht ab
            if event.keyCode == 53 {
                stopMonitor()
                onCancel()
                return nil
            }
            // Backspace / Delete löscht die Belegung
            if event.keyCode == 51 || event.keyCode == 117 {
                stopMonitor()
                onCapture(.unassigned)
                return nil
            }
            let rawChars = event.charactersIgnoringModifiers ?? event.characters ?? ""
            guard let ch = rawChars.first else { return nil }
            let mods = event.modifierFlags.intersection([.shift, .option, .control, .command])
            let keyStr = String(ch).lowercased()
            // Bei Symbolen wie "*" oder "+" die tatsächliche gedrückte Taste bevorzugen
            let actualChar = (event.characters?.first).map { String($0) } ?? keyStr
            // Mit ⌥ entstehen Sonderzeichen (⌥1 → „¡“): dann die Grundtaste speichern, damit „⌥1“ angezeigt wird.
            let baseIsAlnum = keyStr.allSatisfy { $0.isLetter || $0.isNumber }
            let useActual = !(mods.contains(.option) && baseIsAlnum)
                && !actualChar.isEmpty && !actualChar.allSatisfy { $0.isLetter || $0.isNumber }
            let finalKey = useActual ? actualChar.lowercased() : keyStr
            let captured = RatingShortcut(
                key: finalKey,
                shift: !useActual && mods.contains(.shift),
                option: mods.contains(.option),
                control: mods.contains(.control),
                command: mods.contains(.command)
            )
            stopMonitor()
            onCapture(captured)
            return nil
        }
    }

    private func stopMonitor() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}
