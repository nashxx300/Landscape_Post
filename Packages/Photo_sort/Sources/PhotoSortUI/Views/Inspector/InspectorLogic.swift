import Foundation
import PhotoSortCore

/// Gemeinsame Werte der ausgewählten Fotos (Sterne, Etikett, Stufe): einheitlich oder „gemischt“.
struct InspectorSummary: Equatable {
    var count: Int
    var stars: MixedValue<Int>
    var label: MixedValue<String?>
    var tier: MixedValue<CurationTier?>
}

/// Reine Ableitungen für den Inspektor (ohne UI und Modelle, testbar).
enum InspectorLogic {

    static func summary(ratings: [Rating], tiers: [CurationTier?]) -> InspectorSummary {
        InspectorSummary(count: ratings.count,
                         stars: MixedValue(ratings.map(\.stars)),
                         label: MixedValue(ratings.map(\.label)),
                         tier: MixedValue(tiers))
    }

    /// Projekt, dessen Stufe angezeigt und geändert wird: das aktive Projekt, sonst das einzige Projekt,
    /// in dem alle Fotos liegen. `nil` = Foto gehört zu keinem Fotobuch-Projekt.
    static func projectGroup(for urls: [URL], active: String?, store: VirtualCollectionStore) -> String? {
        if let active { return active }
        guard !urls.isEmpty else { return nil }
        let paths = urls.map { $0.standardizedFileURL.path }
        let candidates = store.groupNames.filter { group in
            let members = Set(store.collections(inGroup: group).filter { $0.tier != nil }.flatMap(\.items))
            return paths.allSatisfy(members.contains)
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Stufe je Foto (Pfad → Stufe) in einem Durchlauf über die Stufen-Sammlungen des Projekts.
    static func tierIndex(group: String, store: VirtualCollectionStore) -> [String: CurationTier] {
        var out: [String: CurationTier] = [:]
        for c in store.collections(inGroup: group) {
            guard let t = c.tier else { continue }
            for p in c.items { out[p] = t }
        }
        return out
    }

    // MARK: Info-Zeilen

    struct InfoRow: Equatable, Identifiable {
        var label: String
        var value: String
        var id: String { label }
    }

    /// Zeilen des Info-Abschnitts; leere Werte entfallen. `fileSize` kommt asynchron (Dateisystem).
    static func infoRows(for p: PhotoInfo, fileSize: Int64?) -> [InfoRow] {
        var rows: [InfoRow] = []
        func add(_ l: String, _ v: String?) { if let v, !v.isEmpty { rows.append(InfoRow(label: l, value: v)) } }
        add(L("Dateiname"), p.fileName)
        add(L("Aufgenommen"), p.date.map { $0.formatted(date: .abbreviated, time: .standard) })
        add(L("Kamera"), p.camera)
        add(L("Objektiv"), p.lens)
        add(L("Belichtung"), exposureLine(p))
        if p.width > 0 && p.height > 0 {
            let mp = Double(p.width) * Double(p.height) / 1_000_000
            add(L("Größe"), L("\(p.width) × \(p.height) px · \(String(format: "%.1f", mp).localDecimal) MP"))
        }
        if let fileSize { add(L("Dateigröße"), ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)) }
        return rows
    }

    /// „1/250 s · f/2,8 · ISO 100 · 35 mm“ – nur vorhandene Teile.
    static func exposureLine(_ p: PhotoInfo) -> String? {
        var parts: [String] = []
        if let t = PhotoInfo.exposureTimeText(p.exposureTime) { parts.append(t) }
        if let n = p.fNumber { parts.append("f/" + String(format: "%g", n).localDecimal) }
        if let i = p.iso.flatMap({ Int(exactly: $0.rounded()) }) { parts.append("ISO \(i)") }
        if let f = p.focalLength { parts.append(String(format: "%g mm", f).localDecimal) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
