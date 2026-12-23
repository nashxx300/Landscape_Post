import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

/// Erzeugt die Bildschirmfotos des Handbuchs aus der echten Oberfläche mit gemalten Beispielfotos.
/// Kein Test: läuft nur über `scripts/handbuch-bilder.sh`, das einen leeren Benutzerordner vorgibt.
@MainActor
final class HandbuchBilder: XCTestCase {
    private var out: URL!
    private let base = URL(filePath: "/tmp/Beispielfotos/Madeira 2026", directoryHint: .isDirectory)
    private let size = CGSize(width: 1440, height: 900)

    func testBilder() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HANDBUCH_BILDER"], env["CFFIXED_USER_HOME"] != nil else {
            throw XCTSkip("Nur über scripts/handbuch-bilder.sh")
        }
        out = URL(filePath: path, directoryHint: .isDirectory)
        UserDefaults.standard.set(false, forKey: "sidebar.systemFolders")
        let urls = try makePhotos()

        try await shot("start", browser()) { _ in }

        let b = browser()
        try await shot("hauptfenster", b, crops: [
            "werkzeugleiste": CGRect(x: 0, y: 0, width: 1, height: 0.058),
            "inspektor": CGRect(x: 0.775, y: 0.058, width: 0.225, height: 0.9),
        ]) { _ in
            b.selectSource(.folder(self.base))
            try await Task.sleep(for: .seconds(1.5))
            for (i, u) in urls.enumerated() { b.ratings.setStars([3, 5, 3, 4, 2, 3][i % 6], for: [u], allowAutoAdvance: false) }
            b.selection.select(only: urls[7])
        }
        try await shot("filterleiste-fenster", b, crops: ["filterleiste": CGRect(x: 0.167, y: 0.06, width: 0.625, height: 0.29)], keepFull: false) { _ in
            b.filter.starsFilter = [4, 5]
        }
        b.filter.resetFilters()
        try await shot("zeitleiste-fenster", b, crops: ["zeitleiste": CGRect(x: 0.167, y: 0.06, width: 0.625, height: 0.42)], keepFull: false) { _ in
            b.showTimeline = true
            b.filter.period = b.timeline?.fields.dropFirst().first?.period
        }
        b.showTimeline = false
        try await shot("vergleich", b) { _ in b.selection.selection = Set(urls[6...7]); b.selection.focus = urls[6]; b.showCompare() }
        try await shot("uebersicht", b) { _ in b.showGrid(); b.selection.selection = Set(urls[6...11]); b.showSurvey() }

        let i = browser()
        try await shot("import", i) { _ in
            i.switchWorkspace(.import)
            try await Task.sleep(for: .seconds(0.5))
            i.importer.meta[.event] = "Madeira"
            i.importer.meta.enabled.insert(.event)
            i.importer.settings.primary = "/Fotos/Sitzungen"
            i.importer.settings.stars = IngestSettings.allStars
            i.importer.selectSource(self.base)
        }

        let n = browser()
        try await shot("assistent-fenster", n, crops: ["assistent": CGRect(x: 0.79, y: 0.058, width: 0.21, height: 0.916)], keepFull: false) { _ in
            n.selectSource(.folder(self.base)); try await Task.sleep(for: .seconds(1))
            n.startPhotobookProject()
            n.photobook.projectName = "Madeira 2026"
        }

        // Drei Dichten übereinander in einem Bild.
        let d = browser()
        try await shot("dichte-0", d) { _ in d.selectSource(.folder(self.base)); d.thumbDensity = .allCases[0] }
        for k in 1..<3 { try await shot("dichte-\(k)", d) { _ in d.thumbDensity = .allCases[k] } }
        try stackRows((0..<3).map { "dichte-\($0)" }, rows: CGRect(x: 0.167, y: 0.135, width: 0.625, height: 0.182), as: "dichten")

        let p = browser()
        var store = p.collectionStore
        _ = store.createCurationGroup(name: "Madeira 2026", tiers: [
            .mustHave: Array(urls[0..<12]), .nice: Array(urls[12..<20]), .additional: Array(urls[20..<26]), .rest: Array(urls[26...])])
        p.collectionStore = store
        try await shot("fotobuch", p) { _ in
            p.switchWorkspace(.photobook)
            p.photobook.openProject("Madeira 2026")
            try await Task.sleep(for: .seconds(3))
        }
        try await shot("durchsehen", p) { _ in p.startReview("Madeira 2026"); try await Task.sleep(for: .seconds(1)) }
        p.endReview()

        let e = browser()
        try await shot("export-fenster", e, crops: ["export": CGRect(x: 0.257, y: 0.2, width: 0.486, height: 0.6)], keepFull: false, sheet: true) { _ in
            e.selectSource(.folder(self.base)); try await Task.sleep(for: .seconds(1))
            e.selection.selection = Set(urls[0..<6]); e.requestExport()
        }
        let f = browser()
        try await shot("fotobuch-export-fenster", f, crops: ["fotobuch-export": CGRect(x: 0.347, y: 0.133, width: 0.306, height: 0.733)], keepFull: false, sheet: true) { _ in
            f.selectSource(.folder(self.base)); try await Task.sleep(for: .seconds(1))
            f.curation.exportPhotobook(title: "Madeira 2026 – Must Have", urls: Array(urls[0..<12]))
        }
    }

    private func browser() -> BrowserModel {
        let b = BrowserModel()
        b.persistCollections = { _ in }; b.persistDevelop = { _ in }; b.persistEditVariants = { _ in }
        return b
    }

    // MARK: Aufnahme

    /// Nimmt nur das eigene Fenster (oder dessen Dialog) auf, 1440 Punkte breit.
    private func shot(_ name: String, _ b: BrowserModel, crops: [String: CGRect] = [:], keepFull: Bool = true, sheet: Bool = false,
                      _ prepare: (BrowserModel) async throws -> Void) async throws {
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: PhotoSortBrowserView(browser: b))
        w.setFrame(NSRect(origin: w.frame.origin, size: size), display: true)
        w.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(0.8))
        try await prepare(b)
        try await Task.sleep(for: .seconds(1.5))
        let target = sheet ? try XCTUnwrap(w.attachedSheet, "\(name): kein Dialog offen") : w
        let file = out.appending(path: name + ".png")
        let p = Process()
        p.executableURL = URL(filePath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(target.windowNumber)", file.path]
        try p.run(); p.waitUntilExit()
        if let s = w.attachedSheet { w.endSheet(s) }
        w.close()
        let img = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }, name)
        for (crop, r) in crops {
            let W = CGFloat(img.width), H = CGFloat(img.height)
            let c = try XCTUnwrap(img.cropping(to: CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H).integral))
            try write(c, to: out.appending(path: crop + ".png"), type: .png, maxWidth: min(1440, c.width))
        }
        if !keepFull { try FileManager.default.removeItem(at: file) }
        if keepFull { try write(img, to: file, type: .png, maxWidth: min(1440, img.width)) }
    }

    /// Setzt denselben Ausschnitt mehrerer Aufnahmen untereinander und löscht die Einzelbilder.
    private func stackRows(_ names: [String], rows r: CGRect, as name: String) throws {
        let parts = try names.map { n -> CGImage in
            let u = out.appending(path: n + ".png")
            let img = try XCTUnwrap(CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            let W = CGFloat(img.width), H = CGFloat(img.height)
            return try XCTUnwrap(img.cropping(to: CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H).integral))
        }
        let gap = 12, w = parts[0].width, h = parts.map(\.height).reduce(0, +) + gap * (parts.count - 1)
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var y = h
        for p in parts { y -= p.height; c.draw(p, in: CGRect(x: 0, y: y, width: w, height: p.height)); y -= gap }
        // Erst jetzt löschen: Die Einzelbilder werden beim Zeichnen gelesen.
        for n in names { try FileManager.default.removeItem(at: out.appending(path: n + ".png")) }
        try write(try XCTUnwrap(c.makeImage()), to: out.appending(path: name + ".png"), type: .png, maxWidth: w)
    }

    private func write(_ img: CGImage, to url: URL, type: UTType, maxWidth: Int, props: [CFString: Any] = [:]) throws {
        var image = img
        if img.width > maxWidth {
            let h = Int((Double(img.height) * Double(maxWidth) / Double(img.width)).rounded())
            let c = CGContext(data: nil, width: maxWidth, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .high
            c.draw(img, in: CGRect(x: 0, y: 0, width: maxWidth, height: h))
            image = c.makeImage()!
        }
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(d, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
    }

    // MARK: Beispielfotos

    /// 32 gemalte Landschaften an fünf Tagen; je zwei aufeinanderfolgende ähneln sich.
    private func makePhotos() throws -> [URL] {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let start = DateComponents(calendar: .current, year: 2026, month: 9, day: 12, hour: 8).date!
        return try (0..<32).map { n in
            let u = base.appending(path: String(format: "DSC_%04d.jpg", 101 + n))
            let date = start.addingTimeInterval(Double(n / 7) * 86400 + Double(n % 7) * 5400)
            let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: day.string(from: date), kCGImagePropertyExifFNumber: 8,
                                         kCGImagePropertyExifISOSpeedRatings: [100], kCGImagePropertyExifExposureTime: 0.004,
                                         kCGImagePropertyExifFocalLength: 24]
            try write(landscape(n), to: u, type: .jpeg, maxWidth: 1500, props: [
                kCGImagePropertyExifDictionary: exif,
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Beispiel", kCGImagePropertyTIFFModel: "Kamera"]])
            return u
        }
    }

    private func landscape(_ n: Int) -> CGImage {
        let W = 1500.0, H = 1000.0, scene = n / 2, shift = Double(n % 2) * 60
        let c = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func col(_ h: Double, _ s: Double, _ b: Double) -> CGColor { NSColor(hue: h, saturation: s, brightness: b, alpha: 1).usingColorSpace(.sRGB)!.cgColor }
        // Tageslicht, Abendrot, Morgendunst, Nacht
        let skies = [(0.57, 0.75, 0.85, 0.55, 0.18, 0.98), (0.72, 0.5, 0.45, 0.06, 0.65, 0.98), (0.56, 0.25, 0.75, 0.1, 0.12, 0.96), (0.64, 0.8, 0.22, 0.62, 0.5, 0.5)]
        let s = skies[scene % 4]
        let sky = CGGradient(colorsSpace: nil, colors: [col(s.3, s.4, s.5), col(s.0, s.1, s.2)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: H * 0.35), end: CGPoint(x: 0, y: H), options: .drawsBeforeStartLocation)
        c.setFillColor(col(0.12, scene % 4 == 3 ? 0.05 : 0.3, 1))
        let r = 45.0 + Double(scene % 3) * 15
        c.fillEllipse(in: CGRect(x: 250 + Double((scene * 317) % 900) + shift, y: 640 + Double((scene * 71) % 180), width: 2 * r, height: 2 * r))
        for layer in 0..<4 {
            let k = Double(layer), ground = scene % 3 == 1 ? 0.08 : (scene % 3 == 2 ? 0.33 : 0.6)
            c.setFillColor(col(ground, 0.25 + 0.12 * k, max(0.12, (scene % 4 == 3 ? 0.35 : 0.68) - 0.14 * k)))
            c.move(to: .zero)
            for x in stride(from: 0.0, through: W, by: 6) {
                let t = (x + shift) / W * .pi * 2, q = Double(scene) * 1.7 + k * 2.3
                let y = 440 - 105 * k + 75 * sin(t * (1 + 0.4 * k) + q) + 32 * sin(t * 3.1 + q * 2) + 9 * sin(t * 11 + q)
                c.addLine(to: CGPoint(x: x, y: max(20, y)))
            }
            c.addLine(to: CGPoint(x: W, y: 0)); c.closePath(); c.fillPath()
        }
        if scene % 3 == 0 {
            let sea = CGGradient(colorsSpace: nil, colors: [col(0.53, 0.75, 0.35), col(0.5, 0.5, scene % 4 == 3 ? 0.4 : 0.8)] as CFArray, locations: [0, 1])!
            c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: W, height: 270))
            c.drawLinearGradient(sea, start: .zero, end: CGPoint(x: 0, y: 270), options: []); c.restoreGState()
        }
        return c.makeImage()!
    }
}
