import SwiftUI

/// Maße des Fenstergerüsts (Spez. Kap. 4). Ergänzt `DK` um feste Höhen/Breiten der Hülle.
public enum DKShell {
    public static let filterBarHeight = 32.0
    public static let statusBarHeight = 24.0

    public static let sidebarWidth = (min: 200.0, ideal: 240.0, max: 360.0)
    public static let inspectorWidth = (min: 280.0, ideal: 300.0, max: 400.0)
    /// Inspektor im Arbeitsbereich Import (Optionsformular mit Metadatenfeldern braucht mehr Platz).
    public static let importInspectorWidth = (min: 340.0, ideal: 380.0, max: 480.0)

    /// Miniaturgröße im Raster (Regler in der Statusleiste).
    public static let thumbRange: ClosedRange<Double> = 120...320
    public static let thumbStep = 20.0
    public static let thumbSliderWidth = 120.0

    /// Anzeigedauer eines Toasts in Sekunden.
    public static let toastDuration = 4.0
    /// Durchmesser der Etikett-Punkte in der Filterleiste.
    public static let labelDot = 12.0
}
