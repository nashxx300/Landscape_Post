import CoreGraphics
import Foundation
import Metal
import simd
import Vision

/// Erkannte Motivklasse für die automatische Szenen-Gewichtung (Radiant- / ON1-Prinzip).
public enum SceneKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case landscape
    case goldenHour
    case highContrast
    case overcastFog
    case nightSky
    case seascape
    case wildlife
    case general

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .landscape: tr("Landschaft")
        case .goldenHour: tr("Goldene Stunde")
        case .highContrast: tr("Gegenlicht")
        case .overcastFog: tr("Nebel / Bewölkt")
        case .nightSky: tr("Nacht / Sterne")
        case .seascape: tr("Küste / Wasser")
        case .wildlife: tr("Wildlife")
        case .general: tr("Standard")
        }
    }

    public var symbol: String {
        switch self {
        case .landscape: "mountain.2"
        case .goldenHour: "sun.horizon"
        case .highContrast: "sun.max.trianglebadge.exclamationmark"
        case .overcastFog: "cloud.fog"
        case .nightSky: "moon.stars"
        case .seascape: "water.waves"
        case .wildlife: "bird"
        case .general: "photo"
        }
    }
}

/// Stärke des automatischen Weißabgleichs in der Bulk-Bearbeitung.
public enum BulkWBMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case gentle
    case neutral

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: tr("Aus")
        case .gentle: tr("Sanft")
        case .neutral: tr("Neutral")
        }
    }

    public var weight: Double {
        switch self {
        case .off: 0
        case .gentle: 0.4
        case .neutral: 0.8
        }
    }
}

/// Ein Preset für die schnelle Bulk-Bearbeitung (mitgeliefert oder selbst erstellt).
public struct BulkPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var builtIn: Bool
    /// true = Inhaltsanalyse pro Bild (Radiant / ON1 Brilliance AI); false = feste Reglerwerte.
    public var adaptive: Bool
    /// Gesamtstärke der Korrektur (0…1).
    public var strength: Double
    /// Master-Regler Licht & Dynamik (−50…+50).
    public var tone: Double
    /// Master-Regler Farbe (−50…+50).
    public var color: Double
    /// Master-Regler Struktur & Dunst (−50…+50).
    public var structure: Double
    /// Automatischer Weißabgleich.
    public var wbMode: BulkWBMode
    /// Himmel über eigene Himmels-Anpassungsebene optimieren.
    public var optimizeSky: Bool
    /// Basis-Entwicklung (z. B. Ausgleich für flache Kameraprofile oder Film-Look).
    public var baseDevelop: DevelopSettings

    public init(id: UUID = UUID(), name: String, builtIn: Bool = false, adaptive: Bool = true,
                strength: Double = 0.75, tone: Double = 0, color: Double = 0, structure: Double = 0,
                wbMode: BulkWBMode = .gentle, optimizeSky: Bool = false,
                baseDevelop: DevelopSettings = DevelopSettings()) {
        self.id = id; self.name = name; self.builtIn = builtIn; self.adaptive = adaptive
        self.strength = strength; self.tone = tone; self.color = color; self.structure = structure
        self.wbMode = wbMode; self.optimizeSky = optimizeSky; self.baseDevelop = baseDevelop
    }

    // Feste UUIDs für mitgelieferte Presets, damit Auswahl/Referenzen stabil bleiben.
    public static let autoSmartID = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    public static let flatProfileID = UUID(uuidString: "11111111-1111-1111-1111-111111111102")!
    public static let vividID = UUID(uuidString: "11111111-1111-1111-1111-111111111103")!
    public static let filmicID = UUID(uuidString: "11111111-1111-1111-1111-111111111104")!
    public static let goldenID = UUID(uuidString: "11111111-1111-1111-1111-111111111105")!
    public static let gentleID = UUID(uuidString: "11111111-1111-1111-1111-111111111106")!

    /// Mitgelieferte Start-Presets (inkl. Ausgleich für flache Kameraprofile).
    public static var builtIns: [BulkPreset] {
        var flatProfile = DevelopSettings()
        flatProfile.contrast = 14
        flatProfile.highlights = -16
        flatProfile.shadows = 12
        flatProfile.whites = 6
        flatProfile.blacks = -12
        flatProfile.clarity = 12
        flatProfile.vibrance = 16
        flatProfile.saturation = 4
        flatProfile.sharpen.amount = 45
        flatProfile.sharpen.radius = 0.9
        flatProfile.sharpen.detail = 30
        flatProfile.sharpen.masking = 40

        var golden = DevelopSettings()
        golden.contrast = 10
        golden.highlights = -28
        golden.shadows = 18
        golden.blacks = -8
        golden.clarity = 8
        golden.vibrance = 10

        return [
            BulkPreset(id: autoSmartID, name: tr("Auto (Smart je Szene)"), builtIn: true, adaptive: true,
                       strength: 0.75, tone: 0, color: 0, structure: 0, wbMode: .gentle, optimizeSky: false),
            BulkPreset(id: flatProfileID, name: tr("Flaches Profil → Natürlich"), builtIn: true, adaptive: true,
                       strength: 0.80, tone: 4, color: 8, structure: 6, wbMode: .gentle, optimizeSky: false,
                       baseDevelop: flatProfile),
            BulkPreset(id: vividID, name: tr("Landschaft Lebendig"), builtIn: true, adaptive: true,
                       strength: 0.85, tone: 6, color: 18, structure: 14, wbMode: .gentle, optimizeSky: true,
                       baseDevelop: .standard),
            BulkPreset(id: filmicID, name: tr("Filmisch, knackig"), builtIn: true, adaptive: true,
                       strength: 0.75, tone: 0, color: 4, structure: 6, wbMode: .gentle, optimizeSky: false,
                       baseDevelop: .crispContrast),
            BulkPreset(id: goldenID, name: tr("Goldene Stunde"), builtIn: true, adaptive: true,
                       strength: 0.80, tone: 4, color: 8, structure: 4, wbMode: .off, optimizeSky: false,
                       baseDevelop: golden),
            BulkPreset(id: gentleID, name: tr("Sanft / Dokumentarisch"), builtIn: true, adaptive: true,
                       strength: 0.55, tone: 0, color: -6, structure: -6, wbMode: .gentle, optimizeSky: false),
        ]
    }
}

/// Speichert und lädt eigene Bulk-Presets unter Application Support/Landscape Post/BulkPresets.json.
public enum BulkPresetStore {
    public static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Landscape Post/BulkPresets.json")
    }

    public static func loadCustom() -> [BulkPreset] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([BulkPreset].self, from: data) else { return [] }
        return list.map { var p = $0; p.builtIn = false; return p }
    }

    public static func all() -> [BulkPreset] {
        BulkPreset.builtIns + loadCustom()
    }

    /// Speichert die eigenen Presets. Bei einem Fehler wird er gemeldet; Rückgabe `false`.
    @discardableResult
    public static func saveCustom(_ presets: [BulkPreset], to url: URL = fileURL) -> Bool {
        let custom = presets.filter { !$0.builtIn }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(custom).write(to: url, options: .atomic)
            return true
        } catch {
            ErrorReporter.report(error, tr("Presets speichern"), category: "Presets")
            return false
        }
    }
}

/// Freigestelltes Hauptmotiv der Analyse. Die Maske wird nach dem Anlegen nur noch gelesen.
public struct Subject: @unchecked Sendable {
    /// Anteil am Bild (0…1).
    public var area: Double
    /// Mittlere Gamma-Helligkeit des Motivs (0…1).
    public var luma: Double
    /// Begriffe der Bilderkennung für seinen Ausschnitt.
    public var labels: [String: Float]
    /// An die Kanten angepasste Maske, damit die Vorschau sie nicht bei jeder Reglerbewegung neu sucht.
    public var mask: MTLTexture?
}

/// Ergebnis der schnellen lokalen Bildanalyse (~512 px).
public struct ImageAnalysis: Sendable {
    public let url: URL
    /// Gamma-Helligkeits-Perzentile (0…1).
    public let p01: Double
    public let p05: Double
    public let p50: Double
    public let p95: Double
    public let p99: Double
    /// Anteil abgeschnittener Lichter (> 0,98) und Tiefen (< 0,02).
    public let clipHigh: Double
    public let clipLow: Double
    /// Farbsättigungs-Perzentile (0…1).
    public let satP50: Double
    public let satP90: Double
    /// Dunst-Index (0…1, Dark Channel auf der Vorschau).
    public let hazeIndex: Double
    /// Verhältnis obere Drittel-Helligkeit zu unterer Helligkeit (> 1 = heller Himmel).
    public let skyContrast: Double
    /// Robuster linearer RGB-Mittelwert wenig gesättigter Mitteltöne (für Auto-Weißabgleich).
    public let neutralRGB: SIMD3<Float>?
    public let asShotTemperature: Double?
    public let asShotTint: Double?
    public let scene: SceneKind
    public let iso: Double?
    public let exposureTime: Double?
    /// Begriffe der Bilderkennung mit Sicherheit (für Tests und Fehlersuche).
    public var labels: [String: Float] = [:]
    /// Freigestelltes Hauptmotiv; nil, wenn keins gefunden wurde.
    public var subject: Subject?
    /// Dunklere Farbe (unteres Viertel je Kanal, linear) des oberen Bilddrittels: bei Sternaufnahmen der Himmel.
    public var sky: SIMD3<Float>?
}

/// Inhaltsabhängige Automatik für schnelle Bulk-Bearbeitung (Radiant- / ON1-Prinzip).
public enum AutoDevelopEngine {

    /// Analysiert eine bereits dekodierte Vorschau-Textur (linear RGBA16Float) samt EXIF und Vision-Szenenerkennung.
    public static func analyze(_ decoded: DecodedImage, info: PhotoInfo?, context: MetalContext = .shared) -> ImageAnalysis {
        let tex = decoded.texture
        let m = Measurements(tally(pixels(of: tex, context: context), tex.width, tex.height))

        let visionLabels = classifyScene(tex, context: context)
        let subject = findSubject(tex, context: context)
        let scene = detectScene(labels: visionLabels, subject: subject, focalLength: info?.focalLength,
                                iso: info?.iso, exposureTime: info?.exposureTime, p50: m.p50, p95: m.p95, p05: m.p05,
                                satP90: m.satP90, haze: m.hazeIndex, skyContrast: m.skyContrast, warmRatio: m.warmRatio)

        return ImageAnalysis(url: decoded.url, p01: m.p01, p05: m.p05, p50: m.p50, p95: m.p95, p99: m.p99,
                             clipHigh: m.clipHigh, clipLow: m.clipLow,
                             satP50: m.satP50, satP90: m.satP90, hazeIndex: m.hazeIndex, skyContrast: m.skyContrast,
                             neutralRGB: m.neutralRGB, asShotTemperature: decoded.asShotTemperature,
                             asShotTint: decoded.asShotTint, scene: scene, iso: info?.iso,
                             exposureTime: info?.exposureTime, labels: visionLabels,
                             subject: subject, sky: m.sky)
    }

    /// Kopiert die Textur auf shared-Speicher, um sie schnell auf der CPU auszuwerten (512 px ≈ 170k Pixel).
    private static func pixels(of tex: MTLTexture, context: MetalContext) -> [Float16] {
        let w = tex.width, h = tex.height
        let shared = context.makeTexture(w, h, .rgba16Float, storage: .shared)
        let cb = context.queue.makeCommandBuffer()!
        context.encodeCopy(cb, tex, to: shared)
        cb.commit()
        cb.waitUntilCompleted()

        var buf = [Float16](repeating: 0, count: w * h * 4)
        shared.getBytes(&buf, bytesPerRow: w * 8, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return buf
    }

    /// Zähler und Summen über die Stichprobe der Pixel.
    private struct Tally {
        var lumaHist = [Int](repeating: 0, count: 256)
        var satHist = [Int](repeating: 0, count: 101)
        var darkSum = 0.0
        var clipHighCount = 0
        var clipLowCount = 0
        var topLumaSum = 0.0, topCount = 0
        var botLumaSum = 0.0, botCount = 0
        var neutralSum = SIMD3<Double>.zero
        var neutralCount = 0
        var warmPixels = 0
        var skyHist = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        var skyCount = 0
        var sampled = 0

        /// Zählt ein lineares Pixel; `top`: Es liegt im oberen Bilddrittel.
        mutating func add(_ rLin: Double, _ gLin: Double, _ bLin: Double, top: Bool) {
            let r = pow(min(rLin, 1.0), 1.0 / 2.2)
            let g = pow(min(gLin, 1.0), 1.0 / 2.2)
            let b = pow(min(bLin, 1.0), 1.0 / 2.2)

            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let bin = min(255, max(0, Int((luma * 255.0).rounded())))
            lumaHist[bin] += 1

            if luma > 0.98 { clipHighCount += 1 }
            if luma < 0.02 { clipLowCount += 1 }

            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            let sat = mx > 1e-4 ? (mx - mn) / mx : 0.0
            satHist[min(100, max(0, Int((sat * 100.0).rounded())))] += 1

            darkSum += mn
            if top {
                topLumaSum += luma; topCount += 1
                for (c, v) in [r, g, b].enumerated() { skyHist[c][Int((v * 255).rounded())] += 1 }
                skyCount += 1
            }
            else { botLumaSum += luma; botCount += 1 }

            if luma > 0.18 && luma < 0.85 && sat < 0.30 {
                neutralSum += SIMD3(rLin, gLin, bLin)
                neutralCount += 1
            }
            if r > b * 1.25 && luma > 0.25 && sat > 0.25 {
                warmPixels += 1
            }
            sampled += 1
        }
    }

    /// Wertet ein gleichmäßiges Raster von rund 60 000 Pixeln aus.
    private static func tally(_ buf: [Float16], _ w: Int, _ h: Int) -> Tally {
        var t = Tally()
        let topBound = h / 3
        let step = max(1, Int(sqrt(Double(w * h) / 60000.0)))

        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let idx = (y * w + x) * 4
                let rLin = max(0.0, Double(buf[idx]))
                let gLin = max(0.0, Double(buf[idx + 1]))
                let bLin = max(0.0, Double(buf[idx + 2]))
                t.add(rLin, gLin, bLin, top: y < topBound)
            }
        }
        return t
    }

    /// Kennzahlen aus der Zählung.
    private struct Measurements {
        let p01, p05, p50, p95, p99: Double
        let clipHigh, clipLow: Double
        let satP50, satP90: Double
        let hazeIndex, skyContrast, warmRatio: Double
        let neutralRGB, sky: SIMD3<Float>?

        init(_ t: Tally) {
            let total = max(1, t.sampled)
            func percentile(_ hist: [Int], _ p: Double) -> Double {
                let target = Int(Double(total) * p)
                var acc = 0
                for (i, c) in hist.enumerated() {
                    acc += c
                    if acc >= target { return Double(i) / Double(hist.count - 1) }
                }
                return 1.0
            }

            p01 = percentile(t.lumaHist, 0.01)
            p05 = percentile(t.lumaHist, 0.05)
            p50 = percentile(t.lumaHist, 0.50)
            p95 = percentile(t.lumaHist, 0.95)
            p99 = percentile(t.lumaHist, 0.99)
            satP50 = percentile(t.satHist, 0.50)
            satP90 = percentile(t.satHist, 0.90)
            clipHigh = Double(t.clipHighCount) / Double(total)
            clipLow = Double(t.clipLowCount) / Double(total)
            hazeIndex = min(1.0, max(0.0, (t.darkSum / Double(total) - 0.05) / 0.45))
            let topAvg = t.topCount > 0 ? t.topLumaSum / Double(t.topCount) : p50
            let botAvg = t.botCount > 0 ? t.botLumaSum / Double(t.botCount) : p50
            skyContrast = topAvg / max(botAvg, 0.05)
            warmRatio = Double(t.warmPixels) / Double(total)

            neutralRGB = t.neutralCount >= 20
                ? SIMD3<Float>(Float(t.neutralSum.x / Double(t.neutralCount)),
                               Float(t.neutralSum.y / Double(t.neutralCount)),
                               Float(t.neutralSum.z / Double(t.neutralCount)))
                : nil

            /// Unteres Viertel: der Himmel selbst, ohne Milchstraße, Wolken und Sterne.
            func quartile(_ hist: [Int]) -> Float {
                var acc = 0
                let i = hist.firstIndex { acc += $0; return acc * 4 >= t.skyCount } ?? 0
                return Float(pow(Double(i) / 255, 2.2))
            }
            sky = t.skyCount > 0 ? SIMD3(quartile(t.skyHist[0]), quartile(t.skyHist[1]), quartile(t.skyHist[2])) : nil
        }
    }

    /// Schnelle Vision-Szenenklassifikation (lokal auf macOS, keine externen Modelle).
    private static func classifyScene(_ tex: MTLTexture, context: MetalContext) -> [String: Float] {
        classify(context.previewImage(tex, maxSide: 299))
    }

    /// Begriffe für das freigestellte Motiv: Ein Vogel, der nur wenige Prozent des Bildes füllt, kommt in den Begriffen
    /// fürs ganze Bild fast nie vor. Untersucht die größten zusammenhängenden Teile der Motivmaske, je mit etwas Umfeld.
    static func findSubject(_ tex: MTLTexture, context: MetalContext) -> Subject? {
        guard let mask = try? context.subjectMask(tex, maxSide: 2048, moreAnimals: true) else { return nil }
        let m = context.readSmall(mask, maxSide: 256)
        let img = context.previewImage(tex, maxSide: max(tex.width, tex.height))
        let k = CGFloat(img.width) / CGFloat(m.w)
        var out: [String: Float] = [:]
        for b in components(m.data.map { $0.x > 0.5 }, m.w, m.h).prefix(3) {
            let side = max(b.width, b.height) * k * 1.4
            let r = CGRect(x: b.midX * k - side / 2, y: b.midY * k - side / 2, width: side, height: side)
                .intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height)).integral
            guard r.width >= 16, r.height >= 16, let part = img.cropping(to: r) else { continue }
            out.merge(classify(part)) { max($0, $1) }
        }
        let px = context.readSmall(tex, maxSide: 256)
        var weight = 0.0, luma = 0.0
        for y in 0..<m.h {
            for x in 0..<m.w {
                let a = Double(min(max(m.data[y * m.w + x].x, 0), 1))
                let c = px.data[min(y * px.h / m.h, px.h - 1) * px.w + min(x * px.w / m.w, px.w - 1)]
                let lin = 0.2126 * Double(c.x) + 0.7152 * Double(c.y) + 0.0722 * Double(c.z)
                weight += a
                luma += a * pow(min(max(lin, 0), 1), 1 / 2.2)
            }
        }
        guard weight > 0 else { return nil }
        return Subject(area: weight / Double(m.w * m.h), luma: luma / weight, labels: out,
                       mask: context.refineMask(mask, guide: tex))
    }

    /// Rahmen der zusammenhängenden Flächen, größte zuerst.
    static func components(_ on: [Bool], _ w: Int, _ h: Int) -> [CGRect] {
        var seen = on.map { !$0 }
        var found: [(n: Int, r: CGRect)] = []
        for start in on.indices where !seen[start] {
            var stack = [start], n = 0
            var x0 = w, y0 = h, x1 = 0, y1 = 0
            seen[start] = true
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                n += 1
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                    let j = ny * w + nx
                    if !seen[j] { seen[j] = true; stack.append(j) }
                }
            }
            found.append((n, CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)))
        }
        return found.sorted { $0.n > $1.n }.map(\.r)
    }

    private static func classify(_ cg: CGImage) -> [String: Float] {
        let req = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([req])
        var map: [String: Float] = [:]
        for obs in (req.results ?? []) where obs.confidence >= 0.15 {
            map[obs.identifier.lowercased()] = obs.confidence
        }
        return map
    }

    /// Sicherheit eines Begriffs. Verglichen werden ganze Wörter: „sky“ trifft „blue_sky“, aber nicht „husky“,
    /// und „sea“ nicht „seal“.
    static func confidence(_ word: String, in labels: [String: Float]) -> Float {
        let key = word.split(separator: "_")
        return labels.reduce(0) { best, l in
            let parts = l.key.split(separator: "_")
            let hit = parts.count >= key.count
                && (0...(parts.count - key.count)).contains { Array(parts[$0..<($0 + key.count)]) == key }
            return hit ? max(best, l.value) : best
        }
    }

    /// Kein Tier, auch wenn die Freistellung etwas findet.
    private static let notAnimals = ["people", "adult", "child", "moon", "sun", "celestial_body", "vehicle", "aircraft",
                                     "airplane", "helicopter", "watercraft", "boat", "building", "flower"]

    /// Tierfoto? Entweder erkennt Vision ein Tier, oder es wurde mit langem Tele auf ein freigestelltes Motiv
    /// fotografiert, das nichts anderes Bekanntes ist: Kleine Vögel benennt Vision nur etwa in jedem zweiten Bild.
    static func isWildlife(labels: [String: Float], subject: Subject?, focalLength: Double?) -> Bool {
        let whole = confidence("animal", in: labels)
        guard let subject else { return whole >= 0.4 }
        let animal = max(whole, confidence("animal", in: subject.labels))
        let other = notAnimals.map { confidence($0, in: subject.labels) }.max() ?? 0
        let tele = (focalLength ?? 0) >= 300
        // Weidevieh, das in der Landschaft nur ein Punkt ist, macht noch kein Tierfoto.
        // Ohne Tele braucht es mehr Sicherheit: Hagebutten im Raureif gelten sonst als Marienkäfer (0,20).
        if animal >= (tele ? 0.2 : 0.25), animal > other, tele || subject.area >= 0.01 { return true }
        return tele && other < 0.2
    }

    static func detectScene(labels: [String: Float], subject: Subject? = nil, focalLength: Double? = nil,
                            iso: Double?, exposureTime: Double?, p50: Double, p95: Double, p05: Double,
                            satP90: Double, haze: Double, skyContrast: Double, warmRatio: Double) -> SceneKind {
        func has(_ keys: [String], min c: Float = 0.20) -> Bool {
            keys.contains { confidence($0, in: labels) >= c }
        }

        // Tiere zuerst: Hohe ISO im Schatten sähe sonst wie Nacht aus, warmes Gefieder wie Abendlicht. Nur ein
        // erkannter Sonnenuntergang geht vor, damit seine Stimmung bleibt.
        let sunset = has(["sunset", "sunrise", "dusk", "dawn"], min: 0.22)
        if !sunset, isWildlife(labels: labels, subject: subject, focalLength: focalLength) { return .wildlife }

        // Nacht / Sterne: dunkles Bild + hohe ISO oder lange Belichtung oder Vision-Erkennung.
        let highISO = (iso ?? 0) >= 1600
        let longExp = (exposureTime ?? 0) >= 4.0
        if has(["night_sky", "star", "milky_way", "aurora"], min: 0.25) { return .nightSky }
        if p50 < 0.18 && (highISO || longExp) {
            // Dämmerung: aus der Hand belichtet, der Himmel noch blau oder im Abendrot – keine Sternenaufnahme.
            let dusk = (exposureTime ?? 0) < 1
                && (confidence("blue_sky", in: labels) >= 0.4 || has(["sunset", "sunrise", "dusk"], min: 0.15))
            return dusk ? .goldenHour : .nightSky
        }

        // Goldene Stunde / Sonnenuntergang.
        if sunset || (warmRatio > 0.28 && satP90 > 0.45 && p50 < 0.65) {
            return .goldenHour
        }

        // Nebel / stark kontrastarm. Sichtbar blauer Himmel ist kein Nebel, auch wenn heller Sand flau misst.
        let flat = haze > 0.48 && (p95 - p05) < 0.50 && confidence("blue_sky", in: labels) < 0.4
        // Helles, fast farbloses Bild: Raureif, Schnee, Hochnebel.
        let white = haze > 0.8 && satP90 < 0.2 && p50 > 0.7
        if has(["fog", "mist", "haze", "overcast"], min: 0.25) || flat || white {
            return .overcastFog
        }

        // Gegenlicht / sehr heller Himmel über dunklem Vordergrund.
        if skyContrast > 1.75 && p95 > 0.78 && p05 < 0.20 {
            return .highContrast
        }

        // Küste / Meer / Wasser.
        if has(["ocean", "sea", "coast", "beach", "seashore", "wave", "lake", "waterfall", "river"], min: 0.25) {
            return .seascape
        }

        // Allgemeine Landschaft.
        if has(["mountain", "landscape", "valley", "forest", "field", "meadow", "hill", "cliff", "glacier", "canyon", "sky"], min: 0.20) {
            return .landscape
        }

        return .general
    }

    /// Berechnet aus der Bildanalyse und dem gewählten Preset die individuellen `DevelopSettings`.
    public static func developSettings(for a: ImageAnalysis, preset: BulkPreset,
                                       sceneOverride: SceneKind? = nil,
                                       strengthOverride: Double? = nil) -> DevelopSettings {
        let strength = min(max(strengthOverride ?? preset.strength, 0), 1.5)
        let scene = sceneOverride ?? a.scene

        if !preset.adaptive {
            return scaled(preset.baseDevelop, by: strength, tone: preset.tone, color: preset.color, structure: preset.structure)
        }

        let t = Tuning(a: a, preset: preset, scene: scene, strength: strength)
        var v = Sliders()
        v.exposure = exposure(t)
        (v.highlights, v.shadows) = highlightsAndShadows(t)
        (v.whites, v.blacks) = whiteAndBlackPoint(t)
        (v.contrast, v.clarity, v.dehaze) = contrastClarityDehaze(t)
        (v.vibrance, v.saturation) = color(t)

        // Sternenhimmel: Tiefen nicht aufziehen (das macht die Milchstraße flau), sondern Kontrast und Struktur geben.
        // Andere dunkle Aufnahmen (Innenraum, Stadt) behalten die sanften Nachtwerte.
        let starLabels = ["night_sky", "star", "milky_way"]
        let stars = scene == .nightSky && starLabels.contains { confidence($0, in: a.labels) >= 0.25 }
        if stars { tuneForStars(&v, t) }

        var d = combined(v, with: preset.baseDevelop, strength: strength)
        applyWhiteBalance(&d, t)
        if stars { applyStarWhiteBalance(&d, a) }
        applyDetail(&d, t, isWildlifeLook: wildlifeLook(for: a, preset: preset, sceneOverride: sceneOverride) != nil)
        return d
    }

    /// Was alle Regler der Automatik gemeinsam brauchen.
    private struct Tuning {
        let a: ImageAnalysis
        let preset: BulkPreset
        let scene: SceneKind
        let strength: Double

        var toneShift: Double { preset.tone / 100.0 }
        // Der Abendhimmel ist schon farbig: die Farbe des Presets nur halb, sonst wird Rosa kräftig violett gerahmt.
        var colorShift: Double { scene == .goldenHour ? preset.color * 0.5 : preset.color }
        var structShift: Double { preset.structure }
    }

    /// Reglerwerte der Automatik vor dem Mischen mit dem Basis-Preset.
    private struct Sliders {
        var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, whites = 0.0, blacks = 0.0
        var clarity = 0.0, dehaze = 0.0, vibrance = 0.0, saturation = 0.0
    }

    /// Belichtung: P50 sanft Richtung Ziel-Mittelton ziehen, aber Lichter schützen.
    private static func exposure(_ t: Tuning) -> Double {
        let a = t.a, scene = t.scene
        let targetMid: Double = switch scene {
        case .nightSky: 0.26
        case .goldenHour: 0.42
        case .highContrast: 0.44
        case .overcastFog: 0.48
        default: 0.46
        }
        var expDelta = log2(max(targetMid, 0.05) / max(a.p50, 0.05)) * 0.55
        if scene == .wildlife, let s = a.subject {
            // Das Tier bestimmt die Helligkeit, nicht der Hintergrund: Ein Vogel vor hellem Himmel darf nicht dunkler
            // werden, ein Tier im dunklen Wald behält seine Stimmung.
            expDelta = min(max(log2(0.40 / max(s.luma, 0.05)) * 0.5, a.p50 > 0.75 ? 0 : -0.4), 1.2)
        }
        // Lichter-Headroom: nicht weiter aufhellen, wenn P99 schon nahe 1 ist.
        let headroom = max(0.0, (0.97 - a.p99) * 2.2)
        if expDelta > 0 { expDelta = min(expDelta, headroom + 0.15) }
        // Dämmerung (auch die hellsten Stellen dunkel): die Stimmung nicht zum Tag aufhellen.
        if scene == .goldenHour, a.p95 < 0.5 { expDelta = min(expDelta, 0.7) }
        // Helle Bilder (Nebel, Schnee) nur so weit abdunkeln, dass Weiß weiß bleibt.
        if scene != .wildlife, scene == .overcastFog || a.p50 > 0.7 {
            expDelta = max(expDelta, min(0, 2.2 * log2(0.96 / max(a.p99, 0.05))))
        }
        return min(max(expDelta, -1.2), 1.4) + t.toneShift * 0.8
    }

    /// Lichter und Tiefen: aus Dynamikumfang und Himmelskontrast.
    private static func highlightsAndShadows(_ t: Tuning) -> (highlights: Double, shadows: Double) {
        let a = t.a, scene = t.scene
        var highlights = -12.0
        var shadows = 12.0
        if a.p95 > 0.78 || a.clipHigh > 0.01 {
            highlights -= min(45.0, (a.p95 - 0.72) * 140.0 + a.clipHigh * 250.0)
        }
        if a.p05 < 0.22 {
            shadows += min(38.0, (0.24 - a.p05) * 150.0)
        }
        if scene == .highContrast {
            highlights -= 16
            shadows += 14
        } else if scene == .goldenHour {
            highlights -= 14
            // Gegenlicht: je schwärzer der Vordergrund, desto weiter öffnen (stetig), Abend bleibt Abend.
            shadows += 24 * min(max((0.10 - a.p05) / 0.07, 0), 1)
        } else if scene == .nightSky {
            highlights -= 18
            shadows += 12
        } else if scene == .wildlife {
            // Weiße Federn und helles Fell schützen, aber heller Himmel soll hell bleiben und nicht grau werden.
            highlights = max(highlights - 8, a.p50 > 0.75 ? -12 : -30)
        }
        // Nebel hat keine Lichter zu retten: stark zurückgezogen würde er zur grauen Fläche.
        if scene == .overcastFog { highlights = max(highlights, -24) }
        highlights += t.toneShift * 25
        shadows += t.toneShift * 30
        return (highlights, shadows)
    }

    /// Weiß- und Schwarzpunkt (für knackigen Kontrast ohne Absaufen).
    private static func whiteAndBlackPoint(_ t: Tuning) -> (whites: Double, blacks: Double) {
        let a = t.a, scene = t.scene
        let whites = a.p99 < 0.90 ? min(24.0, (0.93 - a.p99) * 90.0) : 0.0
        var blacks = a.p01 > 0.04 ? -min(26.0, (a.p01 - 0.02) * 130.0) : -4.0
        if scene == .nightSky { blacks = min(blacks, -14) }
        // Zu den weit geöffneten Tiefen der Abendbilder den Schwarzpunkt halten.
        if scene == .goldenHour { blacks -= 6 * min(max((0.10 - a.p05) / 0.07, 0), 1) }
        return (whites, blacks)
    }

    /// Kontrast, Klarheit und Dunst.
    private static func contrastClarityDehaze(_ t: Tuning) -> (contrast: Double, clarity: Double, dehaze: Double) {
        let a = t.a
        let dynamicSpan = a.p95 - a.p05
        var contrast = dynamicSpan < 0.58 ? min(22.0, (0.65 - dynamicSpan) * 55.0) : 6.0
        var clarity = 10.0
        var dehaze = a.hazeIndex > 0.20 ? min(22.0, (a.hazeIndex - 0.18) * 40.0) : 0.0
        switch t.scene {
        case .overcastFog:
            // Nebelstimmung erhalten, nur leicht strukturieren.
            dehaze *= 0.35
            contrast = min(contrast, 12)
            clarity = 6
        case .landscape, .seascape:
            clarity += 4
        case .nightSky:
            clarity += 8
            dehaze = max(dehaze, 10)
        case .goldenHour:
            dehaze *= 0.5
        case .wildlife:
            // Struktur bekommt das Tier über seine Ebene; der Hintergrund bleibt weich.
            dehaze *= 0.4
            contrast = min(contrast, 12)
            clarity = 4
        default: break
        }
        contrast += t.structShift * 0.25
        clarity += t.structShift * 0.6
        dehaze += t.structShift * 0.4
        return (contrast, clarity, dehaze)
    }

    /// Farbe: schützt bereits gesättigte Bilder (z. B. Sonnenuntergang).
    private static func color(_ t: Tuning) -> (vibrance: Double, saturation: Double) {
        let a = t.a, scene = t.scene
        var vibrance = a.satP90 < 0.55 ? min(26.0, (0.62 - a.satP90) * 55.0) : 6.0
        var saturation = a.satP50 < 0.20 ? 5.0 : 0.0
        if scene == .goldenHour {
            vibrance = min(vibrance, 14)
            saturation = min(saturation, 2)
        } else if scene == .wildlife {
            vibrance = min(vibrance, 14)
            saturation = 0
        }
        vibrance += t.colorShift * 0.65
        saturation += t.colorShift * 0.25
        return (vibrance, saturation)
    }

    /// Ersetzt für Sternaufnahmen die Werte, die sich nach dem Himmel statt nach dem ganzen Bild richten müssen.
    private static func tuneForStars(_ v: inout Sliders, _ t: Tuning) {
        let a = t.a
        // Die Belichtung richtet sich nach dem Himmel (oberes Drittel), nicht nach dem ganzen Bild: Er soll bei
        // jeder Aufnahme etwa gleich hell werden. Bei dunklem Himmel dunkeln Dunst, Tiefen und Schwarz weniger.
        let sky = a.sky.map { pow(Double(0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z), 1 / 2.2) } ?? a.p50
        let depth = clamp((sky * 255 - 10) / 40, 0, 1)
        // Helle Stellen (Horizontlicht, Milchstraße: P95 des Bildes) begrenzen das Aufhellen.
        let limit = 2.2 * log2(150 / 255 / max(a.p95, 0.05))
        // Abgedunkelt wird nur ein wirklich heller Himmel (Streulicht), sonst verliert die Milchstraße an Kraft.
        let least = 0.1 - 0.9 * clamp((sky - 0.3) / 0.15, 0, 1)
        v.exposure = clamp(min(3 * log2(40 / 255 / max(sky, 0.01)), limit), least, 2) + t.toneShift * 0.8
        v.shadows = -28 * depth + t.toneShift * 30
        v.blacks = -30 * depth
        v.clarity = 42 + t.structShift * 0.6
        v.dehaze = 36 * depth + t.structShift * 0.4
        v.vibrance = 10 + t.colorShift * 0.65
    }

    /// Mischt die Automatik mit dem Basis-Preset (z. B. Ausgleich für flache Kameraprofile oder Film-Look) und skaliert mit `strength`.
    private static func combined(_ v: Sliders, with base: DevelopSettings, strength: Double) -> DevelopSettings {
        var d = DevelopSettings()
        d.exposure = clamp((v.exposure + base.exposure) * strength, -4, 4)
        d.contrast = clamp((v.contrast + base.contrast * 0.6) * strength, -100, 100)
        d.highlights = clamp((v.highlights + base.highlights * 0.5) * strength, -100, 100)
        d.shadows = clamp((v.shadows + base.shadows * 0.5) * strength, -100, 100)
        d.whites = clamp((v.whites + base.whites * 0.5) * strength, -100, 100)
        d.blacks = clamp((v.blacks + base.blacks * 0.5) * strength, -100, 100)
        d.clarity = clamp((v.clarity + base.clarity * 0.5) * strength, -100, 100)
        d.dehaze = clamp((v.dehaze + base.dehaze * 0.5) * strength, -100, 100)
        d.vibrance = clamp((v.vibrance + base.vibrance * 0.5) * strength, -100, 100)
        d.saturation = clamp((v.saturation + base.saturation * 0.5) * strength, -100, 100)
        d.hsl = base.hsl
        d.vignette = base.vignette * strength
        return d
    }

    /// Auto-Weißabgleich (bei Goldener Stunde und Nacht automatisch aus, um Lichtstimmung zu wahren).
    private static func applyWhiteBalance(_ d: inout DevelopSettings, _ t: Tuning) {
        let a = t.a, scene = t.scene, base = t.preset.baseDevelop
        let wbWeight = (scene == .goldenHour || scene == .nightSky) ? 0.0 : t.preset.wbMode.weight * min(t.strength, 1.0)
            * (scene == .wildlife ? 0.5 : 1)   // Wiese und Laub im Hintergrund sind kein Farbstich.
        if wbWeight > 0.01, let rgb = a.neutralRGB {
            let curTemp = a.asShotTemperature ?? 6500
            let curTint = a.asShotTint ?? 0
            if let target = Developer.whiteBalance(for: rgb, current: (curTemp, curTint)) {
                let newTemp = curTemp + (target.temperature - curTemp) * wbWeight
                let newTint = curTint + (target.tint - curTint) * wbWeight
                if abs(newTemp - curTemp) >= 40 || abs(newTint - curTint) >= 2 {
                    d.temperature = clamp(newTemp.rounded(), 2000, 12000)
                    d.tint = clamp(newTint.rounded(), -150, 150)
                }
            }
        } else if let temperature = base.temperature {
            d.temperature = temperature
            d.tint = base.tint
        }
    }

    /// Sternenhimmel: Weißabgleich der Kamera, nur warmes Kunstlicht-Weiß kühler; etwas Magenta gegen den Grünstich.
    private static func applyStarWhiteBalance(_ d: inout DevelopSettings, _ a: ImageAnalysis) {
        if let t = a.asShotTemperature, t > 4500 { d.temperature = 4000 }
        // Tönung gegen den gemessenen Grünstich des Himmels (Grün gegen das Mittel aus Rot und Blau); nach oben
        // begrenzt, damit der Boden nicht magenta wird. Blauer Himmel behält die Untergrenze.
        let g = a.sky.map { c -> Double in
            let v = [c.x, c.y, c.z].map { pow(Double($0), 1 / 2.2) }
            return 2 * v[1] / max(v[0] + v[2], 0.01)
        } ?? 1
        let floor = max(a.asShotTint ?? 0, 7)
        d.tint = min(floor + max(g - 1.02, 0) * 150, max(floor, 25)).rounded()
    }

    /// ISO-abhängige Schärfung und Rauschreduzierung.
    private static func applyDetail(_ d: inout DevelopSettings, _ t: Tuning, isWildlifeLook: Bool) {
        let base = t.preset.baseDevelop
        let iso = t.a.iso ?? 100
        if base.sharpen.amount > 0 {
            d.sharpen = base.sharpen
        } else {
            d.sharpen.amount = iso >= 1600 ? 25 : (iso >= 800 ? 35 : 45)
            d.sharpen.radius = 0.9
            d.sharpen.detail = 28
            d.sharpen.masking = iso >= 1600 ? 65 : 40
        }
        d.sharpen.amount = clamp(d.sharpen.amount * min(max(t.strength, 0.4), 1.2), 0, 150)
        if iso >= 1600 {
            d.noiseReduction = min(75, 25 + (iso - 1600) / 160.0)
        }
        if isWildlifeLook {
            // Die Ebenen schärfen das Tier und entrauschen den Hintergrund; doppelt sähe es überzogen aus.
            d.sharpen.amount *= 0.6
            d.noiseReduction = d.noiseReduction.map { $0 * 0.6 }
        }
    }

    /// Optionale Himmels-Anpassungsebene (wie ON1 Brilliance AI Himmel-Region).
    public static func skyLayer(for a: ImageAnalysis, preset: BulkPreset, sceneOverride: SceneKind? = nil) -> Adjustment? {
        guard preset.optimizeSky else { return nil }
        let scene = sceneOverride ?? a.scene
        guard scene == .landscape || scene == .highContrast || scene == .seascape || scene == .goldenHour else { return nil }
        // Heller Sand oder Schnee macht den Boden so hell wie den Himmel: dann zählt der erkannte blaue Himmel.
        guard a.skyContrast > 1.15 || confidence("blue_sky", in: a.labels) >= 0.4 else { return nil }
        // Dämmerung: nichts zurückzuholen, Abdunkeln und Dunst brächten im glatten Verlauf nur Stufen.
        guard a.p95 > 0.45 else { return nil }
        var layer = Adjustment.layer(filled: true, name: skyLayerName)
        layer.mask.skyEnabled = true
        layer.mask.skyInvert = false
        let s = min(max(preset.strength, 0), 1.2)
        layer.local.exposure = clamp((scene == .highContrast ? -0.35 : -0.18) * s, -1.0, 0)
        layer.local.highlights = clamp(-22 * s, -100, 0)
        layer.local.dehaze = clamp((scene == .goldenHour ? 6 : 12) * s, 0, 100)
        layer.local.saturation = clamp(6 * s, 0, 100)
        return layer
    }

    /// Feste Namen (in Projekten gespeichert, daran wird die Ebene wiedererkannt); übersetzt nur in der Anzeige.
    public static let skyLayerName = "Himmel (Auto)"
    public static let wildlifeLayerName = "Wildlife (Auto)"

    /// Look für Tierfotos: trennt das Tier vom Hintergrund. nil ohne erkanntes Motiv und bei festen Presets.
    public static func wildlifeLook(for a: ImageAnalysis, preset: BulkPreset, sceneOverride: SceneKind? = nil) -> Look? {
        guard preset.adaptive, (sceneOverride ?? a.scene) == .wildlife, a.subject != nil else { return nil }
        let ground = ["land", "plant", "structure", "building"].map { confidence($0, in: a.labels) }.max() ?? 0
        let openSky = confidence("sky", in: a.labels)
        let inSky = (openSky >= 0.6 || a.p50 > 0.8) && max(openSky, 0.6) - ground >= 0.1
        return inSky ? .birdInSky : .naturalWildlife
    }

    /// Bringt die Tier-Ebenen der Automatik auf den Stand von `look` (nil = entfernen). Ein selbst gewählter Look bleibt
    /// unangetastet.
    public static func setWildlife(_ look: Look?, strength: Double, in list: inout [Adjustment]) {
        if let g = list.lookGroup, g.name != wildlifeLayerName { return }
        guard let look else { list.removeLook(); return }
        let g = list.applyLook(look, strength: look.strength * min(max(strength, 0), 1.5) / 0.8)
        if let i = list.firstIndex(where: { $0.id == g.id }) { list[i].name = wildlifeLayerName }
    }

    private static func scaled(_ base: DevelopSettings, by s: Double, tone: Double, color: Double, structure: Double) -> DevelopSettings {
        var d = base
        // Eigene Presets aus früheren Versionen haben keine Rechenart; die Automatik rechnet immer mit der aktuellen.
        d.process = DevelopSettings.currentProcess
        d.exposure = clamp(base.exposure * s + (tone / 100.0) * 0.8, -4, 4)
        d.contrast = clamp(base.contrast * s + structure * 0.25, -100, 100)
        d.highlights = clamp(base.highlights * s + tone * 0.25, -100, 100)
        d.shadows = clamp(base.shadows * s + tone * 0.30, -100, 100)
        d.whites = clamp(base.whites * s, -100, 100)
        d.blacks = clamp(base.blacks * s, -100, 100)
        d.clarity = clamp(base.clarity * s + structure * 0.6, -100, 100)
        d.dehaze = clamp(base.dehaze * s + structure * 0.4, -100, 100)
        d.vibrance = clamp(base.vibrance * s + color * 0.65, -100, 100)
        d.saturation = clamp(base.saturation * s + color * 0.25, -100, 100)
        return d
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }
}
