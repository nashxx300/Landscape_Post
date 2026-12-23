import Foundation
import PhotoSortCore

/// Rückgängig/Wiederholen über den `UndoManager` des Fensters (Bestandsliste der Fälle: siehe `BrowserModel`).
extension BrowserModel {
    /// Registriert einen Undo-Schritt. Innerhalb eines Undo-Handlers registriert, wird er automatisch zum Redo-Schritt.
    func registerUndo(_ name: String, _ handler: @escaping @MainActor (BrowserModel) -> Void) {
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { handler(model) }
        }
        undoManager.setActionName(name)
        refreshUndoState()
    }

    /// Sammlungs-Stand vor einer Änderung; Undo stellt ihn wieder her und registriert das Gegenstück (Redo).
    public func registerCollectionsUndo(previous: VirtualCollectionStore, name: String) {
        registerUndo(name) { model in
            let current = model.collectionStore
            model.registerCollectionsUndo(previous: current, name: name)
            let prefix = model.undoManager.isRedoing ? L("Wiederholt") : L("Rückgängig")
            // Das Ziel für Must Have ist keine Verschiebung: Rückgängig dreht eine spätere Änderung nicht zurück.
            var restored = previous
            for g in previous.groupNames where current.settings(forGroup: g) != nil {
                // Ein Kalender kann ein anderes Projekt gleichen Namens ersetzt haben; dessen Ziel gilt hier nicht.
                if previous.isCalendar(group: g) || current.isCalendar(group: g) {
                    let ids = Set(current.collections(inGroup: g).map(\.id))
                    guard previous.collections(inGroup: g).contains(where: { ids.contains($0.id) }) else { continue }
                }
                let n = current.mustHaveTarget(forGroup: g)
                if restored.mustHaveTarget(forGroup: g) != n { restored.setMustHaveTarget(n, forGroup: g) }
            }
            restored.keepCalendarOptions(of: current)
            // „Offline verfügbar“ ist ein Schalter, kein Schritt: Rückgängig dreht ihn nicht mit zurück.
            for g in previous.groupNames where current.groupNames.contains(g) {
                restored.setOffline(current.isOffline(group: g), group: g)
            }
            model.saveCollections(restored)
            model.status = "\(prefix): \(name)"
            // Im geführten Durchgang lädt erst `endReview` die Sammlung neu.
            if model.review == nil, case .collection = model.activeSource, let src = model.activeSource { model.loadSource(src) }
        }
    }

    public func undo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        refreshUndoState()
    }

    public func redo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        refreshUndoState()
    }

    func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
        let u = undoManager.undoActionName
        let r = undoManager.redoActionName
        undoMenuTitle = u.isEmpty ? L("Rückgängig") : L("Rückgängig: \(u)")
        redoMenuTitle = r.isEmpty ? L("Wiederholen") : L("Wiederholen: \(r)")
    }

    func observeUndoManager() {
        for o in undoObservers { NotificationCenter.default.removeObserver(o) }
        undoObservers = []
        let names: [Notification.Name] = [
            .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup, .NSUndoManagerCheckpoint,
        ]
        for n in names {
            let o = NotificationCenter.default.addObserver(forName: n, object: undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUndoState() }
            }
            undoObservers.append(o)
        }
        refreshUndoState()
    }
}
