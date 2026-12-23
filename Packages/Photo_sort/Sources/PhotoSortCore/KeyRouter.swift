import Foundation

/// Modifikatortasten, unabhängig von SwiftUI/AppKit.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let shift = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
}

/// Zustand, in dem ein Tastendruck ankommt.
public struct KeyContext: Equatable, Sendable {
    public var workspace: KeyWorkspace
    public var view: KeyView
    public var isTextFieldFocused: Bool
    /// Aktive Quelle ist eine Fotobuch-/Vorauswahl-Sammlung (Stufen-Aktionen).
    public var isPhotobookCollection: Bool
    /// Aktive Quelle ist eine (virtuelle) Sammlung (⌫ entfernt nur den Verweis).
    public var isCollection: Bool

    public init(
        workspace: KeyWorkspace = .sichten,
        view: KeyView = .raster,
        isTextFieldFocused: Bool = false,
        isPhotobookCollection: Bool = false,
        isCollection: Bool = false
    ) {
        self.workspace = workspace
        self.view = view
        self.isTextFieldFocused = isTextFieldFocused
        self.isPhotobookCollection = isPhotobookCollection
        self.isCollection = isCollection
    }
}

/// Zentraler, reiner Dispatcher für alle Tastendrücke (Spez. Kap. 2.2 Regel 4).
public struct KeyRouter: Sendable {
    public var settings: ShortcutSettings

    public init(settings: ShortcutSettings) {
        self.settings = settings
    }

    /// - Parameters:
    ///   - key: Zeichen des Tastendrucks (`press.characters`) oder Sondertaste als `KeyToken` ("left", "space", …).
    ///   - baseCharacters: Grundzeichen ohne Modifikatoren (`charactersIgnoringModifiers`); nötig mit ⌥
    ///     (⌥1 liefert „¡“). Leer lassen, wenn nicht relevant.
    /// - Returns: Auszuführende Aktion oder `nil` (Taste nicht behandelt).
    public func route(
        key: String,
        baseCharacters: String = "",
        modifiers: KeyModifiers,
        context: KeyContext
    ) -> ShortcutAction? {
        var candidates = [KeyToken.normalize(key)]
        if !baseCharacters.isEmpty {
            let base = KeyToken.normalize(baseCharacters)
            if !candidates.contains(base) { candidates.append(base) }
        }
        // ⌘= entspricht ⌘+ (gleiche Taste ohne ⇧).
        if modifiers.contains(.command), candidates.contains("=") { candidates.append("+") }

        for candidate in candidates {
            if let action = match(candidate, modifiers, context) { return action }
        }
        // Lupe: ↑/↓ blättern wie ←/→.
        if context.view == .lupe, modifiers.isEmpty, !context.isTextFieldFocused {
            if candidates.contains(KeyToken.up) { return .previousPhoto }
            if candidates.contains(KeyToken.down) { return .nextPhoto }
        }
        return nil
    }

    private func match(_ key: String, _ m: KeyModifiers, _ context: KeyContext) -> ShortcutAction? {
        for action in ShortcutAction.allCases where action.scope.applies(to: context) {
            if settings.shortcut(for: action).matches(
                characters: key,
                shift: m.contains(.shift),
                option: m.contains(.option),
                control: m.contains(.control),
                command: m.contains(.command)
            ) { return action }
        }
        return nil
    }
}
