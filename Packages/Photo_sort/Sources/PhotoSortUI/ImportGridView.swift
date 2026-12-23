import AppKit
import PhotoSortCore
import SwiftUI

/// Ansichtsfilter für den Import-Status im Import-Raster.
public enum ImportStatusFilter: String, CaseIterable, Sendable {
    case all = "Alle"
    case onlyNew = "Nur neue"
    case onlyImported = "Importiert"
    case onlySelected = "Ausgewählt"
    case unselectedNew = "Offene neue"

    var title: String {
        switch self {
        case .all: L("Jeder Status")
        case .onlyNew: L("Nur neue")
        case .onlyImported: L("Importiert")
        case .onlySelected: L("Ausgewählt")
        case .unselectedNew: L("Offene neue")
        }
    }
}

/// Kachel eines Fotos im Import-Raster mit Vorschaubild, Auswahlanzeige, Importstatus und Metadaten.
public struct ImportGridCell: View {
    public let photo: PhotoInfo
    public let isSelected: Bool
    public let isAlreadyImported: Bool
    public let importedTarget: URL?
    public let skipExisting: Bool
    public let rating: Int?
    public let thumbSize: Double
    public let onToggle: () -> Void
    public let onPreview: (() -> Void)?

    public init(
        photo: PhotoInfo,
        isSelected: Bool,
        isAlreadyImported: Bool,
        importedTarget: URL? = nil,
        skipExisting: Bool = true,
        rating: Int?,
        thumbSize: Double,
        onToggle: @escaping () -> Void,
        onPreview: (() -> Void)? = nil
    ) {
        self.photo = photo
        self.isSelected = isSelected
        self.isAlreadyImported = isAlreadyImported
        self.importedTarget = importedTarget
        self.skipExisting = skipExisting
        self.rating = rating
        self.thumbSize = thumbSize
        self.onToggle = onToggle
        self.onPreview = onPreview
    }

    private var isDuplicateWarning: Bool {
        isAlreadyImported && isSelected && !skipExisting
    }

    private var borderColor: Color {
        if isDuplicateWarning { return DK.Feedback.warning }
        if isSelected { return DK.State.accent }
        return .clear
    }

    private var cellBackground: Color {
        if isDuplicateWarning { return DK.Feedback.warningFill }
        if isSelected { return DK.State.selectedFill }
        return DK.Surface.raised
    }

    private var mediaKindBadge: String? {
        let ext = photo.url.pathExtension.uppercased()
        if photo.isVideo { return nil }
        if MediaTypes.rawExtensions.contains(ext.lowercased()) { return "RAW" }
        return ext.isEmpty ? nil : ext
    }

    private var tooltipText: String {
        var lines: [String] = [photo.fileName]
        if let d = photo.date {
            lines.append(L("Aufnahme: \(Self.tooltipDateFormatter.string(from: d))"))
        }
        if let cam = photo.camera, !cam.isEmpty {
            lines.append(L("Kamera: \(cam)"))
        }
        if !photo.exposureText.isEmpty {
            lines.append(photo.exposureText)
        }
        if isAlreadyImported {
            if let target = importedTarget {
                let parent = target.deletingLastPathComponent().lastPathComponent
                let grandparent = target.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                let shortPath = grandparent.isEmpty ? "\(parent)/\(target.lastPathComponent)" : "\(grandparent)/\(parent)/\(target.lastPathComponent)"
                lines.append(L("✓ Bereits importiert: \(shortPath)"))
            } else {
                lines.append(L("✓ Bereits importiert (im Ziel vorhanden)"))
            }
        } else {
            lines.append(L("● Neu (noch nicht importiert)"))
        }
        return lines.joined(separator: "\n")
    }

    private static let tooltipDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    public var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                ThumbnailImage(url: photo.url, size: PhotoSortSizing.pixels(thumbSize))
                    .frame(height: thumbSize * 0.75)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: DK.Radius.thumb + 1))
                    .opacity(isAlreadyImported && !isSelected ? DK.State.dimmed : 1.0)
                    .overlay(alignment: .bottomLeading) {
                        if let badge = mediaKindBadge {
                            Text(badge)
                                .font(DK.Font.micro.weight(.semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(DK.State.scrimSolid, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                                .foregroundStyle(DK.Text.onPhoto)
                                .padding(4)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if photo.isVideo {
                            HStack(spacing: 3) {
                                Image(systemName: "video.fill")
                                if let dur = photo.durationText {
                                    Text(dur)
                                }
                            }
                            .font(DK.Font.micro.weight(.semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(DK.State.scrimStrong, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                            .foregroundStyle(DK.Text.onPhoto)
                            .padding(4)
                        }
                    }

                // Checkbox oben links
                Button(action: onToggle) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(DK.Font.title.weight(.bold))
                        .foregroundStyle(isSelected ? (isDuplicateWarning ? DK.Feedback.warning : DK.State.accent) : DK.Text.onPhoto)
                        .background(
                            Circle()
                                .fill(isSelected ? DK.Text.onPhoto : DK.State.scrimSolid)
                                .frame(width: 16, height: 16)
                        )
                }
                .buttonStyle(.plain)
                .help(isSelected ? Tip.Import.deselectPhoto : Tip.Import.selectPhoto)
                .accessibilityLabel(isSelected ? "Vom Import ausnehmen" : "Für den Import auswählen")
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // Import-Status-Badge oben rechts
                if isAlreadyImported {
                    HStack(spacing: 2) {
                        Image(systemName: isDuplicateWarning ? "exclamationmark.triangle.fill" : "checkmark")
                        Text(isDuplicateWarning ? "Doppelt" : (isSelected && skipExisting ? "Überspr." : "Importiert"))
                    }
                    .font(DK.Font.micro.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        (isDuplicateWarning ? DK.Feedback.warningSolid : DK.State.scrimStrong),
                        in: RoundedRectangle(cornerRadius: DK.Radius.thumb)
                    )
                    .foregroundStyle(isDuplicateWarning ? DK.Text.onPhoto : DK.Feedback.success)
                    .padding(5)
                } else {
                    Text("NEU")
                        .font(DK.Font.micro.weight(.bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(DK.Label.blue, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                        .foregroundStyle(DK.Text.onPhoto)
                        .padding(5)
                }
            }

            // Dateiname und Bewertung
            HStack(spacing: 4) {
                Text(photo.fileName)
                    .font(DK.Font.micro)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(isSelected ? DK.Text.primary : DK.Text.secondary)

                Spacer(minLength: 0)

                if let r = rating, r != 0 {
                    StarsView(stars: r)
                        .font(DK.Font.micro)
                }
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: DK.Radius.control)
                .fill(cellBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DK.Radius.control)
                .stroke(borderColor, lineWidth: isDuplicateWarning ? 2 : 1.5)
        )
        .contentShape(Rectangle())
        .help(tooltipText)
        .onTapGesture(count: 2) {
            onPreview?()
        }
        .onTapGesture(count: 1) {
            onToggle()
        }
        .contextMenu {
            Button(isSelected ? "Abwählen" : "Auswählen", action: onToggle)
            if let onPreview {
                Button("Großvorschau", action: onPreview)
            }
            Divider()
            Button("Quelldatei im Finder zeigen") {
                NSWorkspace.shared.activateFileViewerSelecting([photo.url])
            }
            if let target = importedTarget {
                Button("Bereits importierte Kopie im Finder zeigen") {
                    NSWorkspace.shared.activateFileViewerSelecting([target])
                }
            }
        }
    }
}

/// Raster-Ansicht im Import-Fenster zum schnellen Überblicken, Filtern und kombinierbaren Auswählen der Fotos.
public struct ImportGridView: View {
    public let photos: [PhotoInfo]
    @Binding public var selectedURLs: Set<URL>
    public let alreadyImportedURLs: Set<URL>
    public let importedTargets: [URL: URL]
    public let cardRatings: CardRatings?
    @Binding public var fileTypes: SessionImport.FileTypes
    @Binding public var starsFilter: Set<Int>
    @Binding public var onlyNew: Bool

    @State private var thumbSize: Double = 130
    @State private var lastFocusedIndex: Int?
    @State private var statusFilter: ImportStatusFilter = .all
    @State private var selectedDays: Set<String> = []      // leer = alle Tage
    @State private var selectedCameras: Set<String> = []   // leer = alle Kameras
    @State private var searchText: String = ""
    @State private var groupByDay: Bool = true
    @State private var previewPhoto: PhotoInfo?
    @GestureState private var marquee: CGRect?
    @State private var marqueeBase: (start: CGPoint, urls: Set<URL>)?
    @State private var cellFrames: [URL: CGRect] = [:]
    @State private var viewportHeight: CGFloat = 0

    public init(
        photos: [PhotoInfo],
        selectedURLs: Binding<Set<URL>>,
        alreadyImportedURLs: Set<URL>,
        importedTargets: [URL: URL] = [:],
        cardRatings: CardRatings?,
        fileTypes: Binding<SessionImport.FileTypes>,
        starsFilter: Binding<Set<Int>>,
        onlyNew: Binding<Bool>
    ) {
        self.photos = photos
        self._selectedURLs = selectedURLs
        self.alreadyImportedURLs = alreadyImportedURLs
        self.importedTargets = importedTargets
        self.cardRatings = cardRatings
        self._fileTypes = fileTypes
        self._starsFilter = starsFilter
        self._onlyNew = onlyNew
    }

    // MARK: - Tages- & Kamera-Metadaten

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let dayTitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = AppLanguage.isEnglish ? "EEEE, d MMM yyyy" : "EEEE, dd.MM.yyyy"
        f.locale = AppLanguage.locale
        return f
    }()

    private func dayKey(for p: PhotoInfo) -> String {
        guard let d = p.date else { return "0000-00-00" }
        return Self.dayKeyFormatter.string(from: d)
    }

    private func dayTitle(for key: String) -> String {
        if key == "0000-00-00" { return L("Ohne Aufnahmedatum") }
        guard let d = Self.dayKeyFormatter.date(from: key) else { return key }
        return Self.dayTitleFormatter.string(from: d)
    }

    private struct DaySummary: Identifiable {
        let key: String
        let title: String
        let total: Int
        let newCount: Int
        let importedCount: Int
        var id: String { key }
    }

    private var availableDays: [DaySummary] {
        let grouped = Dictionary(grouping: photos, by: dayKey(for:))
        return grouped.keys.sorted().map { key in
            let list = grouped[key] ?? []
            let imp = list.filter { alreadyImportedURLs.contains($0.url) }.count
            return DaySummary(
                key: key,
                title: dayTitle(for: key),
                total: list.count,
                newCount: list.count - imp,
                importedCount: imp
            )
        }
    }

    private var availableCameras: [String] {
        let cams = Set(photos.compactMap { p -> String? in
            guard let c = p.camera?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty else { return nil }
            return c
        })
        return cams.sorted()
    }

    // MARK: - Statistiken (Gesamt / Neu / Importiert / Ausgewählt / Offen)

    private var totalNewCount: Int {
        photos.filter { !alreadyImportedURLs.contains($0.url) }.count
    }

    private var totalImportedCount: Int {
        photos.filter { alreadyImportedURLs.contains($0.url) }.count
    }

    private var unselectedNewURLs: [URL] {
        photos.filter { !alreadyImportedURLs.contains($0.url) && !selectedURLs.contains($0.url) }.map(\.url)
    }

    private var selectedImportedURLs: [URL] {
        photos.filter { alreadyImportedURLs.contains($0.url) && selectedURLs.contains($0.url) }.map(\.url)
    }

    // MARK: - Kombinierte Filterung

    private var hasActiveLocalFilter: Bool {
        statusFilter != .all
            || !selectedDays.isEmpty
            || !selectedCameras.isEmpty
            || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
            || fileTypes != .all
            || starsFilter != IngestSettings.allStars
    }

    private var visiblePhotos: [PhotoInfo] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return photos.filter { p in
            guard fileTypes.accepts(p.url) else { return false }

            let r = rating(for: p)
            if !(p.isVideo && r == 0 && !starsFilter.isEmpty) {
                guard starsFilter.contains(r) else { return false }
            }

            let isImp = alreadyImportedURLs.contains(p.url)
            let isSel = selectedURLs.contains(p.url)
            switch statusFilter {
            case .all: break
            case .onlyNew: if isImp { return false }
            case .onlyImported: if !isImp { return false }
            case .onlySelected: if !isSel { return false }
            case .unselectedNew: if isImp || isSel { return false }
            }

            if !selectedDays.isEmpty && !selectedDays.contains(dayKey(for: p)) {
                return false
            }

            if !selectedCameras.isEmpty {
                let cam = p.camera?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !selectedCameras.contains(cam) { return false }
            }

            if !needle.isEmpty {
                let matchesName = p.fileName.lowercased().contains(needle)
                let matchesFolder = p.url.deletingLastPathComponent().lastPathComponent.lowercased().contains(needle)
                let matchesCam = (p.camera ?? "").lowercased().contains(needle)
                if !matchesName && !matchesFolder && !matchesCam { return false }
            }

            return true
        }
    }

    private struct DayGroup: Identifiable {
        let key: String
        let title: String
        let photos: [(index: Int, photo: PhotoInfo)]
        var id: String { key }
    }

    private var groupedVisiblePhotos: [DayGroup] {
        let indexed = visiblePhotos.enumerated().map { (index: $0.offset, photo: $0.element) }
        let dict = Dictionary(grouping: indexed) { dayKey(for: $0.photo) }
        return dict.keys.sorted().map { key in
            DayGroup(key: key, title: dayTitle(for: key), photos: dict[key] ?? [])
        }
    }

    private var selectedVisibleCount: Int {
        visiblePhotos.filter { selectedURLs.contains($0.url) }.count
    }

    private func rating(for p: PhotoInfo) -> Int {
        if let lookup = cardRatings?.lookup, let r = lookup(p) { return r }
        return p.embeddedRating ?? 0
    }

    // MARK: - Body

    public var body: some View {
        VStack(spacing: 0) {
            overviewBar
            Divider()
            filterBar
            Divider()
            selectionBar
            Divider()
            gridContent
        }
        .sheet(item: previewBinding) { item in
            ImportQuickPreviewSheet(
                photo: item.photo,
                photos: visiblePhotos,
                selectedURLs: $selectedURLs,
                alreadyImportedURLs: alreadyImportedURLs,
                importedTargets: importedTargets,
                ratingFor: rating(for:),
                onNavigate: { next in previewPhoto = next }
            )
        }
    }

    private struct PreviewWrapper: Identifiable {
        let photo: PhotoInfo
        var id: URL { photo.url }
    }

    private var previewBinding: Binding<PreviewWrapper?> {
        Binding(
            get: { previewPhoto.map(PreviewWrapper.init) },
            set: { previewPhoto = $0?.photo }
        )
    }

    // MARK: - Zeile 1: Status- & „Nicht übersehen“-Übersicht

    private var overviewBar: some View {
        HStack(spacing: 8) {
            statusPill(
                label: L("Gesamt \(photos.count)"),
                tint: DK.Text.secondary,
                active: statusFilter == .all
            ) { statusFilter = .all }

            statusPill(
                label: L("Neu \(totalNewCount)"),
                tint: DK.Label.blue,
                active: statusFilter == .onlyNew
            ) { statusFilter = (statusFilter == .onlyNew ? .all : .onlyNew) }

            statusPill(
                label: L("Importiert \(totalImportedCount)"),
                tint: DK.Feedback.success,
                active: statusFilter == .onlyImported
            ) { statusFilter = (statusFilter == .onlyImported ? .all : .onlyImported) }

            statusPill(
                label: L("Ausgewählt \(selectedURLs.count)"),
                tint: DK.State.accent,
                active: statusFilter == .onlySelected
            ) { statusFilter = (statusFilter == .onlySelected ? .all : .onlySelected) }

            Spacer(minLength: 4)

            let openNew = unselectedNewURLs
            if !openNew.isEmpty {
                HStack(spacing: 5) {
                    Button {
                        statusFilter = (statusFilter == .unselectedNew ? .all : .unselectedNew)
                    } label: {
                        Label("\(openNew.count) neue nicht ausgewählt", systemImage: "exclamationmark.circle.fill")
                            .font(DK.Font.micro.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(DK.Feedback.warning)
                    .controlSize(.mini)
                    .help("Zeigt alle noch nicht importierten Aufnahmen, die aktuell nicht ausgewählt sind")

                    Button("+ Alle neuen") {
                        selectedURLs.formUnion(openNew)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Alle \(openNew.count) noch offenen neuen Aufnahmen zur Auswahl hinzufügen")
                }
            } else if !photos.isEmpty && totalNewCount > 0 {
                Label("Alle neuen ausgewählt", systemImage: "checkmark.seal.fill")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Feedback.success)
            } else if !photos.isEmpty && totalNewCount == 0 {
                Label("Alles bereits importiert", systemImage: "checkmark.circle.fill")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Feedback.success)
            }

            let selImp = selectedImportedURLs
            if !selImp.isEmpty {
                Button {
                    selectedURLs.subtract(selImp)
                } label: {
                    Label(
                        onlyNew ? "\(selImp.count) import. (überspr.)" : "\(selImp.count) doppelt!",
                        systemImage: onlyNew ? "info.circle" : "exclamationmark.triangle.fill"
                    )
                    .font(DK.Font.micro.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(onlyNew ? DK.Text.secondary : DK.Feedback.warning)
                .controlSize(.mini)
                .help("Klicken, um die \(selImp.count) bereits importierten Aufnahmen aus der Auswahl zu entfernen")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func statusPill(label: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(DK.Font.micro.weight(active ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule().fill(active ? DK.State.tintFill(tint) : DK.Surface.raised)
                )
                .overlay(
                    Capsule().stroke(active ? tint : Color.clear, lineWidth: 1)
                )
                .foregroundStyle(active ? tint : DK.Text.primary)
        }
        .buttonStyle(.plain)
        .help(Tip.Import.statusPill)
    }

    // MARK: - Zeile 2: Kombinierbare Filter

    private var filterBar: some View {
        HStack(spacing: 8) {
            Picker("Status", selection: $statusFilter) {
                ForEach(ImportStatusFilter.allCases, id: \.self) { f in
                    Text(f.title).tag(f)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Nach Import- und Auswahlstatus filtern")

            Picker("Dateityp", selection: $fileTypes) {
                ForEach(SessionImport.FileTypes.allCases, id: \.self) { t in
                    Text(t.filterTitle).tag(t)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Nach Dateityp filtern")

            if availableDays.count > 1 {
                Menu {
                    Button("Alle Tage (\(availableDays.count))") {
                        selectedDays.removeAll()
                    }
                    Button("Nur Tage mit neuen Aufnahmen") {
                        selectedDays = Set(availableDays.filter { $0.newCount > 0 }.map(\.key))
                    }
                    Divider()
                    ForEach(availableDays) { day in
                        Button {
                            if selectedDays.contains(day.key) {
                                selectedDays.remove(day.key)
                            } else {
                                selectedDays.insert(day.key)
                            }
                        } label: {
                            let checked = selectedDays.contains(day.key)
                            let suffix = day.newCount > 0 ? L("\(day.newCount) neu / \(day.total)") : L("✓ alle \(day.total)")
                            Label("\(day.title) (\(suffix))", systemImage: checked ? "checkmark" : "")
                        }
                    }
                } label: {
                    let label = selectedDays.isEmpty
                        ? L("Alle Tage (\(availableDays.count))")
                        : L("\(selectedDays.count) von \(availableDays.count) Tagen")
                    Label(label, systemImage: "calendar")
                        .font(DK.Font.micro)
                }
                .controlSize(.small)
                .fixedSize()
                .help("Aufnahmetage kombinierbar filtern")
            }

            if availableCameras.count > 1 {
                Menu {
                    Button("Alle Kameras") { selectedCameras.removeAll() }
                    Divider()
                    ForEach(availableCameras, id: \.self) { cam in
                        Button {
                            if selectedCameras.contains(cam) {
                                selectedCameras.remove(cam)
                            } else {
                                selectedCameras.insert(cam)
                            }
                        } label: {
                            Label(cam, systemImage: selectedCameras.contains(cam) ? "checkmark" : "")
                        }
                    }
                } label: {
                    let label = selectedCameras.isEmpty ? L("Kamera") : L("\(selectedCameras.count) Kamera(s)")
                    Label(label, systemImage: "camera")
                        .font(DK.Font.micro)
                }
                .controlSize(.small)
                .fixedSize()
                .help(Tip.Import.camera)
            }

            TextField("Suche …", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(minWidth: 90, maxWidth: 160)
                .help(Tip.Import.search)

            Spacer(minLength: 4)

            if availableDays.count > 1 {
                Toggle(isOn: $groupByDay) {
                    Image(systemName: "rectangle.grid.1x2")
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Nach Aufnahmetag gruppieren")
            }

            if hasActiveLocalFilter {
                Button("Filter ✕") {
                    resetFilters()
                }
                .controlSize(.small)
                .help("Alle Filter zurücksetzen")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(DK.Surface.panel)
    }

    // MARK: - Zeile 3: Kombinierbare Selektions-Aktionen

    private var selectionBar: some View {
        HStack(spacing: 6) {
            Button("Gefilterte") {
                selectedURLs = Set(visiblePhotos.map(\.url))
            }
            .controlSize(.small)
            .keyboardShortcut("a", modifiers: .command)
            .help("Auswahl durch alle aktuell angezeigten \(visiblePhotos.count) Aufnahmen ersetzen")

            Button("+ Hinzufügen") {
                selectedURLs.formUnion(visiblePhotos.map(\.url))
            }
            .controlSize(.small)
            .help("Aktuell angezeigte Aufnahmen zur bestehenden Auswahl hinzufügen (zum Kombinieren)")

            Button("− Abziehen") {
                selectedURLs.subtract(visiblePhotos.map(\.url))
            }
            .controlSize(.small)
            .help("Aktuell angezeigte Aufnahmen aus der Auswahl entfernen")

            Button("Nur neue") {
                let unimported = visiblePhotos.filter { !alreadyImportedURLs.contains($0.url) }.map(\.url)
                selectedURLs = Set(unimported)
            }
            .controlSize(.small)
            .help("Alle noch nicht importierten unter den angezeigten Aufnahmen auswählen")

            Button("Umkehren") {
                let visible = Set(visiblePhotos.map(\.url))
                let currentlySelected = visible.intersection(selectedURLs)
                let currentlyUnselected = visible.subtracting(selectedURLs)
                selectedURLs.subtract(currentlySelected)
                selectedURLs.formUnion(currentlyUnselected)
            }
            .controlSize(.small)
            .help("Auswahl innerhalb der angezeigten Aufnahmen umkehren")

            Button("Keine") {
                selectedURLs.removeAll()
            }
            .controlSize(.small)
            .help(Tip.Import.selectNone)

            Divider().frame(height: 16)

            Text("\(selectedVisibleCount)/\(visiblePhotos.count) sichtbar")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Image(systemName: "photo")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
            Slider(value: $thumbSize, in: 90...220)
                .frame(width: 80)
                .controlSize(.mini)
                .help(Tip.Import.thumbSize)
                .accessibilityLabel("Größe der Miniaturen")
            Image(systemName: "photo.fill")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Raster-Inhalt

    @ViewBuilder private var gridContent: some View {
        if photos.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.largeTitle)
                    .foregroundStyle(DK.Text.tertiary)
                Text("Keine Aufnahmen in der Quelle gefunden")
                    .font(DK.Font.meta)
                    .foregroundStyle(DK.Text.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visiblePhotos.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.largeTitle)
                    .foregroundStyle(DK.Text.tertiary)
                Text("Keine Aufnahmen entsprechen dem aktuellen Filter")
                    .font(DK.Font.meta)
                    .foregroundStyle(DK.Text.secondary)
                Button("Filter zurücksetzen", action: resetFilters)
                    .controlSize(.small)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let columns = [GridItem(.adaptive(minimum: thumbSize, maximum: thumbSize * 1.5), spacing: 8)]
            ScrollView {
                ZStack(alignment: .topLeading) {
                    if groupByDay && availableDays.count > 1 {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(groupedVisiblePhotos) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    dayHeader(for: group)
                                    LazyVGrid(columns: columns, spacing: 8) {
                                        ForEach(group.photos, id: \.photo.url) { entry in
                                            cell(for: entry.photo, index: entry.index)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(12)
                    } else {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(Array(visiblePhotos.enumerated()), id: \.element.url) { index, photo in
                                cell(for: photo, index: index)
                            }
                        }
                        .padding(12)
                    }
                    marqueeOverlay
                }
                .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
                .coordinateSpace(name: "importGrid")
                .contentShape(Rectangle())
                .onPreferenceChange(ImportCellFramesKey.self) { cellFrames = $0 }
                .simultaneousGesture(marqueeGesture)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        }
    }

    private func dayHeader(for group: DayGroup) -> some View {
        let urls = group.photos.map(\.photo.url)
        let newInGroup = urls.filter { !alreadyImportedURLs.contains($0) }
        let selectedInGroup = urls.filter { selectedURLs.contains($0) }

        return HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
            Text(group.title)
                .font(DK.Font.meta.bold())

            Text("· \(urls.count) Aufnahmen")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)

            if newInGroup.isEmpty {
                Label("Komplett importiert", systemImage: "checkmark.circle.fill")
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Feedback.success)
            } else {
                Text("\(newInGroup.count) neu")
                    .font(DK.Font.micro.weight(.medium))
                    .foregroundStyle(DK.Label.blue)
            }

            if !selectedInGroup.isEmpty {
                Text("· \(selectedInGroup.count) ausgewählt")
                    .font(DK.Font.micro)
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            Button("+ Tag") {
                selectedURLs.formUnion(urls)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Alle angezeigten Aufnahmen dieses Tages zur Auswahl hinzufügen")

            if !newInGroup.isEmpty {
                Button("+ Nur neue") {
                    selectedURLs.formUnion(newInGroup)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Alle \(newInGroup.count) neuen Aufnahmen dieses Tages zur Auswahl hinzufügen")
            }

            if !selectedInGroup.isEmpty {
                Button("− Tag") {
                    selectedURLs.subtract(urls)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Aufnahmen dieses Tages aus der Auswahl entfernen")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: DK.Radius.control).fill(DK.Surface.raised))
    }

    private func cell(for photo: PhotoInfo, index: Int) -> some View {
        ImportGridCell(
            photo: photo,
            isSelected: selectedURLs.contains(photo.url),
            isAlreadyImported: alreadyImportedURLs.contains(photo.url),
            importedTarget: importedTargets[photo.url],
            skipExisting: onlyNew,
            rating: rating(for: photo),
            thumbSize: thumbSize,
            onToggle: {
                handleToggle(photo: photo, index: index)
            },
            onPreview: {
                previewPhoto = photo
            }
        )
        .id(photo.url)
        .background(
            GeometryReader { g in
                Color.clear.preference(key: ImportCellFramesKey.self, value: [photo.url: g.frame(in: .named("importGrid"))])
            }
        )
    }

    @ViewBuilder
    private var marqueeOverlay: some View {
        if let m = marquee {
            Rectangle()
                .fill(DK.State.marqueeFill)
                .overlay(Rectangle().stroke(DK.State.accent, lineWidth: 1))
                .frame(width: m.width, height: m.height)
                .offset(x: m.minX, y: m.minY)
                .allowsHitTesting(false)
        }
    }

    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("importGrid"))
            .updating($marquee) { value, state, _ in
                state = Self.marqueeRect(value)
            }
            .onChanged { value in
                if marqueeBase?.start != value.startLocation {
                    let mods = NSEvent.modifierFlags
                    let additive = mods.contains(.command) || mods.contains(.shift)
                    marqueeBase = (value.startLocation, additive ? selectedURLs : [])
                }
                let rect = Self.marqueeRect(value)
                let hits = cellFrames.filter { $0.value.intersects(rect) }.map(\.key)
                selectedURLs = (marqueeBase?.urls ?? []).union(hits)
            }
            .onEnded { _ in marqueeBase = nil }
    }

    private static func marqueeRect(_ v: DragGesture.Value) -> CGRect {
        CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
               width: abs(v.translation.width), height: abs(v.translation.height))
    }

    private func resetFilters() {
        statusFilter = .all
        selectedDays.removeAll()
        selectedCameras.removeAll()
        searchText = ""
        fileTypes = .all
        starsFilter = IngestSettings.allStars
    }

    private func handleToggle(photo: PhotoInfo, index: Int) {
        let mods = NSEvent.modifierFlags
        let targetState = !selectedURLs.contains(photo.url)
        if mods.contains(.shift), let last = lastFocusedIndex, last != index, last < visiblePhotos.count {
            let low = min(last, index)
            let high = max(last, index)
            let range = visiblePhotos[low...high].map(\.url)
            if targetState {
                selectedURLs.formUnion(range)
            } else {
                selectedURLs.subtract(range)
            }
        } else {
            if targetState {
                selectedURLs.insert(photo.url)
            } else {
                selectedURLs.remove(photo.url)
            }
        }
        lastFocusedIndex = index
    }
}

/// Schnelle Großvorschau für eine Aufnahme direkt im Import-Dialog.
private struct ImportQuickPreviewSheet: View {
    let photo: PhotoInfo
    let photos: [PhotoInfo]
    @Binding var selectedURLs: Set<URL>
    let alreadyImportedURLs: Set<URL>
    let importedTargets: [URL: URL]
    let ratingFor: (PhotoInfo) -> Int
    let onNavigate: (PhotoInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?

    private var currentIndex: Int? {
        photos.firstIndex(where: { $0.url == photo.url })
    }

    private var isSelected: Bool { selectedURLs.contains(photo.url) }
    private var isImported: Bool { alreadyImportedURLs.contains(photo.url) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("Für Import auswählen", isOn: Binding(
                    get: { isSelected },
                    set: { on in
                        if on { selectedURLs.insert(photo.url) } else { selectedURLs.remove(photo.url) }
                    }
                ))
                .toggleStyle(.checkbox)

                if isImported {
                    Label("Bereits importiert", systemImage: "checkmark.circle.fill")
                        .font(DK.Font.meta)
                        .foregroundStyle(DK.Feedback.success)
                } else {
                    Label("Neu", systemImage: "sparkle")
                        .font(DK.Font.meta)
                        .foregroundStyle(DK.Label.blue)
                }

                Spacer()

                if let idx = currentIndex {
                    Text("\(idx + 1) / \(photos.count)")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                    Button {
                        if idx > 0 { onNavigate(photos[idx - 1]) }
                    } label: { Image(systemName: "chevron.left") }
                    .help(Tip.Import.previousPhoto)
                    .accessibilityLabel("Vorherige Aufnahme")
                    .disabled(idx == 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])

                    Button {
                        if idx + 1 < photos.count { onNavigate(photos[idx + 1]) }
                    } label: { Image(systemName: "chevron.right") }
                    .help(Tip.Import.nextPhoto)
                    .accessibilityLabel("Nächste Aufnahme")
                    .disabled(idx + 1 >= photos.count)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                }

                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
            .background(.bar)

            Divider()

            ZStack {
                DK.Surface.canvas
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 12) {
                Text(photo.fileName).font(DK.Font.meta.bold())
                if !photo.exposureText.isEmpty {
                    Text(photo.exposureText).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
                if let cam = photo.camera, !cam.isEmpty {
                    Text(cam).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
                Spacer()
                if let target = importedTargets[photo.url] {
                    Text("Importiert nach: \(target.deletingLastPathComponent().lastPathComponent)/\(target.lastPathComponent)")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Feedback.success)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .padding(10)
            .background(.bar)
        }
        .frame(minWidth: 760, idealWidth: 920, minHeight: 560, idealHeight: 680)
        .task(id: photo.url) {
            image = await ThumbnailCache.shared.load(photo.url, size: 1600)
        }
    }
}

private struct ImportCellFramesKey: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]
    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
