import AppKit
import LandscapeCore
import LandscapeEditor
import SwiftUI

private extension [String] {
    /// Das Argument hinter `flag`, sonst nil (Schalter fehlt oder steht am Ende).
    func value(after flag: String) -> String? {
        guard let i = firstIndex(of: flag), i + 1 < count else { return nil }
        return self[i + 1]
    }
}

extension AppModel {
    /// Entwicklerhilfe: `--session PFAD`, `--folder PFAD` öffnet einen Ordner, `--project PFAD` ein Projekt.
    /// Die Reihenfolge zählt: erst öffnen, dann einstellen, dann die verzögerten Schritte.
    func handleLaunchArguments(_ a: [String]) {
        openFromArguments(a)
        setUpLightStation(a)
        scheduleSelectGestures(a)
        scheduleRepairStroke(a)
        setUpAlignCheck(a)
        setUpToolsAndKeys(a)
        setUpWindows(a)
        openImportSheet(a)
        scheduleTestSteps(a)
        scheduleSnapshot(a)
    }

    private func openFromArguments(_ a: [String]) {
        if let path = a.value(after: "--session") { openSession(at: URL(fileURLWithPath: path)) }
        if let path = a.value(after: "--folder") { library.load(URL(fileURLWithPath: path)) }
        if let path = a.value(after: "--cull") { library.load(URL(fileURLWithPath: path), cull: true) }
        if let path = a.value(after: "--project") { load(URL(fileURLWithPath: path)) }
        if let n = a.value(after: "--station").flatMap({ Int($0) }), let s = Station(rawValue: n - 1) { station = s }
    }

    private func setUpLightStation(_ a: [String]) {
        // `--add KIND` fügt in Station 4 einen Baustein hinzu (UI-Tests).
        if let k = a.value(after: "--add").flatMap(AdjustmentKind.init(rawValue:)) {
            project?.adjustments.append(Adjustment(kind: k))
        }
        // `--layer N` wählt Ebene N (0 = unterste) in Ebenen & Masken, `--tool NAME` das Werkzeug (UI-Tests).
        if let n = a.value(after: "--layer").flatMap({ Int($0) }), let adj = project?.adjustments, adj.indices.contains(n) {
            lightUI.selected = adj[n].id
        }
        if a.contains("--warm") { lightUI.tone = .warm }   // Dodge & Burn: warme Farbe wählen (UI-Tests)
        if let t = a.value(after: "--tool").flatMap(LightTool.init(rawValue:)) { lightUI.tool = t }
    }

    /// `--select "box:x0,y0,x1,y1;x,y;x,y,-"` zieht Rahmen und klickt Punkte (normiert) mit „Objekt auswählen“,
    /// ab 3 s je eine Eingabe pro Sekunde, über dieselben Zeigerereignisse wie die Maus (UI-Tests).
    private func scheduleSelectGestures(_ a: [String]) {
        guard let list = a.value(after: "--select") else { return }
        for (k, step) in list.split(separator: ";").map(String.init).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(k)) { self.runSelectGesture(step) }
        }
    }

    /// Eine Eingabe von `--select`: Rahmen ziehen oder Punkt klicken.
    private func runSelectGesture(_ step: String) {
        guard let size = lightUI.canvas.imageSize() else { return }
        let W = Double(size.width), H = Double(size.height)
        lightUI.tool = .select
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * W, y: y * H) }
        if step.hasPrefix("box:") {
            let f = step.dropFirst(4).split(separator: ",").compactMap { Double($0) }
            guard f.count == 4 else { return }
            lightUI.stroke(PointerEvent(.began, pt(f[0], f[1])), self)
            lightUI.stroke(PointerEvent(.moved, pt((f[0] + f[2]) / 2, (f[1] + f[3]) / 2)), self)
            lightUI.stroke(PointerEvent(.moved, pt(f[2], f[3])), self)
            lightUI.stroke(PointerEvent(.ended, pt(f[2], f[3])), self)
        } else {
            let f = step.split(separator: ",")
            guard f.count >= 2, let x = Double(f[0]), let y = Double(f[1]) else { return }
            let mods: KeyShortcut.Modifiers = f.count > 2 ? [.option] : []
            lightUI.stroke(PointerEvent(.began, pt(x, y), modifiers: mods), self)
            lightUI.stroke(PointerEvent(.ended, pt(x, y), modifiers: mods), self)
        }
    }

    /// `--repair "x,y;x,y;…"` übermalt nach 4 s mit „Reparieren“ in einem Zug, wie mit der Maus (UI-Tests).
    private func scheduleRepairStroke(_ a: [String]) {
        guard let list = a.value(after: "--repair") else { return }
        let path = list.split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 2 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            guard let size = self.lightUI.canvas.imageSize(), path.count > 1 else { return }
            self.lightUI.tool = .repair
            for (k, p) in path.enumerated() {
                let at = CGPoint(x: p[0] * Double(size.width), y: p[1] * Double(size.height))
                self.lightUI.stroke(PointerEvent(k == 0 ? .began : k == path.count - 1 ? .ended : .moved, at), self)
            }
        }
    }

    private func setUpAlignCheck(_ a: [String]) {
        // `--align [Kanten|Differenz|Überblenden|Blinken|Geteilt]` öffnet in Kombinieren „Ausrichten prüfen“ (UI-Tests).
        if a.contains("--align") {
            CombineModel.launchAlign = a.value(after: "--align").flatMap(AlignMode.init(rawValue:)) ?? .edges
            CombineModel.launchResidual = a.contains("--residual")
        }
        // `--align-drag "x0,y0,x1,y1;…"` zieht in „Ausrichten prüfen“ (normiert, ab 4 s je ein Zug pro Sekunde),
        // `--manual` schaltet die gewählte Ebene vorher auf Manuell (UI-Tests).
        if let list = a.value(after: "--align-drag") {
            let drags = list.split(separator: ";").map { drag -> [Double] in
                drag.split(separator: ",").compactMap { Double($0) }
            }
            CombineModel.launchDrags = drags.filter { $0.count == 4 }
        }
        CombineModel.launchManual = a.contains("--manual")
        CombineModel.launchPoints = a.contains("--points")
        // `--warp [grob|mittel|fein]` schaltet in „Ausrichten prüfen“ das Verformen ein; `--align-drag` zieht dann am Gitter.
        CombineModel.launchWarp = a.contains("--warp")
        if let density = a.value(after: "--warp") {
            CombineModel.launchDensity = ["grob": .coarse, "fein": .fine][density] ?? .medium
        }
    }

    private func setUpToolsAndKeys(_ a: [String]) {
        // `--crop` schaltet das Zuschnitt-Werkzeug ein (UI-Tests).
        if a.contains("--crop") { cropUI.activate(self, straighten: false) }
        // `--shortcuts [edit]` öffnet die Tastenbelegung, `--record BEFEHL` wartet dort auf eine Taste (UI-Tests).
        if a.contains("--shortcuts") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                ShortcutPanel.shared.show(editing: a.value(after: "--shortcuts") == "edit")
                if let c = a.value(after: "--record").flatMap(CommandID.init(rawValue:)) { ShortcutPanel.shared.record(c) }
            }
        }
        // `--key "m,m"` drückt Tasten (auch „⇧⌘k“), ab 5 s je eine pro Sekunde; mit `--no-focus 1` liegt der Fokus nicht im Bild (UI-Tests).
        // „regler“ statt einer Taste stellt die Belichtung um, als würde ihr Regler bedient.
        if let keys = a.value(after: "--key") {
            let noFocus = a.contains("--no-focus")
            for (k, key) in keys.split(separator: ",").map(String.init).enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5 + Double(k)) { self.pressTestKey(key, dropFocus: noFocus) }
            }
        }
    }

    /// Eine Eingabe von `--key`.
    private func pressTestKey(_ key: String, dropFocus: Bool) {
        if key == "regler" {
            let ed = lightUI.layers
            ed.beginEdit()
            ed.set(.exposure, 1.5, on: ed.paramTarget)
            return
        }
        let s = KeyShortcut(stored: key)
        // Pfeile, ↩ und Esc brauchen Zeichen und Tastencode wie von der Tastatur.
        let special: [String: (String, UInt16)] = ["↑": ("\u{F700}", 126), "↓": ("\u{F701}", 125), "←": ("\u{F702}", 123),
                                                  "→": ("\u{F703}", 124), "↩": ("\r", 36), "esc": ("\u{1B}", 53)]
        let plain = s?.key ?? key, char = special[plain]?.0 ?? plain
        guard let w = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }),
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: s?.modifiers.flags ?? [],
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, characters: char,
                                       charactersIgnoringModifiers: char, isARepeat: false, keyCode: special[plain]?.1 ?? 0) else { return }
        if dropFocus { w.makeFirstResponder(nil) }
        NSApp.postEvent(e, atStart: false)
    }

    private func setUpWindows(_ a: [String]) {
        // `--window BxH` und `--appearance dark|light` stellen das Fenster für Bildschirmfotos ein (UI-Tests).
        if let name = a.value(after: "--appearance") {
            NSApp.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
        }
        if let size = a.value(after: "--window") {
            let n = size.split(separator: "x").compactMap { Double($0) }
            if n.count == 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard let w = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) else { return }
                    w.setFrame(NSRect(x: 40, y: 40, width: n[0], height: n[1]), display: true)
                }
            }
        }
        // `--gallery` öffnet beim Bearbeiten die Galerie (UI-Tests).
        if a.contains("--gallery") { SessionStripSettings.shared.gallery = true }
        // `--arrange 1` öffnet „Reiter und Werkzeuge einrichten“ (UI-Tests).
        if a.contains("--arrange") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { ToolLayout.shared.requestArrange(self.station) }
        }
        // `--open settings|help` öffnet das Fenster über seinen Menüpunkt (UI-Tests).
        if let window = a.value(after: "--open") { scheduleMenuItem(key: window == "help" ? "?" : ",") }
        // `--set-language de|en|system` wählt die Sprache und startet neu wie der Knopf in den Einstellungen (UI-Tests).
        if let l = a.value(after: "--set-language").flatMap(AppLanguage.init(rawValue:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                AppLanguage.store(l)
                AppLanguage.relaunch()
            }
        }
    }

    /// Nach 3 s den Menüpunkt mit diesem Befehlskürzel auslösen.
    private func scheduleMenuItem(key: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                if let k = m.items.firstIndex(where: { $0.keyEquivalent == key && $0.keyEquivalentModifierMask.contains(.command) }) {
                    m.performActionForItem(at: k)
                    return
                }
            }
        }
    }

    /// `--import [QUELLE]` öffnet das Import-Blatt (UI-Tests).
    private func openImportSheet(_ a: [String]) {
        guard a.contains("--import") else { return }
        if let source = a.value(after: "--import"), !source.hasPrefix("--") { ImportSheet.launchSource = URL(fileURLWithPath: source) }
        sheet = .importImages
    }

    /// `--do "open:NAME;step:1;build;develop:20;undo"` führt ab 3 s alle 2 s einen Schritt aus, über dieselben Wege wie
    /// Doppelklick, Pfeiltasten, „Weiter“ und ⌘Z (UI-Tests).
    private func scheduleTestSteps(_ a: [String]) {
        guard let list = a.value(after: "--do") else { return }
        for (k, step) in list.split(separator: ";").map(String.init).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(k) * 2) { self.runTestStep(step) }
        }
    }

    /// Ein Schritt von `--do`.
    private func runTestStep(_ step: String) {
        let p = step.split(separator: ":", maxSplits: 1).map(String.init), arg = p.count > 1 ? p[1] : ""
        switch p[0] {
        case "open":
            if let photo = library.photos.first(where: { $0.url.lastPathComponent == arg }) { open(photo) }
        case "step": stepSession(by: Int(arg) ?? 1)
        case "station": if let n = Int(arg), let s = Station(rawValue: n - 1) { station = s }
        case "build": buildRequest += 1
        case "contrast": checkpoint(); project?.develop.contrast = Double(arg) ?? 20
        case "undo": perform(.undo)
        case "variants": show(.projects); station = .library
        case "ask":    // Rückfrage vor dem Kopieren zeigen, die in automatischen Abläufen sonst entfällt
            if let p = library.photos.first { start(.variant(Series(photos: [p], kind: .single, roles: [.base])), asks: true) }
        case "else":   // dieselbe Rückfrage mit einer anderen Session beantworten
            if let p = library.photos.first, let s = session {
                copy(CopyRequest(purpose: .variant(Series(photos: [p], kind: .single, roles: [.base])), outside: [p.url], session: s),
                     intoSessionAt: URL(fileURLWithPath: arg))
            }
        case "one":    // Foto N markieren, „Nur das ausgewählte …“
            let n = (Int(arg) ?? 1) - 1
            guard library.photos.indices.contains(n) else { return }
            library.browser.selection.select(only: library.photos[n].url)
            openImport(selection: true)
        case "pick":   // die ersten N Fotos markieren und wie der Hauptknopf importieren
            library.selection = Set(library.photos.prefix(Int(arg) ?? 3).map(\.url))
            openImport()
        case "stars":  // die ersten Fotos mit 1, 2, 3 … Sternen bewerten
            for (i, p) in library.photos.prefix(5).enumerated() { library.browser.cardRatings?.set(i + 1, for: p) }
        case "into":   // Rechtsklick „In Session importieren“
            importFromCard(library.photos.prefix(2).map(\.url), into: URL(fileURLWithPath: arg))
        case "take":   // die ersten N von der Karte auf den Aufnahmeordner ziehen
            library.selection = Set(library.photos.prefix(Int(arg) ?? 1).map(\.url))
            if let s = session, let first = library.targets.first {
                library.browser.files.handleDrop(urls: [first], onto: s.baseURL(.capture), copy: false)
            }
        default: break
        }
    }

    /// `--snapshot PFAD [--snapshot-delay S]` schreibt das Fenster nach 6 s (oder S) als PNG (funktioniert auch bei gesperrtem Bildschirm).
    private func scheduleSnapshot(_ a: [String]) {
        guard let path = a.value(after: "--snapshot") else { return }
        let delay = a.value(after: "--snapshot-delay").flatMap { Double($0) } ?? 6
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            RootView.snapshot(to: URL(fileURLWithPath: path))
            // Schwebendes Fenster (Tastenbelegung) daneben als eigenes Bild.
            if let p = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel }) {
                RootView.snapshot(p, to: URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("panel.png"))
            }
        }
    }
}
