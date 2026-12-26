import AppKit
import Compression
import Foundation
import PhotoSortCore

// Schutz vor präparierten Dateien: Varianten (`.landscape`) und Sessions können von anderen stammen.
// Alles, was aus einer Datei kommt, wird hier in sinnvolle Grenzen gebracht, bevor damit gerechnet wird, und
// Verknüpfungen im Paket führen nie dazu, dass an anderen Orten geschrieben oder gelöscht wird.
// Tests mit den präparierten Dateien: Tests/LandscapeCoreTests/ForeignFilesTests.swift

public enum ForeignFiles {
    /// Größte Kantenlänge einer Metal-Textur.
    static let maxTexture = 16_384
    /// Mehr Ebenen hat keine echte Variante; tausendfach verschachtelte Gruppen würden den Stapelspeicher sprengen.
    static let maxLayers = 1_000

    static func isLink(_ u: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// Echter Unterordner des Pakets zum Schreiben. Liegt dort eine Verknüpfung, wird nur sie entfernt, nicht ihr Ziel.
    static func writableFolder(_ name: String, in package: URL) throws -> URL {
        let dir = package.appendingPathComponent(name)
        if isLink(dir) { try FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Schreibt eine Datei des Pakets. Ohne das Entfernen würde durch eine Verknüpfung hindurch die fremde Datei überschrieben.
    static func write(_ data: Data, to u: URL) throws {
        if isLink(u) { try FileManager.default.removeItem(at: u) }
        try data.write(to: u, options: .atomic)
    }

    /// Entpackt genau `count` Bytes, sonst nil. Der Speicher richtet sich nach der erwarteten Größe, nicht nach der Datei.
    static func unpack(_ packed: Data, count: Int) -> Data? {
        guard count > 0, !packed.isEmpty else { return nil }
        var out = Data(count: count)
        let n = out.withUnsafeMutableBytes { (d: UnsafeMutableRawBufferPointer) in
            packed.withUnsafeBytes { (s: UnsafeRawBufferPointer) in
                compression_decode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, count,
                                          s.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_LZFSE)
            }
        }
        return n == count ? out : nil
    }

    /// Gewöhnlicher Ordner, den der Finder nur anzeigt. Programme und andere Pakete sind auch Ordner, würden aber gestartet.
    public static func isPlainFolder(_ u: URL) -> Bool {
        let r = u.resolvingSymlinksInPath()
        guard let v = try? r.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return v.isDirectory == true && v.isPackage != true && !NSWorkspace.shared.isFilePackage(atPath: r.path)
    }
}

// MARK: - Werte in Grenzen halten

private extension Double {
    mutating func clamp(_ lo: Double, _ hi: Double) { self = isFinite ? Swift.min(Swift.max(self, lo), hi) : Swift.min(Swift.max(0, lo), hi) }
}

private extension Int {
    mutating func clamp(_ lo: Int, _ hi: Int) { self = Swift.min(Swift.max(self, lo), hi) }
}

private extension Array where Element == Double {
    /// Feste Länge; bei falscher Länge gilt die Vorgabe.
    mutating func fix(_ fallback: [Double], _ lo: Double, _ hi: Double) {
        if count != fallback.count { self = fallback }
        for i in indices { self[i].clamp(lo, hi) }
    }
}

private func fixMatrix(_ m: inout [Float]) {
    if m.count != 9 || !m.allSatisfy({ $0.isFinite && abs($0) < 1e6 }) { m = Layer.identity }
}

extension Curves {
    mutating func sanitize() {
        if points.count != 4 { points = Curves().points }
        for c in points.indices {
            points[c] = points[c].filter { $0.count == 2 }.prefix(256).map { $0.map { min(max($0, 0), 1) } }
            if points[c].count < 2 { points[c] = [[0, 0], [1, 1]] }
        }
    }
}

extension DevelopSettings.HSL {
    mutating func sanitize() {
        let zero = [Double](repeating: 0, count: 8)
        hue.fix(zero, -200, 200); saturation.fix(zero, -200, 200); luminance.fix(zero, -200, 200)
    }
}

extension DevelopSettings.Sharpen {
    mutating func sanitize() {
        amount.clamp(0, 500); radius.clamp(0, 20); detail.clamp(0, 100); masking.clamp(0, 100)
    }
}

extension DevelopSettings {
    mutating func sanitize() {
        temperature?.clamp(500, 100_000); tint?.clamp(-1_000, 1_000)
        exposure.clamp(-20, 20)
        for k: WritableKeyPath<DevelopSettings, Double> in [\.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.clarity,
                                                            \.dehaze, \.vibrance, \.saturation, \.vignette] { self[keyPath: k].clamp(-200, 200) }
        noiseReduction?.clamp(0, 100)
        hsl.sanitize(); sharpen.sanitize()
    }
}

extension LocalSettings {
    mutating func sanitize() {
        exposure.clamp(-20, 20)
        for k: WritableKeyPath<LocalSettings, Double> in [\.contrast, \.highlights, \.shadows, \.whites, \.blacks, \.temperature, \.tint,
                                                          \.clarity, \.dehaze, \.vibrance, \.saturation] { self[keyPath: k].clamp(-200, 200) }
        noise.clamp(0, 100); colorNoise.clamp(0, 100)
        hsl.sanitize(); sharpen.sanitize()
    }
}

extension BlendIf {
    mutating func sanitize() {
        thisLayer.fix(Self.open, 0, 255); underlying.fix(Self.open, 0, 255)
        if thisRGB.count != 3 { thisRGB = BlendIf().thisRGB }
        if underRGB.count != 3 { underRGB = BlendIf().underRGB }
        for i in 0..<3 { thisRGB[i].fix(Self.open, 0, 255); underRGB[i].fix(Self.open, 0, 255) }
    }
}

extension AdjustMask {
    mutating func sanitize() {
        for k: WritableKeyPath<AdjustMask, Double> in [\.centerX, \.centerY, \.startX, \.startY, \.endX, \.endY] { self[keyPath: k].clamp(-100, 100) }
        radiusX.clamp(0, 100); radiusY.clamp(0, 100)
        angle.clamp(-3_600, 3_600); hue.clamp(-3_600, 3_600); hueWidth.clamp(0, 360)
        for k: WritableKeyPath<AdjustMask, Double> in [\.feather, \.lumLow, \.lumHigh, \.lumSmooth, \.density] { self[keyPath: k].clamp(0, 100) }
        depthBlack.clamp(0, 255); depthWhite.clamp(0, 255)
    }
}

extension RepairStroke {
    /// false = nicht brauchbar.
    mutating func sanitize() -> Bool {
        points = points.filter { $0.count == 2 && $0.allSatisfy { abs($0) <= 10 } }
        radius.clamp(0, 20_000)
        offset.fix([0, 0], -10, 10)
        variant?.clamp(0, 10_000)
        expand?.clamp(-1_000, 1_000)
        if let f = fill, !f.isPending, !f.isPlausible { fill = nil }
        return !points.isEmpty || maskData != nil
    }
}

extension Adjustment {
    mutating func sanitize() {
        opacity.clamp(0, 1)
        blendIf.sanitize(); mask.sanitize(); local.sanitize(); curves.sanitize()
        let zero = [0.0, 0, 0]
        colorBalance.shadows.fix(zero, -200, 200); colorBalance.midtones.fix(zero, -200, 200); colorBalance.highlights.fix(zero, -200, 200)
        levels.inBlack.clamp(0, 255); levels.inWhite.clamp(0, 255); levels.gamma.clamp(0.01, 100)
        levels.outBlack.clamp(0, 255); levels.outWhite.clamp(0, 255)
        glow.centerX.clamp(-100, 100); glow.centerY.clamp(-100, 100); glow.size.clamp(0.0001, 10); glow.spread.clamp(1, 100)
        glow.count.clamp(1, 32)
        glow.color.fix(Glow().color, 0, 100)
        fillColor.fix(zero, 0, 100)
        repairs = repairs.compactMap { var s = $0; return s.sanitize() ? s : nil }
        stars.blur.clamp(0, 1_000); stars.noise.clamp(0, 100); stars.threshold.clamp(0, 1_000); stars.boost.clamp(-200, 200)
        skyBackground.strength.clamp(0, 100); skyBackground.neutral.clamp(0, 100); skyBackground.degree.clamp(1, 3)
        starReduce.amount.clamp(0, 100); starReduce.size.clamp(0.1, 50); starReduce.threshold.clamp(0, 1_000)
        hueSat.hue.clamp(-360, 360); hueSat.saturation.clamp(-100, 100); hueSat.lightness.clamp(-100, 100)
        blackWhite.weights.fix(BlackWhite().weights, -1_000, 1_000)
        if gradientMap.colors.count != 3 { gradientMap.colors = GradientMap().colors }
        for i in 0..<3 { gradientMap.colors[i].fix(zero, 0, 100) }
        gradientMap.midpoint.clamp(1, 99)
    }
}

extension Layer {
    mutating func sanitize() {
        opacity.clamp(0, 1)
        fixMatrix(&matrix)
        nudge.fix([0, 0], -1e5, 1e5)
        curves?.sanitize()
        curveRange?.fix(BlendIf.open, 0, 255)
        blendIf?.sanitize()
        if var a = maskAdjust {
            a.black.clamp(0, 255); a.white.clamp(0, 255); a.density.clamp(0, 100); a.choke.clamp(-500, 500); a.feather.clamp(0, 2_000)
            maskAdjust = a
        }
        if let w = localWarp {
            let ok = (2...4_096).contains(w.cols) && (2...4_096).contains(w.rows)
                && w.dx.count == w.cols * w.rows && w.dy.count == w.dx.count
                && w.dx.allSatisfy { abs($0) < 100 } && w.dy.allSatisfy { abs($0) < 100 }
            if !ok { localWarp = nil }
        }
        // `isValid` prüft Größe (ohne Überlauf), Länge und Werte.
        if let w = meshWarp, !w.isValid { meshWarp = nil }
        if var s = stack {
            for i in s.members.indices { fixMatrix(&s.members[i].matrix) }
            stack = s
        }
        if var p = pano {
            for i in p.members.indices { fixMatrix(&p.members[i].rotation) }
            p.focal.clamp(0.01, 1_000)
            p.minX.clamp(-7, 7); p.maxX.clamp(-7, 7); p.minY.clamp(-7, 7); p.maxY.clamp(-7, 7)
            pano = p.members.isEmpty || p.maxX - p.minX < 1e-6 || p.maxY - p.minY < 1e-6 ? nil : p
        }
        if var m = manual {
            m.dx.clamp(-1e6, 1e6); m.dy.clamp(-1e6, 1e6); m.rotation.clamp(-3_600, 3_600); m.scale.clamp(0.001, 1_000)
            m.corners.fix([Double](repeating: 0, count: 8), -1e6, 1e6)
            m.points = m.points.filter { $0.count == 4 && $0.allSatisfy { abs($0) < 1e6 } }
            manual = m
        }
    }
}

extension PhotoInfo {
    mutating func sanitize() {
        // Nur Dateien auf dem Mac: Eine Internetadresse würde beim Öffnen abgerufen.
        if !url.isFileURL { url = URL(fileURLWithPath: "/fehlt/" + (url.lastPathComponent.isEmpty ? "Foto" : url.lastPathComponent)) }
        width.clamp(0, 1_000_000); height.clamp(0, 1_000_000)
        exposureTime?.clamp(1e-7, 1e7)
        fNumber?.clamp(0, 1e5); iso?.clamp(0, 1e9); exposureBias?.clamp(-100, 100)
        focalLength?.clamp(0, 1e6); focalLength35?.clamp(0, 1e6); duration?.clamp(0, 1e9)
    }
}

extension Project {
    /// Nach dem Lesen aus einer Datei: Listen in richtiger Länge, Zahlen in sinnvollen Grenzen.
    mutating func sanitize() throws {
        guard ([adjustments.count, layers.count, frames.count] + frames.map(\.adjustments.count)).allSatisfy({ $0 <= ForeignFiles.maxLayers })
        else { throw LPError.message(tr("Die Variante ist beschädigt: zu viele Ebenen")) }
        develop.sanitize()
        for i in frames.indices {
            frames[i].info.sanitize()
            frames[i].adjust.exposure.clamp(-20, 20); frames[i].adjust.highlights.clamp(-200, 200); frames[i].adjust.shadows.clamp(-200, 200)
            frames[i].adjust.whites.clamp(-200, 200); frames[i].adjust.blacks.clamp(-200, 200)
        }
        let known = Set(frames.map(\.id))
        layers.removeAll { !known.contains($0.frameID) }
        for i in layers.indices { layers[i].sanitize() }
        if var c = crop {
            c.x.clamp(-4, 4); c.y.clamp(-4, 4); c.width.clamp(0.0001, 4); c.height.clamp(0.0001, 4); c.angle?.clamp(-360, 360)
            crop = c
        }
        timeBlend.angleDegrees.clamp(-3_600, 3_600); timeBlend.feather.clamp(0, 100)
        timeBlend.gapWidth.clamp(0, 1_000); timeBlend.nightLightsIntensity.clamp(0, 100)
    }
}
