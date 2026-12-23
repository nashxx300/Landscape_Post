import SwiftUI

/// Lade-Skeleton für ein Stufen-Band während der Analyse: pulsierende Platzhalter-Kacheln.
struct PhotobookSkeleton: View {
    let cellSize: CGFloat
    var count = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: cellSize, maximum: cellSize), spacing: DK.Space.xs)],
                  alignment: .leading, spacing: DK.Space.xs) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: DK.Radius.thumb)
                    .fill(DK.Surface.raised)
                    .frame(width: cellSize, height: ThumbCell.height(forWidth: cellSize, density: .standard))
            }
        }
        .opacity(dim ? DK.State.dimmed : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fotos werden analysiert")
    }
}
