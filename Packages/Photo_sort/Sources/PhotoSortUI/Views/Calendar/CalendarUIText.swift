import Foundation
import PhotoSortCore

/// Texte der Kalender-Ansichten als reine Funktionen (mit Tests).
enum CalendarUIText {
    /// „1 Foto“, „12 Fotos“.
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// „Durchsucht wird „Alpen“.“ bzw. „Durchsucht werden 3 Ordner, 2 Unterordner sind ausgeschlossen.“
    static func searchScope(_ s: ProjectSources) -> String {
        let what = s.sources.count == 1 ? L("wird „\(s.sources[0].lastPathComponent)“") : L("werden \(s.sources.count) Ordner")
        let out = s.excluded.count
        return L("Durchsucht \(what)") + (out == 0 ? "." : L(", \(count(out, L("Unterordner ist"), L("Unterordner sind"))) ausgeschlossen."))
    }

    /// „A3“ ohne Ausrichtung.
    static func sizeName(_ paper: CalendarPaper) -> String {
        switch paper {
        case .a4Landscape, .a4Portrait: "A4"
        case .a3Landscape, .a3Portrait: "A3"
        }
    }

    /// Auflösung für die Anzeige. Zu kleine Dateien nie auf 200 aufrunden, sonst widerspricht die Zahl der Warnung.
    static func dpi(longEdge: Int, paper: CalendarPaper, fullPage: Bool) -> Int {
        let dpi = paper.dpi(longEdge: longEdge, fullPage: fullPage)
        return paper.isTooSmall(longEdge: longEdge, fullPage: fullPage) ? min(dpi, 199) : dpi
    }

    static func tooSmall(longEdge: Int, paper: CalendarPaper, fullPage: Bool) -> String {
        L("Für \(fullPage ? L("eine ganze") : L("eine halbe")) \(sizeName(paper))-Seite zu klein (\(dpi(longEdge: longEdge, paper: paper, fullPage: fullPage)) dpi), in Landscape Post mit dem Rezept ‚Druck‘ neu ausgeben")
    }

    /// „4961 × 3307 px · 300 dpi“
    static func pixels(width: Int, height: Int, paper: CalendarPaper, fullPage: Bool) -> String {
        L("\(width) × \(height) px · \(dpi(longEdge: max(width, height), paper: paper, fullPage: fullPage)) dpi")
    }

    /// „Druck/Nebel 1.jpg · 6000 × 4000 px“
    static func version(_ v: FinishedVersion) -> String {
        L("\(v.url.deletingLastPathComponent().lastPathComponent)/\(v.url.lastPathComponent) · \(v.width) × \(v.height) px")
    }

    /// Lange Seite in Pixel für 300 dpi (aufgerundet).
    static func printPixels(_ paper: CalendarPaper) -> Int { Int((paper.longEdgeInches * 300).rounded(.up)) }

    /// „März, 4 von 12 Fotos im Kalender“; beim Titel (`count == nil`) der Dateiname.
    static func slot(_ slot: Int, photos: [URL], count: Int?, warning: Bool) -> String {
        var parts = [CalendarSlot.names[slot]]
        if let count {
            parts.append(L("\(photos.count) von \(Self.count(count, L("Foto"), L("Fotos"))) im Kalender"))
        } else {
            parts.append(photos.first.map { L("belegt mit \($0.lastPathComponent)") } ?? L("leer"))
        }
        if warning, !photos.isEmpty { parts.append(L("Warnung: zu klein oder noch nicht ausgegeben")) }
        return parts.joined(separator: ", ")
    }

    /// Monatsliste; zusammenhängende Monate (ab drei) als Bereich: „Jänner bis August, Dezember“.
    static func months(_ months: [Int]) -> String {
        var runs: [ClosedRange<Int>] = []
        for m in Set(months).sorted() where (1...12).contains(m) {
            if let last = runs.last, last.upperBound + 1 == m {
                runs[runs.count - 1] = last.lowerBound...m
            } else {
                runs.append(m...m)
            }
        }
        return runs.flatMap { r -> [String] in
            r.count > 2 ? [L("\(CalendarSlot.names[r.lowerBound]) bis \(CalendarSlot.names[r.upperBound])")]
                : r.map { CalendarSlot.names[$0] }
        }.joined(separator: ", ")
    }

    /// „81 fertige Dateien, 12 nur markiert, 30 aus anderen Jahren“; Nullen fallen weg.
    static func findings(_ f: CalendarInspectorFindings) -> String {
        var parts = [count(f.finished, L("fertige Datei"), L("fertige Dateien"))]
        if f.markedOnly > 0 { parts.append(L("\(f.markedOnly) nur markiert")) }
        if f.otherYears > 0 { parts.append(L("\(f.otherYears) aus anderen Jahren")) }
        if f.undated > 0 { parts.append(L("\(f.undated) ohne Datum")) }
        return parts.joined(separator: ", ")
    }

    /// Suche ohne Fund: der wahrscheinlichste Grund und was hilft.
    static func nothingFound(_ r: FinishedPhotoScanner.Result, year: Int?) -> String {
        if !r.unreachableFolders.isEmpty {
            return L("Keine Fotos gefunden. \(hint(.unreachableFolders(r.unreachableFolders))). Ist das Laufwerk angeschlossen?")
        }
        if let year, r.outsideYear > 0 {
            return L("Keine bearbeiteten Fotos aus \(year) gefunden, aber \(r.outsideYear) aus anderen Jahren. Rechts ein anderes Jahr wählen.")
        }
        return L("Keine bearbeiteten Fotos gefunden. Es zählen fertige Dateien im Ordner „Output“ und Fotos mit grünem Etikett. ")
            + L("Liegen in einem Ordner nur fertige Fotos, rechts „Alle Fotos hier sind bearbeitet“ einschalten.")
    }

    /// Meldung nach „Aktualisieren“: „3 neu, 2 größere Fassungen“.
    static func refreshed(_ o: CalendarRefresh.Outcome, unreachable: [URL]) -> String {
        var parts: [String] = []
        if o.added > 0 { parts.append(L("\(o.added) neu")) }
        if o.upgraded > 0 { parts.append(count(o.upgraded, L("größere Fassung"), L("größere Fassungen"))) }
        if o.excluded > 0 { parts.append(L("\(count(o.excluded, L("Foto"), L("Fotos"))) aus ausgeschlossenen Ordnern entfernt")) }
        let text = parts.isEmpty ? L("keine neuen Fotos") : parts.joined(separator: ", ")
        return L("Kalender aktualisiert: \(text)") + (unreachable.isEmpty ? "" : " · \(hint(.unreachableFolders(unreachable)))")
    }

    static func hint(_ hint: CalendarInspectorHint) -> String {
        switch hint {
        case .emptyMonths(let m):
            let n = Set(m).count
            return n == 12 ? L("Alle Monate sind leer") : L("\(count(n, L("Monat"), L("Monate"))) leer: \(months(m))")
        case .fewPhotos(let m):
            return L("\(count(Set(m).count, L("Monat"), L("Monate"))) mit weniger als \(CalendarSlot.photosPerMonth.lowerBound) Fotos: \(months(m))")
        case .manyPhotos(let m):
            return L("\(count(Set(m).count, L("Monat"), L("Monate"))) mit mehr als \(CalendarSlot.photosPerMonth.upperBound) Fotos: \(months(m))")
        case .tooSmall(let n, let paper):
            return L("\(count(n, L("Foto"), L("Fotos"))) für \(sizeName(paper)) zu klein")
        case .notExported(let n):
            return L("\(count(n, L("Foto"), L("Fotos"))) noch nicht ausgegeben")
        case .unreachableFolders(let urls):
            return urls.count == 1 ? L("Ordner nicht erreichbar: \(urls[0].lastPathComponent)") : L("\(urls.count) Ordner nicht erreichbar")
        case .missingFiles(let n):
            return n == 1 ? L("1 Datei fehlt") : L("\(n) Dateien fehlen")
        case .newPhotos(let n):
            return L("\(count(n, L("neues Foto"), L("neue Fotos"))) im Rest")
        }
    }

    /// Ordnername; bei gleichem Namen mehrerer Quellen mit Überordner („Fototour/Output“).
    static func sourceName(_ url: URL, among all: [URL]) -> String {
        let name = url.lastPathComponent
        guard all.contains(where: { $0 != url && $0.lastPathComponent == name }) else { return name }
        return "\(url.deletingLastPathComponent().lastPathComponent)/\(name)"
    }

    /// Meldung nach der Ausgabe.
    static func exportResult(_ r: CalendarExportSheetResult) -> String {
        let files = count(r.exportedCount, L("Datei"), L("Dateien"))
        return r.wasCancelled ? L("Abgebrochen, \(files) bereits ausgegeben") : L("\(files) ausgegeben")
    }
}
