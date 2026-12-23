import Foundation
import Observation

/// Eine laufende Hintergrundaufgabe (Laden, Metadaten, Größenberechnung, später Analyse/Export/Import).
public struct ActivityTask: Identifiable, Equatable {
    public let id: UUID
    public var title: String
    /// 0…1, `nil` = unbestimmt.
    public var progress: Double?
    public var isCancellable: Bool
}

/// Zentrale Übersicht der laufenden Hintergrundaufgaben. Erst einmal nur das Modell –
/// die Statusleiste/Popover-Oberfläche folgt in Phase D2.
@Observable @MainActor
public final class ActivityCenter {
    public private(set) var tasks: [ActivityTask] = []
    @ObservationIgnored private var cancelHandlers: [UUID: () -> Void] = [:]

    /// Laufende Aufgaben aller Fenster.
    private static var running: Set<UUID> = []
    static var anyRunning: Bool { !running.isEmpty }

    public init() {}

    public var isBusy: Bool { !tasks.isEmpty }

    /// Meldet eine Aufgabe an. `cancel` macht sie abbrechbar.
    @discardableResult
    public func begin(title: String, progress: Double? = nil, cancel: (() -> Void)? = nil) -> UUID {
        let id = UUID()
        Self.running.insert(id)
        tasks.append(ActivityTask(id: id, title: title, progress: progress, isCancellable: cancel != nil))
        if let cancel { cancelHandlers[id] = cancel }
        return id
    }

    public func update(_ id: UUID, title: String? = nil, progress: Double?) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        if let title { tasks[i].title = title }
        tasks[i].progress = progress.map { min(max($0, 0), 1) }
    }

    public func finish(_ id: UUID?) {
        guard let id else { return }
        Self.running.remove(id)
        tasks.removeAll { $0.id == id }
        cancelHandlers[id] = nil
    }

    /// Bricht eine Aufgabe ab (ruft ihren Abbruch-Handler) und entfernt sie.
    public func cancel(_ id: UUID) {
        let handler = cancelHandlers[id]
        finish(id)
        handler?()
    }
}
