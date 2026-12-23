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
        let k: KeyEquivalent = key == KeyShortcut.up ? .upArrow : key == KeyShortcut.down ? .downArrow : KeyEquivalent(Character(key))
        return KeyboardShortcut(k, modifiers: m)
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
}

extension CommandID {
    /// Befehle zu einem Tastendruck im Bild (ohne ⌘: die gehören der Menüleiste).
    static func matching(_ e: NSEvent) -> [CommandID] {
        let mods = KeyShortcut.Modifiers(e.modifierFlags.intersection([.command, .shift, .option, .control]))
        // ⇧ gehört bei Zeichen wie „]“ zur Taste selbst.
        return matching(e.charactersIgnoringModifiers ?? "", typed: e.characters ?? "", mods.subtracting(.shift))
    }
}

/// Menüeintrag mit Titel, Kürzel und „möglich?“ aus dem Katalog.
struct CommandMenuItem: View {
    let command: CommandID
    let app: AppModel?

    init(_ command: CommandID, _ app: AppModel?) { self.command = command; self.app = app }

    var body: some View {
        let b = Button(app?.title(command) ?? command.title) { app?.perform(command) }
            .disabled(!(app?.canPerform(command) ?? false))
        if let k = command.shortcut, k.modifiers.contains(.command) { b.keyboardShortcut(k.swiftUI) } else { b }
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
