import LandscapeCore
import LandscapeEditor
import SwiftUI

// Station 3 in Worten: was „Aufbauen“ tun wird bzw. getan hat, was jede Ebene beiträgt und was als Nächstes zu
// tun ist. Ohne das sieht man nach dem Aufbauen oft nur die Basis (Wellen und Stapel haben eine leere Maske) und
// weiß nicht, ob etwas passiert ist.

/// Maskenstand einer Ebene für die Liste: kleine Vorschau und Anteil der sichtbaren Fläche.
struct MaskStat {
    var image: CGImage?
    var coverage: Double
}

/// Eine Zeile in Plan, Überblick oder Aufgabenliste.
struct GuideItem: Identifiable {
    let id = UUID()
    var symbol: String
    var text: String
    var done = false
    var layer: UUID?
    /// Prüfschritt, den man selbst abhakt (die App kann ihn nicht erkennen): sein Schlüssel.
    var check: String?
    /// Zeile führt in diese Station.
    var station: Station?
}

/// Selbst abgehakte Prüfschritte je Variante; gilt für die laufende Sitzung, nicht gespeichert.
@MainActor @Observable
final class CombineChecks {
    static let shared = CombineChecks()
    private var done: [String: Set<String>] = [:]

    func checked(_ variant: String) -> Set<String> { done[variant] ?? [] }
    func toggle(_ key: String, _ variant: String) {
        if done[variant, default: []].remove(key) == nil { done[variant, default: []].insert(key) }
    }
}

enum CombineGuide {
    // MARK: Vor dem Aufbauen

    /// Was „Aufbauen“ mit den Rollen dieses Projekts tun wird.
    static func plan(_ p: Project) -> [GuideItem] {
        func count(_ r: Role...) -> Int { p.frames.filter { r.contains($0.role) }.count }
        var out: [GuideItem] = []
        let pano = count(.pano), focus = count(.base, .focus), stack = count(.stack)
        let moments = count(.wave, .water), exposure = count(.exposure)
        let timeBlend = count(.timeBlend)
        if timeBlend > 0 || (CombineMethod.current(p) == .timeBlend && count(.base) >= 1) {
            let totalTime = timeBlend + count(.base)
            out.append(.init(symbol: "scope", text: tr("Alle \(totalTime) Aufnahmen werden entwickelt und auf Stativschwingungen ausgerichtet.")))
            out.append(.init(symbol: "clock.arrow.circlepath", text: tr("Chronologische Sortierung: Vom Tag bis zur Nacht (Basis = erster Zeitpunkt).")))
            if p.timeBlend.style == .smoothGradient {
                out.append(.init(symbol: "slider.horizontal.below.rectangle", text: tr("Fließender Verlauf (Day-to-Night): Masken blenden die Zeitzonen nahtlos in Sonnenrichtung ein.")))
            } else {
                out.append(.init(symbol: p.timeBlend.style.symbol, text: tr("Zeitscheiben (\(p.timeBlend.style.title)): Das Bild wird in grafische Segmente unterteilt.")))
            }
            out.append(.init(symbol: "paintbrush", text: tr("Nachtlichter (Laternen, Fenster, Verkehr) können punktuell mit dem Pinsel im Modus „Aufhellen“ in Tagbereiche übernommen werden.")))
            return out + unused(p)
        }
        if pano >= 2 {
            out.append(.init(symbol: "pano", text: tr("\(pano) Panorama-Teile werden zu einem Panorama zusammengesetzt (Überlappung finden, Nähte legen, weich überblenden).")))
            return out + unused(p)
        }
        let stars = count(.stars)
        if stars >= 2 {
            out.append(.init(symbol: "sparkles", text: tr("\(stars) Sternaufnahmen: Sterne finden, Horizont aus der Sterndichte bestimmen und jede Aufnahme auf die Sterne der mittleren ausrichten (die Erde dreht sich weiter).")))
            out.append(.init(symbol: "square.stack.3d.up", text: tr("Himmel stapeln: Mittelwert ohne Ausreißer – weniger Rauschen, Satelliten und Flugzeuge fallen heraus. Jede Aufnahme zählt nur mit ihrem Himmel, damit kein Saum über dem Horizont entsteht.")))
            if count(.base) > 0 {
                out.append(.init(symbol: "flashlight.on.fill", text: tr("Vordergrund aus der Basis-Aufnahme (z. B. angeleuchtet oder länger belichtet).")))
            } else if stack >= 2 {
                out.append(.init(symbol: "mountain.2", text: tr("Vordergrund: \(stack) Stapel-Aufnahmen ohne Ausrichtung gemittelt.")))
            } else {
                out.append(.init(symbol: "mountain.2", text: tr("Vordergrund: dieselben Aufnahmen ohne Ausrichtung gemittelt. Ist eine Aufnahme angeleuchtet, wird sie erkannt und als Vordergrund genommen.")))
            }
            out.append(.init(symbol: "circle.lefthalf.filled", text: tr("Der Himmel kommt mit einer Himmelsmaske über den Vordergrund; die Kante folgt Bäumen und Gipfelkreuz.")))
            return out + unused(p)
        }
        out.append(.init(symbol: "scope", text: tr("Alle Aufnahmen werden entwickelt und genau auf die Basis ausgerichtet.")))
        if focus >= 2 {
            out.append(.init(symbol: "camera.metering.center.weighted", text: tr("\(focus) Fokusaufnahmen: nach Bildwinkel sortieren und je Aufnahme eine Maske berechnen, wo sie am schärfsten ist.")))
        }
        if stack >= 2 {
            out.append(.init(symbol: "square.stack.3d.up", text: tr("\(stack) Stapel-Aufnahmen werden zu einer Ebene verrechnet (Mittelwert; bei verschiedenen Belichtungen HDR).")
                             + (focus == 0 ? "" : tr(" Sie liegt mit leerer Maske über der Basis und wird eingemalt."))))
        }
        if moments > 0 {
            out.append(.init(symbol: "water.waves", text: tr("\(moments) Momente (Welle/Wasser) werden Ebenen mit leerer Maske. Das Bild ändert sich dadurch noch nicht: Die gewünschte Welle malst du danach selbst ein.")))
        }
        if exposure > 0 {
            out.append(.init(symbol: "sun.max", text: exposure > 1
                                ? tr("\(exposure) Himmelsbelichtungen kommen nach oben, mit einer vorgeschlagenen Maske für den hellen Himmel.")
                                : tr("1 Himmelsbelichtung kommt nach oben, mit einer vorgeschlagenen Maske für den hellen Himmel.")))
        }
        if count(.sunstar) > 0 {
            out.append(.init(symbol: "sun.max.fill", text: tr("Die Sonnenstern-Aufnahme kommt mit leerer Maske nach oben; danach „Sonnenstern einsetzen“.")))
        }
        if count(.stars) > 0 {
            out.append(.init(symbol: "sparkles", text: tr("Die Sternenaufnahme kommt nach oben und bekommt den Himmel als Maske.")))
        }
        return out + unused(p)
    }

    private static func unused(_ p: Project) -> [GuideItem] {
        let n = p.frames.filter { $0.role == .unused }.count
        return n == 0 ? [] : [.init(symbol: "nosign", text: n > 1 ? tr("\(n) Aufnahmen werden nicht verwendet.") : tr("1 Aufnahme wird nicht verwendet."))]
    }

    // MARK: Ebenen

    /// Kurzer Name der Ebene für Aufgaben und Meldungen: der Dateiname der Aufnahme ohne Endung.
    static func name(_ l: Layer, _ p: Project) -> String {
        if l.pano != nil { return tr("Panorama") }
        if let s = l.stack { return s.skyOnly == true ? tr("Himmel-Stapel") : tr("Stapel") }
        return p.frame(l.frameID).map { ($0.info.fileName as NSString).deletingPathExtension } ?? "?"
    }

    /// Ebene mit Maske, die nirgends etwas zeigt.
    static func isEmptyMask(_ l: Layer, _ stat: MaskStat?) -> Bool {
        l.hasMask && stat.map { $0.coverage < 0.003 } == true
    }

    /// Wozu die Ebene da ist, in einem Satz.
    static func purpose(_ l: Layer, index: Int, _ p: Project, _ stat: MaskStat? = nil) -> String {
        if index > 0, isEmptyMask(l, stat) {
            switch p.frame(l.frameID)?.role {
            case .focus where l.stack == nil: return tr("Fokusschritt – die Maske ist leer, im Bild ist davon nichts zu sehen")
            case .exposure where l.stack == nil: return tr("Himmelsbelichtung – die Maske ist leer, im Bild ist davon nichts zu sehen")
            case .stars: return tr("Sterne – die Maske ist leer, im Bild ist davon nichts zu sehen")
            default: break
            }
        }
        if let f = p.frame(l.frameID), f.role == .timeBlend || (index == 0 && CombineMethod.current(p) == .timeBlend) {
            let t = f.info.date.map { Series.timeFormatter.string(from: $0) } ?? f.info.fileName
            return tr("Zeitpunkt \(index + 1) von \(p.layers.count) (\(t)) – \(index == 0 ? tr("Basis (Tag)") : tr("wird per Zeitverlauf eingeblendet"))")
        }
        if let pn = l.pano { return tr("Panorama aus \(pn.members.count) Aufnahmen – das Grundbild") }
        let night = p.frames.contains { $0.role == .stars }
        if let s = l.stack, s.skyOnly == true {
            return tr("Himmel: \(s.includedCount) Aufnahmen auf die Sterne ausgerichtet (\(s.mode.title)) – die Maske ist der Himmel")
        }
        if night && index == 0 {
            return l.stack.map { tr("Vordergrund: \($0.includedCount) Aufnahmen ohne Ausrichtung gemittelt") } ?? tr("Vordergrund – die Basis-Aufnahme (z. B. angeleuchtet)")
        }
        if let s = l.stack {
            return index == 0 ? tr("Stapel (\(s.mode.title)) – das Grundbild")
                : tr("Stapel (\(s.mode.title)) – mit weißem Pinsel dort einmalen, wo er wirken soll (Wasser glätten, Rauschen mindern)")
        }
        if index == 0 { return tr("Basis – das Grundbild, immer ganz sichtbar") }
        switch p.frame(l.frameID)?.role {
        case .focus: return tr("Fokusschritt – die Maske zeigt, wo diese Aufnahme schärfer ist als die darunter")
        case .exposure: return tr("Himmelsbelichtung – die Maske deckt den hellen Himmel ab")
        case .wave, .water: return tr("Moment – die gewünschte Welle mit weichem weißem Pinsel einmalen")
        case .sunstar: return tr("Sonnenstern – „Sonnenstern einsetzen“ setzt ihn an die Sonne")
        case .stars: return tr("Sterne – die Maske ist der Himmel")
        case .element: return tr("Bildelement – mit dem Verschieben-Werkzeug platzieren; was davor stehen soll, in der Maske schwarz ausmalen")
        default: return tr("Ebene")
        }
    }

    /// Kurzer Zustand für die Ebenenliste: Ist die Ebene im Ergebnis zu sehen?
    static func state(_ l: Layer, index: Int, _ stat: MaskStat?) -> (text: String, warn: Bool) {
        if index == 0 { return (tr("ganz sichtbar"), false) }
        if !l.visible { return (tr("ausgeblendet"), false) }
        if l.element == true, !l.hasMask { return (l.cutout != false ? tr("Motiv freigestellt") : tr("ganze Aufnahme"), false) }
        guard l.hasMask, let c = stat?.coverage else { return (tr("ganz sichtbar, deckt alles darunter ab"), true) }
        if c < 0.003 { return (tr("noch nicht eingemalt – im Bild unsichtbar"), true) }
        if c > 0.997 { return (tr("ganz sichtbar"), false) }
        let pct = c * 100
        return (pct < 1 ? tr("sichtbar auf < 1 % des Bildes") : String(format: tr("sichtbar auf %.0f %% des Bildes"), pct), false)
    }

    /// Überschrift einer Ebene: Panorama, Stapel oder Dateiname.
    static func title(_ l: Layer, _ p: Project) -> String {
        l.pano.map { tr("Panorama · \($0.members.count) Aufnahmen") }
            ?? l.stack.map { s in
                if s.skyOnly == true { return tr("Himmel · \(s.includedCount) Aufnahmen") }
                if p.frames.contains(where: { $0.role == .stars }), l.id == p.layers.first?.id { return tr("Vordergrund · \(s.includedCount) Aufnahmen") }
                return tr("Stapel · \(s.includedCount) Aufnahmen")
            } ?? p.frame(l.frameID)?.info.fileName ?? "?"
    }

    // MARK: Nach dem Aufbauen

    /// Aufgaben für dieses Projekt. Was die App erkennt, ist abgehakt; Prüfschritte (`check`) hakt man selbst ab.
    /// Ausgeblendete Ebenen erzeugen keine Aufgabe.
    static func tasks(_ p: Project, _ stats: [UUID: MaskStat]) -> [GuideItem] {
        guard let first = p.layers.first else { return [] }
        let t = TaskContext(p: p, stats: stats, upper: p.layers.dropFirst().filter(\.visible))
        var out: [GuideItem] = []
        if first.pano != nil {
            out.append(.init(symbol: "pano", text: tr("Panorama prüfen; Projektion (kugelförmig/zylindrisch) im Werkzeug „Gewählte Ebene“ wählen."),
                             layer: first.id, check: t.key("pano", [first])))
        }
        out += focusTasks(t)
        out += timeBlendTasks(t)
        out += elementTasks(t)
        out += momentTasks(t)
        out += nightTasks(t)
        out += stackAndExposureTasks(t)
        out += sunAndStarTasks(t)
        out.append(.init(symbol: "arrow.right.circle", text: tr("Danach weiter zu „Licht & Farbe“\(CommandID.station4.hint)."),
                         station: .light))
        return out
    }

    /// Was die Aufgabengruppen gemeinsam brauchen; `upper` sind die sichtbaren Ebenen über der Basis.
    private struct TaskContext {
        let p: Project
        let stats: [UUID: MaskStat]
        let upper: [Layer]

        func painted(_ l: Layer) -> Bool { (stats[l.id]?.coverage ?? 0) >= 0.003 }
        func role(_ l: Layer) -> Role? { p.frame(l.frameID)?.role }
        func names(_ l: [Layer]) -> String {
            let shown = l.prefix(3).map { CombineGuide.name($0, p) }.joined(separator: ", ")
            return l.count > 3 ? shown + " +\(l.count - 3)" : shown
        }
        func key(_ kind: String, _ l: [Layer]) -> String { ([kind] + l.map(\.id.uuidString)).joined(separator: "-") }
        /// Leere Maske: Hier gibt es nichts zu prüfen.
        func nothing(_ l: Layer) -> GuideItem {
            .init(symbol: "exclamationmark.circle", text: tr("\(CombineGuide.name(l, p)) trägt nichts bei – einmalen oder ausblenden."), layer: l.id)
        }
        func empty(_ l: Layer) -> Bool { CombineGuide.isEmptyMask(l, stats[l.id]) }
    }

    /// Fokusschritte: leere Masken melden, die übrigen prüfen lassen.
    private static func focusTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        let focus = t.upper.filter { $0.stack == nil && t.role($0) == .focus }
        for l in focus where t.empty(l) { out.append(t.nothing(l)) }
        let used = focus.filter { !t.empty($0) }
        if !used.isEmpty {
            out.append(.init(symbol: "camera.metering.center.weighted",
                             text: tr("Fokusmasken prüfen (\(t.names(used))): Ebene wählen, die Ansicht „Maske“ zeigt rot, wo sie nicht wirkt. Falsche Stellen mit hartem Pinsel korrigieren."),
                             layer: used.first?.id, check: t.key("focus", used)))
        }
        return out
    }

    /// Übergang zwischen den Zeitetappen und Nachtlichter.
    private static func timeBlendTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        let timeBlends = t.upper.filter { $0.stack == nil && t.role($0) == .timeBlend }
        if !timeBlends.isEmpty || CombineMethod.current(t.p) == .timeBlend {
            out.append(.init(symbol: "clock.arrow.circlepath",
                             text: tr("Time-Blend prüfen: Zeitebene wählen, Verlaufswinkel oder Zeitscheibenmuster im Werkzeug „Verrechnung“ anpassen."),
                             layer: timeBlends.first?.id, check: t.key("timeblend", timeBlends)))
            let night = timeBlends.last.map { name($0, t.p) } ?? ""
            out.append(.init(symbol: "paintbrush",
                             text: tr("Nachtlichter (Laternen, Fenster): Nachtebene \(night) wählen und im Mischmodus „Aufhellen“ punktuell in den Tagbereich malen."),
                             layer: timeBlends.last?.id, check: t.key("nightlights", timeBlends)))
        }
        return out
    }

    /// Bildelemente einer Montage platzieren.
    private static func elementTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        for l in t.upper where l.element == true {
            let placed = l.manual.map { !$0.isIdentity } ?? false
            if placed && t.empty(l) { out.append(t.nothing(l)); continue }
            out.append(.init(symbol: "scissors",
                             text: placed ? tr("\(name(l, t.p)) platziert. Was davor stehen soll (z. B. ein Stamm), mit schwarzem Pinsel in der Maske ausmalen.")
                                          : tr("\(name(l, t.p)) platzieren: Ebene wählen, Verschieben-Werkzeug, im Bild innen ziehen = verschieben, Ecke = skalieren, außen = drehen."),
                             done: placed, layer: l.id))
        }
        return out
    }

    /// Wellen und Wasser einmalen.
    private static func momentTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        let moments = t.upper.filter { $0.stack == nil && (t.role($0) == .wave || t.role($0) == .water) }
        if !moments.isEmpty {
            let used = moments.filter(t.painted)
            out.append(.init(symbol: "water.waves",
                             text: used.isEmpty ? tr("Welle einmalen (\(t.names(moments))): unten in der Leiste einen Moment anklicken und mit dem weichen Pinsel über die Stelle malen.")
                                                : tr("Welle eingemalt: \(t.names(used)) (\(used.count) von \(moments.count) Momenten). Weitere Momente unten anklicken."),
                             done: !used.isEmpty, layer: moments.first?.id))
        }
        return out
    }

    /// Sternenhimmel: Horizont prüfen und entwickeln.
    private static func nightTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        for l in t.upper where l.stack?.skyOnly == true {
            if t.empty(l) { out.append(t.nothing(l)); continue }
            out.append(.init(symbol: "sparkles",
                             text: tr("Horizont prüfen: Himmel-Stapel wählen, die Ansicht „Maske“ zeigt rot den Vordergrund. Säume mit „Maske verfeinern › Verkleinern“ bzw. dem Pinsel korrigieren; Aufnahmen mit Wolken oder Fehlern im Stapel abwählen."),
                             layer: l.id, check: t.key("horizon", [l])))
        }
        if t.upper.contains(where: { $0.stack?.skyOnly == true }) {
            out.append(.init(symbol: "slider.horizontal.3",
                             text: tr("Entwickeln\(CommandID.station2.hint): Vorgabe „Milchstraße“ als Startpunkt, Belichtung nach Bedarf. In „Licht & Farbe“ helfen „Sterne entrauschen“ und Himmel-Masken."),
                             check: "develop-night"))
        }
        return out
    }

    /// Stapel einmalen und Übergänge der Himmelsbelichtung ansehen.
    private static func stackAndExposureTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        for l in t.upper where l.stack != nil && l.stack?.skyOnly != true {
            out.append(.init(symbol: "square.stack.3d.up",
                             text: t.painted(l) ? tr("Stapel eingemalt.") : tr("Stapel einmalen: Ebene wählen und mit weißem Pinsel dort malen, wo er wirken soll (Wasser glätten, Rauschen mindern)."),
                             done: t.painted(l), layer: l.id))
        }
        for l in t.upper where l.stack == nil && t.role(l) == .exposure {
            if t.empty(l) { out.append(t.nothing(l)); continue }
            out.append(.init(symbol: "sun.max",
                             text: tr("\(name(l, t.p)): Übergang am Horizont ansehen. Bei hellem Saum „Maske verfeinern › Verkleinern“ ins Plus ziehen."),
                             layer: l.id, check: t.key("sky", [l])))
        }
        return out
    }

    /// Sonnenstern und Sterne einsetzen.
    private static func sunAndStarTasks(_ t: TaskContext) -> [GuideItem] {
        var out: [GuideItem] = []
        for l in t.upper where l.stack == nil && t.role(l) == .sunstar {
            out.append(.init(symbol: "sun.max.fill",
                             text: t.painted(l) ? tr("\(name(l, t.p)): Sonnenstern eingesetzt – mit \(CommandID.toggleDifference.keyText) die Ausrichtung prüfen.")
                                              : tr("\(name(l, t.p)) wählen und „Sonnenstern einsetzen“."),
                             layer: l.id, check: t.painted(l) ? t.key("sunstar", [l]) : nil))
        }
        for l in t.upper where l.stack == nil && t.role(l) == .stars {
            out.append(.init(symbol: "sparkles",
                             text: t.painted(l) ? tr("\(name(l, t.p)): Sterne über dem Himmel – Kante am Horizont prüfen.")
                                              : tr("\(name(l, t.p)): Ebene wählen und den Himmel als Maske nehmen (Wolken-Symbol unter „Maske“)."),
                             layer: l.id, check: t.painted(l) ? t.key("stars", [l]) : nil))
        }
        return out
    }
}

/// Liste aus Symbol und Text; Zeilen mit Ebene oder Ziel sind anklickbar, Prüfschritte am Symbol abhakbar.
struct GuideList: View {
    let items: [GuideItem]
    var checked: Set<String> = []
    var toggle: ((String) -> Void)?
    var go: ((Station) -> Void)?
    var select: ((UUID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { it in
                let done = it.done || it.check.map(checked.contains) == true
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if let key = it.check {
                        Button { toggle?(key) } label: { symbol(done ? "checkmark.circle.fill" : "circle", done) }
                            .buttonStyle(.plain)
                            .tip(done ? tr("Wieder öffnen") : tr("Als geprüft abhaken"))
                    } else {
                        symbol(done ? "checkmark.circle.fill" : it.symbol, done)
                    }
                    Text(it.text)
                        .foregroundStyle(it.station != nil ? Color.accentColor : done ? Color.secondary : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let s = it.station { go?(s) } else if let id = it.layer { select?(id) }
                        }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
            }
        }
    }

    private func symbol(_ name: String, _ done: Bool) -> some View {
        Image(systemName: name)
            .foregroundStyle(done ? Color.green : Color.secondary)
            .frame(width: 16)
    }
}

// MARK: Verrechnung

/// Wie die Aufnahmen verrechnet werden. Ergibt sich aus den Rollen und setzt sie beim Wählen für alle verwendeten
/// Aufnahmen; „Gemischt“ steht für Rollen, die in „Entwickeln“ einzeln vergeben wurden (z. B. Fokus + Himmel + Sterne).
enum CombineMethod: String, CaseIterable, Identifiable {
    case panorama, focus, exposure, hdr, stack, moments, milkyWay, timeBlend, montage, mixed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .panorama: tr("Panorama zusammensetzen")
        case .focus: tr("Fokus-Stacking")
        case .exposure: tr("Belichtungsreihe (Himmel)")
        case .hdr: tr("HDR (Belichtungsreihe zusammenfügen)")
        case .stack: tr("Stapel verrechnen")
        case .moments: tr("Momente einmalen (Wellen)")
        case .milkyWay: tr("Milchstraße (Himmel + Vordergrund)")
        case .timeBlend: tr("Time-Blend & Zeitscheiben")
        case .montage: tr("Montage (Bildelement einsetzen)")
        case .mixed: tr("Gemischt (Rollen einzeln)")
        }
    }

    var symbol: String {
        switch self {
        case .panorama: "pano"
        case .focus: "camera.metering.center.weighted"
        case .exposure: "sun.max"
        case .hdr: "camera.aperture"
        case .stack: "square.stack.3d.up"
        case .moments: "water.waves"
        case .milkyWay: "sparkles"
        case .timeBlend: "clock.arrow.circlepath"
        case .montage: "scissors"
        case .mixed: "square.3.layers.3d"
        }
    }

    var explanation: String {
        switch self {
        case .panorama: tr("Verschiedene Ausschnitte nebeneinander: Überlappungen finden, Nähte legen, weich überblenden.")
        case .focus: tr("Gleicher Ausschnitt, verschiedene Schärfeebenen: übereinanderlegen, je Stelle die schärfste Aufnahme.")
        case .exposure: tr("Gleicher Ausschnitt, verschiedene Belichtungen: Basis unten, dunklere Aufnahmen mit Himmelsmaske darüber.")
        case .hdr: tr("Gleicher Ausschnitt, verschiedene Belichtungen (z. B. Höhle, Gegenlicht): automatisch ausrichten und vor der Entwicklung zu einem kontrastreichen Bild verrechnen.")
        case .stack: tr("Gleicher Ausschnitt, viele Aufnahmen: zu einer Ebene verrechnen (Mittelwert, Median, Maximum oder HDR).")
        case .moments: tr("Gleicher Ausschnitt, verschiedene Wellen: Basis unten, jede andere Aufnahme als Moment zum Einmalen.")
        case .milkyWay: tr("Nachthimmel vom Stativ: Himmel auf die Sterne ausgerichtet und gestapelt, Vordergrund ohne Ausrichtung gemittelt oder aus einer angeleuchteten Aufnahme.")
        case .timeBlend: tr("Chronologischer Zeitverlauf vom Tag bis zur Nacht: fließender Übergang (Day-to-Night) oder geometrische Zeitscheiben mit ausgerichteten Stativ-Aufnahmen.")
        case .montage: tr("Verschiedene Motive: die Basis unten, aus den anderen Aufnahmen wird das Motiv freigestellt (z. B. ein Schiff) und frei platziert – verschieben, skalieren, drehen.")
        case .mixed: tr("Jede Aufnahme behält ihre Rolle aus „Entwickeln“ (z. B. Fokus, Himmel und Sterne in einem Bild).")
        }
    }

    /// Methode, die die aktuellen Rollen ergeben.
    static func current(_ p: Project) -> CombineMethod {
        let roles = p.frames.map(\.role).filter { $0 != .unused }
        guard roles.count >= 2 else { return .mixed }
        let r = Set(roles)
        if r == [.pano] { return .panorama }
        if r == [.stack] {
            let evs = p.frames.filter { $0.role != .unused }.compactMap(\.info.exposureValue)
            if let lo = evs.min(), let hi = evs.max(), hi - lo > 0.6 { return .hdr }
            if p.layers.first?.stack?.mode == .hdr { return .hdr }
            return .stack
        }
        if r.contains(.timeBlend) && r.isSubset(of: [.base, .timeBlend]) { return .timeBlend }
        if r.isSubset(of: [.base, .focus]), r.contains(.focus) { return .focus }
        if r.isSubset(of: [.base, .exposure]), r.contains(.exposure) { return .exposure }
        if r.isSubset(of: [.base, .wave, .water]), !r.isDisjoint(with: [.wave, .water]) { return .moments }
        if r.isSubset(of: [.base, .element]), r.contains(.element) { return .montage }
        if r.isSubset(of: [.base, .stack, .stars]), roles.filter({ $0 == .stars }).count >= 2 { return .milkyWay }
        return .mixed
    }

    /// Rolle einer hinzugenommenen Aufnahme, damit die Verrechnung bleibt; nil = nach Belichtung vorschlagen.
    var addedRole: Role? {
        switch self {
        case .panorama: .pano
        case .stack, .hdr: .stack
        case .focus: .focus
        case .exposure: .exposure
        case .moments: .wave
        case .milkyWay: .stars
        case .montage: .element
        case .timeBlend: .timeBlend
        case .mixed: nil
        }
    }

    /// Rollen aller verwendeten Aufnahmen setzen; die bisherige Basis bleibt Basis.
    func apply(_ p: inout Project) {
        guard self != .mixed else { return }
        let used = p.frames.indices.filter { p.frames[$0].role != .unused }
        let base = used.first { p.frames[$0].role == .base } ?? used.first
        for i in used {
            switch self {
            case .panorama: p.frames[i].role = .pano
            case .stack, .hdr: p.frames[i].role = .stack
            case .focus: p.frames[i].role = i == base ? .base : .focus
            case .exposure: p.frames[i].role = i == base ? .base : .exposure
            case .moments: p.frames[i].role = i == base ? .base : .wave
            // Alle als Sterne: Eine angeleuchtete Vordergrund-Aufnahme erkennt der Aufbau selbst.
            case .milkyWay: p.frames[i].role = .stars
            case .montage: p.frames[i].role = i == base ? .base : .element
            case .timeBlend:
                let sorted = used.sorted {
                    let da = p.frames[$0].info.date
                    let db = p.frames[$1].info.date
                    switch (da, db) {
                    case let (a?, b?) where a != b: return a < b
                    default: return p.frames[$0].info.fileName.localizedStandardCompare(p.frames[$1].info.fileName) == .orderedAscending
                    }
                }
                for (order, idx) in sorted.enumerated() {
                    p.frames[idx].role = order == 0 ? .base : .timeBlend
                }
            case .mixed: break
            }
        }
        p.layers = []
    }
}

extension Array {
    /// Lesen ohne Absturz bei veraltetem Index (Ansichten mit Index-Bindungen werden nach dem Leeren einer Liste
    /// noch einmal ausgewertet); Schreiben außerhalb wird ignoriert.
    subscript(safe i: Int) -> Element? {
        get { indices.contains(i) ? self[i] : nil }
        set { if let v = newValue, indices.contains(i) { self[i] = v } }
    }
}
