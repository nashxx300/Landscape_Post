import SwiftUI

/// Abschnittskopf in Großbuchstaben (`DK.Font.section`), optional mit Zähler und Zusatzelement rechts.
public struct DKSectionHeader<Trailing: View>: View {
    public let title: String
    public let count: Int?
    private let trailing: Trailing

    public init(_ title: String, count: Int? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: DK.Space.s) {
            Text(title)
                .font(DK.Font.section)
                .textCase(.uppercase)
                .tracking(0.5)
                .foregroundStyle(DK.Text.secondary)
            if let count {
                Text("\(count)").font(DK.Font.micro).foregroundStyle(DK.Text.tertiary)
            }
            Spacer(minLength: 0)
            trailing
        }
        .accessibilityAddTraits(.isHeader)
    }
}

public extension DKSectionHeader where Trailing == EmptyView {
    init(_ title: String, count: Int? = nil) {
        self.init(title, count: count) { EmptyView() }
    }
}

private struct DKSectionHeaderPreview: View {
    var body: some View {
        VStack(spacing: DK.Space.m) {
            DKSectionHeader("Sammlungen")
            DKSectionHeader("Ordner", count: 12) { Image(systemName: "plus") }
        }
        .padding(DK.Space.l).frame(width: 240).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKSectionHeaderPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKSectionHeaderPreview().preferredColorScheme(.light) }
