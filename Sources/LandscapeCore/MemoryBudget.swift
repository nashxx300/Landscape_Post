import Foundation

/// Speicherbudget aus dem vorhandenen RAM statt fester Arbeitsauflösung (Konzept 3.5): auf einem Mac mit 64 GB
/// bleibt es bei 4096 px, mit 8 GB werden große Stapel kleiner gerechnet.
public enum MemoryBudget {
    /// RAM in Bytes. Zum Testen schwächerer Geräte: Umgebungsvariable `LP_MEMORY_GB` oder Einstellung `LPMemoryGB`.
    public static var physical: UInt64 {
        if let s = ProcessInfo.processInfo.environment["LP_MEMORY_GB"], let gb = Double(s), gb > 0 {
            return UInt64(gb * 1_073_741_824)
        }
        let gb = UserDefaults.standard.double(forKey: "LPMemoryGB")
        return gb > 0 ? UInt64(gb * 1_073_741_824) : ProcessInfo.processInfo.physicalMemory
    }

    /// Anteil für Bilddaten; der Rest bleibt für System, andere Programme und Metal-Zwischenspeicher.
    public static var bytes: UInt64 { physical / 10 * 4 }

    /// Größte Arbeitsauflösung (lange Seite), bei der Aufnahmen, Ebenen und Puffer ins Budget passen.
    /// Je Aufnahme ≈ 20 B/px (Bild + Helligkeitspyramide, beim Aufbau zusätzlich entwickelt), je Ebene ≈ 10 B/px
    /// (ausgerichtet + Maske), dazu ≈ 96 B/px feste Puffer (Composite, Ansichten, Station 4). Gemessen: 5 Aufnahmen
    /// bei 4096 px → Spitze 2,95 GB, Schätzung 2,75 GB.
    public static func workSide(frames: Int, layers: Int? = nil, aspect: Double = 2.0 / 3.0,
                                maxSide: Int = 4096, minSide: Int = 1600) -> Int {
        let perPixel = 20.0 * Double(max(frames, 1)) + 10.0 * Double(layers ?? frames) + 96
        let pixels = Double(bytes) / perPixel
        let side = (pixels / max(aspect, 0.1)).squareRoot()
        let rounded = Int(side / 256) * 256
        return min(maxSide, max(minSide, rounded))
    }

    public static func workSide(for p: Project) -> Int {
        let used = p.frames.filter { $0.role != .unused }.count
        let stacks = p.layers.filter { $0.stack != nil }.count
        let layers = p.layers.isEmpty ? used : p.layers.count
        return workSide(frames: used, layers: max(layers - stacks, 1))
    }
}
