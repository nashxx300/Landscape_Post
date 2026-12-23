import PhotoSortCore
import SwiftUI

/// Filterleiste (Spez. Kap. 4, 32 pt, nur in „Sichten“): Sterne, Etikett, Dateityp, Sortierung, Unterordner.
/// Bindet direkt an `FilterState`; die Logik (Umschalten, Zurücksetzen) lebt dort.
struct FilterBar: View {
    @Environment(FilterState.self) private var filter
    @Environment(BrowserModel.self) private var browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Bei wenig Platz seitlich rollen. Sonst erzwingt die Leiste ihre volle Breite und schiebt
        // Seitenleiste und Inspektor aus dem Fenster.
        ViewThatFits(in: .horizontal) {
            controls()
            controls(iconOnlyReset: true)
            ScrollView(.horizontal) { controls(iconOnlyReset: true) }.scrollIndicators(.never)
        }
        .frame(height: DKShell.filterBarHeight)
        .background(DK.Surface.panel)
    }

    private func controls(iconOnlyReset: Bool = false) -> some View {
        @Bindable var filter = filter
        return HStack(spacing: DK.Space.m) {
            StarFilterPicker(stars: $filter.starsFilter, isFilter: true)

            labelChips

            Picker("Dateityp", selection: $filter.fileTypes) {
                ForEach(SessionImport.FileTypes.allCases, id: \.self) { Text($0.filterTitle).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .help(Tip.Browser.fileTypes)

            Picker("Sortierung", selection: $filter.sortOrder) {
                ForEach(PhotoSortOrder.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .help(Tip.Browser.sortOrder)

            Toggle(isOn: $filter.includeSubfolders) {
                Image(systemName: "list.bullet.indent")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help(Tip.Browser.subfolders)
            .accessibilityLabel("Unterordner einlesen")

            Toggle(isOn: Binding(get: { browser.showTimeline }, set: { on in
                withAnimation(DK.Motion.fast(reduce: reduceMotion)) { browser.showTimeline = on }
            })) {
                Label("Zeitleiste", systemImage: browser.showTimeline ? "chevron.up" : "chevron.down").labelStyle(.titleAndIcon)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help(Tip.Browser.timeline)

            Spacer(minLength: 0)

            if filter.isFiltered {
                Button { filter.resetFilters() } label: {
                    let label = Label("Filter zurücksetzen", systemImage: "xmark.circle")
                    if iconOnlyReset { label.labelStyle(.iconOnly) } else { label.labelStyle(.titleAndIcon).fixedSize() }
                }
                    .buttonStyle(.borderless)
                    .font(DK.Font.micro)
                    .help(Tip.Browser.resetFilter)
            }
        }
        .padding(.horizontal, DK.Space.m)
        .frame(height: DKShell.filterBarHeight)
        .background(DK.Surface.panel)
    }

    private var labelChips: some View {
        HStack(spacing: DK.Space.xs) {
            ForEach(DK.Label.names, id: \.self) { name in
                let active = filter.labelFilter == name
                Button { filter.toggleLabel(name) } label: {
                    Circle()
                        .fill(DK.Label.color(named: name) ?? DK.Text.tertiary)
                        .frame(width: DKShell.labelDot, height: DKShell.labelDot)
                        .overlay(Circle().strokeBorder(DK.State.focusRing, lineWidth: active ? 2 : 0))
                        .opacity(active || filter.labelFilter == nil ? 1 : DK.State.dimmed)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Tip.Browser.labelFilter(name))
                .accessibilityLabel("Etikett \(Rating.title(ofLabel: name))")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}
