import AppKit
import PhotoSortCore
import SwiftUI

/// Öffnet Fotos (Einzelbilder oder Serien) direkt in *Landscape Post*.
public enum LandscapePostLauncher {
    private static let savedAppPathKey = "PhotoSort.LandscapePostAppPath"

    /// Sucht Landscape Post: zuerst die einmal von Hand gewählte App, sonst die neueste gefundene.
    /// Gesucht wird im Programme-Ordner (auch mit Version im Namen, „Landscape Post 0.6.app“).
    public static func locateApp() -> URL? {
        let fm = FileManager.default
        if let saved = UserDefaults.standard.string(forKey: savedAppPathKey),
           fm.fileExists(atPath: saved) {
            return URL(fileURLWithPath: saved)
        }
        var candidates: [URL] = []
        for dir in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let names = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            candidates += names.filter(isAppName).map { URL(fileURLWithPath: dir).appending(path: $0) }
        }
        let found = candidates.filter { fm.fileExists(atPath: $0.path) }.map { ($0, builtDate($0)) }
        return newest(found)
    }

    /// „Landscape Post.app“ oder „Landscape Post 0.6.app“.
    static func isAppName(_ name: String) -> Bool {
        name.hasSuffix(".app") && name.hasPrefix("Landscape Post")
    }

    /// Die zuletzt gebaute App; doppelte Pfade zählen einmal.
    static func newest(_ apps: [(URL, Date)]) -> URL? {
        var seen = Set<String>()
        return apps.filter { seen.insert($0.0.standardizedFileURL.path).inserted }
            .max { $0.1 < $1.1 }?.0
    }

    /// Bauzeit: Änderungsdatum des Programms in Contents/MacOS, sonst des Pakets.
    private static func builtDate(_ app: URL) -> Date {
        let fm = FileManager.default
        let exe = Bundle(url: app)?.executableURL ?? app
        let attrs = (try? fm.attributesOfItem(atPath: exe.path)) ?? (try? fm.attributesOfItem(atPath: app.path))
        return attrs?[.modificationDate] as? Date ?? .distantPast
    }

    @MainActor
    public static func open(_ urls: [URL], completion: ((String) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        var appURL = locateApp()
        if appURL == nil {
            let panel = NSOpenPanel()
            panel.title = L("Landscape Post auswählen")
            panel.message = L("Bitte „Landscape Post.app“ einmalig auswählen.")
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            if panel.runModal() == .OK, let chosen = panel.url {
                UserDefaults.standard.set(chosen.path, forKey: savedAppPathKey)
                appURL = chosen
            }
        }
        guard let targetApp = appURL else {
            completion?(L("Landscape Post nicht gefunden"))
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: targetApp, configuration: cfg) { _, error in
            Task { @MainActor in
                if let error {
                    completion?(L("Landscape Post Fehler: \(error.localizedDescription)"))
                } else {
                    completion?(L("\(urls.count) Foto(s) in Landscape Post geöffnet"))
                }
            }
        }
    }
}

/// Kompaktes non-destruktives Schnell-Entwicklungs-Panel für die Fotobuch-Vorbereitung.
/// Der Inhalt liegt im Inspektor (Breite, Scrollfläche und Titelzeile liefert das `DKPanel`).
public struct QuickDevelopPanelView: View {
    public let photoURL: URL
    @Binding public var settings: QuickDevelopSettings
    public let hasClipboard: Bool
    public let selectionCount: Int
    public let onCopy: () -> Void
    public let onPaste: () -> Void
    public let onPasteToSelection: () -> Void
    /// `nil`, wenn Landscape Post nicht installiert ist.
    public let onOpenInLandscapePost: (() -> Void)?
    public let onExportPhotobook: () -> Void
    public let exportTitle: String
    public let exportHelp: String

    public init(
        photoURL: URL,
        settings: Binding<QuickDevelopSettings>,
        hasClipboard: Bool,
        selectionCount: Int,
        onCopy: @escaping () -> Void,
        onPaste: @escaping () -> Void,
        onPasteToSelection: @escaping () -> Void,
        onOpenInLandscapePost: (() -> Void)?,
        onExportPhotobook: @escaping () -> Void,
        exportTitle: String? = nil,
        exportHelp: String? = nil
    ) {
        self.exportTitle = exportTitle ?? L("Als Fotobuch-JPEG exportieren …")
        self.exportHelp = exportHelp ?? Tip.Develop.exportJPEG
        self.photoURL = photoURL
        self._settings = settings
        self.hasClipboard = hasClipboard
        self.selectionCount = selectionCount
        self.onCopy = onCopy
        self.onPaste = onPaste
        self.onPasteToSelection = onPasteToSelection
        self.onOpenInLandscapePost = onOpenInLandscapePost
        self.onExportPhotobook = onExportPhotobook
    }

    public var body: some View { content }

    private var content: some View {
        VStack(alignment: .leading, spacing: DK.Space.m) {
            HStack {
                Toggle(isOn: $settings.autoEnhance) {
                    Label("Auto-Optimieren", systemImage: "wand.and.stars")
                        .font(DK.Font.meta)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help(Tip.Develop.autoOptimize)
                Spacer(minLength: 0)
                if !settings.isIdentity {
                    Button("Zurücksetzen") {
                        settings = QuickDevelopSettings()
                    }
                    .controlSize(.small)
                    .help(Tip.Develop.reset)
                }
            }

            Divider().overlay(DK.Line.separator)

            Group {
                slider(L("Belichtung"), $settings.exposure, range: -2...2, format: .ev, step: 0.05, help: Tip.Develop.exposure)
                percent(L("Lichter"), $settings.highlights, range: -1...1, scale: 100)
                percent(L("Tiefen"), $settings.shadows, range: -1...1, scale: 100)
                percent(L("Kontrast"), $settings.contrast, range: -0.5...0.5, scale: 200)
                percent(L("Dynamik"), $settings.vibrance, range: -1...1, scale: 100)
            }

            Divider().overlay(DK.Line.separator)

            Group {
                percent(L("Temperatur"), $settings.warmth, range: -1...1, scale: 100)
                percent(L("Tönung"), $settings.tint, range: -1...1, scale: 100)
            }

            Divider().overlay(DK.Line.separator)

            Group {
                slider(L("Gerade richten"), $settings.straightenDegrees, range: -15...15, format: Self.degrees, step: 0.1,
                       help: Tip.Develop.sliders)
                HStack {
                    Text("Beschnitt")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                    Spacer()
                    Picker("Beschnitt", selection: $settings.aspectCrop) {
                        ForEach(AspectCrop.allCases, id: \.self) { crop in
                            Text(crop.rawValue).tag(crop)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 110)
                    .help(Tip.Develop.crop)
                }
            }

            Divider().overlay(DK.Line.separator)

            HStack(spacing: DK.Space.s) {
                Button("Kopieren", systemImage: "doc.on.doc", action: onCopy)
                    .controlSize(.small)
                    .help(Tip.Develop.copy)
                Button("Einfügen", systemImage: "doc.on.clipboard", action: onPaste)
                    .controlSize(.small)
                    .help(Tip.Develop.paste, disabledReason: hasClipboard ? nil : Tip.Develop.pasteDisabled)
            }

            if selectionCount > 1 && hasClipboard {
                Button("Auf \(selectionCount) ausgewählte anwenden", action: onPasteToSelection)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .help(Tip.Develop.applyToSelected(selectionCount))
            }

            Divider().overlay(DK.Line.separator)

            VStack(spacing: DK.Space.s) {
                if let onOpenInLandscapePost {
                    Button(action: onOpenInLandscapePost) {
                        Label("In Landscape Post öffnen", systemImage: "mountain.2")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .help(Tip.Develop.openLandscapePost)
                }

                Button {
                    onExportPhotobook()
                } label: {
                    Label(exportTitle, systemImage: "book.closed")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(exportHelp)
            }
        }
    }

    static let degrees = DKValueFormat(
        format: { String(format: "%+.1f°", $0).localDecimal },
        parse: { Double($0.filter { "0123456789,.-+".contains($0) }.replacingOccurrences(of: ",", with: ".")) })

    private func slider(_ title: String, _ value: Binding<Double>, range: ClosedRange<Double>,
                        format: DKValueFormat, step: Double, help: String) -> some View {
        DKValueSlider(title, value: value, range: range, default: 0, format: format, step: step)
            .help(help)
    }

    /// Regler, dessen Einstellung intern −1…1 (bzw. −0,5…0,5) ist, aber als −100…100 angezeigt wird.
    private func percent(_ title: String, _ value: Binding<Double>, range: ClosedRange<Double>, scale: Double) -> some View {
        DKValueSlider(
            title,
            value: Binding(get: { value.wrappedValue * scale }, set: { value.wrappedValue = $0 / scale }),
            range: (range.lowerBound * scale)...(range.upperBound * scale),
            default: 0, format: .signedInteger, step: 1)
            .help(Tip.Develop.sliders)
    }
}
