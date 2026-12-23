import CoreImage
import Foundation
import ImageIO
import PhotoExport
import XCTest

final class PhotoExportTests: XCTestCase {
    func testRecipeBookRoundtripAndDefaults() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("recipebook-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var book = ExportRecipeBook()
        XCTAssertEqual(book.recipes.count, 4)
        XCTAssertEqual(book.activeRecipes.count, 1)
        book.add()
        XCTAssertEqual(book.recipes.count, 5)
        try book.save(to: tmp)

        let loaded = ExportRecipeBook.load(from: tmp)
        XCTAssertEqual(loaded.recipes.count, 5)
        XCTAssertEqual(loaded.selected, book.selected)
    }

    func testImageExporterScalesAndWritesJPEG() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let input = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 400))
        let outURL = tmp.appendingPathComponent("out.jpg")
        var opts = ExportOptions()
        opts.format = .jpeg
        opts.colorSpace = .sRGB
        opts.longSide = 300
        opts.sharpening = .screen

        try ImageExporter.export(input, options: opts, to: outURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))

        let src = try XCTUnwrap(CGImageSourceCreateWithURL(outURL as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 300)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, 200)
    }

    /// Export in den Ordner der Aufnahme: Das Original bleibt Byte für Byte, die Kopie bekommt einen neuen Namen.
    /// Hochformat (EXIF-Ausrichtung 6) kommt aufrecht heraus.
    func testExportNeverOverwritesOriginalAndKeepsOrientation() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let original = tmp.appendingPathComponent("DSC_0001.jpg")
        let input = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 60, height: 40))
        let cg = try XCTUnwrap(CIContext().createCGImage(input, from: input.extent))
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(original as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dst, cg, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))
        let before = try Data(contentsOf: original)

        let recipe = ExportRecipe(name: "Web", format: .jpeg, colorSpace: .sRGB)
        for _ in 0..<2 {
            let r = ImageExporter.batchExport(photos: [original], recipes: [recipe], destinationFolder: tmp)
            XCTAssertEqual(r.written.count, 1)
            XCTAssertNotEqual(r.written.first?.lastPathComponent, original.lastPathComponent)
        }
        XCTAssertEqual(try Data(contentsOf: original), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path).count, 3)

        let out = tmp.appendingPathComponent("DSC_0001_2.jpg")
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 40)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, 60)
        XCTAssertEqual(props[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }
}
