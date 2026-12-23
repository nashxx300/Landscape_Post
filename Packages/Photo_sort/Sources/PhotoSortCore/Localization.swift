import Foundation

/// Übersetzt einen Text der Oberfläche. Deutsch steht im Code und ist zugleich der Schlüssel, die Übersetzungen liegen in
/// `Localization/<Sprache>.lproj/Localizable.strings`. Direkt in SwiftUI-Elementen (`Text("…")`, `Button("…")`) ist `L` nicht nötig.
///
/// Zahlen erscheinen wie im Code, also ohne Tausenderpunkt: Sonst würde aus „Kalender 2027“ ein „Kalender 2.027“.
/// Für gruppierte Zahlen `n.formatted()` einsetzen.
///
/// Nie für Werte verwenden, die gespeichert oder verglichen werden (Etiketten in XMP, Ordnernamen, Platzhalter).
public func L(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: .main, locale: Locale(identifier: "en_US_POSIX"))
}

public enum AppLanguage {
    /// Sprache der Oberfläche für ausgeschriebene Wochentage, Monate und Aufzählungen.
    public static var locale: Locale {
        Locale(identifier: isEnglish ? "en" : "de_DE")
    }

    public static var isEnglish: Bool { hasEnglish && Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true }
    /// Ohne Übersetzungen im Bundle (Tests) gilt Deutsch.
    private static let hasEnglish = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil
}

extension String {
    /// Zahl mit Punkt aus `String(format:)` in der Schreibweise der Oberfläche: deutsch mit Komma.
    public var localDecimal: String { AppLanguage.isEnglish ? self : replacingOccurrences(of: ".", with: ",") }
}

/// Sprachwahl in den Einstellungen. Nutzt denselben Eintrag wie „Sprache & Region ▸ Apps“ in den Systemeinstellungen,
/// beide Stellen zeigen also immer dasselbe. macOS liest ihn nur beim Start der App.
public enum LanguageChoice: String, CaseIterable, Identifiable, Sendable {
    case system, de, en

    public var id: String { rawValue }
    private static let key = "AppleLanguages"

    /// Die Sprachen heißen in jeder Oberfläche gleich, damit man auch aus der falschen zurückfindet.
    public var title: String {
        switch self {
        case .system: L("Wie der Mac")
        case .de: "Deutsch"
        case .en: "English"
        }
    }

    /// Liest nur die Einstellung der App selbst: `UserDefaults.array` lieferte sonst die Sprachen des Mac.
    public static func stored(domain: String? = Bundle.main.bundleIdentifier) -> LanguageChoice {
        guard let domain, let first = (UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String])?.first else { return .system }
        return first.hasPrefix("de") ? .de : .en
    }

    public func store(in defaults: UserDefaults = .standard) {
        if self == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set([rawValue], forKey: Self.key) }
    }
}
