import Foundation
import Observation

/// Kurze Rückmeldung, optional mit Aktion („Rückgängig“).
public struct Toast: Identifiable {
    public let id = UUID()
    public var message: String
    public var actionTitle: String?
    public var action: (() -> Void)?
    /// Fehler bleiben stehen, bis man sie schließt.
    public var isError = false
}

/// Modell für kurze Rückmeldungen. Noch ohne Oberfläche (Phase D2); die Statuszeile bleibt vorerst bestehen.
@Observable @MainActor
public final class ToastCenter {
    public private(set) var toasts: [Toast] = []

    public init() {}

    @discardableResult
    public func show(_ message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) -> UUID {
        let toast = Toast(message: message, actionTitle: actionTitle, action: action)
        toasts.append(toast)
        if toasts.count > 5 { toasts.removeFirst(toasts.count - 5) }
        return toast.id
    }

    /// Fehlermeldung; dieselbe steht nie doppelt da.
    public func showError(_ message: String) {
        toasts.removeAll { $0.isError && $0.message == message }
        toasts.append(Toast(message: message, isError: true))
        if toasts.count > 5 { toasts.removeFirst(toasts.count - 5) }
    }

    public func dismissAll() { toasts.removeAll() }

    public func dismiss(_ id: UUID) {
        toasts.removeAll { $0.id == id }
    }
}
