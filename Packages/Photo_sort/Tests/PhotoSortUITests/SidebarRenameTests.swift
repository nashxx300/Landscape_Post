import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

final class SidebarRenameLogicTests: XCTestCase {
    typealias Logic = SidebarRenameLogic

    func testEmptyNameIsRejected() {
        XCTAssertEqual(Logic.validate("   ", current: "A", others: [], kind: .name), .failure(.empty))
    }

    func testUnchangedNameIsAccepted() {
        XCTAssertEqual(Logic.validate(" A ", current: "A", others: ["A"], kind: .folder), .success("A"))
    }

    func testDuplicateIsRejectedCaseAndDiacriticInsensitive() {
        XCTAssertEqual(Logic.validate("urlaub", current: "Neu", others: ["Urlaub"], kind: .name), .failure(.duplicate("urlaub")))
        XCTAssertEqual(Logic.validate("Café", current: "Neu", others: ["cafe"], kind: .name), .failure(.duplicate("Café")))
    }

    func testCaseOnlyChangeOfOwnNameIsAllowed() {
        // `others` enthält den eigenen Eintrag nicht – nur Groß-/Kleinschreibung ändern ist erlaubt.
        XCTAssertEqual(Logic.validate("urlaub", current: "Urlaub", others: ["Strand"], kind: .folder), .success("urlaub"))
    }

    func testFolderRejectsPathCharactersAndDots() {
        XCTAssertEqual(Logic.validate("a/b", current: "x", others: [], kind: .folder), .failure(.invalidCharacters))
        XCTAssertEqual(Logic.validate("a:b", current: "x", others: [], kind: .folder), .failure(.invalidCharacters))
        XCTAssertEqual(Logic.validate(".versteckt", current: "x", others: [], kind: .folder), .failure(.invalidCharacters))
        // Sammlungen dürfen solche Zeichen enthalten.
        XCTAssertEqual(Logic.validate("a/b", current: "x", others: [], kind: .name), .success("a/b"))
    }

    func testUniqueName() {
        XCTAssertEqual(Logic.uniqueName(base: "Neue Sammlung", existing: []), "Neue Sammlung")
        XCTAssertEqual(Logic.uniqueName(base: "Neue Sammlung", existing: ["Neue Sammlung"]), "Neue Sammlung 2")
        XCTAssertEqual(Logic.uniqueName(base: "Neue Sammlung", existing: ["neue sammlung", "Neue Sammlung 2"]), "Neue Sammlung 3")
    }
}

@MainActor
final class SidebarRenameStateTests: XCTestCase {
    func testReturnWithInvalidNameKeepsEditingAndShowsIssue() {
        let state = SidebarRenameState()
        let id = UUID()
        state.begin(.collection(id), name: "Alt")
        state.text = "  "
        XCTAssertNil(state.commit(current: "Alt", others: [], kind: .name))
        XCTAssertEqual(state.target, .collection(id))
        XCTAssertEqual(state.issue, SidebarRenameLogic.Issue.empty.message)
    }

    func testValidCommitEndsEditing() {
        let state = SidebarRenameState()
        let id = UUID()
        state.begin(.collection(id), name: "Alt")
        state.text = " Neu "
        let done = state.commit(current: "Alt", others: ["Anderes"], kind: .name)
        XCTAssertEqual(done, .init(target: .collection(id), name: "Neu"))
        XCTAssertNil(state.target)
    }

    func testUnchangedCommitIsNoOp() {
        let state = SidebarRenameState()
        state.begin(.group("P"), name: "P")
        XCTAssertNil(state.commit(current: "P", others: [], kind: .name))
        XCTAssertNil(state.target)
        XCTAssertNil(state.discardedIssue)
    }

    func testFocusLossWithInvalidNameDiscardsAndReports() {
        let state = SidebarRenameState()
        state.begin(.group("P"), name: "P")
        state.text = "Q"
        XCTAssertNil(state.commit(current: "P", others: ["Q"], kind: .name, fromFocusLoss: true))
        XCTAssertNil(state.target)
        XCTAssertNotNil(state.discardedIssue)
    }

    func testFocusLossWithValidNameCommits() {
        let state = SidebarRenameState()
        state.begin(.group("P"), name: "P")
        state.text = "R"
        XCTAssertEqual(state.commit(current: "P", others: [], kind: .name, fromFocusLoss: true)?.name, "R")
    }

    func testCancelAndSecondCommitAreHarmless() {
        let state = SidebarRenameState()
        state.begin(.group("P"), name: "P")
        state.text = "R"
        state.cancel()
        XCTAssertNil(state.commit(current: "P", others: [], kind: .name, fromFocusLoss: true), "nach Esc kein Doppel-Commit durch Fokusverlust")
    }
}

@MainActor
final class SidebarRenameUndoTests: XCTestCase {
    private func makeBrowser() -> (BrowserModel, UndoManager, VirtualCollectionStore, VirtualCollection) {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        var store = VirtualCollectionStore()
        let col = store.create(name: "Urlaub")
        b.collectionStore = store
        return (b, um, store, col)
    }

    private func perform(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    func testRenameCollectionUndoRedo() {
        let (b, um, original, col) = makeBrowser()
        perform(um) { XCTAssertTrue(b.renameCollection(id: col.id, to: "  Strand ")) }
        XCTAssertEqual(b.collectionStore.collection(id: col.id)?.name, "Strand")
        XCTAssertEqual(um.undoActionName, "Sammlung umbenennen")

        b.undo()
        XCTAssertEqual(b.collectionStore, original)
        XCTAssertEqual(um.redoActionName, "Sammlung umbenennen")

        b.redo()
        XCTAssertEqual(b.collectionStore.collection(id: col.id)?.name, "Strand")
        b.undo()
        XCTAssertEqual(b.collectionStore, original)
        XCTAssertFalse(b.canUndo)
    }

    func testRenameCollectionRejectsEmptyAndUnchanged() {
        let (b, um, original, col) = makeBrowser()
        // Ohne eigene Undo-Gruppe prüfen: eine leere Gruppe zählt je nach UndoManager-Zustand selbst als Schritt.
        XCTAssertFalse(b.renameCollection(id: col.id, to: "  "))
        XCTAssertFalse(b.renameCollection(id: col.id, to: "Urlaub"))
        XCTAssertEqual(b.collectionStore, original)
        XCTAssertFalse(um.canUndo, "abgelehnte Namen registrieren keinen Undo-Schritt")
    }

    func testRenameGroupUndoRedoAndDuplicateRejected() {
        let b = BrowserModel()
        b.persistCollections = { _ in }
        let um = UndoManager()
        um.groupsByEvent = false
        b.undoManager = um
        var store = VirtualCollectionStore()
        let photo = URL(filePath: "/tmp/photosort-test/A.jpg", directoryHint: .notDirectory)
        _ = store.createCurationGroup(name: "Alt", tiers: [.mustHave: [photo]])
        _ = store.createCurationGroup(name: "Andere", tiers: [.mustHave: [photo]])
        b.collectionStore = store

        perform(um) { XCTAssertFalse(b.renameCollectionGroup("Alt", to: "Andere")) }
        XCTAssertEqual(b.collectionStore, store)

        perform(um) { XCTAssertTrue(b.renameCollectionGroup("Alt", to: "Neu")) }
        XCTAssertTrue(b.collectionStore.groupNames.contains("Neu"))
        XCTAssertFalse(b.collectionStore.groupNames.contains("Alt"))
        b.undo()
        XCTAssertEqual(b.collectionStore, store)
        b.redo()
        XCTAssertTrue(b.collectionStore.groupNames.contains("Neu"))
    }

    func testCreateCollectionIsUndoable() {
        let (b, um, original, _) = makeBrowser()
        var created: VirtualCollection?
        perform(um) { created = b.createCollection(named: "Neue Sammlung") }
        XCTAssertNotNil(b.collectionStore.collection(id: created!.id))
        b.undo()
        XCTAssertEqual(b.collectionStore, original)
    }
}

/// Attrappe: merkt sich, auf welchem Thread `createFolder` lief, und legt nichts an.
private final class RecordingFolderSystem: FolderSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var _threads: [Bool] = []
    private var _taken: Set<String>
    var failure: Error?

    init(taken: Set<String> = []) { _taken = taken }

    var createdOnMainThread: [Bool] { lock.withLock { _threads } }

    func exists(at url: URL) -> Bool {
        lock.withLock {
            _threads.append(Thread.isMainThread)
            return _taken.contains(url.lastPathComponent)
        }
    }

    func createFolder(at url: URL) throws {
        if let failure { throw failure }
        lock.withLock {
            _threads.append(Thread.isMainThread)
            _taken.insert(url.lastPathComponent)
        }
    }
}

@MainActor
final class CreateFolderAsyncTests: XCTestCase {
    private let parent = URL(filePath: "/tmp/photosort-test/parent", directoryHint: .isDirectory)

    func testCreateFolderRunsOffMainThreadAndPicksFreeName() async {
        let b = BrowserModel()
        let fake = RecordingFolderSystem(taken: ["Neuer Ordner"])
        b.files.folderSystem = fake
        let url = await b.files.createFolder(in: parent, baseName: "Neuer Ordner")
        XCTAssertEqual(url?.lastPathComponent, "Neuer Ordner 2")
        XCTAssertFalse(fake.createdOnMainThread.isEmpty)
        XCTAssertFalse(fake.createdOnMainThread.contains(true), "Dateisystem-Zugriff darf nicht auf dem Hauptthread laufen")
    }

    func testCreateFolderFailureShowsToast() async {
        let b = BrowserModel()
        let fake = RecordingFolderSystem()
        fake.failure = PhotoSortError.message("Schreibschutz")
        b.files.folderSystem = fake
        let url = await b.files.createFolder(in: parent, baseName: "Neuer Ordner")
        XCTAssertNil(url)
        XCTAssertEqual(b.toasts.toasts.count, 1)
        XCTAssertTrue(b.toasts.toasts[0].message.contains("Schreibschutz"))
    }
}
