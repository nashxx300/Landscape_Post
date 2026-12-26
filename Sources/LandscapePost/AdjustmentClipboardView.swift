import LandscapeCore
import LandscapeEditor
import SwiftUI

// Anpassungen kopieren und anwenden: ⇧⌘C merkt die Einstellungen des offenen Bildes, ⇧⌘V wendet
// die angehakten Teile an – beim Bearbeiten auf das offene Bild und die im Session-Streifen markierten (⌘-/⇧-Klick),
// in Sichten auf die ausgewählten. Bilder ohne Variante bekommen eine Einzelbild-Variante.

extension AppModel {
    /// Pfad-Schlüssel der offenen Einzelbild-Variante (nur dann ist das offene Bild ein Ziel in Sichten).
    private var openSingleKey: String? {
        guard let p = project, p.frames.count == 1, let f = p.frames.first else { return nil }
        return SessionStrip.key(f.url)
    }

    /// Worauf ⇧⌘V wirkt: die offene Variante und weitere Aufnahmen (ohne die offene).
    var clipboardTargets: (open: Bool, others: [PhotoInfo]) { clipboardTargets(at: station) }

    /// Ziele, wie sie in Station `station` gelten (Sichten: Auswahl, sonst die im Streifen markierten).
    func clipboardTargets(at station: Station) -> (open: Bool, others: [PhotoInfo]) {
        if station == .library {
            let urls = Set(library.targets)
            let infos = library.photos.filter { urls.contains($0.url) }
            let open = openSingleKey
            let others = infos.filter { SessionStrip.key($0.url) != open }
            return (others.count < infos.count, others)
        }
        let cur = Set((project?.frames ?? []).map { SessionStrip.key($0.url) })
        let others = library.filteredPhotos.filter {
            let k = SessionStrip.key($0.url)
            return stripMarked.contains(k) && !cur.contains(k)
        }
        return (project != nil, others)
    }

    var clipboardTargetCount: Int {
        let t = clipboardTargets
        return (t.open ? 1 : 0) + t.others.count
    }

    var canCopyAdjustments: Bool { project != nil && (station == .develop || station == .light) }

    var canApplyAdjustments: Bool {
        guard let c = clipboard, !c.isEmpty, station == .library || station == .develop || station == .light else { return false }
        return clipboardTargetCount > 0
    }

    func copyAdjustments() {
        guard let p = project else { return }
        clipboard = AdjustmentClipboard(project: p, light: light)
        let n = clipboard!.count
        report(tr("Anpassungen von „\(p.name)“ kopiert (\(n) \(n == 1 ? tr("Eintrag") : tr("Einträge"))) – \(CommandID.applyAdjustments.keyText) wendet sie an"))
    }

    func applyAdjustments() {
        guard let clip = clipboard, !clip.isEmpty else { return }
        let (open, others) = clipboardTargets
        var done = 0, outside = 0
        var failed: [String] = []
        if open, project != nil {
            doc.apply(clip)
            done += 1
        }
        if !others.isEmpty, let s = session {
            var variants = singleVariants(s)
            for photo in others {
                let key = s.store(photo.url)
                // Liegt nicht in der Session: dafür gibt es keine Variante (erst importieren).
                if key.hasPrefix("/") { outside += 1; continue }
                do {
                    let u = try variants[key] ?? newSingleVariant(photo, in: s)
                    variants[key] = u
                    try clip.apply(toPackage: u)
                    done += 1
                } catch {
                    failed.append(photo.url.lastPathComponent)
                }
            }
            sessionRevision += 1
        } else if !others.isEmpty {
            outside = others.count
        }
        var msg = tr("Anpassungen auf \(done) \(done == 1 ? tr("Bild") : tr("Bilder")) angewendet")
        if outside > 0 { msg += tr(" · \(outside) außerhalb der Session übersprungen") }
        if !failed.isEmpty { msg += tr(" · fehlgeschlagen: ") + failed.joined(separator: ", ") }
        report(msg)
    }

    /// Meldung in der Statuszeile von Sichten und unten im Bild.
    private func report(_ msg: String) {
        library.status = msg
        lightUI.message = msg
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.lightUI.message == msg { self?.lightUI.message = "" }
        }
    }

    /// Je Aufnahme (Pfad relativ zur Session) die Einzelbild-Variante, die gilt: die offene, sonst die zuletzt geänderte.
    func singleVariants(_ s: Session) -> [String: URL] {
        var out: [String: URL] = [:]
        for e in variantIndex().entries where e.kind == .single {
            let k = s.store(e.photos[0])
            if out[k] == nil { out[k] = e.url }
        }
        if let p = project, !isDraft, p.frames.count == 1, let u = projectURL { out[s.store(p.frames[0].url)] = u }
        return out
    }

    /// Legt für eine Aufnahme der Session eine Einzelbild-Variante an, ohne sie zu öffnen.
    private func newSingleVariant(_ photo: PhotoInfo, in s: Session) throws -> URL {
        var p = Project(series: Series(photos: [photo], kind: .single, roles: [.base]))
        p.workflow = .single
        p.ensureSingleLayer()
        p.name = s.newVariantName(for: [photo.url])
        let u = s.newProjectURL(name: p.name)
        try p.save(to: u)
        return u
    }
}

/// Knopf „Anpassungen anwenden“ mit der Zwischenablage daneben (was übertragen wird).
struct ApplyAdjustmentsButton: View {
    @Bindable var app: AppModel
    @State private var showList = false

    var body: some View {
        HStack(spacing: 1) {
            IconButton(CommandID.applyAdjustments.symbol, CommandID.applyAdjustments.tooltip) { app.applyAdjustments() }
                .disabled(!app.canApplyAdjustments)
            Button { showList.toggle() } label: {
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    .frame(width: 12, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tip(tr("Kopierte Anpassungen"))
            .popover(isPresented: $showList, arrowEdge: .bottom) { ClipboardList(app: app).labelStyle(.automatic) }
        }
    }
}

/// Inhalt der Zwischenablage: Werkzeuge und Ebenen zum An- und Abhaken.
struct ClipboardList: View {
    @Bindable var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kopierte Anpassungen").font(.headline)
            if let clip = app.clipboard {
                Text("Von „\(clip.sourceName)“").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Geänderte") { app.clipboard?.autoSelect() }
                        .tip(tr("Geänderte"))
                    Button("Alle") { app.clipboard?.selectAll() }
                        .tip(tr("Alle"))
                    Button("Keine") { app.clipboard?.selectNone() }
                        .tip(tr("Keine"))
                }
                .controlSize(.small)
                Divider()
                ForEach(ClipboardPart.allCases) { part in
                    Toggle(isOn: partBinding(part)) {
                        HStack(spacing: 6) {
                            Image(systemName: part.icon).frame(width: 16).foregroundStyle(.secondary)
                            Text(part.title)
                            if !clip.changed.contains(part) {
                                Text("unverändert").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .tip(SettingHelp.tooltip(part.title, part.detail))
                }
                if !clip.topLevelLayers.isEmpty {
                    Divider()
                    Text("Ebenen & Masken").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(clip.topLevelLayers.reversed()) { a in
                        Toggle(isOn: layerBinding(a.id)) {
                            HStack(spacing: 6) {
                                Image(systemName: a.kind.symbol).frame(width: 16).foregroundStyle(.secondary)
                                Text(Adjustment.shownName(a.name)).lineLimit(1)
                            }
                        }
                        .tip(SettingHelp.tooltip(Adjustment.shownName(a.name), layerHelp(a)))
                    }
                }
                Divider()
                let n = app.clipboardTargetCount
                Button(n > 1 ? "Auf \(n) Bilder anwenden" : "Anwenden") { app.applyAdjustments() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!app.canApplyAdjustments)
                    .tip(CommandID.applyAdjustments.title)
                Text("Weitere Bilder im Session-Streifen mit ⌘- oder ⇧-Klick markieren.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Noch nichts kopiert. \(CommandID.copyAdjustments.keyText) merkt die Anpassungen des offenen Bildes, \(CommandID.applyAdjustments.keyText) wendet sie auf das nächste an.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Jetzt kopieren") { app.copyAdjustments() }
                    .disabled(!app.canCopyAdjustments)
                    .tip(CommandID.copyAdjustments.title)
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    private func layerHelp(_ a: Adjustment) -> String {
        if a.kind == .repair { return tr("Reparaturen sitzen an Stellen dieses Bildes – nur bei gleichem Bildaufbau sinnvoll.") }
        if a.kind == .group { return tr("Gruppe samt Inhalt als neue Ebenen oben anfügen.") }
        return tr("Als neue Ebene oben anfügen, mit Maske.")
    }

    private func partBinding(_ p: ClipboardPart) -> Binding<Bool> {
        Binding { app.clipboard?.parts.contains(p) ?? false } set: { on in
            if on { app.clipboard?.parts.insert(p) } else { app.clipboard?.parts.remove(p) }
        }
    }

    private func layerBinding(_ id: UUID) -> Binding<Bool> {
        Binding { app.clipboard?.layerIDs.contains(id) ?? false } set: { on in
            if on { app.clipboard?.layerIDs.insert(id) } else { app.clipboard?.layerIDs.remove(id) }
        }
    }
}
