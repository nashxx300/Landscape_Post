import AppKit
import PhotoSortCore
import SwiftUI

/// Verdrahtet den Dialog „Kalender ausgeben“ mit `CalendarExporter`.
struct CalendarExportHost: View {
    let plan: CalendarExportPlan
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CalendarExportSheetDraft()
    @State private var phase = CalendarExportSheetPhase.ready
    @State private var problem: String?
    /// Der Vorschlag für den Zielordner soll eine Wahl des Nutzers nicht überschreiben.
    @State private var hasChosen = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        CalendarExportSheet(info: info, draft: $draft, phase: phase, actions: actions)
            .task {
                let title = plan.info.title, sources = plan.sources
                let url = await Task.detached(priority: .userInitiated) {
                    CalendarExportPlan.suggestedDestination(title: title, sources: sources)
                }.value
                if !hasChosen, draft.destination == nil { draft.destination = url }
            }
            .task(id: draft.destination) {
                problem = nil
                guard let destination = draft.destination else { return }
                let bad = await isSearched(destination)
                if !Task.isCancelled { problem = bad ? Tip.Calendar.exportInSource : nil }
            }
            .onDisappear { task?.cancel() }
            .interactiveDismissDisabled(isRunning)
    }

    private var isRunning: Bool { if case .running = phase { true } else { false } }

    private var info: CalendarExportSheetInfo {
        var i = plan.info
        i.destinationProblem = problem
        return i
    }

    private var actions: CalendarExportSheetActions {
        var a = CalendarExportSheetActions()
        a.onChooseDestination = chooseDestination
        a.onStart = start
        a.onCancel = { task?.cancel() }
        a.onReveal = { if let d = draft.destination { NSWorkspace.shared.open(d) } }
        a.onClose = { dismiss() }
        a.onHelp = { HelpCenter.open(.kalenderAusgabe) }
        return a
    }

    private func isSearched(_ destination: URL) async -> Bool {
        let sources = plan.sources
        return await Task.detached(priority: .userInitiated) { CalendarExportPlan.isSearched(destination, sources: sources) }.value
    }

    private func chooseDestination() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = L("Wählen")
        p.message = L("Zielordner für die Kalenderbilder wählen, außerhalb der Quellordner")
        p.directoryURL = draft.destination?.deletingLastPathComponent()
        guard p.runModal() == .OK, let url = p.url else { return }
        hasChosen = true
        draft.destination = url
    }

    private func start() {
        guard !isRunning, let destination = draft.destination else { return }
        let items = plan.items(includeNice: draft.includeNice), d = draft
        phase = .running(done: 0, total: items.count, file: "")
        task = Task {
            // Noch einmal prüfen: Der Start kann schneller sein als die Prüfung nach der Wahl.
            guard !(await isSearched(destination)) else {
                problem = Tip.Calendar.exportInSource
                phase = .ready
                return
            }
            let work = Task.detached(priority: .userInitiated) {
                await CalendarExporter.export(items: items, destination: destination, maxLongEdge: d.maxLongEdge,
                                              jpegQuality: d.jpegQuality) { done, total, file in
                    Task { @MainActor in
                        if case .running(let before, _, _) = phase, done >= before { phase = .running(done: done, total: total, file: file) }
                    }
                }
            }
            let r = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            let result = CalendarExportSheetResult(exportedCount: r.exported.count, errors: r.errors, wasCancelled: r.cancelled)
            phase = .finished(result)
            browser.status = L("Kalender „\(plan.info.title)“: \(CalendarUIText.exportResult(result))")
        }
    }
}
