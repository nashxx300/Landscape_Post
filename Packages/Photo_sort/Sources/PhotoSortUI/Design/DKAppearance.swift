import PhotoSortCore
import SwiftUI

/// Erscheinungsbild-Einstellung der App („Dunkel (empfohlen)“, „System“, „Hell“).
public enum DKAppearance: String, CaseIterable, Identifiable, Sendable {
    case dark, system, light

    public static let storageKey = "PhotoSort.appearance"
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dark: L("Dunkel (empfohlen)")
        case .system: L("System")
        case .light: L("Hell")
        }
    }

    /// `nil` = dem System folgen.
    public var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .system: nil
        case .light: .light
        }
    }
}

private struct DKAppearanceModifier: ViewModifier {
    @AppStorage(DKAppearance.storageKey) private var raw = DKAppearance.dark.rawValue
    func body(content: Content) -> some View {
        content.preferredColorScheme((DKAppearance(rawValue: raw) ?? .dark).colorScheme)
    }
}

public extension View {
    /// Wendet die Einstellung `PhotoSort.appearance` an. Am Fenster-Inhalt (WindowGroup) und an der Einstellungsszene anhängen.
    func dkAppearance() -> some View { modifier(DKAppearanceModifier()) }
}
