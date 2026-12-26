import CoreImage
import Foundation
import LandscapeCore
import Metal

// Hilfen, die mehrere Befehle brauchen.

let ctx = MetalContext.shared
var usage: String { CommandTable.usage }

func url(_ s: String) -> URL { URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

func createFolder(_ dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
}

/// Zahl hinter einem Argument der Form `process=2`.
func number(_ key: String, in args: [String]) -> Int? {
    args.first { $0.hasPrefix(key) }.flatMap { Int($0.dropFirst(key.count)) }
}

/// Text als Zahl; ist er keine, erscheint die Hilfe.
func parsed<T: LosslessStringConvertible>(_ text: String) -> T {
    guard let v = T(text) else { fail("Kein gültiger Wert: \(text)\n\n\(usage)") }
    return v
}

/// Argument hinter der Option an Stelle `i`; fehlt es, erscheint die Hilfe.
func value(after i: Int, in args: [String]) -> String {
    guard i + 1 < args.count else { fail("Hinter \(args[i]) fehlt der Wert.\n\n\(usage)") }
    return args[i + 1]
}

/// Wert einer Option der Form `--name wert`; nil, wenn sie nicht angegeben ist.
func option(_ name: String, in args: [String]) -> String? {
    args.firstIndex(of: name).map { value(after: $0, in: args) }
}

/// Wert von `--max N`.
func maxArgument(_ args: [String]) -> Int? { option("--max", in: args).map(parsed) }

func texture(_ u: URL, scale: Float = 1) throws -> MTLTexture {
    let ci = try ImageLoader.loadCIImage(u, scale: scale)
    let t = ctx.makeTexture(Int(ci.extent.width), Int(ci.extent.height))
    let cb = ctx.queue.makeCommandBuffer()!
    try ctx.render(ci, into: t, cb)
    cb.commit(); cb.waitUntilCompleted()
    return t
}

/// Verkleinert als PNG speichern.
func writePreview(_ t: MTLTexture, maxSide: Int, to file: URL) throws {
    try MetalContext.writePNG(ctx.previewImage(t, maxSide: maxSide), to: file)
}

/// Schreibt die Zwischenbilder eines Befehls als PNG in seinen Ausgabeordner.
struct PreviewFolder {
    let dir: URL
    let maxSide: Int

    func callAsFunction(_ t: MTLTexture, _ name: String, _ side: Int? = nil) throws {
        try writePreview(t, maxSide: side ?? maxSide, to: dir.appendingPathComponent(name + ".png"))
    }
}

/// Maske sichtbar machen: Modus 0 = rot über das Bild in `target`, 1 = als Graustufen.
func drawMask(_ mask: MTLTexture, into target: MTLTexture, mode: Int32) {
    let cb = ctx.queue.makeCommandBuffer()!
    ctx.dispatchPublic(cb, "maskView", [target, mask]) { $0.set(mode, 0) }
    cb.commit(); cb.waitUntilCompleted()
}

/// Größter Unterschied zweier Bilder je Kanalwert (−1 ohne Daten).
func maxByteDifference(_ a: CGImage, _ b: CGImage) -> Int {
    let da = a.dataProvider!.data! as Data, db = b.dataProvider!.data! as Data
    return zip(da, db).map { abs(Int($0) - Int($1)) }.max() ?? -1
}

extension CompositeEngine {
    /// Höhe zur vollen Basisbreite im Seitenverhältnis der Arbeitsfläche.
    var fullBaseHeight: Double { fullBaseWidth * Double(height) / Double(width) }
}

/// Prüfungen, die alle laufen: je Zeile „ok“ oder „FEHL“, am Ende die Summe.
final class Checks {
    private var failures = 0

    func callAsFunction(_ ok: Bool, _ what: String) {
        print((ok ? "  ok   " : "  FEHL ") + what)
        if !ok { failures += 1 }
    }

    /// Ergebnis melden, Testdaten entfernen und bei Fehlern mit Status 1 enden.
    func finish(removing temporary: URL? = nil) {
        print(failures == 0 ? "Alles bestanden." : "\(failures) Prüfungen fehlgeschlagen.")
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        if failures > 0 { exit(1) }
    }
}

/// Prüfungen, bei denen die erste verfehlte den Lauf beendet.
struct RequiredChecks {
    let errorLabel: String

    func callAsFunction(_ ok: Bool, _ what: String) {
        print(ok ? "✓" : "✗", what)
        if !ok { fail("\(errorLabel): \(what)") }
    }
}
