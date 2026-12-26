import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Wo der Streifen mit den Session-Bildern beim Bearbeiten steht, wie groß die Vorschauen sind.
/// Gilt für Entwickeln und Licht & Farbe gemeinsam.
@MainActor @Observable
final class SessionStripSettings {
    static let shared = SessionStripSettings()
    enum Edge: String, CaseIterable, Identifiable {
        case bottom, left, right
        var id: String { rawValue }
        var title: String { switch self { case .bottom: tr("Unten"); case .left: tr("Links"); case .right: tr("Rechts") } }
        /// Steht seitlich: Bilder untereinander.
        var isSide: Bool { self != .bottom }
    }

    var visible = UserDefaults.standard.object(forKey: "sessionStrip.visible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(visible, forKey: "sessionStrip.visible") }
    }
    var edge = Edge(rawValue: UserDefaults.standard.string(forKey: "sessionStrip.edge") ?? "") ?? .bottom {
        didSet { UserDefaults.standard.set(edge.rawValue, forKey: "sessionStrip.edge") }
    }
    /// Kantenlänge der Vorschauen in Punkten (unten: Höhe, seitlich: Breite).
    var size = UserDefaults.standard.object(forKey: "sessionStrip.size") as? Double ?? 90 {
        didSet { UserDefaults.standard.set(size, forKey: "sessionStrip.size") }
    }
    /// Galerie (Taste G): die Session-Bilder als Raster über Bildfläche und Streifen.
    var gallery = false
    static let sizes = 50.0...240.0
}

extension AppModel {
    /// Pfeiltaste beim Bearbeiten: im Session-Streifen ein Bild weiter und es bearbeiten (wie ein Klick darauf).
    /// ← → blättern, steht der Streifen seitlich auch ↑ ↓. Liefert false, wenn die Taste nicht dazugehört.
    func stepSessionStrip(_ e: NSEvent) -> Bool {
        let settings = SessionStripSettings.shared
        guard settings.visible, !cropUI.active,
              e.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        let d: Int
        switch e.keyCode {
        case 123: d = -1
        case 124: d = 1
        case 126 where settings.edge.isSide: d = -1
        case 125 where settings.edge.isSide: d = 1
        default: return false
        }
        stepSession(by: d)
        return true
    }

    /// Im Session-Streifen bzw. in der Galerie `d` Bilder weiter. In Entwickeln und Kombinieren wählt das innerhalb der
    /// offenen Serie nur die Aufnahme; sonst wird das nächste Bild geöffnet.
    func stepSession(by d: Int) {
        let photos = library.filteredPhotos
        guard !photos.isEmpty else { return }
        let keys = photos.map { SessionStrip.key($0.url) }
        let cur = Set((project?.frames ?? []).map { SessionStrip.key($0.url) })
        let inVariant = keys.indices.filter { cur.contains(keys[$0]) }
        let picksFrames = station == .develop || station == .combine
        let i: Int?
        if cur.count > 1, picksFrames {
            let chosen = chosenFrame.map { SessionStrip.key($0) }
            i = keys.indices.first { keys[$0] == chosen } ?? inVariant.first
        } else {
            // Ohne Wahl der Aufnahme (Licht & Farbe, Export) zählt die ganze Variante als ein Bild.
            i = d > 0 ? inVariant.last : inVariant.first
        }
        // Über den Rand: am ersten bzw. letzten Bild stehen bleiben (wichtig für ↑ ↓ in der Galerie).
        let j = i.map { min(max($0 + d, 0), photos.count - 1) } ?? (d > 0 ? 0 : photos.count - 1)
        guard j != i else { return }
        if cur.contains(keys[j]) {
            if picksFrames { stripMarked = []; selectFrame(of: keys[j]) }
        } else {
            stripMarked = []
            open(photos[j])
        }
    }

    /// Gewählte Aufnahme der offenen Variante: `currentFrame`, sonst die Basis.
    var chosenFrame: URL? {
        guard let frames = project?.frames else { return nil }
        if let c = currentFrame.map({ SessionStrip.key($0) }), let f = frames.first(where: { SessionStrip.key($0.url) == c }) {
            return f.url
        }
        return (frames.first { $0.role == .base } ?? frames.first)?.url
    }

    private func selectFrame(of key: String) {
        if let f = project?.frames.first(where: { SessionStrip.key($0.url) == key }) { selectFrame(f.url) }
    }

    /// Klick in den Streifen: ⌘ markiert ein Bild zusätzlich (oder nimmt es weg), ⇧ markiert alle bis zum offenen
    /// Bild – Ziele für „Anpassungen anwenden“. Ohne Sondertaste wird bei einer Serie die Aufnahme gewählt, ein Bild
    /// außerhalb der offenen Variante wird geöffnet.
    func clickSessionStrip(_ p: PhotoInfo) {
        let mods = NSEvent.modifierFlags
        let k = SessionStrip.key(p.url)
        let cur = Set((project?.frames ?? []).map { SessionStrip.key($0.url) })
        if mods.contains(.command) {
            guard !cur.contains(k) else { return }
            if stripMarked.remove(k) == nil { stripMarked.insert(k) }
        } else if mods.contains(.shift) {
            let photos = library.filteredPhotos
            guard let j = photos.firstIndex(where: { SessionStrip.key($0.url) == k }),
                  let i = photos.firstIndex(where: { cur.contains(SessionStrip.key($0.url)) }) else { return }
            for q in photos[min(i, j)...max(i, j)] where !cur.contains(SessionStrip.key(q.url)) {
                stripMarked.insert(SessionStrip.key(q.url))
            }
        } else {
            stripMarked = []
            if cur.contains(k) {
                if cur.count > 1 { selectFrame(of: k) }
            } else {
                open(p)
            }
        }
    }

    /// Rahmen im Streifen und in der Galerie: kräftig die gewählte Aufnahme, schwächer die übrigen der Serie.
    /// Wo keine Aufnahme gewählt wird (Licht & Farbe, Export), gelten alle gleich.
    var stripHighlight: (strong: Set<String>, weak: Set<String>) {
        let cur = Set((project?.frames ?? []).map { SessionStrip.key($0.url) })
        guard cur.count > 1, station == .develop || station == .combine, let c = chosenFrame else { return (cur, []) }
        let strong: Set<String> = [SessionStrip.key(c)]
        return (strong, cur.subtracting(strong))
    }
}

/// Stellt den Streifen mit den Bildern aus Sichten unter oder links neben die Bildfläche.
struct WithSessionStrip<Content: View>: View {
    @Bindable var app: AppModel
    @ViewBuilder var content: Content
    private var settings: SessionStripSettings { .shared }

    var body: some View {
        // Bildfläche und Streifen bleiben bestehen (kein neues Rendern), sind unter der Galerie aber unsichtbar.
        strip.opacity(settings.gallery ? 0 : 1)
            .overlay { if settings.gallery { SessionGallery(app: app) } }
    }

    @ViewBuilder
    private var strip: some View {
        if !settings.visible {
            content
        } else if settings.edge == .bottom {
            VSplitView {
                content.layoutPriority(1)
                SessionStrip(app: app).frame(minHeight: settings.size + 54, idealHeight: settings.size + 58)
            }
        } else {
            HSplitView {
                if settings.edge == .left { sideStrip }
                content.layoutPriority(1)
                if settings.edge == .right { sideStrip }
            }
        }
    }

    private var sideStrip: some View {
        SessionStrip(app: app).frame(minWidth: settings.size + 24, idealWidth: settings.size + 28,
                                     maxWidth: settings.size * 3 + 40)
    }
}

/// Bilder der Session (der in Sichten gezeigte Ordner oder das Album): Klick öffnet das Bild (`AppModel.open`),
/// bei einer Aufnahme der offenen Serie wird nur sie gewählt.
struct SessionStrip: View {
    @Bindable var app: AppModel
    @Bindable private var settings = SessionStripSettings.shared
    private var lib: LibraryModel { app.library }
    /// Nach einem Klick in den Streifen blättern die Pfeiltasten hier.
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if lib.photos.isEmpty {
                empty
            } else {
                strip
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: .down) { _ in
            guard let e = NSApp.currentEvent, e.type == .keyDown else { return .ignored }
            return app.stepSessionStrip(e) ? .handled : .ignored
        }
        // Variante direkt geöffnet (Sichten noch leer): den Capture-Ordner der Session zeigen.
        .onAppear { if lib.source == nil { showCapture() } }
    }

    private func showCapture() {
        guard let s = app.session else { return }
        app.show(.folder(s.url(.capture), recursive: s.url(.capture) == s.baseURL(.capture)))
    }

    /// Unten eine Zeile; seitlich (schmal) Titel und Menü über dem Filter.
    @ViewBuilder
    private var header: some View {
        if settings.edge == .bottom {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 4)
                StarsFilterPicker(lib: lib).labelsHidden().fixedSize().controlSize(.small)
                controls
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) { title; Spacer(minLength: 0); controls }
                StarsFilterPicker(lib: lib).labelsHidden().controlSize(.small)
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(lib.title.isEmpty ? tr("Session") : lib.title).font(.caption.bold()).lineLimit(1).truncationMode(.middle)
            Text("\(lib.filteredPhotos.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if !app.stripMarked.isEmpty {
                Text("+\(app.stripMarked.count) markiert").font(.caption).foregroundStyle(Color.accentColor)
                    .tip(tr("Markierte Bilder"))
                    .onTapGesture { app.stripMarked = [] }
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
            if settings.edge == .bottom {
                Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
                Slider(value: $settings.size, in: SessionStripSettings.sizes).frame(width: 90).controlSize(.small)
                    .tip(SettingHelp.tooltip(tr("Vorschaugröße"), tr("Größe der Session-Bilder im Streifen.")))
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
            IconButton(CommandID.toggleGallery.symbol, CommandID.toggleGallery.tooltip) { settings.gallery = true }
            Menu {
                Picker("Position", selection: $settings.edge) {
                    ForEach(SessionStripSettings.Edge.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                if settings.edge.isSide {
                    Divider()
                    Button("Größer") { settings.size = min(settings.size * 1.25, SessionStripSettings.sizes.upperBound) }
                    Button("Kleiner") { settings.size = max(settings.size / 1.25, SessionStripSettings.sizes.lowerBound) }
                }
                Divider()
                Button("Ausblenden") { settings.visible = false }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .tip(tr("Session-Bilder"))
    }

    @ViewBuilder
    private var empty: some View {
        VStack(spacing: 6) {
            Text("Keine Bilder – in Sichten einen Ordner oder ein Album wählen.").font(.caption).foregroundStyle(.secondary)
            if app.session != nil {
                Button("Capture-Ordner zeigen") { showCapture() }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Vergleich über den Pfad (Ordnerinhalte können relative URLs liefern, Varianten speichern absolute).
    static func key(_ u: URL) -> String { VariantIndex.key(u) }

    private var strip: some View {
        let photos = lib.filteredPhotos
        let cur = app.stripHighlight
        let first = photos.first { cur.strong.contains(Self.key($0.url)) }?.url
        return ScrollViewReader { proxy in
            Group {
                if settings.edge == .bottom {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 6) { cells(photos, cur) }.padding(6)
                    }
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 6) { cells(photos, cur) }.padding(6)
                    }
                }
            }
            // Zum bearbeiteten Bild rollen; beim ersten Anzeigen erst, wenn der Streifen gelegt ist.
            .task(id: first) {
                guard let first else { return }
                try? await Task.sleep(for: .milliseconds(100))
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(first, anchor: .center) }
            }
        }
    }

    private func cells(_ photos: [PhotoInfo], _ cur: (strong: Set<String>, weak: Set<String>)) -> some View {
        // Vorschau in doppelter Punktgröße laden, in zwei Stufen, damit der Cache trifft.
        let px = settings.size > 140 ? 800 : 400
        return ForEach(photos, id: \.url) { p in
            let selected = cur.strong.contains(Self.key(p.url))
            let related = cur.weak.contains(Self.key(p.url))
            let marked = app.stripMarked.contains(Self.key(p.url))
            // Feste Zellen im Format 3:2 (Hochformat steht darin), damit das Rollen zum Bild genau trifft.
            let side = settings.size
            SessionThumb(lib: lib, photo: p, size: px, selected: selected, related: related, marked: marked,
                         width: settings.edge == .bottom ? side * 1.5 : side,
                         height: settings.edge == .bottom ? side : side / 1.5)
                .tip(p.url.lastPathComponent)
                .id(p.url)
                .contentShape(Rectangle())
                // In Kombinieren ins Ebenen-Panel ziehen = als Ebene hinzufügen.
                .draggable(p.url) { ThumbnailImage(url: p.url, size: px).frame(width: 90, height: 60) }
                .onTapGesture {
                    focused = true
                    app.clickSessionStrip(p)
                }
        }
    }
}

/// Vorschau einer Session-Aufnahme in festem Rahmen mit Rand (bearbeitet/markiert), Farbetikett und Sternen;
/// für Streifen und Galerie.
struct SessionThumb: View {
    let lib: LibraryModel
    let photo: PhotoInfo
    let size: Int
    let selected: Bool
    /// Weitere Aufnahme der offenen Serie.
    let related: Bool
    let marked: Bool
    let width: Double
    let height: Double

    var body: some View {
        let r = lib.rating(photo.url)
        ThumbnailImage(url: photo.url, size: size)
            .frame(width: width, height: height)
            .padding(3)
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(selected ? Color.accentColor : marked ? Color.accentColor.opacity(0.55)
                            : related ? Color.accentColor.opacity(0.5) : .clear,
                        style: StrokeStyle(lineWidth: selected ? 3 : 2, dash: related && !marked && !selected ? [5, 3] : [])))
            .overlay(alignment: .bottomLeading) {
                if let c = Rating.color(r.label) {
                    Circle().fill(c).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1)).padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if r.stars != 0 {
                    Text(r.stars < 0 ? "✕" : "\(r.stars)★").font(.caption2.bold())
                        .padding(.horizontal, 3).background(.black.opacity(0.6), in: .rect(cornerRadius: 3))
                        .foregroundStyle(.white).padding(5)
                }
            }
    }
}
