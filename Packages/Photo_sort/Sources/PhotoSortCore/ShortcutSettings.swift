import Foundation

/// Konfigurierbares Tastenkürzel für eine Bewertungs- oder Farbetikett-Aktion.
public struct RatingShortcut: Codable, Equatable, Hashable, Sendable {
    /// Einzelnes Zeichen (kleingeschrieben, z. B. "1", "6", "x", "l", "-", "+") oder leer = nicht belegt.
    public var key: String
    public var shift: Bool
    public var option: Bool
    public var control: Bool
    public var command: Bool

    public init(
        key: String,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false,
        command: Bool = false
    ) {
        self.key = KeyToken.normalize(key)
        self.shift = shift
        self.option = option
        self.control = control
        self.command = command
    }

    public static let unassigned = RatingShortcut(key: "")

    public var isAssigned: Bool { !key.isEmpty }

    /// Lesbare Darstellung z. B. „6“, „X“, „⇧0“, „⌥R“.
    public var displayString: String {
        guard isAssigned else { return "–" }
        var prefix = ""
        if control { prefix += "⌃" }
        if option { prefix += "⌥" }
        if shift { prefix += "⇧" }
        if command { prefix += "⌘" }
        return prefix + KeyToken.display(key)
    }

    public func matches(
        characters: String,
        shift: Bool,
        option: Bool,
        control: Bool,
        command: Bool
    ) -> Bool {
        guard isAssigned else { return false }
        let lower = KeyToken.normalize(characters)
        guard lower == key else { return false }
        // Bei Sonderzeichen wie "*" oder "+" kann Shift auf deutschen Tastaturen Teil des Zeichens sein.
        let isSymbolKey = !key.allSatisfy { $0.isLetter || $0.isNumber }
        let shiftMatches = isSymbolKey ? (self.shift ? shift : true) : (self.shift == shift)
        return shiftMatches && self.option == option && self.control == control && self.command == command
    }
}

/// Vordefinierte Tastaturbelegungen.
public enum ShortcutPreset: String, CaseIterable, Identifiable, Sendable {
    case numberLabels
    case letterLabels

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .numberLabels: L("Zifferntasten")
        case .letterLabels: L("Buchstaben")
        }
    }

    public var bindings: [ShortcutAction: RatingShortcut] {
        var result = baseBindings
        result.merge(ShortcutAction.defaultTierBindings) { base, _ in base }
        result.merge(ShortcutAction.defaultCommonBindings) { base, _ in base }
        result[.toggleTargetCollection] = targetCollectionShortcut
        return result
    }

    /// Zielsammlung: `B`; im Buchstaben-Preset ist `b` = Etikett Blau, daher `⇧B` (Befund B5).
    public var targetCollectionShortcut: RatingShortcut {
        switch self {
        case .numberLabels: RatingShortcut(key: "b")
        case .letterLabels: RatingShortcut(key: "b", shift: true)
        }
    }

    private var baseBindings: [ShortcutAction: RatingShortcut] {
        switch self {
        case .numberLabels:
            return [
                .stars0: RatingShortcut(key: "0"),
                .stars1: RatingShortcut(key: "1"),
                .stars2: RatingShortcut(key: "2"),
                .stars3: RatingShortcut(key: "3"),
                .stars4: RatingShortcut(key: "4"),
                .stars5: RatingShortcut(key: "5"),
                .reject: RatingShortcut(key: "x"),
                .labelRed: RatingShortcut(key: "6"),
                .labelYellow: RatingShortcut(key: "7"),
                .labelGreen: RatingShortcut(key: "8"),
                .labelBlue: RatingShortcut(key: "9"),
                .labelPurple: RatingShortcut(key: "l"),
                .labelNone: RatingShortcut(key: "0", shift: true),
            ]
        case .letterLabels:
            return [
                .stars0: RatingShortcut(key: "0"),
                .stars1: RatingShortcut(key: "1"),
                .stars2: RatingShortcut(key: "2"),
                .stars3: RatingShortcut(key: "3"),
                .stars4: RatingShortcut(key: "4"),
                .stars5: RatingShortcut(key: "5"),
                .reject: RatingShortcut(key: "x"),
                .labelRed: RatingShortcut(key: "-"),
                .labelYellow: RatingShortcut(key: "*"),
                .labelGreen: RatingShortcut(key: "+"),
                .labelBlue: RatingShortcut(key: "b"),
                .labelPurple: RatingShortcut(key: "p"),
                .labelNone: RatingShortcut(key: "0", shift: true),
            ]
        }
    }
}

/// Mehrfach belegtes Kürzel mit überlappendem Geltungsbereich.
public struct ShortcutConflict: Equatable, Sendable {
    public let shortcut: RatingShortcut
    public let actions: [ShortcutAction]
}

/// Persistente Benutzereinstellungen für Sterne- und Farbetikett-Tastenkürzel.
public struct ShortcutSettings: Codable, Equatable, Sendable {
    private static let defaultsKey = "PhotoSort.ShortcutSettings.v1"

    public var bindings: [String: RatingShortcut]
    public var autoAdvance: Bool

    public init(preset: ShortcutPreset = .numberLabels, autoAdvance: Bool = true) {
        self.bindings = Dictionary(uniqueKeysWithValues: preset.bindings.map { ($0.key.rawValue, $0.value) })
        self.autoAdvance = autoAdvance
    }

    public func shortcut(for action: RatingAction) -> RatingShortcut {
        bindings[action.rawValue] ?? .unassigned
    }

    public mutating func setShortcut(_ shortcut: RatingShortcut, for action: RatingAction) {
        bindings[action.rawValue] = shortcut
    }

    public mutating func apply(preset: ShortcutPreset) {
        bindings = Dictionary(uniqueKeysWithValues: preset.bindings.map { ($0.key.rawValue, $0.value) })
    }

    /// Vermutetes Preset anhand der Etikett-Belegung (`b` = Blau → Buchstaben), für Migrationen.
    public var inferredPreset: ShortcutPreset {
        let blue = shortcut(for: .labelBlue)
        return blue.key == "b" && !blue.shift && !blue.command && !blue.option && !blue.control
            ? .letterLabels : .numberLabels
    }

    /// Ergänzt neu hinzugekommene Aktionen in älteren gespeicherten Einstellungen mit dem Standardkürzel
    /// des vermuteten Presets. Ist das Kürzel schon von einer Aktion mit überlappendem Geltungsbereich belegt,
    /// bleibt die neue Aktion unbelegt. Vorhandene Einstellungen (auch Konflikte) werden nie überschrieben.
    public mutating func addMissingDefaults() {
        let defaults = inferredPreset.bindings
        for action in ShortcutAction.allCases where bindings[action.rawValue] == nil {
            guard let sc = defaults[action] else { continue }
            let taken = ShortcutAction.allCases.contains { other in
                other != action
                    && bindings[other.rawValue] == sc
                    && other.scope.overlaps(action.scope)
            }
            bindings[action.rawValue] = taken ? .unassigned : sc
        }
    }

    /// Findet die erste passende Aktion für einen Tastendruck.
    public func action(
        for characters: String,
        shift: Bool,
        option: Bool,
        control: Bool,
        command: Bool
    ) -> RatingAction? {
        for action in RatingAction.allCases {
            if shortcut(for: action).matches(
                characters: characters,
                shift: shift,
                option: option,
                control: control,
                command: command
            ) {
                return action
            }
        }
        return nil
    }

    /// Liefert alle doppelt belegten Tastenkürzel (nur bei überlappendem Geltungsbereich).
    public func conflicts() -> [RatingShortcut: [ShortcutAction]] {
        var result: [RatingShortcut: [ShortcutAction]] = [:]
        for c in conflictList() { result[c.shortcut] = c.actions }
        return result
    }

    /// Konfliktliste in stabiler Reihenfolge (nach `ShortcutAction.allCases`).
    public func conflictList() -> [ShortcutConflict] {
        var byShortcut: [RatingShortcut: [ShortcutAction]] = [:]
        var order: [RatingShortcut] = []
        for action in ShortcutAction.allCases {
            let sc = shortcut(for: action)
            guard sc.isAssigned else { continue }
            if byShortcut[sc] == nil { order.append(sc) }
            byShortcut[sc, default: []].append(action)
        }
        var out: [ShortcutConflict] = []
        for sc in order {
            let list = byShortcut[sc] ?? []
            let clashing = list.filter { a in list.contains { $0 != a && $0.scope.overlaps(a.scope) } }
            if clashing.count > 1 { out.append(ShortcutConflict(shortcut: sc, actions: clashing)) }
        }
        return out
    }

    /// Dekodiert gespeicherte Einstellungen (auch alte Stände) und ergänzt fehlende Aktionen.
    public static func migrated(from data: Data) -> ShortcutSettings? {
        guard var decoded = try? JSONDecoder().decode(ShortcutSettings.self, from: data) else { return nil }
        decoded.addMissingDefaults()
        return decoded
    }

    /// Lädt die Einstellungen samt Konfliktliste (z. B. für einen Hinweis beim Start).
    public static func loadReport() -> (settings: ShortcutSettings, conflicts: [ShortcutConflict]) {
        let s = load()
        return (s, s.conflictList())
    }

    public static func load() -> ShortcutSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = migrated(from: data) else {
            return ShortcutSettings()
        }
        return decoded
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        NotificationCenter.default.post(name: .photoSortShortcutsChanged, object: nil)
    }
}

public extension Notification.Name {
    static let photoSortShortcutsChanged = Notification.Name("photoSortShortcutsChanged")
}
