import PhotoSortCore
import SwiftUI

/// „Fotobuch durchsehen“: ein großes Foto, drei Knöpfe, vier Schritte. Bewusst ohne Sterne, Etiketten und Kameradaten.
struct PhotobookReviewView: View {
    let review: PhotobookReviewModel
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DK.Surface.canvas)
        // Erst wenn die Ansicht steht: Beim Austausch des Inhalts verliert das Fenster den Tastaturfokus.
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            browser.requestGridFocus()
        }
    }

    // MARK: Kopf

    private var header: some View {
        VStack(spacing: DK.Space.s) {
            HStack(spacing: DK.Space.m) {
                Text(review.group).font(DK.Font.title).lineLimit(1)
                Spacer(minLength: DK.Space.s)
                Text("\(review.wording.insideTitle): \(review.bookCount)").font(DK.Font.title).monospacedDigit().lineLimit(1).fixedSize()
                MustHaveTargetButton(value: review.target, isCalendar: review.isCalendar) { review.setTarget($0) }
                Text(review.targetText)
                    .font(DK.Font.body)
                    .foregroundStyle(review.bookCount > review.target ? DK.Feedback.warning : DK.Text.secondary)
                    .lineLimit(1)
                Spacer(minLength: DK.Space.s)
                Button("Beenden") { browser.endReview() }
                    .help("Durchsehen beenden (Esc). Alles ist gespeichert, beim nächsten Mal geht es hier weiter.")
            }
            HStack(spacing: DK.Space.s) {
                ForEach(Array(CurationTier.allCases.enumerated()), id: \.element) { i, tier in stepButton(i + 1, tier) }
            }
        }
        .padding(DK.Space.m)
        .background(DK.Surface.panel)
    }

    private func stepButton(_ n: Int, _ tier: CurationTier) -> some View {
        let active = review.step == tier && !review.showsSummary
        let open = review.openCount(tier)
        // „Rest“ wird überflogen, nicht Foto für Foto entschieden.
        let state = tier == .rest ? L("\(review.count(tier)) Fotos") : open == 0 ? L("fertig") : L("noch \(open)")
        return Button { review.go(to: tier) } label: {
            HStack(spacing: DK.Space.s) {
                Image(systemName: tier != .rest && open == 0 ? "checkmark.circle.fill" : DK.Tier.symbol(tier))
                    .foregroundStyle(DK.Tier.color(tier))
                Text(tier.title).font(DK.Font.section)
                Text(state).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DK.Space.s)
            .background(active ? DK.State.selectedFill : DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Schritt \(n): \(tier.title) ansehen")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Inhalt

    @ViewBuilder private var content: some View {
        if review.showsSummary {
            summary
        } else if review.isLoading {
            ProgressView("Fotos werden nach Aufnahmezeit sortiert …")
        } else if review.step == .rest {
            ReviewRestView(review: review)
        } else {
            let open = review.open(review.step)
            if let url = open.first, let comparison = review.comparison(for: url) {
                let shown = Set(comparison.tiles.map(\.url))
                ReviewComparisonView(review: review, comparison: comparison,
                                     upcoming: Array(open.lazy.filter { !shown.contains($0) }.prefix(3)), remaining: open.count)
            } else if let url = open.first {
                decision(url, upcoming: Array(open.dropFirst().prefix(3)), remaining: open.count)
            } else {
                stepDone
            }
        }
    }

    private func decision(_ url: URL, upcoming: [URL], remaining: Int) -> some View {
        let similar = review.similarCount(to: url)
        return VStack(spacing: 0) {
            ReviewPhoto(url: url, upcoming: upcoming)
                .padding(DK.Space.m)
                .overlay(alignment: .bottom) {
                    if similar.total > 0 {
                        Button { review.showAllSimilar() } label: {
                            Label(Self.similarText(similar, wording: review.wording), systemImage: "square.grid.2x2").labelStyle(.titleAndIcon)
                                .font(DK.Font.body).foregroundStyle(DK.Text.onPhoto)
                                .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
                                .background(DK.State.scrimStrong, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Ähnliche Fotos aus allen Stufen nebeneinander ansehen (Taste V)")
                        .padding(DK.Space.l)
                    }
                }
            HStack(spacing: DK.Space.m) {
                backButton
                Spacer(minLength: 0)
                ForEach(Array(PhotobookReviewModel.choices(for: review.step, wording: review.wording).enumerated()), id: \.element.id) { i, choice in
                    ReviewChoiceButton(choice: choice, key: i + 1) { review.decide(choice) }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: DK.Space.xs) {
                    Text(remaining == 1 ? "Letztes Foto" : "Noch \(remaining) Fotos").font(DK.Font.meta)
                    if let d = review.date(of: url) {
                        Text(d.formatted(.dateTime.weekday().day().month().hour().minute()))
                            .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    }
                }
                .lineLimit(1)
                .frame(width: 130, alignment: .trailing)
            }
            .padding(DK.Space.m)
            .background(DK.Surface.panel)
        }
    }

    static func similarText(_ s: (total: Int, inBook: Int), wording: ReviewWording = .book) -> String {
        let book = s.inBook == 0 ? "" : s.inBook == s.total ? L(", schon \(wording.inside)") : L(", \(s.inBook) davon \(wording.inside)")
        return (s.total == 1 ? L("1 ähnliches Foto") : L("\(s.total) ähnliche Fotos")) + book
    }

    private var backButton: some View {
        Button { review.back() } label: { Label("Zurück", systemImage: "arrow.uturn.backward") }
            .controlSize(.large)
            .disabled(!review.canGoBack)
            .help("Letzte Entscheidung zurücknehmen (←)")
            .frame(width: 130, alignment: .leading)
    }

    // MARK: Ende eines Schritts / Schluss

    private var stepDone: some View {
        let next = review.step.demoted
        return VStack(spacing: DK.Space.l) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(DK.Feedback.success)
            Text("\(review.step.title) ist durchgesehen").font(DK.Font.title)
            Text("\(BrowserModel.fotos(review.bookCount)) \(review.wording.inside) · \(review.targetText)")
                .font(DK.Font.body).foregroundStyle(DK.Text.secondary)
            if let next {
                Button("Weiter zu \(next.title)") { review.next() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            HStack(spacing: DK.Space.m) {
                if review.canGoBack { Button("Zurück") { review.back() } }
                if review.count(review.step) > 0 {
                    Button("\(review.step.title) noch einmal ansehen") { review.restartStep() }
                        .help("Alle Fotos dieser Stufe noch einmal vorlegen, z. B. wenn \(review.wording.thing) zu voll ist")
                }
            }
        }
    }

    private var summary: some View {
        VStack(spacing: DK.Space.l) {
            Image(systemName: review.isCalendar ? "calendar" : "book.closed.fill").font(.largeTitle).foregroundStyle(DK.Tier.color(.mustHave))
            Text("Dein \(review.isCalendar ? L("Kalender") : L("Fotobuch")): \(BrowserModel.fotos(review.bookCount))").font(DK.Font.title)
            Text(review.targetText).font(DK.Font.body).foregroundStyle(DK.Text.secondary)
            if review.isCalendar {
                Text("\(review.filledSlots) von \(CalendarSlot.all.count) Feldern belegt").font(DK.Font.body).foregroundStyle(DK.Text.secondary)
            }
            Button(review.isCalendar ? "Kalender ausgeben …" : "Fotos fürs Buch exportieren …") { export() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(review.bookCount == 0)
            HStack(spacing: DK.Space.m) {
                Button("Zurück zu „Must Have“") { review.go(to: .mustHave) }
                Button("Beenden") { browser.endReview() }
            }
        }
    }

    private func export() {
        if review.isCalendar { browser.exportCalendar(review.group) } else { browser.exportPhotobook(group: review.group) }
    }
}

/// Großer, beschrifteter Knopf mit Zifferntaste.
private struct ReviewChoiceButton: View {
    let choice: ReviewChoice
    let key: Int
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DK.Space.s) {
                Text("\(key)")
                    .font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                    .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
                    .background(DK.Surface.sunken, in: RoundedRectangle(cornerRadius: DK.Radius.thumb))
                VStack(alignment: .leading, spacing: 0) {
                    Text(choice.title).font(DK.Font.title)
                    Text(choice.detail).font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, DK.Space.m).padding(.vertical, DK.Space.s)
            .frame(minWidth: 150)
            .background(hover ? DK.Surface.hover : DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DK.Radius.card).strokeBorder(DK.Tier.color(choice.target), lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("\(choice.title) (Taste \(key))")
        .accessibilityLabel("\(choice.title), \(choice.detail)")
    }
}

/// Ziel für Must Have: Knopf mit der Zahl, Eingabe im Popover. Bewusst kein Textfeld im Fenster selbst: Es würde den
/// Tastaturfokus an sich ziehen, und 1/2/3 landeten im Feld statt bei den Knöpfen.
struct MustHaveTargetButton: View {
    let value: Int
    var isCalendar = false
    let onChange: (Int) -> Void
    @State private var isOpen = false
    @State private var text = ""

    var body: some View {
        Button { text = "\(value)"; isOpen = true } label: {
            Label("Ziel: \(value)", systemImage: "pencil").labelStyle(.titleAndIcon).monospacedDigit()
        }
        .fixedSize()
        .help(isCalendar ? Tip.Calendar.reviewTarget : Tip.Photobook.reviewTarget)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: DK.Space.m) {
                Text("Wie viele Fotos sollen \((isCalendar ? ReviewWording.calendar : .book).into)?").font(DK.Font.title)
                HStack(spacing: DK.Space.s) {
                    TextField("Ziel", text: $text)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .frame(width: 72)
                        .onSubmit(commit)
                    Stepper("Ziel", onIncrement: { step(5) }, onDecrement: { step(-5) }).labelsHidden()
                    Button("Übernehmen", action: commit).buttonStyle(.borderedProminent)
                        .disabled((entered ?? 0) < 1)
                }
                Text("Es werden keine Fotos verschoben.").font(DK.Font.micro).foregroundStyle(DK.Text.secondary)
            }
            .padding(DK.Space.l)
        }
    }

    private var entered: Int? { Int(text.trimmingCharacters(in: .whitespaces)) }
    private func step(_ d: Int) { text = L("\(min(max((entered ?? value) + d, 1), 9999))") }
    private func commit() {
        guard let n = entered, n > 0 else { return }
        onChange(n)
        isOpen = false
    }
}

/// Großes Foto mit Schnell-Entwicklung; lädt die nächsten Fotos vor.
struct ReviewPhoto: View {
    let url: URL
    var upcoming: [URL] = []
    @Environment(BrowserModel.self) private var browser
    @State private var image: CGImage?
    @State private var shown: URL?
    @State private var failed = false
    private static let pixels = 2400

    var body: some View {
        ZStack {
            if let image, shown == url {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .accessibilityElement()
                    .accessibilityLabel("Foto \(url.lastPathComponent)")
            } else if failed {
                DKEmptyState(symbol: "externaldrive.badge.questionmark", title: L("Foto nicht erreichbar"),
                             message: L("Ist das Laufwerk mit den Fotos angeschlossen?"))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            failed = false
            let base = await ThumbnailCache.shared.load(url, size: Self.pixels)
            guard !Task.isCancelled else { return }
            guard let base else { failed = true; return }
            let settings = browser.developStore.settings(for: url)
            let out = settings.isIdentity ? base : await Task.detached(priority: .userInitiated) {
                QuickDevelopRenderer.renderPreview(from: base, settings: settings) ?? base
            }.value
            guard !Task.isCancelled else { return }
            image = out
            shown = url
            for u in upcoming {
                guard !Task.isCancelled else { return }
                _ = await ThumbnailCache.shared.load(u, size: Self.pixels)
            }
        }
    }
}

/// Schritt „Rest“: viele kleine Bilder nach Tagen. Klick holt ein Foto ins Buch, noch ein Klick nimmt es wieder heraus.
private struct ReviewRestView: View {
    let review: PhotobookReviewModel
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        let inBook = review.bookPaths
        let size = browser.thumbSize
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DK.Space.m, pinnedViews: [.sectionHeaders]) {
                    ForEach(review.restDays, id: \.key) { day in
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: DK.Space.s)], spacing: DK.Space.s) {
                                ForEach(day.urls, id: \.self) { url in
                                    ReviewRestCell(url: url, size: size, inBook: inBook.contains(url.path), wording: review.wording,
                                                   onToggle: { review.toggleBook(url) }, onEnlarge: { review.enlarged = url })
                                }
                            }
                        } header: {
                            Text("\(CurationEngine.dayTitle(for: day.key)) · \(BrowserModel.fotos(day.urls.count))")
                                .font(DK.Font.section)
                                .padding(.vertical, DK.Space.s)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(DK.Surface.canvas)
                        }
                    }
                }
                .padding(.horizontal, DK.Space.m)
            }
            .overlay {
                if review.restDays.isEmpty {
                    DKEmptyState(symbol: "tray", title: L("Rest ist leer"), message: L("Hier gibt es nichts mehr durchzusehen."))
                }
            }
            HStack(spacing: DK.Space.m) {
                Button { review.back() } label: { Label("Zurück", systemImage: "arrow.uturn.backward") }
                    .disabled(!review.canGoBack)
                    .help("Letzte Entscheidung zurücknehmen (←)")
                Text("Fehlt noch etwas? Ein Klick holt das Foto \(review.wording.into).").font(DK.Font.body).foregroundStyle(DK.Text.secondary)
                Spacer(minLength: 0)
                Button("Fertig") { review.next() }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .lineLimit(1)
            .padding(DK.Space.m)
            .background(DK.Surface.panel)
        }
        .overlay {
            if let url = review.enlarged {
                ReviewEnlargedView(review: review, url: url, inBook: inBook.contains(url.path)) { review.toggleBook(url) }
            }
        }
    }
}

private struct ReviewRestCell: View {
    let url: URL
    let size: Double
    let inBook: Bool
    let wording: ReviewWording
    let onToggle: () -> Void
    let onEnlarge: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onToggle) {
            ThumbnailImage(url: url, size: PhotoSortSizing.pixels(size))
                .frame(maxWidth: .infinity)
                .frame(height: size * 3 / 4)
                .background(DK.Surface.raised)
                .clipShape(RoundedRectangle(cornerRadius: DK.Radius.control))
                .overlay(RoundedRectangle(cornerRadius: DK.Radius.control)
                    .strokeBorder(inBook ? DK.Tier.color(.mustHave) : hover ? DK.Line.strong : .clear, lineWidth: 3))
                .overlay(alignment: .bottom) {
                    if inBook || hover {
                        Text(inBook ? "✓ \(wording.insideTitle)" : wording.intoTitle)
                            .font(DK.Font.micro).foregroundStyle(DK.Text.onPhoto)
                            .padding(.horizontal, DK.Space.s).padding(.vertical, DK.Space.xs)
                            .background(DK.State.scrimStrong, in: Capsule())
                            .padding(DK.Space.s)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hover {
                Button(action: onEnlarge) {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(DK.Text.onPhoto)
                        .padding(DK.Space.s).background(DK.State.scrimStrong, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(DK.Space.xs)
                .help("Groß ansehen")
            }
        }
        .onHover { hover = $0 }
        .accessibilityLabel("Foto \(url.lastPathComponent)\(inBook ? ", \(wording.inside)" : "")")
        .accessibilityAction(named: "Groß ansehen", onEnlarge)
    }
}
