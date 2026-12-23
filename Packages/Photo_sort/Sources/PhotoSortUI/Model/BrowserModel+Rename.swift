import Foundation
import PhotoSortCore

/// Umbenennen, Anlegen und Löschen von Sammlungen und Projekten (Seitenleiste) – jeweils mit Undo/Redo.
extension BrowserModel {
    /// Benennt eine Sammlung um. `false`, wenn der Name leer/unverändert ist oder die Sammlung fehlt.
    @discardableResult
    public func renameCollection(id: UUID, to newName: String) -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let old = collectionStore.collection(id: id), old.name != clean else { return false }
        let previous = collectionStore
        var store = collectionStore
        store.rename(id: id, to: clean)
        saveCollections(store)
        registerCollectionsUndo(previous: previous, name: L("Sammlung umbenennen"))
        announce(L("Sammlung umbenannt in „\(clean)“"), undoable: true)
        return true
    }

    /// Benennt ein Fotobuch-Projekt (Gruppe samt Stufen-Sammlungen) um. `false` bei leerem oder doppeltem Namen.
    @discardableResult
    public func renameCollectionGroup(_ group: String, to newName: String) -> Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = collectionStore
        var store = collectionStore
        guard clean != group, store.renameGroup(group, to: clean) else { return false }
        saveCollections(store)
        registerCollectionsUndo(previous: previous, name: L("Projekt umbenennen"))
        announce(L("Projekt umbenannt in „\(clean)“"), undoable: true)
        return true
    }

    /// Legt eine neue Sammlung an (Undo: Sammlung wieder entfernen). Liefert die neue Sammlung.
    @discardableResult
    public func createCollection(named name: String) -> VirtualCollection {
        let previous = collectionStore
        var store = collectionStore
        let created = store.create(name: name)
        saveCollections(store)
        registerCollectionsUndo(previous: previous, name: L("Sammlung anlegen"))
        return created
    }

    /// Löscht ein Projekt samt Stufen-Sammlungen; die Fotos bleiben, ⌘Z holt das Projekt zurück.
    public func deleteProject(_ group: String) {
        guard collectionStore.groupNames.contains(group) else { return }
        let previous = collectionStore
        var store = collectionStore
        store.deleteGroup(group)
        // Tabs und Quelle mit gelöschten Sammlungen räumt `saveCollections` auf.
        saveCollections(store)
        registerCollectionsUndo(previous: previous, name: L("Projekt löschen"))
        announce(L("Projekt „\(group)“ gelöscht, die Fotos bleiben erhalten"), undoable: true)
    }

    /// Löscht eine Sammlung oder eine einzelne Stufe; die Fotos bleiben, ⌘Z holt sie zurück.
    public func deleteCollection(id: UUID) {
        guard let old = collectionStore.collection(id: id) else { return }
        let previous = collectionStore
        var store = collectionStore
        store.delete(id: id)
        saveCollections(store)
        registerCollectionsUndo(previous: previous, name: L("Sammlung löschen"))
        announce(L("Sammlung „\(old.name)“ gelöscht, die Fotos bleiben erhalten"), undoable: true)
    }
}
