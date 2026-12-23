import CoreGraphics
import Foundation
import ImageIO

/// Erkennt Panorama-Teile am Bildinhalt. Aus den EXIF-Daten allein sehen sie aus wie eine Fokusreihe (gleiche
/// Belichtung, gleiche Brennweite, kurz hintereinander) und wurden dann als Fokusschritte übereinander verzerrt.
/// Merkmal: Benachbarte Aufnahmen sind deutlich gegeneinander verschoben,
/// bei Fokus-, Belichtungs- und Wellenreihen vom Stativ dagegen höchstens um wenige Prozent.
public enum PanoramaCheck {
    /// Ab dieser Verschiebung (Anteil der Bildseite in Verschieberichtung) gelten zwei Nachbarn als verschiedene
    /// Ausschnitte. Gemessen: Panorama-Teile 0,18–0,6; Stativreihen (Fokus, Belichtung, Wellen) höchstens 0,05,
    /// aus der Hand nachgeführte Reihen bis 0,11.
    static let minShift = 0.15

    /// Verschiebung zwischen Nachbarn als Anteil der Bildseite (je Achse, die größere): Median der Versätze zugeordneter Merkmale (wie beim
    /// Panorama; Vision liefert bei halber Überlappung nur eine Beinahe-Identität). nil = zu wenige Zuordnungen.
    public static func neighbourShifts(_ imgs: [CGImage]) -> [Double?] {
        let feats = imgs.map { gray($0).map { PanoramaAligner.features($0, maxCount: 800) } ?? [] }
        return zip(feats, feats.dropFirst()).enumerated().map { k, pair in
            let (fa, fb) = pair
            let m = PanoramaAligner.match(fa, fb)
            guard m.count >= 5 else { return nil }
            func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
            let dx = median(m.map { fb[$0.1].x - fa[$0.0].x }), dy = median(m.map { fb[$0.1].y - fa[$0.0].y })
            return Double(max(abs(dx) / Float(imgs[k].width), abs(dy) / Float(imgs[k].height)))
        }
    }

    /// Graustufen 0…1 für die Merkmalssuche.
    static func gray(_ img: CGImage) -> GrayImage? {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? GrayImage(w: w, h: h, v: px.map { Float($0) / 255 }) : nil
    }

    /// Mehr als die Hälfte der messbaren Nachbarpaare deutlich verschoben → Panorama. Paare ohne Zuordnungen
    /// (Nachtaufnahme, Mond, Nebel) zählen nicht.
    public static func looksLikePanorama(_ imgs: [CGImage]) -> Bool {
        guard imgs.count >= 2 else { return false }
        let s = neighbourShifts(imgs).compactMap { $0 }
        return !s.isEmpty && s.filter { $0 > minShift }.count * 2 > s.count
    }

    /// Kleines Vorschaubild (eingebettete Vorschau bei RAW), schnell genug für die Prüfung beim Anlegen.
    public static func thumbnail(_ url: URL, maxSide: Int = 512) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opt: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opt as CFDictionary)
    }

    /// Rollen, bei denen die Aufnahmen denselben Ausschnitt zeigen sollen.
    static let sameViewRoles: Set<Role> = [.base, .focus, .stack, .exposure, .wave, .water]

    /// Sind alle verwendeten Aufnahmen als „gleicher Ausschnitt“ eingestuft, zeigen aber verschiedene Ausschnitte,
    /// werden sie zu Panorama-Teilen. `images` in der Reihenfolge der verwendeten Aufnahmen (sonst Vorschaubilder).
    /// Liefert eine Meldung, wenn umgestellt wurde.
    @discardableResult
    public static func fixRoles(_ p: inout Project, images: [UUID: CGImage]? = nil) -> String? {
        let used = p.frames.filter { $0.role != .unused }
        guard used.count >= 2, used.allSatisfy({ sameViewRoles.contains($0.role) }) else { return nil }
        let imgs = used.compactMap { images?[$0.id] ?? thumbnail($0.url) }
        guard imgs.count == used.count, looksLikePanorama(imgs) else { return nil }
        for i in p.frames.indices where p.frames[i].role != .unused { p.frames[i].role = .pano }
        return tr("Aufnahmen zeigen verschiedene Ausschnitte – als Panorama erkannt, Rollen auf „Panorama-Teil“ gesetzt")
    }
}
