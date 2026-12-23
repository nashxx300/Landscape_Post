import AppKit
import PhotoSortCore
import SwiftUI

// Untere Abschnitte der Seitenleiste: Filter (Sterne, Dateityp, Farbetikett) und Schlüsselwörter der Auswahl.
extension PhotoSortSidebarView {

    // MARK: Filter

    var isFilterActive: Bool {
        starsFilter != IngestSettings.allStars || fileTypes != .all || labelFilter != nil
    }

    var filterSection: some View {
        DKSidebarSection(L("Filter"), id: "filter", expanded: false, trailing: {
            if isFilterActive {
                Button("Zurücksetzen") {
                    starsFilter = IngestSettings.allStars
                    fileTypes = .all
                    labelFilter = nil
                }
                .font(DK.Font.micro)
                .buttonStyle(.plain)
                .foregroundStyle(DK.State.accent)
                .help(Tip.Browser.resetFilter)
            }
        }) {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                filterTitle(L("Bewertung"))
                VStack(spacing: DK.Space.xs / 2) {
                    ForEach([5, 4, 3, 2, 1, 0, -1], id: \.self) { star in
                        starFilterRow(star)
                    }
                }

                Divider().overlay(DK.Line.separator)

                filterTitle(L("Dateityp"))
                Picker("Dateityp", selection: Binding(get: { fileTypes }, set: { fileTypes = $0 })) {
                    ForEach(SessionImport.FileTypes.allCases, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .help(Tip.Browser.fileTypes)

                Divider().overlay(DK.Line.separator)

                filterTitle(L("Farbetikett"))
                HStack(spacing: DK.Space.s) {
                    labelFilterButton(nil)
                    ForEach(DK.Label.names, id: \.self) { labelFilterButton($0) }
                }
            }
            .padding(.horizontal, DK.Space.m)
            .padding(.bottom, DK.Space.s)
        }
    }

    private func filterTitle(_ text: String) -> some View {
        Text(text).font(DK.Font.micro.weight(.semibold)).foregroundStyle(DK.Text.secondary)
    }

    private func starFilterRow(_ star: Int) -> some View {
        let on = starsFilter.contains(star)
        let count = starCounts[star] ?? 0
        return Button {
            if on {
                if starsFilter.count > 1 { starsFilter.remove(star) }
            } else {
                starsFilter.insert(star)
            }
        } label: {
            HStack(spacing: DK.Space.s) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(DK.Font.micro)
                    .foregroundStyle(on ? DK.State.accent : DK.Text.secondary)
                starLabel(star).font(DK.Font.micro)
                Spacer()
                Text("\(count)").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Tip.Browser.starFilter(star))
    }

    @ViewBuilder
    private func starLabel(_ star: Int) -> some View {
        switch star {
        case -1: Text("Abgelehnt (X)")
        case 0: Text("Ohne Bewertung")
        default: Text(String(repeating: "★", count: star))
        }
    }

    private func labelFilterButton(_ label: String?) -> some View {
        let active = labelFilter == label
        return Button {
            labelFilter = label
        } label: {
            Group {
                if let color = DK.Label.color(named: label) {
                    Circle().fill(color).frame(width: DK.Size.swatch, height: DK.Size.swatch)
                        .overlay {
                            if active {
                                Circle().strokeBorder(DK.Text.primary, lineWidth: DK.Size.borderThick)
                                    .frame(width: DK.Size.swatch + DK.Space.xs, height: DK.Size.swatch + DK.Space.xs)
                            }
                        }
                } else {
                    Text("Alle").font(DK.Font.micro)
                        .padding(.horizontal, DK.Space.xs + 1)
                        .padding(.vertical, 2)
                        .background(active ? DK.State.selectedFill : DK.Surface.sunken, in: Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .help(label.map { Tip.Browser.labelFilter($0) } ?? Tip.Browser.resetFilter)
        .accessibilityLabel(label.map { L("Etikett \(Rating.title(ofLabel: $0))") } ?? L("Alle Etiketten"))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Schlüsselwörter

    var keywordsSection: some View {
        DKSidebarSection(L("Schlüsselwörter"), id: "keywords", count: currentKeywords.isEmpty ? nil : currentKeywords.count, expanded: false) {
            VStack(alignment: .leading, spacing: DK.Space.s) {
                if selectedPhotoURLs.isEmpty {
                    Text("Bild auswählen, um Schlüsselwörter zu bearbeiten")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                } else {
                    HStack(spacing: DK.Space.xs) {
                        TextField("Schlüsselwort hinzufügen …", text: $newKeywordInput)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .onSubmit { addKeyword() }
                        Button {
                            addKeyword()
                        } label: {
                            Image(systemName: "plus").font(DK.Font.micro)
                        }
                        .controlSize(.small)
                        .help(Tip.Sidebar.addKeyword,
                              disabledReason: newKeywordInput.trimmingCharacters(in: .whitespaces).isEmpty ? L("Zuerst ein Schlüsselwort eingeben") : nil)
                        .accessibilityLabel("Schlüsselwort hinzufügen")
                    }

                    if !currentKeywords.isEmpty {
                        FlowKeywordsView(keywords: currentKeywords) { kw in
                            removeKeyword(kw)
                        }
                    }
                }
            }
            .padding(.horizontal, DK.Space.m)
            .padding(.bottom, DK.Space.s)
        }
    }

    // MARK: Schlüsselwörter lesen/schreiben (XMP-Zugriffe abseits des Hauptthreads)

    func reloadKeywords() {
        keywordLoad?.cancel()
        let urls = Array(selectedPhotoURLs.prefix(20))
        guard !urls.isEmpty else {
            currentKeywords = []
            return
        }
        keywordLoad = Task {
            let out = await Task.detached(priority: .userInitiated) { () -> [String] in
                var seen = Set<String>()
                var out: [String] = []
                for u in urls {
                    let sidecar = Library.sidecarURL(for: u)
                    for kw in XMPSidecar.value(.keywords, in: sidecar) where seen.insert(kw).inserted {
                        out.append(kw)
                    }
                }
                return out
            }.value
            guard !Task.isCancelled else { return }
            currentKeywords = out
        }
    }

    func addKeyword() {
        let raw = newKeywordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let urls = selectedPhotoURLs
        guard !raw.isEmpty, !urls.isEmpty else { return }
        newKeywordInput = ""
        Task {
            await Task.detached(priority: .userInitiated) {
                for u in urls {
                    try? XMPSidecar.update(Library.sidecarURL(for: u)) { meta in
                        XMPSidecar.apply([.keywords: raw], addKeywords: true, to: meta)
                    }
                }
            }.value
            reloadKeywords()
            onKeywordsChanged()
        }
    }

    func removeKeyword(_ kw: String) {
        let urls = selectedPhotoURLs
        guard !urls.isEmpty else { return }
        Task {
            await Task.detached(priority: .userInitiated) {
                for u in urls {
                    let sidecar = Library.sidecarURL(for: u)
                    let updated = XMPSidecar.value(.keywords, in: sidecar).filter { $0 != kw }
                    try? XMPSidecar.update(sidecar) { meta in
                        if updated.isEmpty {
                            CGImageMetadataRemoveTagWithPath(meta, nil, "dc:subject" as CFString)
                        } else {
                            XMPSidecar.apply([.keywords: updated.joined(separator: ", ")], addKeywords: false, to: meta)
                        }
                    }
                }
            }.value
            reloadKeywords()
            onKeywordsChanged()
        }
    }
}

/// Einfache Umbruch-Ansicht für Schlüsselwort-Chips.
struct FlowKeywordsView: View {
    let keywords: [String]
    let onRemove: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            ForEach(keywords, id: \.self) { kw in
                HStack(spacing: DK.Space.xs) {
                    Text(kw)
                        .font(DK.Font.micro)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Button {
                        onRemove(kw)
                    } label: {
                        Image(systemName: "xmark")
                            .font(DK.Font.micro.weight(.bold))
                            .foregroundStyle(DK.Text.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Schlüsselwort „\(kw)“ entfernen")
                    .accessibilityLabel("Schlüsselwort \(kw) entfernen")
                }
                .padding(.horizontal, DK.Space.xs + 2)
                .padding(.vertical, 3)
                .background(DK.Surface.sunken, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
            }
        }
    }
}
