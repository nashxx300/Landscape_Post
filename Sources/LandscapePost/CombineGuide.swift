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

    /// Wozu die Ebene da ist, in einem Satz.
    static func purpose(_ l: Layer, index: Int, _ p: Project) -> String {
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

    // MARK: Nach dem Aufbauen

    /// Aufgaben für dieses Projekt, die erledigten abgehakt.
    static func tasks(_ p: Project, _ stats: [UUID: MaskStat]) -> [GuideItem] {
        guard let first = p.layers.first else { return [] }
        var out: [GuideItem] = []
        func painted(_ l: Layer) -> Bool { (stats[l.id]?.coverage ?? 0) >= 0.003 }
        let upper = Array(p.layers.dropFirst())
        func role(_ l: Layer) -> Role? { p.frame(l.frameID)?.role }
        if first.pano != nil {
            out.append(.init(symbol: "pano", text: tr("Panorama prüfen; Projektion (kugelförmig/zylindrisch) links wählen."), layer: first.id))
        }
        let focus = upper.filter { $0.stack == nil && role($0) == .focus }
        if !focus.isEmpty {
            out.append(.init(symbol: "camera.metering.center.weighted",
                             text: tr("Fokusmasken prüfen: Fokusebene wählen, „Maske rot“ zeigt, wo sie nicht wirkt. Falsche Stellen mit hartem Pinsel korrigieren."),
                             layer: focus.first?.id))
        }
        let moments = upper.filter { $0.stack == nil && (role($0) == .wave || role($0) == .water) }
        let timeBlends = upper.filter { $0.stack == nil && role($0) == .timeBlend }
        if !timeBlends.isEmpty || CombineMethod.current(p) == .timeBlend {
            out.append(.init(symbol: "clock.arrow.circlepath",
                             text: tr("Time-Blend prüfen: Zeitebene wählen, Verlaufswinkel oder Zeitscheibenmuster links anpassen."),
                             done: true, layer: timeBlends.first?.id))
            out.append(.init(symbol: "paintbrush",
                             text: tr("Nachtlichter (Laternen, Fenster): Nachtebene wählen und im Mischmodus „Aufhellen“ punktuell in den Tagbereich malen."),
                             done: false, layer: timeBlends.last?.id))
        }
        for l in upper where l.element == true {
            let placed = l.manual.map { !$0.isIdentity } ?? false
            out.append(.init(symbol: "scissors",
                             text: placed ? tr("Bildelement platziert. Was davor stehen soll (z. B. ein Stamm), mit schwarzem Pinsel in der Maske ausmalen.")
                                          : tr("Bildelement platzieren: Ebene wählen, Verschieben-Werkzeug, im Bild innen ziehen = verschieben, Ecke = skalieren, außen = drehen."),
                             done: placed, layer: l.id))
        }
        if !moments.isEmpty {
            let n = moments.filter(painted).count
            out.append(.init(symbol: "water.waves",
                             text: n == 0 ? tr("Welle einmalen: unten in der Leiste einen Moment anklicken und mit dem weichen Pinsel über die Stelle malen.")
                                          : tr("Welle eingemalt (\(n) von \(moments.count) Momenten genutzt). Weitere Momente unten anklicken."),
                             done: n > 0, layer: moments.first?.id))
        }
        for l in upper where l.stack?.skyOnly == true {
            out.append(.init(symbol: "sparkles",
                             text: tr("Horizont prüfen: Himmelsebene wählen, „Maske rot“ zeigt den Vordergrund. Säume mit „Maske verfeinern › Verkleinern“ bzw. dem Pinsel korrigieren; Aufnahmen mit Wolken oder Fehlern im Stapel abwählen."),
                             done: painted(l), layer: l.id))
        }
        if upper.contains(where: { $0.stack?.skyOnly == true }) {
            out.append(.init(symbol: "slider.horizontal.3",
                             text: tr("Entwickeln\(CommandID.station2.hint): Vorgabe „Milchstraße“ als Startpunkt, Belichtung nach Bedarf. In „Licht & Farbe“ helfen „Sterne entrauschen“ und Himmel-Masken.")))
        }
        for l in upper where l.stack != nil && l.stack?.skyOnly != true {
            out.append(.init(symbol: "square.stack.3d.up",
                             text: painted(l) ? tr("Stapel eingemalt.") : tr("Stapel einmalen: Ebene wählen und mit weißem Pinsel dort malen, wo er wirken soll (Wasser glätten, Rauschen mindern)."),
                             done: painted(l), layer: l.id))
        }
        for l in upper where l.stack == nil && role(l) == .exposure {
            out.append(.init(symbol: "sun.max",
                             text: tr("Himmel prüfen: Übergang am Horizont ansehen. Bei hellem Saum „Maske verfeinern › Verkleinern“ ins Plus ziehen."),
                             done: painted(l), layer: l.id))
        }
        for l in upper where l.stack == nil && role(l) == .sunstar {
            out.append(.init(symbol: "sun.max.fill",
                             text: painted(l) ? tr("Sonnenstern eingesetzt – mit \(CommandID.toggleDifference.keyText) die Ausrichtung prüfen.") : tr("Sonnenstern-Ebene wählen und „Sonnenstern einsetzen“."),
                             done: painted(l), layer: l.id))
        }
        for l in upper where l.stack == nil && role(l) == .stars {
            out.append(.init(symbol: "sparkles",
                             text: painted(l) ? tr("Sterne über dem Himmel – Kante am Horizont prüfen.") : tr("Sterne: Ebene wählen und den Himmel als Maske nehmen (Wolken-Symbol unter „Maske“)."),
                             done: painted(l), layer: l.id))
        }
        out.append(.init(symbol: "arrow.right.circle", text: tr("Danach weiter zu „Licht & Farbe“\(CommandID.station4.hint).")))
        return out
    }
}

/// Liste aus Symbol und Text; Zeilen mit Ebene sind anklickbar.
struct GuideList: View {
    let items: [GuideItem]
    var select: ((UUID) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { it in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: it.done ? "checkmark.circle.fill" : it.symbol)
                        .foregroundStyle(it.done ? Color.green : Color.secondary)
                        .frame(width: 16)
                    Text(it.text)
                        .foregroundStyle(it.done ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
                .contentShape(Rectangle())
                .onTapGesture { if let id = it.layer { select?(id) } }
            }
        }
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
