import AppKit
import PhotoSortCore
import SwiftUI

/// Sprachwahl in den Einstellungen; gilt ab dem nächsten Start.
struct LanguageSection: View {
    /// Womit die laufende App gestartet ist.
    private static let atLaunch = LanguageChoice.stored()

    @State private var choice = LanguageChoice.stored()
    @State private var busy = false

    /// Schon beim Start der App aufrufen, sonst gälte eine frühere Änderung als Startwert.
    static func rememberLaunchLanguage() { _ = atLaunch }

    var body: some View {
        Section {
            Picker("Sprache", selection: $choice) {
                ForEach(LanguageChoice.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .help(Tip.Settings.language)
            .onChange(of: choice) { _, new in
                new.store()
                busy = false
            }
            if choice != Self.atLaunch {
                HStack {
                    Text("Die neue Sprache gilt nach einem Neustart von Photo_sort.")
                        .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    Spacer()
                    Button("Jetzt neu starten") {
                        busy = ActivityCenter.anyRunning
                        if !busy { AppRestart.run() }
                    }
                    .help(Tip.Settings.restart)
                }
                if busy {
                    Text("Es läuft noch eine Aufgabe, z. B. ein Import. Bitte warten, bis sie fertig ist.")
                        .font(DK.Font.micro).foregroundStyle(DK.Feedback.warning)
                }
            }
        }
    }
}

@MainActor
enum AppRestart {
    /// Startet die App erst wieder, wenn sie ganz beendet ist: Zwei gleichzeitig könnten sich die Speicherdateien überschreiben.
    static func run() {
        let helper = Process()
        helper.executableURL = URL(filePath: "/bin/sh")
        // Höchstens 20 s warten. Wird das Beenden abgebrochen, startet später nichts unerwartet.
        helper.arguments = ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null; do i=$((i+1)); [ $i -gt 100 ] && exit; sleep 0.2; done; exec /usr/bin/open \"$2\"",
                            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? helper.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
