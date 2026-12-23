import CoreGraphics
import Foundation
import Vision

/// Was eine Aufnahme im Projekt beiträgt. Ersetzt den Sterne-Code aus dem früheren Ablauf (1★ = Fokus vorne usw.).
public enum Role: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Unterste Ebene: vorne fokussiert, größter Bildwinkel, Grundbelichtung.
    case base
    /// Weitere Aufnahme der Fokusreihe.
    case focus
    /// Andere Belichtung (meist dunkler, für den Himmel), wird per Maske eingeblendet.
    case exposure
    case water
    case wave
    case sunstar
    case stars
    /// Teil eines Mittelwert-Stapels.
    case stack
    /// Teil eines Panoramas (Aufnahmen nacheinander geschwenkt).
    case pano
    /// Teil eines Time-Blends oder einer Zeitscheiben-Montage (chronologische Serie Tag→Nacht).
    case timeBlend
    /// Bildelement einer Montage (z. B. ein Schiff aus einer anderen Aufnahme): nicht ausgerichtet, frei platziert,
    /// das Motiv freigestellt.
    case element
    case unused

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .base: L("Basis (Fokus vorne / Tag)")
        case .focus: L("Fokusschritt")
        case .exposure: L("Belichtung (Himmel)")
        case .water: L("Wasser")
        case .wave: L("Welle")
        case .sunstar: L("Sonnenstern")
        case .stars: L("Sterne")
        case .stack: L("Stapel")
        case .pano: L("Panorama-Teil")
        case .timeBlend: L("Time-Blend (Zeitscheibe)")
        case .element: L("Bildelement (Montage)")
        case .unused: L("Nicht verwenden")
        }
    }

    public var symbol: String {
        switch self {
        case .base: "1.circle.fill"
        case .focus: "scope"
        case .exposure: "sun.max"
        case .water: "drop"
        case .wave: "water.waves"
        case .sunstar: "sun.max.fill"
        case .stars: "sparkles"
        case .stack: "square.stack.3d.up"
        case .pano: "pano"
        case .timeBlend: "clock.arrow.circlepath"
        case .element: "scissors"
        case .unused: "xmark.circle"
        }
    }

    /// Rollen, die in den Fokus-Stack eingehen.
    public var isFocusMember: Bool { self == .base || self == .focus }
}

public enum SeriesKind: String, Codable, CaseIterable, Sendable {
    case single
    /// Gleiche Belichtung, unterschiedlicher Fokus (oder ein Stapel – nicht sicher unterscheidbar).
    case focus
    /// Unterschiedliche Belichtungen, evtl. mit Fokusreihe in der Grundbelichtung (Drei Zinnen).
    case exposure
    /// Viele Aufnahmen kurz nacheinander mit gleicher Belichtung: Wellen oder Mittelwert-Stapel.
    case burst
    /// Lange Belichtungen bei Nacht vom Stativ: Sternenhimmel stapeln, Vordergrund dazu (Milchstraße).
    case night
    /// Zeitraffer / Day-to-Night Sequenz: Aufnahmen über längere Zeitspanne vom Stativ.
    case timeBlend
    /// Panorama-Aufnahmen: geschwenkt, verschiedene Ausschnitte.
    case panorama

    public var title: String {
        switch self {
        case .single: L("Einzelbild")
        case .focus: L("Fokusreihe")
        case .exposure: L("Belichtungsreihe")
        case .burst: L("Serie / Stapel")
        case .night: L("Milchstraße / Sterne")
        case .timeBlend: L("Time-Blend / Zeitscheiben")
        case .panorama: L("Panorama")
        }
    }
}

public struct Series: Identifiable, Hashable, Sendable {
    /// Optionaler Panorama-Detektor (wird z. B. von LandscapeCore mit `PanoramaCheck.looksLikePanorama` gesetzt).
    public nonisolated(unsafe) static var panoramaDetector: (([CGImage]) -> Bool)?
    public var id: URL { photos.first!.url }
    public var photos: [PhotoInfo]
    public var kind: SeriesKind
    /// Vorgeschlagene Rolle pro Aufnahme (gleiche Reihenfolge wie `photos`).
    public var roles: [Role]

    public init(photos: [PhotoInfo], kind: SeriesKind, roles: [Role]) {
        self.photos = photos
        self.kind = kind
        self.roles = roles
    }

    public var title: String {
        guard let d = photos.first?.date else { return kind.title }
        return kind.title + " · " + Self.timeFormatter.string(from: d)
    }

    public mutating func setKind(_ newKind: SeriesKind) {
        kind = newKind
        let n = photos.count
        guard n > 0 else { return }
        switch newKind {
        case .single:
            roles = [Role](repeating: .unused, count: n)
        case .focus:
            roles = [.base] + [Role](repeating: .focus, count: max(0, n - 1))
        case .exposure:
            roles = [Role](repeating: .exposure, count: n)
        case .burst:
            roles = [Role](repeating: .stack, count: n)
        case .night:
            roles = [Role](repeating: .stars, count: n)
        case .timeBlend:
            roles = [Role](repeating: .timeBlend, count: n)
        case .panorama:
            roles = [Role](repeating: .pano, count: n)
        }
    }

    public static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}

public enum SeriesDetector {
    public struct Options: Sendable {
        /// Größte Pause zwischen zwei Aufnahmen derselben Serie.
        public var maxGap: TimeInterval = 90
        /// Ab welcher Belichtungsdifferenz (Blendenstufen) eine Belichtungsreihe vorliegt.
        public var exposureStep = 0.6
        /// Bildvergleich (Vision-Merkmale der Vorschau): ab dieser Distanz neues Motiv. Kalibriert an
        /// einem Freihand-Ordner der Z8: gleiches Motiv ≤ 0,37, Motivwechsel ab 0,42.
        public var maxFeatureDistance: Float = 0.4
        /// Bei unterschiedlicher Belichtung ändern sich die Merkmale stärker; dann gilt diese Grenze.
        public var maxFeatureDistanceBracket: Float = 0.6
        /// Ab dieser Belichtungszeit (Sekunden) gilt eine Serie als Nachtaufnahme (Sterne).
        public var nightExposure: Double = 4
        public init() {}
    }

    /// Gruppiert Aufnahmen zu Serien. `features` (optional, gleiche Reihenfolge wie `photos`) trennt
    /// zusätzlich bei Motivwechsel, wenn Zeit, Brennweite und Objektiv gleich sind.
    /// Sind `thumbnails` übergeben, werden Panorama-Serien bereits in der Übersicht erkannt.
    public static func detect(_ photos: [PhotoInfo], features: [URL: VNFeaturePrintObservation] = [:],
                              thumbnails: [URL: CGImage] = [:],
                              options o: Options = Options()) -> [Series] {
        let sorted = photos.sorted {
            switch ($0.date, $1.date) {
            case let (a?, b?) where a != b: a < b
            default: $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
        }
        var groups: [[PhotoInfo]] = []
        for p in sorted {
            if let group = groups.last, belongTogether(group, p, features: features, o) {
                groups[groups.count - 1].append(p)
            } else {
                groups.append([p])
            }
        }
        return groups.map { classify($0, thumbnails: thumbnails, o) }
    }

    static func belongTogether(_ group: [PhotoInfo], _ b: PhotoInfo, features: [URL: VNFeaturePrintObservation],
                               _ o: Options) -> Bool {
        guard let a = group.last else { return false }
        if a.isVideo || b.isVideo { return false }
        guard let da = a.date, let db = b.date, db.timeIntervalSince(da) <= o.maxGap else { return false }
        guard a.camera == b.camera, a.lens == b.lens, a.width == b.width, a.height == b.height else { return false }
        if let fa = a.focalLength, let fb = b.focalLength, abs(fa - fb) > max(0.5, 0.01 * fa) { return false }
        // Motiv mit der Aufnahme der Gruppe vergleichen, deren Belichtung am nächsten liegt (nicht nur mit dem
        // Vorgänger): Nach einer dunklen Himmelsaufnahme gilt sonst die weite Grenze für Belichtungsreihen, und ein
        // umgesetztes Stativ eine Minute später blieb in derselben Serie (Z50, 0,41 zum Vorgänger, 0,54 zur
        // Aufnahme gleicher Belichtung). Bei Gleichstand die jüngste, damit Freihandserien wie bisher Bild für Bild
        // verglichen werden.
        let ev = b.exposureValue ?? 0
        let ref = group.reversed().filter { features[$0.url] != nil }
            .min { abs(($0.exposureValue ?? 0) - ev) < abs(($1.exposureValue ?? 0) - ev) } ?? a
        if let ea = features[ref.url], let eb = features[b.url] {
            var d: Float = 0
            let sameExposure = abs((ref.exposureValue ?? 0) - ev) < o.exposureStep
            let limit = sameExposure ? o.maxFeatureDistance : o.maxFeatureDistanceBracket
            if (try? ea.computeDistance(&d, to: eb)) != nil, d > limit { return false }
        }
        return true
    }

    static func classify(_ photos: [PhotoInfo], thumbnails: [URL: CGImage] = [:], _ o: Options) -> Series {
        let n = photos.count
        guard n > 1 else { return Series(photos: photos, kind: .single, roles: [.base]) }

        // Zeitraffer / Day-to-Night Sequenz: Aufnahmen erstrecken sich über mehr als 8 Minuten (480 s).
        if let dFirst = photos.first?.date, let dLast = photos.last?.date {
            let totalSpan = abs(dLast.timeIntervalSince(dFirst))
            if n >= 6 && totalSpan >= 480 {
                let roles = selectTimeBlendKeyframes(photos, count: min(6, n))
                return Series(photos: photos, kind: .timeBlend, roles: roles)
            }
        }

        let evs = photos.map { $0.exposureValue ?? 0 }
        // Nacht: alle Aufnahmen mehrere Sekunden belichtet. Die häufigste Belichtung ist der Himmel, länger
        // belichtete Aufnahmen sind der Vordergrund.
        if photos.allSatisfy({ ($0.exposureTime ?? 0) >= o.nightExposure }) {
            let levels = clusters(evs, step: o.exposureStep / 2)
            let counts = Dictionary(grouping: levels, by: { $0 }).mapValues(\.count)
            let maxCount = counts.values.max()!
            if maxCount >= 2 {
                let skyLevel = counts.filter { $0.value == maxCount }.keys.max()!
                return Series(photos: photos, kind: .night, roles: levels.map { $0 == skyLevel ? .stars : .base })
            }
        }
        if (evs.max()! - evs.min()!) >= o.exposureStep {
            // Belichtungen in Stufen gruppieren; die häufigste Stufe ist die Grundbelichtung
            // (bei Drei Zinnen die Fokusreihe), alle anderen werden eingeblendet.
            let levels = clusters(evs, step: o.exposureStep / 2)
            let counts = Dictionary(grouping: levels, by: { $0 }).mapValues(\.count)
            let maxCount = counts.values.max()!
            // Bei Gleichstand die hellere Stufe (kleinerer EV) als Grundbelichtung.
            let baseLevel = counts.filter { $0.value == maxCount }.keys.min()!
            var roles = [Role](repeating: .exposure, count: n)
            var first = true
            for i in 0..<n where levels[i] == baseLevel {
                roles[i] = first ? .base : .focus
                first = false
            }
            return Series(photos: photos, kind: .exposure, roles: roles)
        }
        // Gleiche Belichtung: Panorama, Fokusreihe oder Serie.
        if !thumbnails.isEmpty {
            let imgs = photos.compactMap { thumbnails[$0.url] }
            if imgs.count == n, Series.panoramaDetector?(imgs) == true {
                return Series(photos: photos, kind: .panorama, roles: [Role](repeating: .pano, count: n))
            }
        }
        let gaps = zip(photos, photos.dropFirst()).compactMap { a, b in
            a.date.flatMap { da in b.date.map { $0.timeIntervalSince(da) } }
        }.sorted()
        let medianGap = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
        if n >= 5 && medianGap < 1.5 {
            return Series(photos: photos, kind: .burst, roles: [Role](repeating: .stack, count: n))
        }
        return Series(photos: photos, kind: .focus, roles: [.base] + [Role](repeating: .focus, count: n - 1))
    }

    /// Ordnet sortierten Werten Stufen zu: neue Stufe, wenn der Abstand zum Vorgänger > step.
    static func clusters(_ values: [Double], step: Double) -> [Int] {
        let order = values.indices.sorted { values[$0] < values[$1] }
        var level = [Int](repeating: 0, count: values.count)
        var cur = 0
        for (k, i) in order.enumerated() {
            if k > 0 && values[i] - values[order[k - 1]] > step { cur += 1 }
            level[i] = cur
        }
        return level
    }

    /// Wählt aus einer Zeitraffer-/Day-to-Night-Sequenz Schlüsselbilder gleichmäßig über die
    /// Zeit- und Helligkeitsentwicklung verteilt aus. Die gewählten Bilder erhalten `.base` (erstes) bzw. `.timeBlend`,
    /// alle anderen `.unused`.
    public static func selectTimeBlendKeyframes(_ photos: [PhotoInfo], count: Int = 6) -> [Role] {
        let n = photos.count
        guard n > count else {
            return [.base] + [Role](repeating: .timeBlend, count: max(0, n - 1))
        }
        var roles = [Role](repeating: .unused, count: n)
        var selectedIndices: [Int] = []
        for k in 0..<count {
            let idx = Int((Double(k) / Double(count - 1) * Double(n - 1)).rounded())
            if !selectedIndices.contains(idx) {
                selectedIndices.append(idx)
            }
        }
        for (i, idx) in selectedIndices.enumerated() {
            roles[idx] = i == 0 ? .base : .timeBlend
        }
        return roles
    }

    /// Vision-Merkmale einer Vorschau (für den Motivvergleich).
    public static func featurePrint(_ image: CGImage) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([req])
        return req.results?.first
    }
}
