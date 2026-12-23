import XCTest
@testable import PhotoSortCore
@testable import PhotoSortUI

@MainActor
final class WorkspaceTests: XCTestCase {
    private func browser() -> BrowserModel {
        BrowserModel(initialFolder: nil)
    }

    func testDefaultWorkspaceIsLibrary() {
        XCTAssertEqual(browser().workspace, .library)
    }

    func testSwitchToPhotobookAndBack() {
        let b = browser()
        b.switchWorkspace(.photobook)
        XCTAssertEqual(b.workspace, .photobook)
        b.switchWorkspace(.library)
        XCTAssertEqual(b.workspace, .library)
    }

    /// „Importieren …“ (⇧⌘I, Menü und Werkzeugleiste) wechselt in den Arbeitsbereich Import; einen Dialog gibt es nicht mehr.
    func testImportSwitchesToImportWorkspace() {
        let b = browser()
        b.switchWorkspace(.photobook)
        b.switchWorkspace(.import)
        XCTAssertEqual(b.workspace, .import)
        b.switchWorkspace(.library)
        XCTAssertEqual(b.workspace, .library)
    }

    /// Menü „Darstellung“: ein Eintrag je Arbeitsbereich (ohne eigenes Kürzel), auch aus dem Arbeitsbereich Fotobuch heraus.
    func testEveryWorkspaceIsReachableFromEveryOther() {
        let b = browser()
        for from in Workspace.allCases {
            for to in Workspace.allCases {
                b.switchWorkspace(from)
                b.switchWorkspace(to)
                XCTAssertEqual(b.workspace, to)
            }
        }
    }

    /// Zauberstab, Werkzeugleiste und Leerzustand: Arbeitsbereich Fotobuch mit „Neues Projekt“ und den Ordnern der Ansicht.
    func testAssistantEntryOpensNewPhotobookProjectWithSuggestedFolders() {
        let b = browser()
        let dir = URL(filePath: "/tmp/photosort-test-assistent", directoryHint: .isDirectory)
        b.activeSource = .folder(dir)
        XCTAssertEqual(b.workspace, .library)
        b.startPhotobookProject()
        XCTAssertEqual(b.workspace, .photobook)
        XCTAssertTrue(b.photobook.hasProject)
        XCTAssertNil(b.photobook.selectedGroup)
        XCTAssertEqual(b.photobook.folders, [dir.standardizedFileURL])
    }

    /// „Projekt bearbeiten“ im Kontextmenü: Arbeitsbereich Fotobuch mit dem gewählten Projekt.
    func testEditProjectEntryOpensThatProject() {
        let b = browser()
        b.persistCollections = { _ in }
        var store = VirtualCollectionStore()
        _ = store.createCurationGroup(name: "Testreise", tiers: [.mustHave: [], .nice: [], .additional: [], .rest: []], replaceExisting: true)
        b.collectionStore = store
        b.editPhotobookProject("Testreise")
        XCTAssertEqual(b.workspace, .photobook)
        XCTAssertEqual(b.photobook.selectedGroup, "Testreise")
        XCTAssertEqual(b.photobook.projectName, "Testreise")
        b.photobook.closeProject()
    }

    func testKeyWorkspaceMapping() {
        XCTAssertEqual(Workspace.import.keyWorkspace, .importieren)
        XCTAssertEqual(Workspace.library.keyWorkspace, .sichten)
        XCTAssertEqual(Workspace.photobook.keyWorkspace, .fotobuch)
    }

    func testToggleBothSidebars() {
        let b = browser()
        XCTAssertTrue(b.showSidebar && b.showInspector)
        b.toggleBothSidebars()
        XCTAssertFalse(b.showSidebar || b.showInspector)
        b.toggleBothSidebars()
        XCTAssertTrue(b.showSidebar && b.showInspector)
        // Gemischter Zustand: erst beide ausblenden.
        b.showInspector = false
        b.toggleBothSidebars()
        XCTAssertFalse(b.showSidebar || b.showInspector)
    }

    func testAnnounceSetsStatusAndToastWithUndo() {
        let b = browser()
        b.announce("Test", undoable: true)
        XCTAssertEqual(b.status, "Test")
        XCTAssertEqual(b.toasts.toasts.last?.message, "Test")
        XCTAssertEqual(b.toasts.toasts.last?.actionTitle, "Rückgängig")
        b.announce("Ohne")
        XCTAssertNil(b.toasts.toasts.last?.actionTitle)
    }
}

@MainActor
final class FilterBarStateTests: XCTestCase {
    func testToggleStarChangesFilterAndNotifies() {
        let f = FilterState()
        var calls = 0
        f.onFilterChanged = { calls += 1 }
        XCTAssertFalse(f.isFiltered)
        f.toggleStar(1)
        XCTAssertFalse(f.starsFilter.contains(1))
        XCTAssertTrue(f.isFiltered)
        XCTAssertEqual(calls, 1)
        f.toggleStar(1)
        XCTAssertFalse(f.isFiltered)
    }

    func testToggleLabelSetsAndClears() {
        let f = FilterState()
        f.toggleLabel("Rot")
        XCTAssertEqual(f.labelFilter, "Rot")
        f.toggleLabel("Blau")
        XCTAssertEqual(f.labelFilter, "Blau")
        f.toggleLabel("Blau")
        XCTAssertNil(f.labelFilter)
    }

    func testResetFiltersKeepsSortOrder() {
        let f = FilterState()
        f.starsFilter = [4, 5]
        f.fileTypes = .raw
        f.labelFilter = "Grün"
        f.sortOrder = .name
        f.resetFilters()
        XCTAssertFalse(f.isFiltered)
        XCTAssertEqual(f.starsFilter, IngestSettings.allStars)
        XCTAssertEqual(f.sortOrder, .name)
    }
}
