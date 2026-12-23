import Foundation

// Übersetzungen. Die Texte im Code sind deutsch und zugleich die Schlüssel; Übersetzungen stehen in
// Localization/<Sprache>.lproj/Localizable.strings und landen im App-Bündel. Fehlt eine, bleibt der deutsche Text.
//
// - SwiftUI-Texte aus Literalen (Text("…"), Button("…")) übersetzt SwiftUI selbst.
// - Alle anderen Texte: tr("… \(wert) …"). Eingesetzte Werte stehen im Schlüssel als %@, in Übersetzungen auch %1$@, %2$@.
// - Texte, die erst zur Laufzeit feststehen oder gespeichert werden (Namen, Rohwerte von Aufzählungen): loc(text) beim Anzeigen.
//
// (Nicht `L` – so heißt die entsprechende Funktion in Photo_sort, deren Schlüssel %lld verwenden.) Die Texte des Importfensters
// übersetzt Photo_sort; make-app.sh fügt dessen Tabelle hinzu (scripts/merge-localization.py).
//
// scripts/check-localization.py findet fehlende Übersetzungen.

/// Übersetzter Text; eingesetzte Werte werden als %@ zum Schlüssel.
public func tr(_ text: LocalizedText) -> String { text.resolved }

/// Übersetzung eines Textes, der als Wert vorliegt; unbekannte (z. B. eigene Namen) bleiben, wie sie sind.
public func loc(_ text: String) -> String { text.isEmpty ? text : Bundle.main.localizedString(forKey: text, value: text, table: nil) }

/// Wie `loc`, für Texte, die je nach Ort anders heißen („Basis“ der Regler: Basic, der Ebenen: Base). In der Tabelle: "Text##Ort".
public func loc(_ text: String, context: String) -> String {
    let key = text + "##" + context
    let t = loc(key)
    return t == key ? loc(text) : t
}

public struct LocalizedText: ExpressibleByStringInterpolation {
    let key: String
    let values: [String]

    public init(stringLiteral value: String) { key = value; values = [] }
    public init(stringInterpolation s: StringInterpolation) { key = s.key; values = s.values }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { key.reserveCapacity(literalCapacity + 2 * interpolationCount) }
        public mutating func appendLiteral(_ s: String) { key += s }
        public mutating func appendInterpolation<T>(_ v: T) { key += "%@"; values.append("\(v)") }
    }

    var resolved: String {
        let text = loc(key)
        return values.isEmpty ? text : Self.fill(text, values)
    }

    /// Setzt die Werte für %@ (der Reihe nach) bzw. %1$@ ein. Andere Prozentzeichen bleiben unberührt.
    static func fill(_ text: String, _ values: [String]) -> String {
        var out = "", next = 0, rest = Substring(text)
        while let p = rest.firstIndex(of: "%") {
            out += rest[..<p]
            let after = rest[rest.index(after: p)...]
            if after.first == "@" {
                if next < values.count { out += values[next] }
                next += 1
                rest = after.dropFirst()
            } else if let n = after.first?.wholeNumberValue, after.dropFirst().hasPrefix("$@") {
                if (1...values.count).contains(n) { out += values[n - 1] }
                rest = after.dropFirst(3)
            } else {
                out += "%"
                rest = after
            }
        }
        return out + rest
    }
}

public extension Adjustment {
    /// Name für die Anzeige: Die festen Namen der Automatik werden übersetzt, alle anderen bleiben, wie sie gespeichert sind.
    static func shownName(_ name: String) -> String {
        name == AutoDevelopEngine.skyLayerName || name == AutoDevelopEngine.wildlifeLayerName ? loc(name) : name
    }
}
