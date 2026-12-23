import SwiftUI
import PhotoSortCore

/// Arbeitsbereich Fotobuch (Konzept Kap. 12): Kopf, Tages-Streifen, Stufen-Bänder und Inspektor.
/// Alles kommt über Parameter; die Filterung von `photos` nach `selectedDay` übernimmt der Aufrufer.
/// `cell` ist austauschbar (später die gemeinsame Rasterzelle); `headerLeading`/`headerTrailing` ergänzen den Kopf,
/// `notice` steht zwischen Kopf und Tages-Streifen (Hinweise, Filter-Chips).
public struct PhotobookWorkspaceView<Cell: View, Leading: View, Trailing: View, Notice: View>: View {
    public let title: String
    public let progress: Double?
    public let progressDetail: String?
    public let days: [DayStripEntry]
    @Binding public var selectedDay: Date?
    public let photos: [CurationTier: [URL]]
    public let totals: [CurationTier: Int]?
    public let targets: [CurationTier: Int]
    @Binding public var expandedTiers: Set<CurationTier>
    public let selection: Set<URL>
    @Binding public var draft: PhotobookSettingsDraft
    public let result: PhotobookResultSummary?
    public let actions: PhotobookInspectorActions?
    public let isLoading: Bool
    public let redistributeDisabledReason: String?
    public let onRedistribute: () -> Void
    public let onMoveToTier: ([URL], CurationTier) -> Void
    private let cell: (URL) -> Cell
    private let headerLeading: Leading
    private let headerTrailing: Trailing
    private let notice: Notice

    public init(title: String,
                progress: Double?,
                progressDetail: String? = nil,
                days: [DayStripEntry],
                selectedDay: Binding<Date?>,
                photos: [CurationTier: [URL]],
                totals: [CurationTier: Int]? = nil,
                targets: [CurationTier: Int],
                expandedTiers: Binding<Set<CurationTier>>,
                selection: Set<URL> = [],
                draft: Binding<PhotobookSettingsDraft>,
                result: PhotobookResultSummary?,
                actions: PhotobookInspectorActions? = nil,
                isLoading: Bool = false,
                redistributeDisabledReason: String? = nil,
                onRedistribute: @escaping () -> Void,
                onMoveToTier: @escaping ([URL], CurationTier) -> Void,
                @ViewBuilder headerLeading: () -> Leading,
                @ViewBuilder headerTrailing: () -> Trailing,
                @ViewBuilder notice: () -> Notice,
                @ViewBuilder cell: @escaping (URL) -> Cell) {
        self.title = title
        self.progress = progress
        self.progressDetail = progressDetail
        self.days = days
        self._selectedDay = selectedDay
        self.photos = photos
        self.totals = totals
        self.targets = targets
        self._expandedTiers = expandedTiers
        self.selection = selection
        self._draft = draft
        self.result = result
        self.actions = actions
        self.isLoading = isLoading
        self.redistributeDisabledReason = redistributeDisabledReason
        self.onRedistribute = onRedistribute
        self.onMoveToTier = onMoveToTier
        self.headerLeading = headerLeading()
        self.headerTrailing = headerTrailing()
        self.notice = notice()
        self.cell = cell
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PhotobookHeader(title: title, progress: progress, progressDetail: progressDetail,
                                redistributeDisabledReason: redistributeDisabledReason,
                                onRedistribute: onRedistribute,
                                leading: { headerLeading }, trailing: { headerTrailing })
                notice
                dayStrip
                    .padding(.horizontal, DK.Space.l).padding(.bottom, DK.Space.m)
                Divider().overlay(DK.Line.separator)
                TierBandsView(photos: photos, targets: targets, expanded: $expandedTiers,
                              selection: selection, totals: totals, isLoading: isLoading,
                              onMoveToTier: onMoveToTier, cell: cell)
            }
            .frame(maxWidth: .infinity)
            ProjectSidePanel {
                PhotobookInspector(draft: $draft, result: result, actions: actions)
                    .frame(width: DKShell.inspectorWidth.ideal)
            }
        }
        .background(DK.Surface.canvas)
    }

    @ViewBuilder private var dayStrip: some View {
        if days.isEmpty && isLoading {
            RoundedRectangle(cornerRadius: DK.Radius.control).fill(DK.Surface.raised)
                .frame(height: 64)
                .accessibilityLabel("Tages-Streifen wird berechnet")
        } else if !days.isEmpty {
            DayStripChart(days: days, selectedDay: $selectedDay)
                .help(Tip.Photobook.dayStrip)
        }
    }
}

private struct PhotobookWorkspacePreview: View {
    @State private var day: Date?
    @State private var expanded: Set<CurationTier> = [.mustHave, .nice]
    @State private var draft = PhotobookInspectorSample.draft
    @State private var photos: [CurationTier: [URL]] = {
        let u = PhotobookSampleData.urls
        return [.mustHave: Array(u[0..<97]), .nice: Array(u[97..<277]),
                .additional: Array(u[277..<400]), .rest: []]
    }()
    var body: some View {
        PhotobookWorkspaceView(
            title: "Madeira 2026", progress: nil,
            days: PhotobookSampleData.days, selectedDay: $day,
            photos: photos,
            targets: [.mustHave: 100, .nice: 180, .additional: 300],
            expandedTiers: $expanded, draft: $draft, result: PhotobookInspectorSample.result,
            onRedistribute: {},
            onMoveToTier: { urls, tier in
                for t in CurationTier.allCases { photos[t]?.removeAll(where: urls.contains) }
                photos[tier, default: []].append(contentsOf: urls)
            },
            headerLeading: { EmptyView() }, headerTrailing: { EmptyView() }, notice: { EmptyView() }) { _ in
            RoundedRectangle(cornerRadius: DK.Radius.thumb).fill(DK.Surface.raised)
        }
        .frame(width: 1000, height: 700)
    }
}

#Preview("Dunkel") { PhotobookWorkspacePreview().preferredColorScheme(.dark) }
