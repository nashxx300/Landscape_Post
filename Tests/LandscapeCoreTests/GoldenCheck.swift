import XCTest

/// Vergleicht ein Ergebnis mit dem aufgezeichneten Sollwert (Float-Werte in Base64).
///
/// Ohne Angabe gilt 0,0001: So genau rechnet der Mac, auf dem aufgezeichnet wurde. Andere Grafikkarten runden anders, dort
/// erlaubt `LP_GOLDEN_TOLERANCE=0.005` etwa eine von 256 Helligkeitsstufen. `gpuDependent` nennt Rechnungen, bei denen
/// einzelne Bildpunkte je Grafikkarte verschieden ausfallen; mit Toleranz zählt für sie das Mittel aller Werte.
func checkGolden(_ got: [Float], _ recorded: String?, _ name: String, gpuDependent: Set<String> = [],
                 file: StaticString = #filePath, line: UInt = #line) throws {
    let data = try XCTUnwrap(recorded.flatMap { Data(base64Encoded: $0) }, "Sollwert fehlt: \(name)", file: file, line: line)
    let want = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    guard want.count == got.count, !got.isEmpty else {
        return XCTFail("\(name): \(got.count) statt \(want.count) Werte", file: file, line: line)
    }
    let off = zip(want, got).map { abs($0 - $1) }
    let largest = off.max() ?? 0
    let mean = off.reduce(0, +) / Float(off.count)
    let tolerance = ProcessInfo.processInfo.environment["LP_GOLDEN_TOLERANCE"].flatMap(Float.init)
    let measured = tolerance != nil && gpuDependent.contains(name) ? mean : largest
    XCTAssertLessThanOrEqual(measured, tolerance ?? 1e-4,
                             "\(name): größte Abweichung \(largest) bei Wert \(off.firstIndex(of: largest) ?? 0), Mittel \(mean)",
                             file: file, line: line)
}
