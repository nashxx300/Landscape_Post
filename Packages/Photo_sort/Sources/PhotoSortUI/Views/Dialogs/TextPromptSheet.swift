import PhotoSortCore
import SwiftUI

/// Dialog mit einem Textfeld (Umbenennen, Neue Sammlung, Vorgabe/Rezept sichern) auf `DKSheet`.
/// Ersetzt die früheren `.alert`-Dialoge mit TextField: gleicher Kopf, ?-Knopf, Abbrechen/Hauptaktion, Esc/⏎.
struct TextPromptSheet: View {
    let title: String
    let fieldLabel: String
    var prompt = ""
    var message: String?
    let confirmTitle: String
    var help: (() -> Void)?
    @Binding var text: String
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DKSheet(
            title: title, help: help,
            primary: .init(confirmTitle, disabledReason: trimmed.isEmpty ? L("Zuerst einen Namen eingeben") : nil, run: onConfirm),
            cancel: onCancel
        ) {
            Form {
                Section {
                    TextField(fieldLabel, text: $text, prompt: Text(prompt))
                        .focused($focused)
                    if let message {
                        Text(message).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    }
                }
            }
            .scrollDisabled(true)
            .frame(height: message == nil ? 96 : 140)
        }
        .onAppear { focused = true }
    }
}
