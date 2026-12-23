import AppKit
import SwiftUI

/// Ersetzt das Standard-Hilfemenü. Einbinden in der App: `.commands { HelpCommands() }`.
public struct HelpCommands: Commands {
    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Photo_sort-Hilfe") { HelpCenter.open(.start) }
                .keyboardShortcut("?", modifiers: .command)
            Divider()
            Button("Erste Schritte") { HelpCenter.open(.kurzanleitung) }
            Button("Fotobuch-Assistent") { HelpCenter.open(.assistent) }
            Button("Jahreskalender") { HelpCenter.open(.jahreskalender) }
            Button("Tastenkürzel") { HelpCenter.open(.tastenkuerzel) }
            if let link = Support.link(in: .main) {
                Divider()
                Button("Kaffee spendieren …") { NSWorkspace.shared.open(link) }
            }
        }
    }
}

/// Freiwilliger „Kaffee“. Nur die veröffentlichte Fassung zeigt den Menüpunkt (`make-release.sh` setzt den Schlüssel).
enum Support {
    static let infoKey = "PhotoSortShowSupport"

    static func link(in bundle: Bundle) -> URL? { link(info: bundle.infoDictionary) }

    static func link(info: [String: Any]?) -> URL? {
        info?[infoKey] as? Bool == true ? URL(string: "https://ko-fi.com/nashxx300") : nil
    }
}
