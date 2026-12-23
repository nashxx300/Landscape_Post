import Foundation
import ImageIO
import os

/// Bewertung und Etikett einer Aufnahme, gespeichert als XMP-Sidecar (`NAME.xmp`),
/// damit andere Programme sie lesen können. Die RAW-Datei bleibt unverändert.
public struct Rating: Codable, Hashable, Sendable {
    /// 0–5 Sterne; −1 = abgelehnt (übliche XMP-Konvention).
    public var stars: Int = 0
    /// Farbetikett: "Rot", "Gelb", "Grün", "Blau", "Lila" oder nil.
    public var label: String?

    public init(stars: Int = 0, label: String? = nil) {
        self.stars = stars
        self.label = label
    }

    public var isRejected: Bool { stars < 0 }
    public static let labels = ["Rot", "Gelb", "Grün", "Blau", "Lila"]

    /// Anzeigename eines Etiketts. Gespeichert und verglichen wird immer der deutsche Wert aus `labels`.
    public static func title(ofLabel label: String) -> String {
        switch label {
        case "Rot": L("Rot")
        case "Gelb": L("Gelb")
        case "Grün": L("Grün")
        case "Blau": L("Blau")
        case "Lila": L("Lila")
        default: label
        }
    }
}

public enum Library {
    /// Alle unterstützten Bild- und Videodateien eines Ordners (nicht rekursiv), nach Namen sortiert.
    public static func imageFiles(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { MediaTypes.allMediaExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Schnelles Verzeichnis-Listing ohne Dateien zu öffnen (liest nur Dateiname + Erstellungsdatum vom Dateisystem).
    /// Ideal für sofortige Anzeige im Browser; vollständige EXIF-Daten werden danach im Hintergrund nachgeladen.
    public static func fastStubs(in folder: URL, recursive: Bool = false) -> [PhotoInfo] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .creationDateKey, .contentModificationDateKey]
        var out: [PhotoInfo] = []

        func scanDir(_ dir: URL) {
            let items = (try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
            )) ?? []
            var subdirs: [URL] = []
            for u in items {
                let ext = u.pathExtension.lowercased()
                if MediaTypes.allMediaExtensions.contains(ext) {
                    let vals = try? u.resourceValues(forKeys: Set(keys))
                    let d = vals?.creationDate ?? vals?.contentModificationDate
                    out.append(PhotoInfo(
                        url: u.standardizedFileURL,
                        date: d,
                        width: 0,
                        height: 0,
                        orientation: 1,
                        camera: nil,
                        lens: nil,
                        focalLength: nil,
                        exposureTime: nil,
                        fNumber: nil,
                        iso: nil,
                        exposureBias: nil,
                        embeddedRating: nil,
                        isVideo: MediaTypes.isVideo(u)
                    ))
                } else if recursive {
                    let vals = try? u.resourceValues(forKeys: Set(keys))
                    if vals?.isDirectory == true && vals?.isPackage != true && !Session.ignoredFolders.contains(u.lastPathComponent) {
                        subdirs.append(u)
                    }
                }
            }
            if recursive {
                for sub in subdirs.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                    scanDir(sub)
                }
            }
        }

        scanDir(folder)
        return out.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    /// Erzeugt sofortige Platzhalter-Einträge für eine bekannte Liste von URLs ohne Dateien zu öffnen.
    public static func fastStubs(for urls: [URL]) -> [PhotoInfo] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        return urls.map { raw in
            let u = raw.standardizedFileURL
            let vals = try? u.resourceValues(forKeys: keys)
            let d = vals?.creationDate ?? vals?.contentModificationDate
            return PhotoInfo(
                url: u,
                date: d,
                width: 0,
                height: 0,
                orientation: 1,
                camera: nil,
                lens: nil,
                focalLength: nil,
                exposureTime: nil,
                fNumber: nil,
                iso: nil,
                exposureBias: nil,
                embeddedRating: nil,
                isVideo: MediaTypes.isVideo(u)
            )
        }
    }

    /// Platzhalter ohne jeden Dateizugriff (Datum unbekannt) – für sofortige Anzeige großer Sammlungen.
    public static func placeholder(for url: URL) -> PhotoInfo {
        let u = url.standardizedFileURL
        return PhotoInfo(
            url: u,
            date: nil,
            width: 0,
            height: 0,
            orientation: 1,
            camera: nil,
            lens: nil,
            focalLength: nil,
            exposureTime: nil,
            fNumber: nil,
            iso: nil,
            exposureBias: nil,
            embeddedRating: nil,
            isVideo: MediaTypes.isVideo(u)
        )
    }

    /// Liest die Aufnahmedaten aller Dateien mit begrenzter Parallelität (schont langsame Speicherkarten).
    public static func scan(_ urls: [URL], workers maxWorkers: Int = 8) -> [PhotoInfo] {
        guard !urls.isEmpty else { return [] }
        let workers = min(maxWorkers, urls.count)
        let next = OSAllocatedUnfairLock(initialState: 0)
        let out = OSAllocatedUnfairLock(initialState: [PhotoInfo?](repeating: nil, count: urls.count))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let i = next.withLock { idx -> Int in
                    let cur = idx
                    idx += 1
                    return cur
                }
                guard i < urls.count else { break }
                let info = PhotoInfo.read(urls[i])
                out.withLock { $0[i] = info }
            }
        }
        return out.withLock { $0.compactMap { $0 } }
    }

    /// Liest die Bewertungen (fremde Session / XMP) mehrerer Fotos parallel – bei Netzlaufwerken
    /// deutlich schneller als nacheinander, weil jede Datei mehrere kleine Dateizugriffe braucht.
    public static func ratings(for infos: [PhotoInfo], workers maxWorkers: Int = 8) -> [Rating] {
        guard !infos.isEmpty else { return [] }
        let workers = min(maxWorkers, infos.count)
        let next = OSAllocatedUnfairLock(initialState: 0)
        let out = OSAllocatedUnfairLock(initialState: [Rating](repeating: Rating(), count: infos.count))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let i = next.withLock { idx -> Int in
                    let cur = idx
                    idx += 1
                    return cur
                }
                guard i < infos.count else { break }
                let r = rating(for: infos[i])
                out.withLock { $0[i] = r }
            }
        }
        return out.withLock { $0 }
    }

    // MARK: XMP-Sidecar

    public static func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("xmp")
    }

    /// Fremdes Sidecar (`NAME.EXT.dop`), z. B. wenn auf der Karte schon in einem anderen Programm bewertet wurde.
    public static func dopURL(for url: URL) -> URL {
        url.appendingPathExtension("dop")
    }

    /// Bewertung aus dem XMP-Sidecar, sonst aus dem `.dop`-Sidecar, sonst die eingebettete. Haben beide Sidecars
    /// Sterne, zählt die neuere Datei (0 Sterne zählen nur, wenn das andere Sidecar gar keine hat).
    ///
    /// Hat ein anderes Programm das Bild bewertet (`CaptureOne/Settings*/NAME.cos`) und ist diese Datei neuer als das
    /// XMP-Sidecar, zählen Sterne und Etikett aus dieser Datei. Bewertet man danach hier, wird das XMP neuer.
    public static func rating(for info: PhotoInfo) -> Rating {
        if let cos = ForeignSession.settingsURL(for: info.url),
           modified(cos) > modified(sidecarURL(for: info.url)),
           let c1 = ForeignSession.rating(settings: cos) {
            return c1
        }
        var r = Rating()
        var xmpStars: Int?
        if let data = XMPSidecar.data(sidecarURL(for: info.url)),
           let meta = CGImageMetadataCreateFromXMPData(data as CFData) {
            if let s = CGImageMetadataCopyStringValueWithPath(meta, nil, "xmp:Rating" as CFString) as String? {
                xmpStars = Int(s)
            }
            // „None“ bzw. leer: kein Etikett (so schreiben es andere Programme).
            if let l = CGImageMetadataCopyStringValueWithPath(meta, nil, "xmp:Label" as CFString) as String?,
               !l.isEmpty, l != "None" {
                r.label = englishLabels[l] ?? l
            }
        }
        let dopStars = dopRating(dopURL(for: info.url))
        switch (xmpStars, dopStars) {
        case let (x?, d?) where x != 0 && d != 0:
            r.stars = modified(dopURL(for: info.url)) > modified(sidecarURL(for: info.url)) ? d : x
        case let (x?, d?): r.stars = x != 0 ? x : d
        case let (x?, nil): r.stars = x
        case let (nil, d?): r.stars = d
        case (nil, nil): r.stars = info.embeddedRating ?? 0
        }
        // Die Zahl steht in einer Datei, die von überall stammen kann.
        r.stars = min(max(r.stars, -1), 5)
        return r
    }

    /// Sterne aus einem `.dop`-Sidecar (`Rating = 3,` beim ersten Eintrag unter `Items`); nil ohne Datei.
    static func dopRating(_ url: URL) -> Int? {
        guard let text = XMPSidecar.data(url).flatMap({ String(data: $0, encoding: .utf8) }),
              let r = text.range(of: #"\n\s*Rating = -?\d+,"#, options: .regularExpression) else { return nil }
        return Int(text[r].filter { $0 == "-" || $0.isNumber })
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    /// Schreibt Bewertung und Etikett ins Sidecar; vorhandene andere XMP-Daten bleiben erhalten.
    public static func setRating(_ r: Rating, for url: URL) throws {
        try XMPSidecar.update(sidecarURL(for: url)) { meta in
            CGImageMetadataSetValueWithPath(meta, nil, "xmp:Rating" as CFString, String(r.stars) as CFString)
            if let l = r.label {
                CGImageMetadataSetValueWithPath(meta, nil, "xmp:Label" as CFString, (germanToEnglish[l] ?? l) as CFString)
            } else {
                CGImageMetadataRemoveTagWithPath(meta, nil, "xmp:Label" as CFString)
            }
        }
        PhotoMetadataCache.shared.updateRating(r, for: url)
    }

    // Bridge schreibt die Etikettnamen in der Sprache der Oberfläche; wir speichern englisch
    // (übliche englische Namen) und lesen beides.
    static let germanToEnglish = ["Rot": "Red", "Gelb": "Yellow", "Grün": "Green", "Blau": "Blue", "Lila": "Purple"]
    static let englishLabels = Dictionary(uniqueKeysWithValues: germanToEnglish.map { ($1, $0) })
}
