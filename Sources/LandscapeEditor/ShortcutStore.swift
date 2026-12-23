import Foundation
import LandscapeCore
import Observation

// Eigene Tastenbelegung: Der Befehlskatalog nennt die Vorgaben, hier steht, was der Benutzer daran geändert hat.
// Menü, Tooltips, Tasten im Bild und die Tastenübersicht fragen alle über `CommandID.shortcuts` hier nach.

extension KeyShortcut {
    /// Weitere Tasten ohne Zeichen.
    public static let left = "←", right = "→", delete = "⌫"
    private static let named: Set<String> = [up, down, left, right, delete]
    private static let marks: [(Character, Modifiers)] = [("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)]

    /// Schreibweise in den Einstellungen, z. B. „⇧⌘g“.
    public var stored: String { Self.marks.filter { modifiers.contains($0.1) }.map { String($0.0) }.joined() + key }

    /// Liest `stored`; nil bei allem, was keine Taste ist.
    public init?(stored: String) {
        var rest = Substring(stored), mods: Modifiers = []
        while let c = rest.first, let m = Self.marks.first(where: { $0.0 == c }) { mods.insert(m.1); rest.removeFirst() }
        guard let k = Self.usable(String(rest)) else { return nil }
        self.init(k, mods)
    }

    /// Ein einzelnes druckbares Zeichen (klein) oder eine benannte Taste, sonst nil.
    private static func usable(_ s: String) -> String? {
        let k = s.lowercased()
        guard k.count == 1, let c = k.first, !c.isWhitespace else { return nil }
        // Steuerzeichen und Funktionstasten (AppKit legt sie in den privaten Unicode-Bereich).
        guard c.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && !(0xE000...0xF8FF).contains($0.value) }) else { return nil }
        return k
    }

    /// Pfeil- oder Löschtaste: nur zusammen mit ⌘ frei belegbar.
    public var isNamedKey: Bool { Self.named.contains(key) }

    /// Kappen für die Anzeige, z. B. ["⇧", "⌘", "G"].
    public var caps: [String] { Self.marks.filter { modifiers.contains($0.1) }.map { String($0.0) } + [key.uppercased()] }

    /// Welche Kürzel ein Tastendruck meint, das genaueste zuerst.
    /// - key: Zeichen ohne ⌥ und ⌃ (mit ⇧, z. B. „?“), base: Zeichen ganz ohne Sondertasten, typed: das getippte Zeichen.
    public static func candidates(key: String, base: String?, typed: String, _ mods: Modifiers) -> [KeyShortcut] {
        var out: [KeyShortcut] = []
        // ⇧ zählt nur bei Buchstaben und Ziffern als Sondertaste; bei „?“ gehört es zum Zeichen.
        if mods.contains(.shift), let b = base.flatMap(usable), let c = b.first, c.isLetter || c.isNumber || named.contains(b) {
            out.append(KeyShortcut(b, mods))
        }
        if let k = usable(key) { out.append(KeyShortcut(k, mods.subtracting(.shift))) }
        // Auf deutschen Tastaturen entstehen „[“, „]“ und „\“ erst mit ⌥ (⌥5, ⌥6, ⇧⌥7).
        if mods.contains(.option), ["[", "]", "\\"].contains(typed) {
            out.append(KeyShortcut(typed, mods.subtracting([.option, .shift])))
        }
        return out
    }

    /// Das Kürzel, das beim Festlegen gemeint ist.
    public static func recorded(key: String, base: String?, typed: String, _ mods: Modifiers) -> KeyShortcut? {
        let all = candidates(key: key, base: base, typed: typed, mods)
        if mods.contains(.option), !mods.contains(.command), let bracket = all.last, ["[", "]", "\\"].contains(bracket.key) { return bracket }
        return all.first
    }
}

/// Warum eine Taste für einen Befehl nicht geht.
public enum ShortcutProblem: Hashable, Sendable {
    /// Menübefehl: Eine einzelne Taste würde beim Tippen in Textfeldern auslösen.
    case needsCommand
    /// Werkzeug im Bild: ⌘ gehört der Menüleiste.
    case noCommand
    /// Vom System oder für feste Bedienung vergeben.
    case reserved

    public var text: String {
        switch self {
        case .needsCommand: tr("Dieser Befehl steht im Menü und braucht die ⌘-Taste.")
        case .noCommand: tr("Diese Taste wirkt direkt im Bild: bitte ohne ⌘.")
        case .reserved: tr("Diese Taste ist fest vergeben.")
        }
    }
}

/// Eigene Tastenbelegung, gespeichert in den Einstellungen der App.
public final class ShortcutStore: Observable, @unchecked Sendable {
    public static let shared = ShortcutStore(defaults: .standard)
    static let key = "shortcuts"

    private let defaults: UserDefaults?
    private let registrar = ObservationRegistrar()
    private let lock = NSLock()
    /// Nur Abweichungen von der Vorgabe; leere Liste = bewusst ohne Taste.
    private var stored: [CommandID: [KeyShortcut]] = [:]

    /// Eigene Belegung (nur Abweichungen). Lesen wird beobachtet: Menü und Tooltips folgen sofort.
    public private(set) var custom: [CommandID: [KeyShortcut]] {
        get {
            registrar.access(self, keyPath: \.custom)
            return lock.withLock { stored }
        }
        set {
            registrar.withMutation(of: self, keyPath: \.custom) { lock.withLock { stored = newValue } }
            save(newValue)
        }
    }

    /// `defaults` nil: nichts lesen und nichts speichern (Tests).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        stored = Self.cleaned(defaults?.dictionary(forKey: Self.key) ?? [:])
    }

    private func save(_ c: [CommandID: [KeyShortcut]]) {
        guard let defaults else { return }
        if c.isEmpty { defaults.removeObject(forKey: Self.key) } else {
            defaults.set(Dictionary(uniqueKeysWithValues: c.map { ($0.key.rawValue, $0.value.map(\.stored)) }), forKey: Self.key)
        }
    }

    /// Gespeicherte Belegung prüfen: Unbekanntes, Unerlaubtes und Doppeltes fällt weg. Kommt mit einem Update eine neue
    /// Vorgabe dazu, die schon selbst vergeben ist, gilt die eigene.
    static func cleaned(_ raw: [String: Any]) -> [CommandID: [KeyShortcut]] {
        var out: [CommandID: [KeyShortcut]] = [:]
        for c in CommandID.allCases where !c.isFixed {
            guard let list = raw[c.rawValue] as? [String] else { continue }
            let keys = list.prefix(4).compactMap(KeyShortcut.init(stored:)).filter { s in
                problem(s, for: c) == nil && !out.contains { o, taken in taken.contains(s) && c.clashes(with: o, on: s) }
            }
            // War die Angabe unbrauchbar, bleibt die Vorgabe; eine leere Liste ist dagegen Absicht.
            if !keys.isEmpty || list.isEmpty { out[c] = keys }
        }
        let own = out
        for c in CommandID.allCases where own[c] == nil {
            let free = c.defaultShortcuts.filter { s in !own.contains { o, taken in taken.contains(s) && c.clashes(with: o, on: s) } }
            if free != c.defaultShortcuts { out[c] = free }
        }
        return out.filter { $0.value != $0.key.defaultShortcuts }
    }

    // MARK: Lesen

    public func shortcuts(_ c: CommandID) -> [KeyShortcut] { custom[c] ?? c.defaultShortcuts }
    public func isCustom(_ c: CommandID) -> Bool { custom[c] != nil }

    /// Befehle zu einem Tastendruck; `station` nil = in allen Stationen.
    public func matching(_ candidates: [KeyShortcut], in station: StationID? = nil) -> [CommandID] {
        let own = custom
        let list = CommandID.allCases.filter { c in station.map { c.stations.contains($0) } ?? true }
        for s in candidates {
            let hit = list.filter { (own[$0] ?? $0.defaultShortcuts).contains(s) }
            if !hit.isEmpty { return hit }
        }
        return []
    }

    /// Andere Befehle, die diese Taste an derselben Stelle schon haben.
    /// `pressed`: alle Schreibweisen desselben Tastendrucks (⇧⌘7 ist auf deutschen Tastaturen auch „⌘/“).
    public func conflicts(_ s: KeyShortcut, pressed: [KeyShortcut] = [], for c: CommandID) -> [CommandID] {
        let same = Self.same(s, pressed)
        return CommandID.allCases.filter { o in shortcuts(o).contains { same.contains($0) && c.clashes(with: o, on: $0) } }
    }

    /// Schreibweisen, die wirklich dieselbe Taste meinen. ⇧⌘N und ⌘N sind zwei: Dort ist nur das ⇧ weggelassen.
    private static func same(_ s: KeyShortcut, _ pressed: [KeyShortcut]) -> Set<KeyShortcut> {
        Set(pressed.filter { $0.key != s.key } + [s])
    }

    /// Geht die Taste für diesen Befehl grundsätzlich? nil = ja.
    public static func problem(_ s: KeyShortcut, for c: CommandID) -> ShortcutProblem? {
        let cmd = s.modifiers.contains(.command)
        if c.isFixed || KeyShortcut.system.contains(s) { return .reserved }
        if CommandID.allCases.contains(where: { $0.isFixed && $0.defaultShortcuts.contains(s) }) { return .reserved }
        if !cmd, s.isNamedKey { return .reserved }
        if c.needsCommandKey, !cmd { return .needsCommand }
        if !c.allowsCommandKey, cmd { return .noCommand }
        return nil
    }

    // MARK: Ändern

    /// Legt die Taste fest und nimmt sie den Befehlen weg, die sie an derselben Stelle hatten. Liefert false, wenn sie nicht geht.
    @discardableResult
    public func assign(_ s: KeyShortcut, pressed: [KeyShortcut] = [], to c: CommandID) -> Bool {
        guard Self.problem(s, for: c) == nil else { return false }
        var next = custom
        let same = Self.same(s, pressed)
        for o in conflicts(s, pressed: pressed, for: c) { next[o] = shortcuts(o).filter { !same.contains($0) } }
        next[c] = [s]
        custom = next.filter { $0.value != $0.key.defaultShortcuts }
        return true
    }

    /// Befehl ohne Taste.
    public func clear(_ c: CommandID) {
        guard !c.isFixed else { return }
        custom = custom.merging([c: []]) { $1 }.filter { $0.value != $0.key.defaultShortcuts }
    }

    /// Vorgabe eines Befehls. Hat ein anderer Befehl diese Taste inzwischen, bekommt auch er seine Vorgabe zurück.
    public func reset(_ c: CommandID) {
        var next = custom, open = [c]
        while let k = open.popLast() {
            guard next.removeValue(forKey: k) != nil else { continue }
            for s in k.defaultShortcuts {
                open += next.filter { $0.value.contains(s) && $0.key.clashes(with: k, on: s) }.map(\.key)
            }
        }
        custom = next
    }

    public func resetAll() { custom = [:] }
}

extension KeyShortcut {
    /// Kürzel, die macOS oder jedes Programm gleich verwendet.
    static let system: Set<KeyShortcut> = [
        KeyShortcut("q", .command), KeyShortcut("h", .command), KeyShortcut("h", [.command, .option]), KeyShortcut("m", .command),
        KeyShortcut("w", .command), KeyShortcut(",", .command), KeyShortcut("x", .command), KeyShortcut("c", .command),
        KeyShortcut("v", .command), KeyShortcut("a", .command), KeyShortcut("f", [.command, .control]),
        KeyShortcut("f", .command), KeyShortcut("`", .command), KeyShortcut("<", .command), KeyShortcut("3", [.command, .shift]),
        KeyShortcut("4", [.command, .shift]), KeyShortcut("5", [.command, .shift]),
    ]
}
