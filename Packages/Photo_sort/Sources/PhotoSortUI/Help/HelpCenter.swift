import AppKit

/// Einziger Einstieg in die Hilfe (Menü „Hilfe“, ?-Knöpfe). Zeigt die Seiten im eigenen Fenster:
/// Der Hilfe-Betrachter von macOS („Tipps“) blieb mit unseren Seiten leer und kennt die in der App gewählte Sprache nicht.
@MainActor
public enum HelpCenter {
    public static func open(_ anchor: HelpAnchor) { HelpWindow.shared.show(anchor) }
}
