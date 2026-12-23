import Foundation
import PhotoSortCore

/// Ansichtswechsel sowie Logik von Vergleich (C) und Übersicht (N). Reine Modelllogik, ohne Dateizugriff.
extension BrowserModel {
    /// Obergrenze der Übersicht (Spez. 7.2: 2–12 Fotos).
    public static let surveyLimit = 12

    // MARK: Anzeigedaten

    public func photo(at url: URL) -> PhotoInfo? {
        visiblePhotos.first { $0.url == url }
    }

    /// Anzeigedaten für Vergleich, Übersicht und Filmstreifen. Die Stufe wird nur auf Wunsch bestimmt
    /// (lineare Suche in den Sammlungen, nicht für lange Filmstreifen).
    public func compareItem(for p: PhotoInfo, withTier: Bool = false) -> CompareItem {
        CompareItem(id: p.url.path, url: p.url, name: p.fileName, stars: rating(for: p).stars,
                    tier: withTier ? tier(of: p.url) : nil)
    }

    /// Stufe in der aktiven Fotobuch-Sammlung (Projekt-Gruppe).
    public func tier(of url: URL) -> CurationTier? {
        guard let group = ratings.activePhotobookGroup else { return nil }
        return collectionStore.tier(of: url, inGroup: group)
    }

    // MARK: Ansicht wechseln

    /// Foto der aktiven Seite im Vergleich.
    public var compareActiveURL: URL? {
        compareActiveSide == .pinned ? selection.pinned : compareCandidate
    }

    /// Das eine Foto, auf das Bewertung und Inspektor in der Ansicht wirken: aktive Seite im Vergleich, fokussierte
    /// Kachel der Übersicht. `nil`: es gilt die Auswahl.
    public var viewTarget: URL? {
        switch effectiveViewMode {
        case .compare: compareActiveURL
        case .survey: surveyFocus
        default: nil
        }
    }

    /// Wechselt die Ansicht (Werkzeugleiste und Tasten G/E/C/N). Vergleich und Übersicht brauchen mindestens zwei Fotos.
    public func switchView(to mode: BrowserViewMode) {
        guard mode != viewMode else { return }
        switch mode {
        case .grid: showGrid()
        case .loupe: showLoupe()
        case .compare: showCompare()
        case .survey: showSurvey()
        }
    }

    /// Zurück ins Raster. Aus dem Vergleich wird das aktive Foto zur Auswahl.
    public func showGrid() {
        settleFocusBeforeLeaving()
        loupeZoom = 1.0
        viewMode = .grid
    }

    public func showLoupe() {
        guard viewMode != .loupe else { return }
        settleFocusBeforeLeaving()
        viewMode = .loupe
    }

    /// Übernimmt das gerade betrachtete Foto als Fokus, bevor Vergleich/Übersicht verlassen wird.
    private func settleFocusBeforeLeaving() {
        switch viewMode {
        case .compare:
            if let url = compareActiveURL { selection.select(only: url) }
            selection.pinned = nil
            compareCandidate = nil
        case .survey:
            if let url = surveyFocus, selection.selection.contains(url) { selection.focus = url }
            surveyURLs = []
            surveyFocus = nil
        default: break
        }
    }

    // MARK: Vergleich

    /// `C`: links fixiertes Bild (`selection.pinned`, sonst erstes Ziel), rechts der Kandidat.
    /// - Returns: `false`, wenn weniger als zwei Fotos sichtbar sind.
    @discardableResult
    public func showCompare() -> Bool {
        let order = selection.order
        guard order.count >= 2 else {
            status = L("Vergleich braucht mindestens zwei sichtbare Fotos")
            return false
        }
        let targets = selection.targets.filter { order.contains($0) }
        let pinned = selection.pinned.flatMap { order.contains($0) ? $0 : nil } ?? targets.first ?? order[0]
        let candidate = targets.first { $0 != pinned } ?? Self.neighbour(of: pinned, in: order)
        if viewMode == .survey { surveyURLs = []; surveyFocus = nil }
        selection.pinned = pinned
        compareCandidate = candidate
        compareActiveSide = .candidate
        compareZoom.fit()
        viewMode = .compare
        return true
    }

    /// Nachbar zum Blättern: zuerst der folgende, am Ende der vorherige.
    static func neighbour(of url: URL, in order: [URL], excluding other: URL? = nil) -> URL? {
        guard let i = order.firstIndex(of: url) else { return order.first { $0 != other } }
        let after = order[(i + 1)...].first { $0 != other }
        return after ?? order[..<i].last { $0 != other }
    }

    /// ←/→: nur der Kandidat blättert; das fixierte Bild wird übersprungen.
    public func stepCandidate(_ step: Int) {
        let order = selection.order
        guard let cand = compareCandidate, var i = order.firstIndex(of: cand) else { return }
        let direction = step < 0 ? -1 : 1
        var remaining = abs(step)
        while remaining > 0 {
            var j = i + direction
            while order.indices.contains(j), order[j] == selection.pinned { j += direction }
            guard order.indices.contains(j) else { break }
            i = j
            remaining -= 1
        }
        compareCandidate = order[i]
        compareActiveSide = .candidate
    }

    public func selectCandidate(_ url: URL) {
        guard url != selection.pinned else { return }
        compareCandidate = url
        compareActiveSide = .candidate
    }

    /// ⏎: Der Kandidat wird das fixierte Bild; ein neuer Kandidat rückt nach.
    public func promoteCandidate() {
        guard let cand = compareCandidate else { return }
        selection.pinned = cand
        compareCandidate = Self.neighbour(of: cand, in: selection.order)
        compareActiveSide = .candidate
        compareZoom.fit()
    }

    /// ⌥⏎ (nur in einer Fotobuch-Sammlung): Stufen von A und B tauschen.
    @discardableResult
    public func swapCompareTiers() -> Bool {
        guard viewMode == .compare, let a = selection.pinned, let b = compareCandidate else { return false }
        guard ratings.swapTiers(a, b) else { return false }
        if case .collection = activeSource, let src = activeSource { loadSource(src) }
        return true
    }

    /// ⌥⏎ im Arbeitsbereich Fotobuch (ohne Vergleichsansicht): tauscht die Stufen der zwei ausgewählten Fotos.
    @discardableResult
    public func swapSelectedTiers() -> Bool {
        let t = selection.targets
        guard t.count == 2 else {
            status = L("Stufen tauschen: genau zwei Fotos auswählen")
            return false
        }
        // Ein noch nicht übernommener Vorschlag wird angezeigt: dort tauschen, nicht in den gespeicherten Sammlungen.
        if workspace == .photobook, photobook.pendingTiers != nil {
            guard let a = photobook.tier(of: t[0]), let b = photobook.tier(of: t[1]), a != b else {
                status = L("Stufen tauschen: beide Fotos müssen in verschiedenen Stufen liegen")
                return false
            }
            photobook.moveToTier([t[0]], b)
            photobook.moveToTier([t[1]], a)
            return true
        }
        return ratings.swapTiers(t[0], t[1])
    }

    // MARK: Übersicht

    /// `N`: die ausgewählten Fotos (2–12), sonst – aus dem Vergleich – beide Vergleichsfotos.
    @discardableResult
    public func showSurvey() -> Bool {
        let order = selection.order
        var urls = selection.targets.filter { order.contains($0) }
        if urls.count < 2, viewMode == .compare, let a = selection.pinned, let b = compareCandidate { urls = [a, b] }
        guard urls.count >= 2 else {
            status = L("Übersicht: mindestens zwei Fotos auswählen (⇧-Klick oder ⌘-Klick)")
            return false
        }
        if urls.count > Self.surveyLimit {
            urls = Array(urls.prefix(Self.surveyLimit))
            status = L("Übersicht zeigt höchstens \(Self.surveyLimit) Fotos – die ersten \(Self.surveyLimit) der Auswahl")
        }
        if viewMode == .compare { selection.pinned = nil; compareCandidate = nil }
        surveyURLs = urls
        surveyFocus = selection.focus.flatMap { urls.contains($0) ? $0 : nil } ?? urls[0]
        viewMode = .survey
        return true
    }

    public func stepSurveyFocus(_ step: Int) {
        guard let f = surveyFocus, let i = surveyURLs.firstIndex(of: f) else { surveyFocus = surveyURLs.first; return }
        surveyFocus = surveyURLs[min(max(i + step, 0), surveyURLs.count - 1)]
    }

    /// ⌫: entfernt das fokussierte Foto nur aus der Übersicht (nicht aus Datei, Sammlung oder Auswahl).
    public func removeFromSurvey(_ url: URL? = nil) {
        guard let target = url ?? surveyFocus, let i = surveyURLs.firstIndex(of: target) else { return }
        surveyURLs.remove(at: i)
        guard !surveyURLs.isEmpty else { showGrid(); return }
        if surveyFocus == target || surveyFocus == nil {
            surveyFocus = surveyURLs[min(i, surveyURLs.count - 1)]
        }
    }

    /// ⏎: übernimmt die verbliebenen Fotos in die Auswahl (bei einem einzelnen: dieses Foto) und kehrt ins Raster zurück.
    public func adoptSurvey() {
        guard !surveyURLs.isEmpty else { showGrid(); return }
        let urls = surveyURLs
        let focus = surveyFocus.flatMap { urls.contains($0) ? $0 : nil } ?? urls[0]
        surveyURLs = []
        surveyFocus = nil
        selection.selection = Set(urls)
        selection.focus = focus
        selection.anchor = focus
        loupeZoom = 1.0
        viewMode = .grid
    }

    // MARK: Abgleich mit der sichtbaren Liste

    /// Hält Vergleich/Übersicht gültig, wenn sich die sichtbaren Fotos ändern (Filter, Verschieben, Neuladen).
    /// Eine leere Liste (Neuladen) lässt den Zustand unangetastet.
    func reconcileViewMode() {
        let order = selection.order
        guard !order.isEmpty else { return }
        switch viewMode {
        case .compare:
            guard order.count >= 2 else { viewMode = .grid; selection.pinned = nil; compareCandidate = nil; return }
            if let p = selection.pinned, !order.contains(p) {
                selection.pinned = compareCandidate.flatMap { order.contains($0) ? $0 : nil } ?? order[0]
            }
            if selection.pinned == nil { selection.pinned = order[0] }
            if let c = compareCandidate, order.contains(c), c != selection.pinned { return }
            compareCandidate = Self.neighbour(of: selection.pinned ?? order[0], in: order)
        case .survey:
            let visible = Set(order)
            surveyURLs.removeAll { !visible.contains($0) }
            if surveyURLs.isEmpty { viewMode = .grid; surveyFocus = nil; return }
            if let f = surveyFocus, !surveyURLs.contains(f) { surveyFocus = surveyURLs[0] }
        default: break
        }
    }
}
