import Foundation

/// Bündelt Render-Anforderungen und rendert außerhalb des Hauptthreads: Alles, was in einem Durchlauf der
/// Hauptschleife anfragt (mehrere Beobachter derselben Änderung, schnelle Zeigerereignisse beim Ziehen), ergibt
/// **ein** Rendern mit dem neuesten Stand. Läuft gerade eines, wird danach genau einmal mit dem dann neuesten
/// Stand gerendert (neueste gewinnt). Regler und Maus bleiben so bedienbar, während die GPU rechnet.
///
/// Ein Durchlauf hat drei Teile:
/// 1. `prepare` (Hauptthread) sammelt die Eingaben ein (Projekt als Wert, Ansicht, Auswahl) und liefert die Arbeit –
///    oder nil, wenn es nichts zu rendern gibt.
/// 2. Die Arbeit läuft auf einer eigenen Warteschlange und greift nur auf die Engines zu (die halten dafür ihre
///    Sperre, siehe `LightEngine.withLock`) und auf das, was `prepare` eingesammelt hat.
/// 3. Ihr Ergebnis, ein Abschluss, läuft wieder im Hauptthread (Ausgabe setzen, Zwischenspeicher merken).
@MainActor
public final class RenderScheduler {
    public typealias Finish = @MainActor () -> Void
    public typealias Work = () -> Finish

    private let prepare: () -> Work?
    private let queue: DispatchQueue
    /// Seit dem letzten Start angefordert.
    private var pending = false
    /// Ein Durchlauf ist eingeplant oder läuft.
    private var busy = false
    /// Angefordert / tatsächlich gerendert (für Messungen; `LP_RENDER_STATS=1` schreibt sie mit).
    public private(set) var requests = 0, runs = 0
    private let log = ProcessInfo.processInfo.environment["LP_RENDER_STATS"] != nil
    private let name: String

    public init(_ name: String, prepare: @escaping () -> Work?) {
        self.name = name
        self.prepare = prepare
        queue = DispatchQueue(label: "LandscapePost.render.\(name)", qos: .userInteractive)
    }

    /// Rendern anfordern; startet, sobald die Hauptschleife frei ist und kein Durchlauf mehr läuft.
    public func request() {
        requests += 1
        pending = true
        startIfIdle()
    }

    /// Wartet, bis ein laufender Durchlauf fertig gerechnet hat (blockiert kurz den Hauptthread). Für Arbeiten, die
    /// die Engine lange ohne Sperre brauchen, z. B. den Aufbau in Kombinieren. Sein Abschluss läuft danach wie üblich.
    public func waitUntilIdle() {
        queue.sync {}
    }

    private func startIfIdle() {
        guard pending, !busy else { return }
        busy = true
        DispatchQueue.main.async { [weak self] in self?.start() }
    }

    private func start() {
        pending = false
        guard let work = prepare() else { busy = false; startIfIdle(); return }
        runs += 1
        let t0 = Date()
        let run = runs
        nonisolated(unsafe) let job = work
        queue.async { [weak self] in
            nonisolated(unsafe) let finish = job()
            DispatchQueue.main.async {
                finish()
                guard let self else { return }
                if self.log {
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    FileHandle.standardError.write("\(self.name): \(run) von \(self.requests) Anforderungen gerendert, \(ms) ms\n".data(using: .utf8)!)
                }
                self.busy = false
                self.startIfIdle()
            }
        }
    }
}
