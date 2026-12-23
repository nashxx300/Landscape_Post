import Foundation
import PhotoSortCore

/// Reine Ableitungen für die Seitenleiste (ohne UI, testbar).
enum SidebarProjectLogic {
    /// Zielgröße einer Stufe aus den gespeicherten Assistenten-Einstellungen; „Rest“ hat kein Ziel.
    static func target(for tier: CurationTier, in settings: CurationGroupSettings?) -> Int? {
        guard let o = settings?.options else { return nil }
        switch tier {
        case .mustHave: return o.mustHaveCount
        case .nice: return o.niceCount
        case .additional: return o.additionalCount
        case .rest: return nil
        }
    }

    /// Stufen-Sammlungen eines Projekts in der Reihenfolge Must Have → Rest; Sammlungen ohne Stufe folgen danach.
    static func ordered(_ cols: [VirtualCollection]) -> [VirtualCollection] {
        let rank: (VirtualCollection) -> Int = { c in
            c.tier.flatMap { CurationTier.allCases.firstIndex(of: $0) } ?? CurationTier.allCases.count
        }
        return cols.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Gesamtzahl der Fotos eines Projekts (Summe der Stufen).
    static func total(_ cols: [VirtualCollection]) -> Int { cols.reduce(0) { $0 + $1.items.count } }
}
