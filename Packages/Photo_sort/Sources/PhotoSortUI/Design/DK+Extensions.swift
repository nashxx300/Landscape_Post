import SwiftUI

/// Ergänzende Tokens für die Komponentenbibliothek (fehlten in `DK.swift`).
/// Bei der Integration in `DK.swift` übernehmen und diese Datei löschen.
extension DK {
    /// Feste Maße von Bedienelementen (Spezifikation Kap. 4/5).
    public enum Size {
        public static let sidebarRow = 26.0
        public static let sidebarIndent = 14.0
        public static let chip = 22.0
        public static let panelHeader = 28.0
        public static let icon = 16.0
        public static let chevron = 10.0
        public static let dot = 5.0
        public static let swatch = 16.0
        public static let tierSegment = 28.0
        public static let histogram = 64.0
        public static let sliderTrack = 3.0
        public static let sliderThumb = 12.0
        public static let valueField = 56.0
        public static let tierBar = 4.0
        public static let sheetWidth = 440.0
        public static let sheetMediumWidth = 560.0
        /// Breiter Arbeitsdialog (Import).
        public static let sheetWideMinWidth = 980.0
        public static let sheetWideWidth = 1100.0
        public static let sheetWideMinHeight = 640.0
        public static let sheetWideHeight = 740.0
        /// Spalte mit Optionen (Import-Inspektor, Import-Dialog).
        public static let optionsColumn = 350.0
        public static let border = 1.0
        public static let borderThick = 2.0
        public static let emptyIcon = 40.0
    }

    /// Linienstärke bei „Kontrast erhöhen“: Rahmen und Fokusringe werden kräftiger.
    public static func line(_ base: Double, _ contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? base + 1 : base
    }

    /// Deckkraft-Stufen für Zustände.
    public enum Opacity {
        public static let disabled = 0.4
        /// Anzeige „gemischt“ (Mehrfachauswahl mit verschiedenen Werten).
        public static let mixed = 0.5
        public static let skeleton = 0.6
    }

    /// Kanalfarben des Histogramms.
    public enum Histogram {
        public static let red    = Color(hex: 0xE5484D)
        public static let green  = Color(hex: 0x46A758)
        public static let blue   = Color(hex: 0x3E8AF7)
        public static let luma   = Color.primary.opacity(0.55)
    }

    /// Strichmuster für gestrichelte Drop-Ziele.
    public enum Dash {
        public static let drop: [CGFloat] = [4, 3]
    }
}

extension DK.Feedback {
    public static let infoFill  = DK.State.tintFill(info)
    public static let errorFill = DK.State.tintFill(error)
}
