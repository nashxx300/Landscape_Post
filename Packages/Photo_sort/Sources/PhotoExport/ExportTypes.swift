import CoreGraphics
import Foundation
import PhotoSortCore

/// Zielformat für den Export (geteilt zwischen Photo_sort und Landscape Post).
public enum ExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case tiff16, jpeg, heic, png16

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tiff16: L("TIFF 16 Bit")
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        case .png16: L("PNG 16 Bit")
        }
    }

    public var fileExtension: String {
        switch self {
        case .tiff16: "tif"
        case .jpeg: "jpg"
        case .heic: "heic"
        case .png16: "png"
        }
    }

    public var supportsQuality: Bool {
        self == .jpeg || self == .heic
    }

    public static func from(extension e: String) -> ExportFormat? {
        allCases.first { $0.fileExtension == e.lowercased() }
    }
}

/// Ausgabeschärfung – erst ganz am Ende, passend zum Ziel (Web/Bildschirm oder Druck).
public enum OutputSharpening: String, CaseIterable, Identifiable, Codable, Sendable {
    case none, screen, print

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: L("Keine")
        case .screen: L("Bildschirm / Web")
        case .print: L("Druck")
        }
    }
}

/// Zielfarbraum für den Export.
public enum ExportColorSpace: String, CaseIterable, Identifiable, Codable, Sendable {
    case displayP3, sRGB
    /// Gespeicherter Wert bleibt, damit vorhandene Rezepte lesbar sind.
    case printRGB = "adobeRGB"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .displayP3: L("Display P3")
        case .sRGB: L("sRGB (Web)")
        case .printRGB: L("RGB-Druckfarbraum")
        }
    }

    public var cgSpace: CGColorSpace {
        switch self {
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)!
        case .sRGB: CGColorSpace(name: CGColorSpace.sRGB)!
        case .printRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!
        }
    }
}

/// Optionen für einen einzelnen Bild-Export.
public struct ExportOptions: Sendable {
    public var format = ExportFormat.tiff16
    public var colorSpace = ExportColorSpace.displayP3
    /// Lange Seite in Pixeln; nil = volle Auflösung.
    public var longSide: Int?
    public var jpegQuality = 0.92
    public var sharpening = OutputSharpening.none
    /// Stärke der Ausgabeschärfung: 0,5 = gering, 1 = normal, 1,5 = stark.
    public var sharpenAmount = 1.0
    /// IPTC-Felder (Event, Ort, Stichwörter …) und Aufnahmezeit für die fertige Datei.
    public var metadata: [MetaField: String] = [:]
    public var created: Date?

    public init() {}
}
