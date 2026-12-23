import PhotoSortCore
import SwiftUI

/// Untermenü „Bearbeiten mit“ (Ablage-Menü und Kontextmenü des Rasters). Nicht installierte Programme sind abgeblendet.
struct EditWithMenu: View {
    var title = L("Bearbeiten mit")
    var disabled = false
    let action: (ExternalEditor) -> Void

    var body: some View {
        Menu(title) {
            ForEach(ExternalEditor.allCases) { editor in
                let installed = ExternalEditorLauncher.locate(editor) != nil
                Button(installed ? editor.title : L("\(editor.title) (nicht installiert)")) { action(editor) }
                    .disabled(!installed)
            }
        }
        .disabled(disabled)
        .help(Tip.EditWith.menu)
    }
}
