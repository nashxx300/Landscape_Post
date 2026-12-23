import PhotoSortCore
import SwiftUI

/// Anzeigeformat für `DKValueSlider`.
public struct DKValueFormat: Sendable {
    public let format: @Sendable (Double) -> String
    public let parse: @Sendable (String) -> Double?

    public init(format: @escaping @Sendable (Double) -> String, parse: @escaping @Sendable (String) -> Double?) {
        self.format = format; self.parse = parse
    }

    private static func number(_ s: String) -> Double? {
        Double(s.filter { $0.isNumber || $0 == "," || $0 == "." || $0 == "-" || $0 == "+" }
                .replacingOccurrences(of: ",", with: "."))
    }
    /// Belichtung: „+0,33“.
    public static let ev = DKValueFormat(
        format: { String(format: "%+.2f", $0).localDecimal }, parse: number)
    public static let integer = DKValueFormat(format: { String(Int($0.rounded())) }, parse: number)
    public static let signedInteger = DKValueFormat(format: { String(format: "%+d", Int($0.rounded())) }, parse: number)
    public static let percent = DKValueFormat(format: { "\(Int($0.rounded())) %" }, parse: number)
}

/// Regler mit Zahlenfeld. Doppelklick = Standardwert, Klick auf die Zahl = Eingabe, Punkt wenn vom Standard abweichend,
/// Mittelmarke am Standardwert. Bedienbar per Tastatur/VoiceOver (adjustable).
public struct DKValueSlider: View {
    private let title: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let defaultValue: Double
    private let format: DKValueFormat
    private let step: Double

    @State private var dragging = false
    @State private var editing = false
    @State private var text = ""
    @FocusState private var fieldFocus: Bool

    public init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, default defaultValue: Double = 0,
                format: DKValueFormat = .ev, step: Double? = nil) {
        self.title = title; _value = value; self.range = range
        self.defaultValue = defaultValue; self.format = format
        self.step = step ?? (range.upperBound - range.lowerBound) / 100
    }

    private var isModified: Bool { abs(value - defaultValue) > step / 2 }
    private func fraction(_ v: Double) -> Double {
        (min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DK.Space.xs) {
            HStack(spacing: DK.Space.xs) {
                Text(title).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                if isModified {
                    Circle().fill(DK.State.accent).frame(width: DK.Size.dot, height: DK.Size.dot)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                valueView
            }
            track
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (isModified ? L(", geändert") : ""))
        .accessibilityValue(format.format(value))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Auf Standard zurücksetzen") { value = defaultValue }
    }

    @ViewBuilder private var valueView: some View {
        if editing {
            TextField("", text: $text)
                .textFieldStyle(.plain).font(DK.Font.micro).multilineTextAlignment(.trailing)
                .frame(width: DK.Size.valueField)
                .focused($fieldFocus)
                .onSubmit(commit)
                .onExitCommand { editing = false }
                .onAppear { fieldFocus = true }
        } else {
            Text(format.format(value))
                .font(DK.Font.micro)
                .foregroundStyle(dragging ? DK.State.accent : DK.Text.primary)
                .onTapGesture { text = format.format(value); editing = true }
                .help("Klicken, um einen Wert einzugeben")
        }
    }

    private func commit() {
        if let v = format.parse(text) { value = min(range.upperBound, max(range.lowerBound, v)) }
        editing = false
    }

    private var track: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(DK.Surface.sunken).frame(height: DK.Size.sliderTrack)
                Capsule().fill(isModified ? DK.State.accent : DK.Line.strong)
                    .frame(width: abs(fraction(value) - fraction(defaultValue)) * w, height: DK.Size.sliderTrack)
                    .offset(x: min(fraction(value), fraction(defaultValue)) * w)
                Rectangle().fill(DK.Text.tertiary)                       // Mittelmarke
                    .frame(width: DK.Size.border, height: DK.Size.sliderThumb)
                    .offset(x: fraction(defaultValue) * w)
                Circle().fill(dragging ? DK.State.accent : DK.Text.primary)
                    .frame(width: DK.Size.sliderThumb, height: DK.Size.sliderThumb)
                    .offset(x: fraction(value) * (w - DK.Size.sliderThumb))
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    dragging = true
                    let f = min(1, max(0, (g.location.x - DK.Size.sliderThumb / 2) / max(1, w - DK.Size.sliderThumb)))
                    value = range.lowerBound + f * (range.upperBound - range.lowerBound)
                }
                .onEnded { _ in dragging = false })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = defaultValue })
        }
        .frame(height: DK.Size.sliderThumb + DK.Space.xs)
    }
}

private struct DKValueSliderPreview: View {
    @State private var rest = 0.0
    @State private var changed = 0.67
    @State private var neg = -1.2
    var body: some View {
        VStack(spacing: DK.Space.m) {
            DKValueSlider("Belichtung (Ruhe)", value: $rest, range: -5...5)
            DKValueSlider("Belichtung (geändert)", value: $changed, range: -5...5)
            DKValueSlider("Lichter", value: $neg, range: -100...100, format: .signedInteger, step: 1)
        }
        .padding(DK.Space.l).frame(width: 300).background(DK.Surface.panel)
    }
}

#Preview("Dunkel") { DKValueSliderPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKValueSliderPreview().preferredColorScheme(.light) }
