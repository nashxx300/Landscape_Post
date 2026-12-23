import AppKit
import PhotoSortCore
import SwiftUI

/// Kompaktes Info-Popover für das `i`-Symbol einer Bildkachel im Raster.
struct PhotoInfoPopoverView: View {
    let photo: PhotoInfo
    let rating: Rating

    private var folderPath: String {
        photo.url.deletingLastPathComponent().standardizedFileURL.path
    }

    private var fileSizeText: String? {
        guard let vals = try? photo.url.resourceValues(forKeys: [.fileSizeKey]),
              let bytes = vals.fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private var exposureText: String? {
        guard let t = photo.exposureTime, t > 0 else { return nil }
        if t >= 1 {
            return String(format: "%.1f s", t)
        }
        return PhotoInfo.exposureTimeText(t)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Dateiname
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Dateiname")
                        .font(DK.Font.micro.bold())
                        .foregroundStyle(DK.Text.secondary)
                    Spacer()
                    Button {
                        copyToPasteboard(photo.fileName)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(DK.Font.micro)
                    }
                    .buttonStyle(.plain)
                    .help("Dateinamen kopieren")
                    .accessibilityLabel("Dateinamen kopieren")
                }
                Text(photo.fileName)
                    .font(DK.Font.meta.weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Ordnerpfad
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Ordnerpfad")
                        .font(DK.Font.micro.bold())
                        .foregroundStyle(DK.Text.secondary)
                    Spacer()
                    Button {
                        copyToPasteboard(folderPath)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(DK.Font.micro)
                    }
                    .buttonStyle(.plain)
                    .help("Ordnerpfad kopieren")
                    .accessibilityLabel("Ordnerpfad kopieren")

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([photo.url])
                    } label: {
                        Image(systemName: "folder")
                            .font(DK.Font.micro)
                    }
                    .buttonStyle(.plain)
                    .help("Im Finder zeigen")
                    .accessibilityLabel("Im Finder zeigen")
                }
                Text(folderPath)
                    .font(DK.Font.micro)
                    .foregroundStyle(DK.Text.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            // Aufnahmedaten
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                if let d = photo.date {
                    infoRow(L("Aufnahme"), d.formatted(date: .abbreviated, time: .standard))
                }
                if let cam = photo.camera, !cam.isEmpty {
                    infoRow(L("Kamera"), cam)
                }
                if let lens = photo.lens, !lens.isEmpty {
                    infoRow(L("Objektiv"), lens)
                }
                let specs = [
                    photo.focalLength.map { String(format: "%.0f mm", $0) },
                    photo.fNumber.map { String(format: "f/%.1f", $0) },
                    exposureText,
                    photo.iso.map { "ISO \(Int($0))" },
                ].compactMap { $0 }
                if !specs.isEmpty {
                    infoRow(L("Belichtung"), specs.joined(separator: " · "))
                }
                if photo.width > 0 && photo.height > 0 {
                    infoRow(L("Auflösung"), L("\(photo.width) × \(photo.height) px"))
                }
                if let sz = fileSizeText {
                    infoRow(L("Dateigröße"), sz)
                }
                GridRow {
                    Text("Bewertung")
                        .font(DK.Font.micro)
                        .foregroundStyle(DK.Text.secondary)
                    HStack(spacing: 6) {
                        StarsView(stars: rating.stars)
                            .font(DK.Font.micro)
                        if let lbl = rating.label {
                            Text(lbl)
                                .font(DK.Font.micro)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(DK.Surface.sunken, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
            Text(value)
                .font(DK.Font.micro)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
