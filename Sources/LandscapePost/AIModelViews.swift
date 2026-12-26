import LandscapeCore
import SwiftUI

/// KI-Modell beim ersten Benutzen laden (Konzept 3.7): Hinweis mit Größe und Lizenz, Knopf, Fortschritt.
/// Mitgelieferte Modelle: nur Name und Lizenz.
struct AIModelInstallRow: View {
    let model: AIModel
    /// Nach erfolgreicher Installation (z. B. neu rendern).
    var onInstalled: () -> Void = {}

    @State private var progress: Double?
    @State private var error: String?
    @State private var installed = false

    var body: some View {
        if ModelStore.shared.isBundled(model) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.title): mitgeliefert").font(.caption).foregroundStyle(.secondary)
                Text(model.license).font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        } else if !installed && !ModelStore.shared.isInstalled(model) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Braucht das KI-Modell \(model.title) (\(model.sizeMB) MB, wird einmal geladen).")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let p = progress {
                    ProgressView(value: p).controlSize(.small)
                } else {
                    Button("Modell laden") { install() }
                        .controlSize(.small)
                        .tip(tr("Modell laden"))
                }
                if let e = error { Text(e).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                Text(model.license).font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
    }

    private func install() {
        error = nil
        progress = 0
        let m = model
        Task {
            do {
                try await ModelStore.shared.install(m) { p in Task { @MainActor in progress = p } }
                installed = true
                onInstalled()
            } catch {
                self.error = error.localizedDescription
            }
            progress = nil
        }
    }
}
