import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Filter der Galerie: Sterne und Farben ankreuzen (leer = alle),
/// dazu ein Suchtext für den Dateinamen und Medienart (Alle / Fotos / Videos).
struct PhotoFilter: Equatable {
    enum MediaKind: String, CaseIterable {
        case all, photos, videos
    }
    /// -1 = abgelehnt, 0 = ohne Sterne, 1–5.
    var stars: Set<Int> = []
    /// Farbnamen aus `Rating.labels`, "" = ohne Farbe.
    var labels: Set<String> = []
    var text = ""
    var mediaKind: MediaKind = .all

    var isActive: Bool {
        !stars.isEmpty || !labels.isEmpty || !text.trimmingCharacters(in: .whitespaces).isEmpty || mediaKind != .all
    }
}

extension LibraryModel {
    func passes(_ p: PhotoInfo) -> Bool {
        switch filter.mediaKind {
        case .all: break
        case .photos: if p.isVideo { return false }
        case .videos: if !p.isVideo { return false }
        }
        let r = rating(p.url)
        if !filter.stars.isEmpty, !filter.stars.contains(r.stars) { return false }
        if !filter.labels.isEmpty, !filter.labels.contains(r.label ?? "") { return false }
        let t = filter.text.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, !p.fileName.localizedCaseInsensitiveContains(t) { return false }
        return true
    }

    /// Anzahl je Sternwert und je Farbe (über alle Aufnahmen, wie die Zähler im Filter-Werkzeug).
    var starCounts: [Int: Int] { Dictionary(grouping: photos) { rating($0.url).stars }.mapValues(\.count) }
    var labelCounts: [String: Int] { Dictionary(grouping: photos) { rating($0.url).label ?? "" }.mapValues(\.count) }

    // MARK: Auswahl (Bearbeiten-Menü)

    func selectAll() { select(visibleURLs) }

    /// Nur die fokussierte bleibt ausgewählt (sie ist das Ziel der Tasten).
    func deselectAll() { selection = focused.map { [$0] } ?? [] }

    func invertSelection() { select(visibleURLs.filter { !selection.contains($0) }) }

    func select(stars n: Int) { select(visibleURLs.filter { rating($0).stars == n }) }

    func select(label l: String) { select(visibleURLs.filter { (rating($0).label ?? "") == l }) }

    private func select(_ urls: [URL]) {
        selection = Set(urls)
        if let f = focused, selection.contains(f) { return }
        focused = urls.first
    }
}

/// Leiste über der Galerie: Filter, Suche, Anzahl und Größe der Vorschauen.
struct GalleryBar: View {
    @Bindable var lib: LibraryModel
    var showSidebar: Binding<Bool>? = nil
    var loupe: Binding<Bool>? = nil
    /// Tastaturfokus zurück an die Galerie (nach der Suche).
    var refocus: () -> Void
    @State private var showFilter = false

    var body: some View {
        let videoCount = lib.photos.filter(\.isVideo).count
        let photoCount = lib.photos.count - videoCount
        HStack(spacing: 10) {
            if let showSidebar, lib.card == nil {
                Button {
                    showSidebar.wrappedValue.toggle()
                    refocus()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(.borderless)
                .tip(tr("Ordner- und Serienleiste links ein-/ausblenden"))
            }
            Button { showFilter.toggle() } label: {
                Label(summary, systemImage: lib.filter.isActive
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .tip(tr("Filter"))
            .popover(isPresented: $showFilter, arrowEdge: .bottom) { FilterPanel(lib: lib) }
            if lib.filter.isActive {
                Button("Filter aufheben", systemImage: "xmark.circle.fill") { lib.filter = PhotoFilter(); refocus() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).tip(tr("Filter aufheben"))
            }
            if videoCount > 0 || lib.filter.mediaKind != .all {
                Picker("Medien", selection: $lib.filter.mediaKind) {
                    Text("Alle (\(lib.photos.count))").tag(PhotoFilter.MediaKind.all)
                    Text("Fotos (\(photoCount))").tag(PhotoFilter.MediaKind.photos)
                    Text("Videos (\(videoCount))").tag(PhotoFilter.MediaKind.videos)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: lib.filter.mediaKind) { _, _ in refocus() }
            }
            TextField("Dateiname", text: $lib.filter.text)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                .onSubmit(refocus)
                .tip(SettingHelp.tooltip(tr("Dateiname suchen")))
            Spacer()
            let shown = lib.visibleURLs.count
            Text((lib.filter.isActive ? tr("\(shown) von \(lib.photos.count)") : tr("\(lib.photos.count) Aufnahmen"))
                 + (lib.selection.count > 1 ? tr(" · \(lib.selection.count) ausgewählt") : ""))
                .monospacedDigit().foregroundStyle(.secondary)
            if let loupe {
                Button {
                    loupe.wrappedValue = true
                    refocus()
                } label: {
                    Label("Einzelbild", systemImage: "photo")
                }
                .disabled(lib.focused == nil && lib.photos.isEmpty)
                .tip(tr("Einzelbild-Ansicht / Video-Player (Leertaste oder \(CommandID.toggleGallery.keyText))"))
            }
            Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
            Slider(value: $lib.thumbSize, in: LibraryModel.thumbSizes)
                .frame(width: 120).controlSize(.small)
                .tip(SettingHelp.tooltip(tr("Vorschaugröße")))
            Image(systemName: "photo").imageScale(.large).foregroundStyle(.secondary)
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.bar)
    }

    private var summary: String {
        let f = lib.filter
        var parts: [String] = []
        if !f.stars.isEmpty {
            switch lib.minStars {
            case -1: parts.append(tr("abgelehnt"))
            case 1...5: parts.append(tr("ab \(lib.minStars) ★"))
            default: parts.append(f.stars.sorted().map { $0 < 0 ? "✕" : $0 == 0 ? tr("ohne ★") : "\($0)★" }.joined(separator: " "))
            }
        }
        if !f.labels.isEmpty { parts.append(f.labels.count == 1 ? (f.labels.first!.isEmpty ? tr("ohne Farbe") : f.labels.first!) : tr("\(f.labels.count) Farben")) }
        return parts.isEmpty ? tr("Filter") : parts.joined(separator: " · ")
    }
}

/// Sterne und Farben zum Ankreuzen mit Anzahl.
struct FilterPanel: View {
    @Bindable var lib: LibraryModel

    var body: some View {
        let sc = lib.starCounts, lc = lib.labelCounts
        VStack(alignment: .leading, spacing: 8) {
            Text("Bewertung").font(.headline)
            ForEach([5, 4, 3, 2, 1, 0, -1], id: \.self) { n in
                row(isOn: lib.filter.stars.contains(n), count: sc[n] ?? 0) {
                    if n > 0 { StarsView(stars: n).font(.system(size: 10)) }
                    else { Text(n < 0 ? "Abgelehnt" : "Ohne Sterne") }
                } toggle: { toggle(&lib.filter.stars, n) }
            }
            HStack {
                ForEach(1...5, id: \.self) { n in
                    Button("ab \(n)") { lib.minStars = n }.tip(tr("Ab \(n) Sternen"))
                }
            }
            .controlSize(.small)
            if lib.card == nil {
                Divider()
                Text("Farbe").font(.headline)
                ForEach(Rating.labels + [""], id: \.self) { l in
                    row(isOn: lib.filter.labels.contains(l), count: lc[l] ?? 0) {
                        if let c = Rating.color(l) { Circle().fill(c).frame(width: 10, height: 10) }
                        Text(l.isEmpty ? tr("Ohne Farbe") : l)
                    } toggle: { toggle(&lib.filter.labels, l) }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Zurücksetzen") { lib.filter = PhotoFilter() }.disabled(!lib.filter.isActive)
            }
        }
        .padding(14)
        .frame(width: 240)
    }

    private func toggle<T>(_ s: inout Set<T>, _ v: T) {
        if s.contains(v) { s.remove(v) } else { s.insert(v) }
    }

    private func row<L: View>(isOn: Bool, count: Int, @ViewBuilder label: () -> L, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                label()
                Spacer()
                Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
