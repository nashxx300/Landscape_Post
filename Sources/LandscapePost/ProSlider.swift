import AppKit
import SwiftUI

/// Regler: eine Zeile mit Name, dünner Spur und Wert.
///
/// - Spur neutral grau; bei Reglern um null eine Mittelmarke und ein heller Balken von null zum Wert,
///   bei Temperatur, Tönung, Sättigung und HSL ein Farbverlauf statt des Balkens.
/// - Klick auf die Spur springt, Ziehen am Knopf verschiebt relativ, mit ⌥ zehnmal feiner.
/// - Doppelklick auf den Namen oder den Knopf setzt zurück.
/// - Klick auf den Wert öffnet ein Eingabefeld (wenn `typed` gesetzt ist); ↩ übernimmt, Esc bricht ab.
struct ProSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    let text: String
    var tint: Color?
    var gradient: [Color]?
    var labelWidth: CGFloat = 108
    /// Eingegebene Zahl → Reglerwert; nil = Wert nicht eintippbar.
    var typed: ((Double) -> Double)?
    var reset: (() -> Void)?
    /// Ohne `reset`: Doppelklick setzt auf 0 bzw. die Untergrenze; false = Doppelklick tut nichts.
    var autoReset = true
    var onEditing: ((Bool) -> Void)?
    /// Erklärung im Tooltip; nil = Eintrag aus `SettingHelp`.
    var help: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(tint ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: labelWidth, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { doReset() }
            SliderTrack(value: $value, range: range, step: step, gradient: gradient,
                        onEditing: onEditing, onReset: { doReset() })
                .frame(height: 16)
            ValueField(text: text, typed: typed.map { t in { v in commit(t(v)) } })
                .frame(width: 50, alignment: .trailing)
        }
        .font(.system(size: 11.5))
        .frame(height: 20)
        .tip(SettingHelp.tooltip(title, help, resettable: reset != nil || autoReset))
    }

    private func doReset() {
        guard reset != nil || autoReset else { return }
        onEditing?(true)
        if let reset { reset() } else { value = range.contains(0) ? 0 : range.lowerBound }
        onEditing?(false)
    }

    private func commit(_ v: Double) {
        onEditing?(true)
        let r = step > 0 ? (v / step).rounded() * step : v
        value = min(max(r, range.lowerBound), range.upperBound)
        onEditing?(false)
    }
}

// MARK: - Spur

private struct SliderTrack: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let gradient: [Color]?
    var onEditing: ((Bool) -> Void)?
    var onReset: () -> Void

    @State private var dragStart: (value: Double, x: CGFloat)?
    @State private var hover = false
    @State private var ignoreDrag = false

    private let knob: CGFloat = 11

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width - knob, 1)
            let x = CGFloat(fraction) * w + knob / 2
            let zero = range.lowerBound < 0 && range.upperBound > 0
                ? CGFloat((0 - range.lowerBound) / (range.upperBound - range.lowerBound)) * w + knob / 2 : nil
            ZStack(alignment: .leading) {
                // Spur
                Group {
                    if let gradient {
                        LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing)
                            .opacity(0.85)
                    } else {
                        Color.primary.opacity(0.18)
                    }
                }
                .frame(height: gradient == nil ? 2 : 3)
                .clipShape(Capsule())
                .padding(.horizontal, knob / 2)
                // Balken von null zum Wert
                if gradient == nil, let zero, abs(x - zero) > 0.5 {
                    Capsule().fill(Color.primary.opacity(0.55))
                        .frame(width: abs(x - zero), height: 2)
                        .offset(x: min(x, zero))
                }
                // Mittelmarke
                if let zero {
                    Rectangle().fill(Color.primary.opacity(0.35))
                        .frame(width: 1, height: 7)
                        .offset(x: zero - 0.5)
                }
                // Knopf
                Circle()
                    .fill(Color(white: 0.86))
                    .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                    .frame(width: knob, height: knob)
                    .scaleEffect(hover || dragStart != nil ? 1.15 : 1)
                    .offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if ignoreDrag { return }
                    if dragStart == nil {
                        // Doppelklick auf den Knopf: zurücksetzen (als eigene Geste würde er das Ziehen verzögern).
                        if abs(g.startLocation.x - x) <= knob, (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
                            ignoreDrag = true
                            onReset()
                            return
                        }
                        onEditing?(true)
                        // Klick neben den Knopf: dorthin springen, dann relativ weiterziehen.
                        if abs(g.startLocation.x - x) > knob {
                            set(Double((g.startLocation.x - knob / 2) / w))
                        }
                        dragStart = (fraction, g.startLocation.x)
                    }
                    guard let s = dragStart else { return }
                    let fine = NSEvent.modifierFlags.contains(.option) ? 0.1 : 1.0
                    set(s.value + Double((g.location.x - s.x) / w) * fine)
                }
                .onEnded { _ in
                    if ignoreDrag { ignoreDrag = false; return }
                    dragStart = nil
                    onEditing?(false)
                })
        }
    }

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    private func set(_ f: Double) {
        var v = range.lowerBound + min(max(f, 0), 1) * (range.upperBound - range.lowerBound)
        if step > 0 { v = (v / step).rounded() * step }
        v = min(max(v, range.lowerBound), range.upperBound)
        if v != value { value = v }
    }
}

// MARK: - Wert

private struct ValueField: View {
    let text: String
    var typed: ((Double) -> Void)?
    @State private var editing = false
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField("", text: $input)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .padding(.horizontal, 3)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.12)))
                .focused($focused)
                .onSubmit { commit() }
                .onExitCommand { editing = false }
                .onChange(of: focused) { _, f in if !f { editing = false } }
                .onAppear { focused = true }
        } else {
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard typed != nil else { return }
                    input = Self.number(in: text)
                    editing = true
                }
        }
    }

    private func commit() {
        editing = false
        let s = input.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        if let v = Double(Self.number(in: s)) { typed?(v) }
    }

    /// Erste Zahl im Text, z. B. „+0.35“ aus „+0.35“, „5500“ aus „5500 K“, „12“ aus „× 12“.
    static func number(in s: String) -> String {
        var out = ""
        for c in s {
            if c.isNumber || c == "." || ((c == "-" || c == "+") && out.isEmpty) { out.append(c) }
            else if c == "−" && out.isEmpty { out.append("-") }
            else if !out.isEmpty { break }
        }
        return out.hasPrefix("+") ? String(out.dropFirst()) : out
    }
}

// MARK: - Farbverläufe

enum SliderGradient {
    static let temperature: [Color] = [Color(red: 0.25, green: 0.45, blue: 0.95), Color(white: 0.8), Color(red: 0.95, green: 0.8, blue: 0.2)]
    static let tint: [Color] = [Color(red: 0.3, green: 0.75, blue: 0.3), Color(white: 0.8), Color(red: 0.85, green: 0.3, blue: 0.8)]
    static let saturation: [Color] = [Color(white: 0.55), Color(red: 0.95, green: 0.35, blue: 0.3)]
    static let vibrance: [Color] = [Color(white: 0.55), Color(red: 0.3, green: 0.6, blue: 0.95)]

    /// Farbe zwischen zwei Gegenfarben, z. B. Cyan – Rot in der Farbbalance.
    static func pair(_ a: Color, _ b: Color) -> [Color] { [a, Color(white: 0.8), b] }

    /// HSL-Band: Farbton = Nachbarfarben, Sättigung = grau → Farbe, Luminanz = dunkel → hell.
    static func hsl(band i: Int, mode: Int) -> [Color] {
        let hues: [Double] = [0, 30, 60, 120, 180, 225, 275, 315]
        let h = hues[i] / 360
        switch mode {
        case 0:
            return [Color(hue: (h - 30 / 360 + 1).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.9),
                    Color(hue: h, saturation: 0.8, brightness: 0.9),
                    Color(hue: (h + 30 / 360).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.9)]
        case 1:
            return [Color(hue: h, saturation: 0, brightness: 0.6), Color(hue: h, saturation: 0.9, brightness: 0.9)]
        default:
            return [Color(hue: h, saturation: 0.8, brightness: 0.25), Color(hue: h, saturation: 0.35, brightness: 1)]
        }
    }
}

/// Regler mit fertig formatiertem Wert (Prozent, Pixel, logarithmische Größe …), siehe `ProSlider`.
struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: String
    var gradient: [Color]?
    var typed: ((Double) -> Double)?
    var reset: (() -> Void)?
    var onBegin: (() -> Void)?
    var help: String?

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String, gradient: [Color]? = nil,
         typed: ((Double) -> Double)? = nil, reset: (() -> Void)? = nil, onBegin: (() -> Void)? = nil, help: String? = nil) {
        self.title = title; self._value = value; self.range = range; self.text = text; self.gradient = gradient
        self.typed = typed; self.reset = reset; self.onBegin = onBegin; self.help = help
    }

    var body: some View {
        ProSlider(title: title, value: $value, range: range, text: text, gradient: gradient,
                  typed: typed, reset: reset, autoReset: false, onEditing: { if $0 { onBegin?() } }, help: help)
    }
}
