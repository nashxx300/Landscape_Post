import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Sprache der App. Gespeichert wie bei der Einstellung „Sprache & Region → Apps“ des Systems (AppleLanguages in den
/// Einstellungen der App); so sind auch die Systemmenüs und Dialoge übersetzt. Wirkt ab dem nächsten Start.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, de, en
    var id: String { rawValue }

    /// Sprachen stehen in ihrer eigenen Sprache da, damit man immer zurückfindet.
    var title: String {
        switch self {
        case .system: tr("Wie das System")
        case .de: "Deutsch"
        case .en: "English"
        }
    }

    private static let key = "AppleLanguages"

    /// Für die App gewählte Sprache (nicht die des Systems oder eines Startarguments).
    static var stored: AppLanguage {
        let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        guard let first = (own?[key] as? [String])?.first else { return .system }
        return allCases.first { $0 != .system && first.hasPrefix($0.rawValue) } ?? .system
    }

    static func store(_ l: AppLanguage) {
        if l == .system { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set([l.rawValue], forKey: key) }
    }

    /// Beim Start gewählte Einstellung – weicht `stored` davon ab, fehlt noch ein Neustart.
    static let atLaunch = stored

    /// Beendet die App wie ⌘Q (Varianten werden gesichert) und öffnet sie danach wieder.
    @MainActor static func relaunch() {
        relaunchRequested = true
        NSApp.terminate(nil)
        relaunchRequested = false // nur erreicht, wenn das Beenden abgebrochen wurde
    }

    @MainActor static var relaunchRequested = false

    /// Wartet auf das Ende dieses Programms und öffnet die App dann neu.
    static func openAfterExit() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh",
                       String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        do { try p.run() } catch { ErrorReporter.report(error, tr("Neustart")) }
    }
}

/// Einstellungen (⌘,).
struct SettingsView: View {
    @State private var language = AppLanguage.stored
    @AppStorage(OutsideImport.suppressKey) private var copiesSilently = false
    private var isApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    var body: some View {
        Form {
            Section {
                Picker("Sprache", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: language) { _, l in AppLanguage.store(l) }
                if language != AppLanguage.atLaunch {
                    HStack {
                        Text("Die neue Sprache gilt nach einem Neustart der App.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Jetzt neu starten") { AppLanguage.relaunch() }.disabled(!isApp)
                    }
                }
            } footer: {
                Text("Eigene Namen und Namen in vorhandenen Varianten bleiben, wie sie sind.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Vor dem Kopieren in die Session fragen",
                       isOn: Binding { !copiesSilently } set: { copiesSilently = !$0 })
            } footer: {
                Text("Gilt beim Öffnen einer Aufnahme von außerhalb der Session (Karte, anderer Ordner).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
