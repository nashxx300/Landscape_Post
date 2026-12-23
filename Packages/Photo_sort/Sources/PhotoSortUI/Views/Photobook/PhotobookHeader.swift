import PhotoSortCore
import SwiftUI

/// Kopfzeile des Fotobuch-Arbeitsbereichs: Projekttitel, „Neu verteilen“ und Fortschritt.
/// `leading` steht direkt hinter dem Titel (Projektwahl), `trailing` vor „Neu verteilen“ (Stapel-Schalter).
public struct PhotobookHeader<Leading: View, Trailing: View>: View {
    public let title: String
    /// Fortschritt der laufenden Analyse (0 bis 1); `nil` = keine Analyse aktiv.
    public let progress: Double?
    /// Fotos/s, Restzeit und Cache-Treffer unter dem Balken.
    public let progressDetail: String?
    /// Grund, warum „Neu verteilen“ gesperrt ist (`nil` = bedienbar).
    public let redistributeDisabledReason: String?
    public let onRedistribute: () -> Void
    /// Beschriftung und Tooltip des Knopfs; im Jahreskalender „Neu vorschlagen“.
    public var redistributeTitle = L("Neu verteilen")
    public var redistributeHelp = Tip.Photobook.redistribute
    /// Bei wenig Platz zuerst die Knöpfe auf ihr Symbol kürzen, dann erst den Titel (Jahreskalender).
    private var shrinksButtons = false
    private let leading: Leading
    private let trailing: Trailing

    public init(title: String, progress: Double?, progressDetail: String? = nil, redistributeDisabledReason: String? = nil,
                redistributeTitle: String? = nil, redistributeHelp: String? = nil,
                onRedistribute: @escaping () -> Void,
                @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.progress = progress
        self.progressDetail = progressDetail
        self.redistributeDisabledReason = redistributeDisabledReason
        self.onRedistribute = onRedistribute
        if let redistributeTitle { self.redistributeTitle = redistributeTitle; shrinksButtons = true }
        if let redistributeHelp { self.redistributeHelp = redistributeHelp }
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: DK.Space.m) {
            Text(title).font(DK.Font.title).foregroundStyle(DK.Text.primary).lineLimit(1)
                .layoutPriority(shrinksButtons ? 1 : 0)
            leading
            Spacer(minLength: DK.Space.m)
            if let progress {
                VStack(alignment: .trailing, spacing: DK.Space.xs) {
                    HStack(spacing: DK.Space.s) {
                        ProgressView(value: progress).frame(width: 120)
                        Text(progress.formatted(.percent.precision(.fractionLength(0))))
                            .font(DK.Font.meta).foregroundStyle(DK.Text.secondary)
                    }
                    if let progressDetail {
                        Text(progressDetail).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Analyse läuft")
                .accessibilityValue("\(progress.formatted(.percent.precision(.fractionLength(0))))\(progressDetail.map { ", " + $0 } ?? "")")
            }
            trailing
            Button(action: onRedistribute) {
                let label = Label(redistributeTitle, systemImage: "arrow.triangle.2.circlepath")
                if shrinksButtons {
                    ViewThatFits(in: .horizontal) {
                        label.labelStyle(.titleAndIcon).fixedSize()
                        label.labelStyle(.iconOnly)
                    }
                } else {
                    label
                }
            }
            .help(redistributeHelp, disabledReason: progress != nil ? L("Die Analyse läuft noch") : redistributeDisabledReason)
        }
        .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.m)
    }
}

extension PhotobookHeader where Leading == EmptyView, Trailing == EmptyView {
    public init(title: String, progress: Double?, onRedistribute: @escaping () -> Void) {
        self.init(title: title, progress: progress, onRedistribute: onRedistribute, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

#Preview("Dunkel") {
    VStack(spacing: 0) {
        PhotobookHeader(title: "Madeira 2026", progress: nil, onRedistribute: {})
        PhotobookHeader(title: "Madeira 2026", progress: 0.42, onRedistribute: {})
    }
    .frame(width: 640).background(DK.Surface.panel).preferredColorScheme(.dark)
}
