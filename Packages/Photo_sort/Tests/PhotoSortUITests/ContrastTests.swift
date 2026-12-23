import XCTest

/// WCAG-Kontrast der Text-Tokens auf den Flächen-Tokens (Hex-Werte aus `Design/DK.swift`).
/// Text-Tokens sind `Color.primary` mit Deckkraft: im dunklen Modus Weiß, im hellen Schwarz,
/// über die Fläche gemischt. Bei Änderungen an den Tokens hier nachziehen.
final class ContrastTests: XCTestCase {
    typealias RGB = (r: Double, g: Double, b: Double)

    private func rgb(_ hex: UInt32) -> RGB {
        (Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF))
    }
    private func linear(_ c: Double) -> Double {
        let v = c / 255
        return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    private func luminance(_ c: RGB) -> Double { 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b) }
    private func mix(_ fg: RGB, _ a: Double, over bg: RGB) -> RGB {
        (fg.r * a + bg.r * (1 - a), fg.g * a + bg.g * (1 - a), fg.b * a + bg.b * (1 - a))
    }
    private func ratio(_ a: RGB, _ b: RGB) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private let darkSurfaces: [(String, UInt32)] = [("canvas", 0x1B1B1C), ("panel", 0x232325), ("raised", 0x2C2C2F),
                                                    ("hover", 0x353539), ("sunken", 0x161617)]
    private let lightSurfaces: [(String, UInt32)] = [("canvas", 0x6E6E70), ("panel", 0xECECEE), ("raised", 0xFFFFFF),
                                                     ("hover", 0xE2E2E6), ("sunken", 0xDCDCE0)]
    private let textTokens: [(String, Double)] = [("primär", 0.92), ("sekundär", 0.62), ("tertiär", 0.58)]

    private func table(_ name: String, fg: RGB, surfaces: [(String, UInt32)]) -> [(surface: String, token: String, ratio: Double)] {
        var out: [(String, String, Double)] = []
        for (s, hex) in surfaces {
            let bg = rgb(hex)
            for (t, a) in textTokens {
                out.append((s, t, ratio(mix(fg, a, over: bg), bg)))
            }
        }
        print("Kontrast \(name):")
        for r in out { print(String(format: "  %@ auf %@: %.2f : 1", r.1, r.0, r.2)) }
        return out
    }

    /// Alle Text-Tokens müssen auf den Bedienflächen (Panel, Raised, Hover, Sunken) mindestens 4,5 : 1 erreichen.
    func testTextTokensOnUISurfaces() {
        let dark = table("dunkel", fg: (255, 255, 255), surfaces: darkSurfaces)
        let light = table("hell", fg: (0, 0, 0), surfaces: lightSurfaces)
        for r in dark + light where r.surface != "canvas" {
            XCTAssertGreaterThanOrEqual(r.ratio, 4.5, "\(r.token) auf \(r.surface): \(r.ratio)")
        }
    }

    /// Die Fotofläche (Lupe, Vergleich) trägt nur Weiß (`Text.onPhoto`) mit Scrim; Weiß auf dem hellen
    /// Canvas (0x6E6E70) bleibt ≥ 4,5 : 1.
    func testOnPhotoTextOnCanvas() {
        let white: RGB = (255, 255, 255)
        for (name, hex) in [("dunkel", UInt32(0x1B1B1C)), ("hell", UInt32(0x6E6E70))] {
            let r = ratio(white, rgb(hex))
            print(String(format: "Weiß auf Canvas %@: %.2f : 1", name, r))
            XCTAssertGreaterThanOrEqual(r, 4.5, "onPhoto auf Canvas \(name)")
        }
    }
}
