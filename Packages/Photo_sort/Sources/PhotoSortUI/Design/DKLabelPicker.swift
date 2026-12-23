import PhotoSortCore
import SwiftUI

/// Farbetikett-Auswahl: fünf Farben + „keins“. `isMixed` zeigt „gemischt“ (keine Farbe markiert).
/// Tooltip mit Name (und Kürzel, falls in `shortcuts` angegeben, z. B. `["Rot": "6"]`).
public struct DKLabelPicker: View {
    @Binding private var label: String?
    private let isMixed: Bool
    private let shortcuts: [String: String]
    @Environment(\.colorSchemeContrast) private var contrast

    public init(label: Binding<String?>, isMixed: Bool = false, shortcuts: [String: String] = [:]) {
        _label = label; self.isMixed = isMixed; self.shortcuts = shortcuts
    }

    public var body: some View {
        HStack(spacing: DK.Space.s) {
            Button { label = nil } label: {
                Image(systemName: "nosign").font(DK.Font.micro)
                    .frame(width: DK.Size.swatch, height: DK.Size.swatch)
                    .foregroundStyle(label == nil && !isMixed ? DK.Text.primary : DK.Text.tertiary)
            }
            .buttonStyle(.plain)
            .help("Kein Etikett")
            .accessibilityLabel("Kein Etikett")
            .accessibilityAddTraits(label == nil && !isMixed ? .isSelected : [])

            ForEach(DK.Label.names, id: \.self) { name in
                let selected = !isMixed && label == name
                Button { label = selected ? nil : name } label: {
                    Circle().fill(DK.Label.color(named: name) ?? .clear)
                        .frame(width: DK.Size.swatch, height: DK.Size.swatch)
                        .overlay {
                            if selected {
                                Circle().strokeBorder(DK.State.focusRing, lineWidth: DK.line(DK.Size.borderThick, contrast))
                                    .padding(-DK.line(DK.Size.borderThick, contrast))
                            }
                        }
                        .opacity(isMixed ? DK.Opacity.mixed : 1)
                }
                .buttonStyle(.plain)
                .help(shortcuts[name].map { "\(Rating.title(ofLabel: name)) (\($0))" } ?? Rating.title(ofLabel: name))
                .accessibilityLabel("Etikett \(Rating.title(ofLabel: name))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if isMixed {
                Text("gemischt").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
        }
        .padding(DK.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Farbetikett")
        .accessibilityValue(isMixed ? L("gemischt") : (label.map(Rating.title(ofLabel:)) ?? L("keins")))
        .accessibilityAdjustableAction { dir in
            let names = DK.Label.names
            let i = label.flatMap { names.firstIndex(of: $0) }
            switch dir {
            case .increment: label = i.map { $0 + 1 < names.count ? names[$0 + 1] : names[$0] } ?? names.first
            case .decrement: label = i.flatMap { $0 > 0 ? names[$0 - 1] : nil }
            @unknown default: break
            }
        }
    }
}

private struct DKLabelPickerPreview: View {
    @State private var none: String?
    @State private var green: String? = "Grün"
    var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.m) {
            DKLabelPicker(label: $none)
            DKLabelPicker(label: $green, shortcuts: ["Grün": "8"])
            DKLabelPicker(label: $green, isMixed: true)
        }
        .padding(DK.Space.l).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKLabelPickerPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKLabelPickerPreview().preferredColorScheme(.light) }
