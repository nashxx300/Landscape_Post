import AppKit
import LandscapeCore
import LandscapeEditor
import PhotoSortUI
import SwiftUI

/// Dünne Brücke von `LandscapePost` zum ausgelagerten `PhotoSortImportSheet` aus dem Paket `Photo_sort`.
struct ImportSheet: View {
    @Bindable var app: AppModel

    /// Quelle aus dem Startargument `--import` (UI-Tests).
    static var launchSource: URL?

    /// Gemountete Volumes mit DCIM-Ordner.
    static func cardCandidates() -> [URL] {
        PhotoSortImportSheet.cardCandidates()
    }

    private var initialSource: URL? {
        if app.library.card != nil, let f = app.library.folder { return f }
        return Self.launchSource ?? Self.cardCandidates().first
    }

    private var preloadedPhotos: [PhotoInfo]? {
        guard let src = initialSource,
              app.library.folder?.standardizedFileURL == src.standardizedFileURL,
              !app.library.photos.isEmpty, !app.library.isScanning
        else { return nil }
        return app.library.photos
    }

    private var initialSelection: Set<URL> {
        app.library.card != nil ? app.library.selection : []
    }

    /// Ein einzelnes markiertes Foto ist beim Sichten oft nur das zuletzt angesehene: Es gilt nur, wenn ausdrücklich
    /// die Auswahl importiert werden soll. Im Fenster lässt sich beides umstellen.
    private var preferOnlySelection: Bool {
        guard app.library.card != nil else { return false }
        return app.importSelection ?? (app.library.selection.count > 1)
    }

    var body: some View {
        PhotoSortImportSheet(
            initialSource: initialSource,
            preloadedPhotos: preloadedPhotos,
            initialSelection: initialSelection,
            preferOnlySelection: preferOnlySelection,
            activeSession: app.session,
            sessions: Workspace.shared.sessionCandidates,
            initialCardRatings: app.library.card,
            handlesCard: true,
            onShowCard: { src in app.showCard(src) },
            onStarsChanged: { stars in
                if app.library.card != nil { app.library.importStars = stars }
            },
            onImportFinished: { result in
                handleImportFinished(result)
            }
        )
        // Erst beim Schließen: Vorher zurückgesetzt, nähme das Fenster statt des einen markierten Fotos alle neuen.
        .onDisappear {
            app.importSelection = nil
        }
    }

    private func handleImportFinished(_ result: PhotoSortImportResult) {
        let plan = result.plan
        let o = result.options
        let done = result.copied
        let newRoots = plan.newSessionRoots.isEmpty ? [plan.newSessionRoot].compactMap({ $0 }) : plan.newSessionRoots

        app.library.refreshImported()

        let card = result.ejectCard ? result.source.flatMap(CardRatings.cardRoot(of:)) : nil
        let mayDelete = CardDeletion.mayDeleteAfterImport(
            requested: result.deleteAfterImport, stopped: result.stopped, copied: done.count, toCopy: plan.toCopy)
        var pairs: [(source: URL, target: URL)] = []
        if mayDelete {
            let copiedTargets = Set(done)
            pairs = plan.items.filter { !$0.skip && copiedTargets.contains($0.target) }.map { ($0.source, $0.target) }
        }
        // Wird gelöscht, wirft `deleteAfterImport` die Karte erst danach aus.
        if pairs.isEmpty, let card { app.ejectCard(card) }
        if !newRoots.isEmpty || !plan.joinedSessionRoots.isEmpty {
            for root in newRoots {
                if var s = try? Session.open(root) {
                    s.manifest.metadata = o.metadata
                    do { try s.save() } catch { ErrorReporter.report(error, tr("Import-Einstellungen der Session speichern"), category: "Import") }
                }
            }
            if let last = plan.dayRoots.last ?? newRoots.last {
                if app.session?.root.standardizedFileURL == last.standardizedFileURL {
                    app.sessionRevision += 1
                    if let f = plan.folders.last { app.show(.folder(f, recursive: false)) }
                } else if app.isEmpty {
                    app.openSession(at: last)
                } else {
                    Workspace.shared.openSession(last)
                }
            }
        } else {
            func remember(_ s: inout Session) throws {
                s.manifest.naming.importFolder = result.folder
                s.manifest.naming.importName = o.name
                if !o.metadata.isEmpty { s.manifest.metadata = o.metadata }
                if let f = plan.folders.last { try s.setFolder(.capture, f) }
                try s.save()
            }
            let shown = plan.folders.last ?? plan.videoFolders.last
            if let root = result.session, root.standardizedFileURL != app.session?.root.standardizedFileURL {
                // In eine andere vorhandene Session: Dieses Fenster behält seine, die andere kommt in ihrem nach vorne.
                if let m = Workspace.shared.model(showing: root) {
                    m.updateSession(remember)
                    if let shown { m.show(.folder(shown, recursive: false)) }
                } else {
                    do { var s = try Session.open(root); try remember(&s) } catch {
                        ErrorReporter.report(error, tr("Import-Einstellungen der Session speichern"), category: "Import")
                    }
                }
                if app.isEmpty { app.openSession(at: root) } else { Workspace.shared.openSession(root) }
            } else {
                app.updateSession(remember)
                if let shown { app.show(.folder(shown, recursive: false)) }
            }
        }
        app.library.status = result.stopped
            ? tr("Import abgebrochen: \(done.count) von \(plan.toCopy) Aufnahmen kopiert")
            : tr("\(done.count) Aufnahmen importiert")
        if !pairs.isEmpty {
            app.deleteAfterImport(pairs, thenEject: card)
        } else if result.deleteAfterImport && !mayDelete {
            let text = tr("Nicht alles wurde kopiert. Es wurde nichts von der Quelle gelöscht.")
            app.library.status += " · " + text
            app.warnDeletion(text)
        }
    }
}
