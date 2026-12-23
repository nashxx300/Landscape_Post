import SwiftUI
import PhotoSortCore

/// Design-Tokens („Design Kit“) – einzige Quelle für Farben, Schriften, Abstände, Radien und Animationen.
/// Außerhalb von `Design/` sind feste `.system(size:)`, `Color(red:)`, `Color.red` usw. verboten (`scripts/check-design.sh`).
public enum DK {

    // MARK: Flächen – (dunkel, hell)
    public enum Surface {
        /// Fotofläche, neutral (Lupe, Vergleich).
        public static let canvas = Color.dynamic(dark: 0x1B1B1C, light: 0x6E6E70)
        public static let panel  = Color.dynamic(dark: 0x232325, light: 0xECECEE)
        public static let raised = Color.dynamic(dark: 0x2C2C2F, light: 0xFFFFFF)
        public static let hover  = Color.dynamic(dark: 0x353539, light: 0xE2E2E6)
        /// Eingabefelder, Histogramm, Platzhalter.
        public static let sunken = Color.dynamic(dark: 0x161617, light: 0xDCDCE0)
    }

    // MARK: Text
    public enum Text {
        public static let primary   = Color.primary.opacity(0.92)
        public static let secondary = Color.primary.opacity(0.62)
        /// Mindestens 0,58, sonst unter 4,5 : 1 im hellen Modus auf `Surface.hover`/`sunken` (ContrastTests).
        public static let tertiary  = Color.primary.opacity(0.58)
        /// Overlays auf Fotos – immer zusammen mit Scrim.
        public static let onPhoto   = Color.white
    }

    // MARK: Linien
    public enum Line {
        public static let separator = Color.primary.opacity(0.08)
        public static let strong    = Color.primary.opacity(0.16)
    }

    // MARK: Zustände
    public enum State {
        public static let accent       = Color.accentColor
        public static let selectedFill = Color.accentColor.opacity(0.16)
        /// Tastaturfokus (im hellen Modus schwarz).
        public static let focusRing    = Color.dynamic(dark: 0xFFFFFF, light: 0x000000)
        public static let dropTarget   = Color.accentColor.opacity(0.28)
        public static let marqueeFill  = Color.accentColor.opacity(0.12)
        /// Verlauf unter Overlays auf Fotos.
        public static let scrim = LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)],
                                                 startPoint: .center, endPoint: .bottom)
        /// Flächiger Scrim hinter Overlays (Badges, Kapseln) auf Fotos.
        public static let scrimSolid = Color.black.opacity(0.65)
        /// Deckkraft abgelehnter Fotos.
        public static let rejectedDim = 0.40
        /// Deckkraft bereits verarbeiteter/importierter Fotos (weniger stark als abgelehnt).
        public static let dimmed = 0.45
        /// Kräftigerer Scrim für kleine Badges auf Fotos.
        public static let scrimStrong = Color.black.opacity(0.75)
        /// Halbtransparente Füllung in einer Signalfarbe (Pills, aktive Filter).
        public static func tintFill(_ c: Color) -> Color { c.opacity(0.22) }
    }

    // MARK: Bewertung
    public enum Rating {
        public static let star      = Color.white.opacity(0.92)
        public static let starEmpty = Color.white.opacity(0.28)
        /// Sterne auf Flächen ohne Foto-Hintergrund (Info-Leisten, Listen): folgen dem Modus.
        public static let starOnPanel      = Color.primary.opacity(0.92)
        public static let starEmptyOnPanel = Color.primary.opacity(0.28)
    }

    // MARK: Farbetiketten (übliche englische Namen)
    public enum Label {
        public static let red    = Color(hex: 0xE5484D)
        public static let yellow = Color(hex: 0xF5D90A)
        public static let green  = Color(hex: 0x46A758)
        public static let blue   = Color(hex: 0x3E63DD)   // Indigo, bewusst abgesetzt von der Akzentfarbe
        public static let purple = Color(hex: 0x8E4EC6)

        /// Deutsche Namen in Anzeigereihenfolge.
        public static let names = ["Rot", "Gelb", "Grün", "Blau", "Lila"]

        /// Farbe zu einem deutschen Etikett-Namen („Rot“ … „Lila“); `nil` bei unbekannt/leer.
        public static func color(named name: String?) -> Color? {
            switch name {
            case "Rot": red
            case "Gelb": yellow
            case "Grün": green
            case "Blau": blue
            case "Lila": purple
            default: nil
            }
        }
    }

    // MARK: Fotobuch-Stufen: eigene Farbe + Symbol
    public enum Tier {
        public static func color(_ t: CurationTier) -> Color {
            switch t {
            case .mustHave:   Color(hex: 0xE0A526)
            case .nice:       Color(hex: 0x3BA7A0)
            case .additional: Color(hex: 0x8C93A8)
            case .rest:       DK.Text.tertiary
            }
        }
        public static func symbol(_ t: CurationTier) -> String {
            switch t {
            case .mustHave: "diamond.fill"
            case .nice: "circle.fill"
            case .additional: "triangle.fill"
            case .rest: "circle"
            }
        }
        public static func short(_ t: CurationTier) -> String {
            switch t {
            case .mustHave: "MH"
            case .nice: "N"
            case .additional: "A"
            case .rest: "R"
            }
        }
    }

    // MARK: Rückmeldung
    public enum Feedback {
        public static let success = Color.green
        public static let warning = Color.orange
        public static let error   = Color.red
        public static let info    = Color.accentColor
        public static let warningFill  = Color.orange.opacity(0.16)
        public static let warningSolid = Color.orange.opacity(0.9)
    }

    // MARK: Schrift – nur diese fünf (Untergrenze 11 pt)
    public enum Font {
        public static let title   = SwiftUI.Font.title3.weight(.semibold)
        /// Abschnittskopf; zusätzlich `.textCase(.uppercase).tracking(0.5)` (siehe `DKSectionHeader`).
        public static let section = SwiftUI.Font.subheadline.weight(.semibold)
        public static let body    = SwiftUI.Font.body
        public static let meta    = SwiftUI.Font.callout.monospacedDigit()
        /// Kleinste erlaubte Schrift: 11 pt (`.caption` wäre auf macOS nur 10 pt).
        public static let micro   = SwiftUI.Font.system(size: 11).monospacedDigit()
    }

    // MARK: Raster
    public enum Space {
        public static let xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 32.0
    }
    public enum Radius {
        public static let thumb = 3.0, control = 6.0, card = 10.0, sheet = 14.0
    }

    // MARK: Bewegung
    public enum Motion {
        /// Hover, Auf-/Zuklappen.
        public static let fast   = Animation.easeOut(duration: 0.15)
        /// Arbeitsbereich, Inspektor.
        public static let medium = Animation.easeOut(duration: 0.25)
        /// Bei `accessibilityReduceMotion` (`@Environment(\.accessibilityReduceMotion)`):
        /// `reduced` statt `fast`/`medium` und `.opacity` statt `.move`/`.scale` verwenden.
        public static let reduced = Animation.linear(duration: 0.1)

        public static func fast(reduce: Bool) -> Animation { reduce ? reduced : fast }
        public static func medium(reduce: Bool) -> Animation { reduce ? reduced : medium }
    }
}
