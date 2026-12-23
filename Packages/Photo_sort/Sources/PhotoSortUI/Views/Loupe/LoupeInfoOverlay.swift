import PhotoSortCore
import SwiftUI

/// Info-Einblendung der Lupe (Taste I), oben links. Stufe 1: Name + Bewertung; Stufe 2: alle Belichtungsdaten.
struct LoupeInfoOverlay: View {
    let photo: PhotoInfo
    let rating: Rating
    let labelColor: Color?
    /// 1 = Name und Bewertung, 2 = volle Belichtungsdaten.
    let level: Int

    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            HStack(spacing: DK.Space.s) {
                Text(photo.fileName).font(DK.Font.meta.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                StarsView(stars: rating.stars).font(DK.Font.micro)
                if let labelColor { Circle().fill(labelColor).frame(width: 8, height: 8) }
            }
            if level >= 2 {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(DK.Font.micro)
                }
            }
        }
        .foregroundStyle(DK.Text.onPhoto)
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
        .background(DK.State.scrimSolid, in: RoundedRectangle(cornerRadius: DK.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fotoinformation")
    }

    /// Belichtungsdaten in sinnvoller Reihenfolge; Fehlendes wird weggelassen.
    var lines: [String] {
        var out: [String] = []
        let exposure = photo.exposureText
        if !exposure.isEmpty { out.append(exposure) }
        var secondary: [String] = []
        if let bias = photo.exposureBias, bias != 0 { secondary.append(String(format: "%+.1f EV", bias)) }
        if let f35 = photo.focalLength35 { secondary.append(String(format: "%g mm (KB)", f35)) }
        if let program = photo.program { secondary.append(program) }
        if !secondary.isEmpty { out.append(secondary.joined(separator: " · ")) }
        if let camera = photo.camera { out.append([camera, photo.lens].compactMap { $0 }.joined(separator: " · ")) }
        var tech: [String] = []
        if photo.width > 0 { tech.append(L("\(photo.width) × \(photo.height) px")) }
        if let wb = photo.whiteBalance { tech.append("WB \(wb)") }
        if let focus = photo.focusMode { tech.append(focus) }
        if photo.flashFired == true { tech.append(L("Blitz")) }
        if !tech.isEmpty { out.append(tech.joined(separator: " · ")) }
        if let date = photo.date { out.append(date.formatted(date: .abbreviated, time: .standard)) }
        return out
    }
}
