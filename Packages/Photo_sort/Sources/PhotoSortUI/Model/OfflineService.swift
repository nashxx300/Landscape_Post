import AppKit
import Observation
import PhotoSortCore

/// „Offline verfügbar“: hält die Vorschauen der gewählten Projekte auf dem Mac aktuell und weiß, welche Laufwerke fehlen.
@Observable @MainActor
public final class OfflineService {
    struct Usage: Equatable {
        var available: Int
        var total: Int
        var bytes: Int64
    }

    /// Vorhandene Vorschauen je Projekt.
    private(set) var usage: [String: Usage] = [:]
    /// Nicht angeschlossene Laufwerke je Projekt.
    private(set) var missing: [String: [String]] = [:]

    @ObservationIgnored private unowned let browser: BrowserModel
    @ObservationIgnored var previews = OfflinePreviews.shared
    @ObservationIgnored var metadata = PhotoMetadataCache.shared
    /// Ersetzbar für Tests.
    @ObservationIgnored var mounted: () -> Set<String> = Volumes.mounted
    /// Erst die laufende App gleicht von selbst ab. Tests und Bildschirmfotos dürfen die echten Vorschauen nicht anfassen.
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var knownPaths: Set<String> = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(browser: BrowserModel) { self.browser = browser }

    /// Beim Start der App: Vorschauen abgleichen und auf An- und Abstecken von Laufwerken achten.
    public func start() {
        guard !isActive else { return }
        isActive = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumesDidChange() }
            })
        }
        refreshMissing()
        knownPaths = offlinePaths
        // Eine leere Sammlungsdatei kann auch beschädigt sein: dann nichts aufräumen.
        sync(cleanUp: !browser.collectionStore.collections.isEmpty)
    }

    // MARK: Laufwerke

    /// Namen der fehlenden Laufwerke für diese Dateien oder Ordner.
    func missingVolumes(for urls: some Sequence<URL>) -> [String] {
        Volumes.missing(in: urls.lazy.map(\.path), mounted: mounted())
    }

    /// Meldet einen Fehler und gibt `false` zurück, wenn ein Laufwerk fehlt.
    func requireVolumes(for urls: some Sequence<URL>, _ consequence: String) -> Bool {
        let names = missingVolumes(for: urls)
        guard !names.isEmpty else { return true }
        browser.fail("\(Self.notConnected(names)). \(consequence)")
        return false
    }

    static func notConnected(_ names: [String]) -> String {
        let list = names.map { L("„\($0)“") }.formatted(.list(type: .and).locale(AppLanguage.locale))
        return names.count == 1 ? L("Das Laufwerk \(list) ist nicht angeschlossen") : L("Die Laufwerke \(list) sind nicht angeschlossen")
    }

    func volumesDidChange() {
        let before = missing
        refreshMissing()
        guard before != missing else { return }
        browser.photobook.volumesDidChange()
        sync()
    }

    private func refreshMissing() {
        let store = browser.collectionStore, now = mounted()
        var out: [String: [String]] = [:]
        for g in store.groupNames {
            let names = Volumes.missing(in: store.collections(inGroup: g).lazy.flatMap(\.items), mounted: now)
            if !names.isEmpty { out[g] = names }
        }
        if out != missing { missing = out }
    }

    // MARK: Projekte

    func isOffline(_ group: String) -> Bool { browser.collectionStore.isOffline(group: group) }

    /// Ohne Laufwerk lässt sich nichts vorbereiten, und Ausschalten nähme gerade dann die Bilder weg.
    func toggleDisabledReason(_ group: String) -> String? {
        missing[group].map { L("\(Self.notConnected($0)). Ändern lässt sich das erst wieder mit Laufwerk.") }
    }

    func setOffline(_ on: Bool, group: String) {
        guard browser.collectionStore.groupNames.contains(group), isOffline(group) != on else { return }
        refreshMissing()
        if let reason = toggleDisabledReason(group) { browser.fail(reason); return }
        var store = browser.collectionStore
        store.setOffline(on, group: group)
        browser.saveCollections(store)
        knownPaths = offlinePaths
        sync(cleanUp: !on)
        if !on { browser.announce(L("Offline-Vorschauen von „\(group)“ entfernt, die Fotos bleiben unverändert")) }
    }

    /// Nach jeder Änderung an Sammlungen. Verschieben zwischen Stufen ändert die Menge der Fotos nicht.
    func collectionsDidChange() {
        guard isActive else { return }
        refreshMissing()
        let paths = offlinePaths
        guard paths != knownPaths || Set(usage.keys) != offlineGroups else { return }
        knownPaths = paths
        sync()
    }

    private var offlineGroups: Set<String> {
        let store = browser.collectionStore
        return Set(store.groupNames.filter { store.isOffline(group: $0) })
    }

    private func paths(of group: String) -> [String] { browser.collectionStore.collections(inGroup: group).flatMap(\.items) }
    private var offlinePaths: Set<String> { Set(offlineGroups.flatMap(paths(of:))) }

    // MARK: Abgleich

    private struct Report: Sendable {
        var created = 0
        var unreadable = 0
        var problem: String?
    }

    /// Bringt die Vorschauen auf den Stand der Projekte. Ein laufender Abgleich wird abgelöst.
    func sync(cleanUp: Bool = false) {
        let old = task
        old?.cancel()
        let groups = offlineGroups
        let byGroup = Dictionary(uniqueKeysWithValues: groups.map { ($0, paths(of: $0)) })
        let previews = self.previews, metadata = self.metadata, now = mounted()
        let activity = browser.activity
        task = Task { [weak self] in
            await old?.value
            guard !Task.isCancelled else { return }
            let all = Set(byGroup.values.joined())
            let reachable = all.filter { p in Volumes.name(ofPath: p).map(now.contains) ?? true }.sorted()
            let plan = await Self.detached { () -> (work: [URL], enoughSpace: Bool) in
                if cleanUp { previews.removeAll(except: all) }
                let urls = reachable.map { URL(filePath: $0, directoryHint: .notDirectory) }
                let work = urls.filter { u in
                    !Task.isCancelled && (previews.needsUpdate(u) == true
                                          || (previews.has(u) && !metadata.contains(path: u.path)))
                }
                let need = Int64(work.count) * OfflinePreviews.estimatedBytes + 2_000_000_000
                return (work, work.isEmpty || (previews.freeBytes ?? .max) >= need)
            }
            guard let self, !Task.isCancelled else { return }
            await self.refreshUsage(byGroup)
            var report = Report()
            if !plan.enoughSpace {
                let gb = Int64(plan.work.count) * OfflinePreviews.estimatedBytes
                report.problem = L("Zu wenig Platz auf dem Mac für die Offline-Vorschauen: Es fehlen Bilder von ")
                    + L("\(BrowserModel.fotos(plan.work.count)), dafür braucht es rund \(gb.formatted(.byteCount(style: .file))) und etwas Reserve.")
            } else if !plan.work.isEmpty {
                let id = activity.begin(title: L("Offline-Vorschauen"), progress: 0) { [weak self] in self?.task?.cancel() }
                report = await Self.detached {
                    await Self.run(plan.work, previews: previews, metadata: metadata) { done in
                        Task { @MainActor in
                            activity.update(id, title: L("Offline-Vorschauen \(done)/\(plan.work.count)"),
                                            progress: Double(done) / Double(plan.work.count))
                        }
                    }
                }
                activity.finish(id)
                await self.refreshUsage(byGroup)
            }
            guard !Task.isCancelled else { return }
            if let problem = report.problem {
                self.browser.fail(problem)
            } else if report.created > 0 {
                self.browser.status = L("Offline-Vorschauen fertig: \(BrowserModel.fotos(report.created))")
                    + (report.unreadable > 0 ? L(", \(report.unreadable) nicht lesbar") : "")
            }
        }
    }

    /// Wartet auf den laufenden Abgleich (für Tests).
    func waitForSync() async { await task?.value }

    private func refreshUsage(_ byGroup: [String: [String]]) async {
        let previews = self.previews
        let new = await Self.detached {
            byGroup.mapValues { paths -> Usage in
                let u = previews.usage(of: paths)
                return Usage(available: u.count, total: Set(paths).count, bytes: u.bytes)
            }
        }
        guard !Task.isCancelled else { return }
        usage = new
    }

    /// Wie `Task.detached`, gibt aber einen Abbruch weiter.
    private nonisolated static func detached<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
        let t = Task.detached(priority: .utility) { await work() }
        return await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
    }

    /// Vier Fotos gleichzeitig: schnell genug, ohne das Laufwerk für die Anzeige zu blockieren.
    private nonisolated static func run(_ urls: [URL], previews: OfflinePreviews, metadata: PhotoMetadataCache,
                                        progress: @escaping @Sendable (Int) -> Void) async -> Report {
        typealias Step = (outcome: OfflinePreviews.Outcome?, problem: String?)
        return await withTaskGroup(of: Step.self) { group in
            var report = Report()
            var next = urls.makeIterator()
            var done = 0
            func add() {
                guard report.problem == nil, !Task.isCancelled, let u = next.next() else { return }
                group.addTask {
                    autoreleasepool { () -> Step in
                        do {
                            let outcome = try previews.update(u)
                            // Datum und Sterne gehören dazu: Ohne sie stimmen Tage und Reihenfolge unterwegs nicht.
                            if outcome == .created || outcome == .current {
                                let infos = Library.scan([u], workers: 1)
                                let ratings = Library.ratings(for: infos, workers: 1)
                                metadata.store(infos, ratings: Dictionary(zip(infos.map(\.url), ratings), uniquingKeysWith: { a, _ in a }))
                            }
                            return (outcome, nil)
                        } catch {
                            return (nil, L("Offline-Vorschauen lassen sich nicht speichern: \(error.localizedDescription)"))
                        }
                    }
                }
            }
            for _ in 0..<4 { add() }
            while let step = await group.next() {
                done += 1
                if step.outcome == .created { report.created += 1 }
                if step.outcome == .unreadable { report.unreadable += 1 }
                if report.problem == nil { report.problem = step.problem }
                if done % 10 == 0 || done == urls.count { progress(done) }
                add()
            }
            return report
        }
    }
}
