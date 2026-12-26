import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Leiser Hinweis bei Varianten, die noch in einer früheren Rechenart rechnen, mit dem Knopf zum Umstellen.
struct ProcessNotice: View {
    let app: AppModel

    var body: some View {
        if let p = app.project, p.gainsFromCurrentProcess {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Hint(tr("Diese Variante rechnet noch wie bisher."))
                    Spacer(minLength: 4)
                    Button(tr("Umstellen")) { app.doc.convertToCurrentProcess() }
                        .controlSize(.small)
                        .fixedSize()
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .tip(p.onlySkyIsOlder
                            ? tr("„Umstellen“ nutzt die neue Himmelserkennung. Nur Himmelsmasken ändern sich, alles andere bleibt gleich. ⌘Z stellt den alten Stand wieder her.")
                            : tr("„Umstellen“ nutzt die neueste Berechnung: verbesserte Regler, saubere Farben um die Sonne, Tiefen, die den Vordergrund öffnen, und bessere Himmels- und Motivmasken. Das Bild sieht danach etwas anders aus. ⌘Z stellt den alten Stand wieder her."))
                }
                .padding(.vertical, 6)
                Divider()
            }
        }
    }
}
