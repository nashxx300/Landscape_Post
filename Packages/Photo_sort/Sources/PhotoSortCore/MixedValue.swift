import Foundation

/// Gemeinsamer Wert einer Mehrfachauswahl: leer, einheitlich oder „gemischt“.
/// Grundlage für die „gemischt“-Anzeige in Bewertung, Etikett und Stufe im Inspektor.
public enum MixedValue<Value: Equatable>: Equatable {
    /// Keine Auswahl.
    case none
    /// Alle Elemente haben denselben Wert.
    case uniform(Value)
    /// Mindestens zwei verschiedene Werte.
    case mixed

    public init<S: Sequence>(_ values: S) where S.Element == Value {
        var first: Value?
        for v in values {
            if let f = first {
                if f != v { self = .mixed; return }
            } else {
                first = v
            }
        }
        self = first.map { .uniform($0) } ?? .none
    }

    public var isMixed: Bool { if case .mixed = self { return true }; return false }

    /// Der einheitliche Wert, sonst `nil` (leer oder gemischt).
    public var uniformValue: Value? { if case .uniform(let v) = self { return v }; return nil }
}

/// Füllstand einer Stufe gegenüber ihrem Ziel (Fotobuch-Seitenleiste).
public enum TierFillState: Equatable, Sendable {
    case under, met, over

    public static func state(count: Int, target: Int?) -> TierFillState {
        guard let target, target > 0 else { return .under }
        if count > target { return .over }
        return count == target ? .met : .under
    }

    /// Füllgrad 0…1 (bei „über Ziel“ voll).
    public static func fraction(count: Int, target: Int?) -> Double {
        guard let target, target > 0 else { return 0 }
        return min(1, max(0, Double(count) / Double(target)))
    }
}
