import LandscapeEditor
import SwiftUI

// Befehlskatalog (LandscapeEditor) → SwiftUI: Menüeinträge, Knöpfe und Tastenkürzel aus einer Quelle.

extension KeyShortcut {
    var swiftUI: KeyboardShortcut {
        var m: EventModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.control) { m.insert(.control) }
        let k: KeyEquivalent = switch key {
        case KeyShortcut.up: .upArrow
        case KeyShortcut.down: .downArrow
        case KeyShortcut.left: .leftArrow
        case KeyShortcut.right: .rightArrow
        case KeyShortcut.delete: .delete
        default: KeyEquivalent(Character(key))
        }
        // `.custom`: Die Taste gilt, wie sie angezeigt wird. Sonst macht macOS auf deutschen Tastaturen aus ⌘/ ein ⌘ß.
        return KeyboardShortcut(k, modifiers: m, localization: .custom)
    }
}

extension KeyShortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
    }

    var flags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if contains(.command) { f.insert(.command) }
        if contains(.shift) { f.insert(.shift) }
        if contains(.option) { f.insert(.option) }
        if contains(.control) { f.insert(.control) }
        return f
    }
}

extension KeyShortcut {
    /// Alle Schreibweisen eines Tastendrucks, die genaueste zuerst.
    static func candidates(_ e: NSEvent) -> [KeyShortcut] {
        let p = parts(e)
        return candidates(key: p.key, base: p.base, typed: p.typed, p.mods)
    }

    /// Kürzel, das beim Festlegen gemeint ist; nil bei Tasten, die sich nicht belegen lassen.
    static func recorded(_ e: NSEvent) -> KeyShortcut? {
        let p = parts(e)
        return recorded(key: p.key, base: p.base, typed: p.typed, p.mods)
    }

    private static func parts(_ e: NSEvent) -> (key: String, base: String?, typed: String, mods: Modifiers) {
        let mods = Modifiers(e.modifierFlags.intersection([.command, .shift, .option, .control]))
        let named: String? = switch e.keyCode {
        case 123: left
        case 124: right
        case 125: down
        case 126: up
        case 51: delete
        default: nil
        }
        if let named { return (named, named, named, mods) }
        let key = e.charactersIgnoringModifiers ?? ""
        return (key, mods.contains(.shift) ? e.characters(byApplyingModifiers: []) : key, e.characters ?? "", mods)
    }
}

extension CommandID {
    /// Befehle zu einem Tastendruck im Bild (ohne ⌘: die gehören der Menüleiste).
    static func matching(_ e: NSEvent, in station: StationID? = nil) -> [CommandID] {
        ShortcutStore.shared.matching(KeyShortcut.candidates(e), in: station)
    }

    /// Dasselbe für `onKeyPress`: SwiftUI nennt nur das getippte Zeichen, das Ereignis dahinter auch die Taste.
    static func matching(_ press: KeyPress, in station: StationID) -> [CommandID] {
        if let e = NSApp.currentEvent, e.type == .keyDown { return matching(e, in: station) }
        return matching(press.characters, typed: press.characters, [], in: station)
    }
}

extension View {
    /// Kürzel eines Menübefehls aus dem Katalog (eigene Belegung eingeschlossen).
    func shortcut(_ c: CommandID) -> some View {
        keyboardShortcut(c.shortcuts.first { $0.modifiers.contains(.command) }?.swiftUI)
    }
}

/// Menüeintrag mit Titel, Kürzel und „möglich?“ aus dem Katalog.
struct CommandMenuItem: View {
    let command: CommandID
    let app: AppModel?

    init(_ command: CommandID, _ app: AppModel?) { self.command = command; self.app = app }

    var body: some View {
        Button(app?.title(command) ?? command.title) { app?.perform(command) }
            .shortcut(command)
            .disabled(!(app?.canPerform(command) ?? false))
    }
}

/// Symbolknopf für einen Befehl (Tooltip: Name und Kürzel). `before` läuft vorher, z. B. um eine Ebene zu wählen.
struct CommandIconButton: View {
    let command: CommandID
    let app: AppModel
    var role: ButtonRole?

    init(_ command: CommandID, _ app: AppModel, role: ButtonRole? = nil) { self.command = command; self.app = app; self.role = role }

    var body: some View {
        IconButton(command.symbol, command.tooltip, role: role) { app.perform(command) }
            .disabled(!app.canPerform(command))
    }
}

/// Eintrag im Kontextmenü einer Ebene: wählt die Ebene und führt den Befehl aus.
struct LayerCommandItem: View {
    let command: CommandID
    let app: AppModel
    let layer: UUID
    /// Abweichender Name für diese Ebene (z. B. „Aus Gruppe nehmen“).
    var title: String?

    init(_ command: CommandID, _ app: AppModel, layer: UUID, title: String? = nil) {
        self.command = command; self.app = app; self.layer = layer; self.title = title
    }

    var body: some View {
        Button(title ?? command.title, role: command == .deleteLayer ? .destructive : nil) {
            app.lightUI.selected = layer
            app.perform(command)
        }
    }
}
