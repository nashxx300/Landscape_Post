// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LandscapePost",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LandscapeCore", targets: ["LandscapeCore"]),
        .library(name: "LandscapeEditor", targets: ["LandscapeEditor"]),
        .executable(name: "LandscapePost", targets: ["LandscapePost"]),
        .executable(name: "lp-cli", targets: ["lp-cli"]),
    ],
    dependencies: [
        // Sichten, Import und Sessions (Updates per `swift package update`).
        // Für lokale Parallel-Entwicklung temporär: .package(path: "../Photo_sort")
        .package(url: "https://github.com/nashxx300/Photo_sort.git", from: "1.6.5"),
    ],
    targets: [
        // Plattformunabhängiger Kern (macOS jetzt, iPadOS später): RAW, Ausrichten, Stacking.
        .target(name: "LandscapeCore", dependencies: [
            .product(name: "PhotoSortCore", package: "Photo_sort"),
        ]),
        // Bearbeitung ohne Oberfläche (Mac und später iPad): offene Variante, Rückgängig, Autosave, Befehle.
        .target(name: "LandscapeEditor", dependencies: ["LandscapeCore"]),
        // Mac-Oberfläche (SwiftUI + MTKView).
        .executableTarget(name: "LandscapePost", dependencies: [
            "LandscapeCore",
            "LandscapeEditor",
            .product(name: "PhotoSortCore", package: "Photo_sort"),
            .product(name: "PhotoSortUI", package: "Photo_sort"),
        ]),
        // Kommandozeile zum Testen und Messen ohne Oberfläche.
        .executableTarget(name: "lp-cli", dependencies: ["LandscapeCore", "LandscapeEditor"]),
        // Automatische Tests für die reine Logik des Kerns (Dateiformat, Zuschnitt, KI-Modell-Sicherheit, Metal).
        // Aufruf: `swift test` oder `scripts/check.sh`.
        .testTarget(name: "LandscapeCoreTests", dependencies: ["LandscapeCore", "LandscapeEditor"]),
    ],
    swiftLanguageModes: [.v5]
)
