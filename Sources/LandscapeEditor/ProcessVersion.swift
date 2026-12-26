import Foundation
import LandscapeCore

// Rechenart der Entwicklung (`DevelopSettings.process`): Alte Varianten rechnen weiter wie bisher. Umgestellt wird nur
// auf Wunsch; keine Vorgabe, Zwischenablage oder Automatik schaltet eine Variante unbemerkt um.

extension DevelopSettings {
    /// Dieselben Reglerwerte? Die Rechenart zählt nicht: Eine alte Variante gilt dadurch nicht als bearbeitet.
    public func sameValues(as other: DevelopSettings) -> Bool {
        var o = other
        o.process = process
        return self == o
    }

    /// Diese Einstellungen durch eine Vorgabe ersetzt; die Rechenart bleibt. Weißabgleich und Rauschen gehören zur
    /// Aufnahme, nicht zur Vorgabe – außer die Vorgabe setzt etwas davon ausdrücklich (Milchstraße: nur die Tönung).
    public func applying(preset: DevelopSettings) -> DevelopSettings {
        var n = preset
        if preset.temperature == nil {
            n.temperature = temperature
            if preset.tint == nil { n.tint = tint }
        }
        n.noiseReduction = noiseReduction
        n.process = process
        return n
    }
}

extension Project {
    /// Rechenart, mit der die Schnellbearbeitung diese vorhandene Variante schreibt: Eine alte bleibt alt, wenn sie
    /// eigene Ebenen hat (sie sähen sonst anders aus). Ebenen der Automatik (Himmel, Tier) zählen nicht.
    public var quickEditProcess: Int? {
        guard usesOlderProcess else { return DevelopSettings.currentProcess }
        let all = allAdjustments
        var automatic = Set<UUID>()
        for a in all where a.name == AutoDevelopEngine.skyLayerName || a.name == AutoDevelopEngine.wildlifeLayerName {
            automatic.insert(a.id)
            automatic.formUnion(all.descendants(of: a.id))
        }
        return all.allSatisfy { automatic.contains($0.id) } ? DevelopSettings.currentProcess : develop.process
    }
}

extension Document {
    /// Stellt die offene Variante auf die aktuelle Rechenart um (ein Schritt zum Rückgängigmachen).
    public func convertToCurrentProcess() {
        guard project?.usesOlderProcess == true else { return }
        checkpoint()
        project?.develop.process = DevelopSettings.currentProcess
    }
}
