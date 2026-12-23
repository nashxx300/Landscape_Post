import PhotoSortCore
import SwiftUI

/// Größe des Dialogs: schmales Formular oder breiter Arbeitsdialog (z. B. Import mit Raster).
public enum DKSheetLayout: Sendable { case form, medium, wide }

public struct DKSheetPrimary {
    public var title: String
    public var isEnabled: Bool
    public var isWorking: Bool
    public var run: () -> Void
    /// Tooltip des Knopfes.
    public var help: String?
    /// Grund, warum der Knopf gesperrt ist; ersetzt den Tooltip (Sperr-Gründe, Spez. Kap. Tooltips).
    public var disabledReason: String?
    public init(_ title: String, isEnabled: Bool = true, isWorking: Bool = false,
                help: String? = nil, disabledReason: String? = nil, run: @escaping () -> Void) {
        self.title = title; self.isEnabled = isEnabled && disabledReason == nil; self.isWorking = isWorking
        self.help = help; self.disabledReason = disabledReason; self.run = run
    }
}

/// Einheitlicher Dialog-Rahmen: Titel, optionaler ?-Knopf, Inhalt (Form, grouped), Abbrechen + Hauptaktion.
/// Hauptaktion: Escape = Abbrechen, Return = Hauptaktion; `isWorking` zeigt einen Spinner im Knopf.
public struct DKSheet<Content: View>: View {
    public typealias Primary = DKSheetPrimary
    public typealias Layout = DKSheetLayout

    private let title: String
    private let help: (() -> Void)?
    private let primary: Primary
    private let cancel: () -> Void
    private let cancelTitle: String
    private let cancelHelp: String?
    private let showsCancel: Bool
    private let layout: Layout
    private let footerLeading: AnyView?
    private let content: Content

    public init(title: String, help: (() -> Void)? = nil, primary: Primary,
                cancelTitle: String = L("Abbrechen"), cancelHelp: String? = nil, showsCancel: Bool = true,
                layout: Layout = .form, footerLeading: AnyView? = nil,
                cancel: @escaping () -> Void,
                @ViewBuilder content: () -> Content) {
        self.title = title; self.help = help; self.primary = primary; self.cancel = cancel
        self.cancelTitle = cancelTitle; self.cancelHelp = cancelHelp; self.showsCancel = showsCancel
        self.layout = layout; self.footerLeading = footerLeading
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(DK.Font.title).foregroundStyle(DK.Text.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let help {
                    Button(action: help) { Image(systemName: "questionmark.circle").font(DK.Font.body) }
                        .buttonStyle(.plain).foregroundStyle(DK.Text.secondary)
                        .help("Hilfe zu diesem Dialog").accessibilityLabel("Hilfe")
                }
            }
            .padding(.horizontal, DK.Space.l).padding(.vertical, DK.Space.m)
            Divider().overlay(DK.Line.separator)
            content
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            Divider().overlay(DK.Line.separator)
            HStack(spacing: DK.Space.s) {
                if let footerLeading { footerLeading }
                Spacer()
                if showsCancel {
                    Button(cancelTitle, action: cancel).keyboardShortcut(.cancelAction).help(cancelHelp ?? "")
                } else {
                    // Esc schließt auch dann, wenn nur die Hauptaktion sichtbar ist.
                    Button("", action: cancel).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0)
                        .accessibilityHidden(true)
                }
                Button(action: primary.run) {
                    HStack(spacing: DK.Space.xs) {
                        if primary.isWorking { ProgressView().controlSize(.small) }
                        Text(primary.title)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!primary.isEnabled || primary.isWorking)
                .help(primary.disabledReason ?? primary.help ?? "")
            }
            .padding(DK.Space.l)
        }
        .modifier(SheetFrame(layout: layout))
        .background(DK.Surface.panel, in: RoundedRectangle(cornerRadius: DK.Radius.sheet))
        .clipShape(RoundedRectangle(cornerRadius: DK.Radius.sheet))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct SheetFrame: ViewModifier {
    let layout: DKSheetLayout
    func body(content: Content) -> some View {
        switch layout {
        case .form:
            content.frame(width: DK.Size.sheetWidth)
        case .medium:
            content.frame(width: DK.Size.sheetMediumWidth)
        case .wide:
            content.frame(minWidth: DK.Size.sheetWideMinWidth, idealWidth: DK.Size.sheetWideWidth, maxWidth: .infinity,
                          minHeight: DK.Size.sheetWideMinHeight, idealHeight: DK.Size.sheetWideHeight, maxHeight: .infinity)
        }
    }
}

private struct DKSheetPreview: View {
    @State private var name = "Hochzeit"
    @State private var flag = true
    var body: some View {
        HStack(alignment: .top, spacing: DK.Space.l) {
            DKSheet(title: "Exportieren", help: {}, primary: .init("Exportieren", run: {}), cancel: {}) {
                Form { TextField("Name", text: $name); Toggle("Metadaten", isOn: $flag) }
                    .frame(height: 140)
            }
            DKSheet(title: "Arbeitet", primary: .init("Exportieren", isWorking: true, run: {}), cancel: {}) {
                Form { TextField("Name", text: $name) }.frame(height: 100)
            }
            DKSheet(title: "Inaktiv", primary: .init("Weiter", isEnabled: false, run: {}), cancel: {}) {
                Form { TextField("Name", text: $name) }.frame(height: 100)
            }
        }
        .padding(DK.Space.l).background(DK.Surface.canvas)
    }
}

#Preview("Dunkel") { DKSheetPreview().preferredColorScheme(.dark) }
#Preview("Hell") { DKSheetPreview().preferredColorScheme(.light) }
