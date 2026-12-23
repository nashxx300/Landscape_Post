import PhotoSortCore
import SwiftUI

/// Schalter „Offline verfügbar“ über den Einstellungen eines gespeicherten Projekts.
struct OfflineToggle: View {
    let group: String
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let offline: OfflineService = browser.offline
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            Toggle("Offline verfügbar", isOn: Binding(get: { offline.isOffline(group) }, set: { offline.setOffline($0, group: group) }))
                .toggleStyle(.switch).controlSize(.small)
                .font(DK.Font.body)
                .help(Tip.Photobook.offline, disabledReason: offline.toggleDisabledReason(group))
            if let text = detail { Text(text).font(DK.Font.micro).foregroundStyle(DK.Text.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
    }

    private var detail: String? {
        guard browser.offline.isOffline(group) else { return nil }
        guard let u = browser.offline.usage[group] else { return L("Wird geprüft …") }
        let size = u.bytes.formatted(.byteCount(style: .file))
        if u.available >= u.total { return L("Alle \(BrowserModel.fotos(u.total)) auf dem Mac · \(size)") }
        return L("\(u.available.formatted()) von \(BrowserModel.fotos(u.total)) auf dem Mac · \(size)")
    }
}

/// Derselbe Schalter als Menüeintrag (Seitenleiste).
struct OfflineMenuToggle: View {
    let browser: BrowserModel
    let group: String
    var title = L("Offline verfügbar")

    var body: some View {
        let offline: OfflineService = browser.offline
        Toggle(title, isOn: Binding(get: { offline.isOffline(group) }, set: { offline.setOffline($0, group: group) }))
            .disabled(offline.toggleDisabledReason(group) != nil)
    }
}

/// Menü „Ablage ▸ Offline verfügbar“ mit allen Projekten.
struct OfflineProjectsMenu: View {
    let browser: BrowserModel?

    var body: some View {
        let groups = browser?.collectionStore.groupNames ?? []
        Menu("Offline verfügbar") {
            if let browser {
                Section("Vorschauen dieser Projekte auf dem Mac behalten") {
                    ForEach(groups, id: \.self) { OfflineMenuToggle(browser: browser, group: $0, title: $0) }
                }
            }
        }
        .disabled(groups.isEmpty)
    }
}

/// Hinweis über den Bändern, solange ein Laufwerk des Projekts fehlt.
struct MissingVolumeBanner: View {
    let group: String?
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        if let group, let names = browser.offline.missing[group] {
            DKBanner(.warning, OfflineService.notConnected(names) + ". " + (browser.offline.isOffline(group)
                ? L("Sie sehen die Offline-Vorschauen: Durchsehen und Verschieben gehen, Sterne und Ausgeben erst wieder mit Laufwerk.")
                : L("Mit „Offline verfügbar“ (rechts unter Projekt) lassen sich die Fotos künftig auch ohne Laufwerk ansehen.")))
                .padding(.horizontal, DK.Space.l).padding(.bottom, DK.Space.s)
        }
    }
}
