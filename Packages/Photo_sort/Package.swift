// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Photo_sort",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "PhotoSortCore", targets: ["PhotoSortCore"]),
        .library(name: "PhotoExport", targets: ["PhotoExport"]),
        .library(name: "PhotoExportUI", targets: ["PhotoExportUI"]),
        .library(name: "PhotoSortUI", targets: ["PhotoSortUI"]),
    ],
    targets: [
        // Sichten- & Import-Kern ohne Oberfläche (Foundation, ImageIO, AVFoundation, Vision).
        .target(name: "PhotoSortCore"),
        // Export (Rezepte, Formate, Farbräume, Schärfung, IPTC).
        .target(name: "PhotoExport", dependencies: ["PhotoSortCore"]),
        .target(name: "PhotoExportUI", dependencies: ["PhotoExport", "PhotoSortCore"]),
        // SwiftUI-Komponenten (Raster, Lupe, Sterne, Import).
        .target(name: "PhotoSortUI", dependencies: ["PhotoSortCore", "PhotoExport", "PhotoExportUI"]),
        .testTarget(name: "PhotoSortCoreTests", dependencies: ["PhotoSortCore", "PhotoExport"]),
        .testTarget(name: "PhotoSortUITests", dependencies: ["PhotoSortUI", "PhotoSortCore"]),
    ],
    swiftLanguageModes: [.v5]
)
