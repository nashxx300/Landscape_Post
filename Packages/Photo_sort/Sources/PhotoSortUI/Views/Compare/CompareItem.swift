import AppKit
import ImageIO
import PhotoSortCore
import SwiftUI

/// Seite im 2-up-Vergleich.
public enum CompareSide: Hashable, Sendable {
    case pinned, candidate

    public var role: String { self == .pinned ? L("FIXIERT") : L("KANDIDAT") }
    public var spokenRole: String { self == .pinned ? L("Fixiertes Bild") : L("Kandidat") }
}

/// Reine Anzeigedaten eines Fotos in Vergleich, Übersicht und Filmstreifen. Ohne Bindung an Modelle der App.
public struct CompareItem: Identifiable, Hashable, @unchecked Sendable {
    public let id: String
    /// `nil` nur für Platzhalter (Previews): dann wird `placeholder` gezeichnet.
    public var url: URL?
    public var name: String
    /// 0…5, -1 = abgelehnt.
    public var stars: Int
    public var tier: CurationTier?
    public var placeholder: [Color]

    public init(id: String, url: URL?, name: String, stars: Int = 0, tier: CurationTier? = nil, placeholder: [Color] = []) {
        self.id = id
        self.url = url
        self.name = name
        self.stars = stars
        self.tier = tier
        self.placeholder = placeholder
    }

    public var accessibilityDescription: String {
        var parts = [name]
        parts.append(stars < 0 ? L("abgelehnt") : L("\(stars) Sterne"))
        if let tier { parts.append(tier.title) }
        return parts.joined(separator: ", ")
    }
}

/// Zweistufiges Laden: erst die eingebettete Vorschau (schnell), dann die volle Auflösung. Nie auf dem Hauptthread.
enum CompareImageLoader {
    /// Eingebettetes JPEG; `nil`, wenn keines vorhanden oder es für `maxPixel` zu klein ist.
    static func embeddedPreview(_ url: URL, maxPixel: Int = 1600) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
              Thumbnail.isLargeEnough(img, for: src, maxPixel: maxPixel) else { return nil }
        return img
    }

    static func preview(_ url: URL) async -> CGImage? {
        let embedded = await Task.detached(priority: .userInitiated) { embeddedPreview(url) }.value
        if let embedded { return embedded }
        return await ThumbnailCache.shared.load(url, size: 1400)
    }
}

/// Zeigt ein `CompareItem`; meldet die Pixelgröße des aktuell geladenen Bilds (für Zoom 100 %).
struct CompareItemImage: View {
    let item: CompareItem
    /// `true`: nach der Vorschau zusätzlich volle Auflösung laden (Vergleichsfelder). Sonst nur Vorschau (Kacheln).
    var loadsFullResolution = false
    /// Kantenlänge der Miniatur für Kacheln und Filmstreifen (gemeinsamer Cache mit dem Raster: 400/800/1400).
    var thumbnailPixels = 400
    var onImageSize: ((CGSize) -> Void)?

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else if item.url == nil {
                LinearGradient(colors: item.placeholder.isEmpty ? [DK.Surface.sunken] : item.placeholder,
                               startPoint: .top, endPoint: .bottom)
                    .aspectRatio(3.0 / 2.0, contentMode: .fit)
            } else {
                Rectangle().fill(DK.Surface.sunken).aspectRatio(3.0 / 2.0, contentMode: .fit)
            }
        }
        .task(id: item.id) {
            guard let url = item.url else { return }
            image = nil
            guard loadsFullResolution else {
                // Kachel/Filmstreifen: nur Miniatur, aus dem gemeinsamen Cache.
                if let c = ThumbnailCache.shared.cached(url, size: thumbnailPixels) { image = c; return }
                if let t = await ThumbnailCache.shared.load(url, size: thumbnailPixels), !Task.isCancelled { image = t }
                return
            }
            if let cached = ThumbnailCache.shared.cached(url, size: 0) {
                image = cached; report(cached); return
            }
            if let p = await CompareImageLoader.preview(url), !Task.isCancelled { image = p; report(p) }
            guard !Task.isCancelled else { return }
            if let full = await ThumbnailCache.shared.loadFullResolution(url), !Task.isCancelled {
                image = full; report(full)
            }
        }
        .accessibilityHidden(true)
    }

    private func report(_ img: CGImage) { onImageSize?(CGSize(width: img.width, height: img.height)) }
}

#if DEBUG
extension CompareItem {
    /// Platzhalter ohne echte Dateien (nur für Previews).
    static func samples(_ n: Int) -> [CompareItem] {
        let palettes: [[Color]] = [
            [DK.Label.yellow, DK.Label.red, DK.Label.purple, DK.Surface.sunken],
            [DK.Label.green, DK.Label.blue, DK.Surface.sunken],
            [DK.Label.red, DK.Label.purple, DK.Surface.sunken],
            [DK.Label.blue, DK.Label.green, DK.Surface.raised],
        ]
        let tiers: [CurationTier?] = [.mustHave, .nice, .additional, .rest, nil]
        return (0..<n).map { i in
            CompareItem(id: "S\(i)", url: nil, name: "Bild_\(4711 + i).DNG", stars: [4, 3, 5, 2, 0, -1][i % 6],
                        tier: tiers[i % tiers.count], placeholder: palettes[i % palettes.count])
        }
    }
}
#endif
