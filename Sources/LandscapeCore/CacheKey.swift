import Foundation

/// Schlüssel der Zwischenspeicher: Derselbe Stand ergibt denselben Schlüssel, jede Änderung einen neuen.
extension Hasher {
    /// Nimmt jedes Byte auf. `combine(data)` genügt nicht: Unter macOS 26 beachtet der Hash von `Data` nur die Länge und die
    /// ersten 80 Bytes. Ein Regler, der von 20 auf 30 geht, ändert daran nichts, und es käme das alte Bild.
    mutating func combine(allBytes data: Data?) {
        combine(data?.count)
        data?.withUnsafeBytes { combine(bytes: $0) }
    }

    /// Nimmt alle gespeicherten Einstellungen auf, in fester Reihenfolge (`JSONEncoder` ordnet ohne `.sortedKeys` zufällig).
    mutating func combine(settings value: some Encodable) {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        combine(allBytes: try? e.encode(value))
    }
}
