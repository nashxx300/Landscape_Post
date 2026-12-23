import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Galerie beim Bearbeiten (Taste G): die Session-Bilder aus dem Streifen als Raster
/// über der Bildfläche. Klick bearbeitet das Bild (die Galerie bleibt offen), Doppelklick, G, Return oder Esc
/// zurück zum Bild. ⌘/⇧-Klick markiert wie im Streifen, 6–8 setzen den Status, + − die Größe.
struct SessionGallery: View {
    @Bindable var app: AppModel
    @Bindable private var settings = SessionStripSettings.shared
    private var lib: LibraryModel { app.library }
    @FocusState private var focused: Bool
    @State private var width: Double = 800

    private let spacing = 8.0
    private let inset = 12.0
    /// Zellen im Format 3:2, Breite = Vorschaugröße wie in der Galerie von Sichten.
    private var cellWidth: Double { lib.thumbSize }
    private var columns: Int { max(1, Int((width - 2 * inset + spacing) / (cellWidth + 6 + spacing))) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if lib.filteredPhotos.isEmpty {
                Text("Keine Bilder – in Sichten einen Ordner oder ein Album wählen.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in key(press) }
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(lib.title.isEmpty ? tr("Session") : lib.title).font(.headline).lineLimit(1).truncationMode(.middle)
            Text("\(lib.filteredPhotos.count)").monospacedDigit().foregroundStyle(.secondary)
            if !app.stripMarked.isEmpty {
                Text("+\(app.stripMarked.count) markiert").foregroundStyle(Color.accentColor)
                    .tip(tr("Markierte Bilder"))
                    .onTapGesture { app.stripMarked = [] }
            }
            Spacer(minLength: 4)
            StarsFilterPicker(lib: lib).labelsHidden().fixedSize().controlSize(.small)
            Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
            Slider(value: Bindable(lib).thumbSize, in: LibraryModel.thumbSizes).frame(width: 110).controlSize(.small)
                .tip(SettingHelp.tooltip(tr("Vorschaugröße"), tr("Größe der Bilder in der Galerie (auch mit + und −).")))
            Image(systemName: "photo").foregroundStyle(.secondary)
            Button("Zurück zum Bild", systemImage: "photo") { close() }
                .controlSize(.small)
                .tip(tr("Zurück zum Bild") + CommandID.toggleGallery.hint)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var grid: some View {
        let photos = lib.filteredPhotos
        let cur = Set((app.project?.frames ?? []).map { SessionStrip.key($0.url) })
        let first = photos.first { cur.contains(SessionStrip.key($0.url)) }?.url
        let px = cellWidth > 260 ? 800 : 400
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth + 6), spacing: spacing), count: columns),
                          spacing: spacing) {
                    ForEach(photos, id: \.url) { p in
                        let k = SessionStrip.key(p.url)
                        VStack(spacing: 3) {
                            SessionThumb(lib: lib, photo: p, size: px, selected: cur.contains(k),
                                         marked: app.stripMarked.contains(k), width: cellWidth, height: cellWidth / 1.5)
                            Text(p.fileName).font(.caption2).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(cur.contains(k) ? .primary : .secondary)
                                .frame(width: cellWidth)
                        }
                        .id(p.url)
                        .contentShape(Rectangle())
                        .draggable(p.url) { ThumbnailImage(url: p.url, size: px).frame(width: 90, height: 60) }
                        .onTapGesture { click(p, open: cur.contains(k) && cur.count == 1) }
                    }
                }
                .padding(inset)
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .task(id: first) {
                guard let first else { return }
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(first, anchor: .center) }
            }
            .onChange(of: lib.thumbSize) {
                if let first { DispatchQueue.main.async { proxy.scrollTo(first, anchor: .center) } }
            }
        }
    }

    /// Klick wie im Streifen; Doppelklick bearbeitet das Bild und schließt die Galerie.
    private func click(_ p: PhotoInfo, open: Bool) {
        focused = true
        let double = (NSApp.currentEvent?.clickCount ?? 1) >= 2
        app.clickSessionStrip(p, open: open)
        if double, NSEvent.modifierFlags.isDisjoint(with: [.command, .shift]) { close() }
    }

    private func close() { settings.gallery = false }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard !press.modifiers.contains(.command) else { return .ignored }
        let plain = press.modifiers.isDisjoint(with: [.shift, .option, .control])
        if press.key == .return || press.key == .escape || press.key == .space { close(); return .handled }
        // Die Galerie bleibt beim Wechsel der Station offen: überall dieselben Tasten, auch über Kombinieren.
        for c in CommandID.matching(press, in: .light) {
            switch c {
            case .toggleGallery: close()
            case .thumbsLarger: lib.scaleThumbs(1.25)
            case .thumbsSmaller: lib.scaleThumbs(0.8)
            default:
                guard let label = c.statusLabel else { continue }
                app.setEditLabel(label)
            }
            return .handled
        }
        guard plain else { return .ignored }
        switch press.key {
        case .rightArrow: app.stepSession(by: 1)
        case .leftArrow: app.stepSession(by: -1)
        case .downArrow: app.stepSession(by: columns)
        case .upArrow: app.stepSession(by: -columns)
        default: return .ignored
        }
        return .handled
    }
}
