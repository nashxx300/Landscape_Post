import PhotoSortCore
import SwiftUI

/// Rechte Spalte in „Fotobuch & Kalender“: umschaltbar zwischen den Einstellungen des Projekts und dem gewählten Foto.
/// Blendet mit dem Inspektor (⌥⌘I) ein und aus. Ohne Modell (Vorschau) stehen dort nur die Einstellungen.
struct ProjectSidePanel<Settings: View>: View {
    @Environment(BrowserModel.self) private var browser: BrowserModel?
    @ViewBuilder let settings: Settings

    var body: some View {
        if let browser, let model = browser.photobook {
            if browser.showInspector {
                @Bindable var model = model
                Divider().overlay(DK.Line.separator)
                VStack(spacing: 0) {
                    Picker("Rechte Spalte", selection: $model.showsPhotoPanel) {
                        Text("Projekt").tag(false)
                        Text(L("Foto").capitalized).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .padding(DK.Space.s)
                    .help(Tip.Photobook.sidePanel)
                    Divider().overlay(DK.Line.separator)
                    if model.showsPhotoPanel {
                        InspectorView()
                    } else {
                        if let group = model.selectedGroup {
                            OfflineToggle(group: group)
                            Divider().overlay(DK.Line.separator)
                        }
                        settings
                    }
                }
                .frame(width: DKShell.inspectorWidth.ideal)
                .background(DK.Surface.panel)
            }
        } else {
            Divider().overlay(DK.Line.separator)
            settings
        }
    }
}
