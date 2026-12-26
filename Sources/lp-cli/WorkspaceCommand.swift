import Foundation
import LandscapeCore
import LandscapeEditor

// `workspace-test`: Werkzeug-Katalog und Arbeitsbereich (Standard, Datei, Anordnen, Werkzeugleiste, Zuschnitt).

func workspaceTestCommand(_ args: [String]) throws {
    let check = Checks()
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lp-workspace-test/Workspace.json")
    let standardData = try checkCatalog(check)
    try checkLayoutFile(tmp, check)
    try checkToolStates(check)
    checkArranging(check)
    try checkOwnTabs(check)
    checkApplyToAllStations(check)
    try checkLibrary(standardData: standardData, file: tmp, check)
    try checkToolbar(check)
    try checkStationToolbars(check)
    checkMirroring(check)
    checkCrop(check)
    check.finish()
}

/// Liefert die kodierte Standard-Datei für die spätere Prüfung „ältere Datei“.
private func checkCatalog(_ check: Checks) throws -> Data {
    let std = WorkspaceLayout.standard
    let placed = Set(std.stations.values.flatMap { $0.docks.values.flatMap { $0.tabs.flatMap(\.tools) } })
    check(placed == Set(ToolID.allCases).subtracting([.crop, .filmstrip]),
          "Standard enthält jedes Werkzeug außer Zuschnitt (Werkzeugleiste) und der entfallenen Serie (\(placed.count) von \(ToolID.allCases.count))")
    check(std.validated() == std, "Standard passt zu den Stationen des Katalogs")
    let devRight = std[.develop][.right]?.tools ?? []
    check(devRight.first == .layers && devRight.suffix(2) == [.frameAdjust, .photoInfo] && devRight.count == 14
          && std[.develop][.left] == nil, "Entwickeln rechts: Ebenen oben, Aufnahme unten")
    check(std[.light][.left] == nil && std[.light][.right]?.tools == Array(devRight.dropLast(2)), "Licht & Farbe: gleiche Werkzeuge ohne Aufnahme")
    let data = try std.encoded()
    check(try WorkspaceLayout.decode(data) == std, "Datei hin und zurück (\(data.count) Bytes)")
    return data
}

private func checkLayoutFile(_ tmp: URL, _ check: Checks) throws {
    let std = WorkspaceLayout.standard
    let json = #"{"name":"Test","stations":{"light":{"docks":{"right":{"width":{"min":1,"ideal":2,"max":3},"tabs":[{"title":"A","icon":"x","tools":["exposure","zukunft","filmstrip","exposure","curve"]},{"title":"leer","icon":"y","tools":["exportFile"]}]}}}}}"#
    let w = try WorkspaceLayout.decode(Data(json.utf8))
    check(w[.light][.right]?.tabs.map(\.tools) == [[.exposure, .curve]], "Aufräumen: unbekannt, falsche Station, doppelt und leerer Reiter fallen weg")
    try? FileManager.default.removeItem(at: tmp)
    check(WorkspaceLayout.load(from: tmp) == std, "ohne Datei: Standard")
    try w.save(to: tmp)
    check(WorkspaceLayout.load(from: tmp) == w, "gespeichert und geladen")
    try Data("kaputt".utf8).write(to: tmp)
    check(WorkspaceLayout.load(from: tmp) == std, "unlesbare Datei: Standard")
}

private func checkToolStates(_ check: Checks) throws {
    let bg = ToolContext(onLayer: false, specialLayer: false), layer = ToolContext(onLayer: true, specialLayer: false),
        special = ToolContext(onLayer: true, specialLayer: true)
    func states(_ t: ToolID) -> [ToolState] { [bg, layer, special].map { t.definition.state($0) } }
    check(states(.exposure) == [.enabled, .enabled, .disabled], "Belichtung: gesperrt auf Spezialebene")
    check(states(.sharpen) == [.enabled, .enabled, .disabled] && states(.optics) == states(.sharpen), "Schärfen und Rauschen: auch auf Ebenen")
    check(states(.frameAdjust) == [.enabled, .hidden, .hidden], "Aufnahme: nur auf dem Hintergrund sichtbar")
    check(states(.specialLayer) == [.hidden, .hidden, .enabled], "Spezialebene: nur bei Spezialebene sichtbar")
    check(ToolContext(onLayer: false, specialLayer: true) == bg, "Hintergrund ist nie Spezialebene")
    let single = ToolContext(onLayer: false, specialLayer: false, series: false)
    // Die Serie ist kein Werkzeug mehr; gespeicherte Anordnungen mit ihr laden weiter.
    let series = #"{"name":"Alt","stations":{"develop":{"docks":{"left":{"width":{"min":1,"ideal":2,"max":3},"tabs":[{"title":"Serie","icon":"film","tools":["filmstrip","photoInfo"]}]},"right":{"width":{"min":1,"ideal":2,"max":3},"tabs":[{"title":"Bearbeiten","icon":"x","tools":["layers","frameAdjust"]}]}}}}}"#
    let moved = try WorkspaceLayout.decode(Data(series.utf8))[.develop]
    check(moved[.left] == nil && moved[.right]?.tools == [.layers, .frameAdjust, .photoInfo],
          "Alte Anordnung: linke Spalte mit Serie fällt weg, Aufnahmedaten wandern nach rechts")
    check(ToolID.photoInfo.definition.state(single) == .enabled, "Aufnahmedaten: auch beim Einzelbild")
}

private func checkArranging(_ check: Checks) {
    let std = WorkspaceLayout.standard
    // Anordnen (Schritt 7): Ausblenden, Einblenden, Verschieben, Reiter, Arbeitsbereiche.
    var l = std[.light]
    let edit = l[.right]!.tools
    l.hide(.curve)
    check(!l.contains(.curve) && l[.right]!.tools.count == edit.count - 1, "Kurve ausgeblendet")
    l.show(.curve, like: std[.light])
    check(l == std[.light], "Kurve wieder an alter Stelle (nach Farbbalance)")
    l.move(from: ToolPlace(.right, tab: 0, index: 4), to: .right, tab: 0, at: 0)
    check(l[.right]!.tools.prefix(2) == [.exposure, .layers], "Belichtung nach oben gezogen")
    l.move(from: ToolPlace(.right, tab: 0, index: 0), to: .right, tab: 0, at: 5)
    check(l == std[.light], "und zurück (Index zählt vor dem Herausnehmen)")
    l.move(from: ToolPlace(.right, tab: 0, index: 0), to: .left, tab: 0, at: 0)
    check(l[.left]?.tools == [.layers] && l[.left]?.tabs[0].title == "Ebenen & Masken" && l[.right]!.tools.first == .specialLayer,
          "Ebenen nach links: neue Spalte mit Reiter")
    l.move(from: ToolPlace(.left, tab: 0, index: 0), to: .right, tab: 0, at: 0)
    check(l[.left] == nil && l == std[.light], "Ebenen zurück: leere Spalte verschwindet")
    l.move(from: ToolPlace(.right, tab: 0, index: 11), to: .right, tab: 1, at: 0)
    check(l[.right]!.tabs.map(\.title) == ["Bearbeiten", "Optik und Rauschen"] && l[.right]!.selected == 1,
          "Optik in neuen Reiter, der gezeigt wird")
    l.insert(.layers, dock: .right, tab: 1, at: 0)
    check(l[.right]!.tools == [.layers, .optics] && l.places(of: .layers).count == 2, "Ebenen auch im zweiten Reiter")
    l.moveTab(1, in: .right, to: 0)
    check(l[.right]!.tabs[0].title == "Optik und Rauschen" && l[.right]!.selected == 0, "Reiter verschoben, Auswahl folgt")
    l.renameTab(0, in: .right, to: "  Details ")
    check(l[.right]!.tabs[0].title == "Details", "Reiter umbenannt")
    l.move(from: ToolPlace(.right, tab: 0, index: 1), to: .right, tab: 1, at: 12)
    check(l[.right]!.tabs.count == 2 && l[.right]!.tools.last == .optics, "Optik zurück; Reiter bleibt (Ebenen noch drin)")
    l.removeTab(0, in: .right)
    check(l[.right]!.tabs.count == 1 && l[.right]!.selected == 0 && l.places(of: .layers).count == 1 && l[.right]!.tools == edit,
          "Reiter geschlossen")
    l.setWidth(1000, of: .right)
    check(l[.right]!.width.ideal == 420, "Breite begrenzt")
}

private func checkOwnTabs(_ check: Checks) throws {
    let std = WorkspaceLayout.standard
    let edit = std[.light][.right]!.tools
    // Eigene Reiter: bleiben leer stehen, werden gesichert und lassen sich füllen und ordnen.
    var own = std[.light]
    own.addTab("Vögel", icon: "bird", in: .right)
    check(own[.right]!.tabs.count == 2 && own[.right]!.current == 1 && own[.right]!.tools.isEmpty, "Neuer Reiter: leer und gezeigt")
    var ownSpace = std
    ownSpace.stations[.light] = own
    check(try WorkspaceLayout.decode(ownSpace.encoded()) == ownSpace, "Neuer leerer Reiter übersteht Sichern und Laden")
    own.setTool(.exposure, on: true, tab: 1, in: .right)
    own.setTool(.sharpen, on: true, tab: 1, in: .right)
    own.setTool(.sharpen, on: true, tab: 1, in: .right)
    check(own[.right]!.tools == [.exposure, .sharpen] && own[.right]!.tabs[0].tools == edit, "Werkzeuge im eigenen Reiter, der andere bleibt")
    own.insert(.exposure, dock: .right, tab: 1, at: 2)
    check(own[.right]!.tools == [.sharpen, .exposure], "im Reiter geordnet")
    own.setTool(.exposure, on: false, tab: 1, in: .right)
    own.setTool(.sharpen, on: false, tab: 1, in: .right)
    check(own[.right]!.tabs.count == 2 && own[.right]!.tools.isEmpty && own.contains(.exposure), "Reiter geleert: bleibt stehen")
    own.removeTab(1, in: .right)
    check(own[.right]!.tabs == std[.light][.right]!.tabs, "eigener Reiter geschlossen")
    var fresh = StationLayout([:])
    fresh.addTab("  ", in: .left)
    check(fresh[.left]?.tabs.map(\.title) == ["Neuer Reiter"], "Neuer Reiter legt die fehlende Spalte an")
}

private func checkApplyToAllStations(_ check: Checks) {
    let std = WorkspaceLayout.standard
    var ws = WorkspaceLayout.standard
    var lt = ws[.light]
    lt.hide(.levels)
    lt.move(from: ToolPlace(.right, tab: 0, index: 0), to: .left, tab: 0, at: 0)
    ws.stations[.light] = lt
    ws.applyToAllStations(from: .light)
    check(ws[.develop][.left]?.tools == [.layers] && !ws[.develop].contains(.levels)
          && ws[.develop][.right]!.tools.suffix(2) == [.frameAdjust, .photoInfo] && ws[.combine] == std[.combine],
          "Auf alle Stationen: Entwickeln behält die Aufnahme-Werkzeuge, Kombinieren bleibt")
    var tb = WorkspaceLayout.standard
    tb.stations[.light]?.toggleToolbarItem(.radial, station: .light)
    let lightBar = tb[.light].toolbar
    tb.applyToAllStations(from: .develop)
    check(lightBar != nil && tb[.light].toolbar == lightBar, "Auf alle Stationen: angepasste Werkzeugleiste bleibt")
    check(WorkspaceLayout.canApplyToOthers(from: .develop) && WorkspaceLayout.canApplyToOthers(from: .light)
          && !WorkspaceLayout.canApplyToOthers(from: .combine) && !WorkspaceLayout.canApplyToOthers(from: .export),
          "Auf alle Stationen: nur aus Entwickeln und Licht & Farbe")
}

private func checkLibrary(standardData data: Data, file tmp: URL, _ check: Checks) throws {
    let std = WorkspaceLayout.standard
    let edit = std[.light][.right]!.tools
    check(WorkspaceLayout.builtIn.allSatisfy { $0.validated() == $0 }, "mitgelieferte Arbeitsbereiche passen zum Katalog")
    check(WorkspaceLayout.builtIn.allSatisfy { b in Set(b[.light].docks.values.flatMap { $0.tabs.flatMap(\.tools) })
        == Set(edit) }, "jeder mitgelieferte zeigt in Licht & Farbe alle Werkzeuge")
    var lib = WorkspaceLibrary()
    check(lib.all.map(\.name) == ["Standard", "Laptop", "Großer Bildschirm"] && !lib.isModified, "Bibliothek: drei mitgelieferte")
    lib.current.stations[.light]?.hide(.optics)
    check(lib.isModified, "geändert")
    lib.current.stations[.light]?.select(tab: 0, in: .right)
    lib.save(as: "Mein")
    check(lib.current.name == "Mein" && lib.saved.count == 1 && !lib.isModified, "gesichert als „Mein“")
    lib.choose("Laptop")
    check(lib.current == .laptop, "Laptop gewählt")
    lib.current.stations[.light]?.select(tab: 2, in: .right)
    check(!lib.isModified, "Reiterwahl ist keine Änderung")
    lib.current.stations[.light]?.hide(.sharpen)
    lib.revert()
    check(lib.current == .laptop, "zurückgesetzt")
    lib.choose("Mein")
    lib.rename("Mein", to: "Abends")
    check(lib.current.name == "Abends" && lib.isSaved("Abends") && !lib[.light].contains(.optics), "umbenannt")
    lib.delete("Abends")
    check(lib.saved.isEmpty && lib.current.name == "Standard", "gelöscht")
    lib.save(as: "Standard")
    check(lib.all.count == 3 && lib.isSaved("Standard"), "eigener „Standard“ verdeckt den mitgelieferten")
    let old = try WorkspaceLibrary.decode(data)
    check(old.current == std && old.saved.isEmpty, "ältere Datei (ein Arbeitsbereich) wird gelesen")
    let libData = try lib.encoded()
    check(try WorkspaceLibrary.decode(libData) == lib, "Bibliothek hin und zurück")
    try lib.save(to: tmp)
    check(WorkspaceLibrary.load(from: tmp) == lib, "Bibliothek gespeichert und geladen")
}

private func checkToolbar(_ check: Checks) throws {
    let std = WorkspaceLayout.standard
    // Werkzeugleiste: Standard je Station, ein-/ausblenden, verschieben, Datei, Änderung am Arbeitsbereich.
    var tl = std[.develop]
    check(tl.toolbar == nil && tl.toolbarItems(.develop).contains(.fullResolution)
          && !std[.light].toolbarItems(.light).contains(.fullResolution), "Werkzeugleiste: Standard je Station")
    tl.toggleToolbarItem(.repair, station: .develop)
    check(!tl.toolbarItems(.develop).contains(.repair) && tl.toolbar != nil, "Reparieren ausgeblendet")
    tl.toggleToolbarItem(.repair, station: .develop)
    check(tl.toolbar == nil, "wieder eingeblendet an alter Stelle = Standard")
    tl.moveToolbarItem(.crop, by: -10, station: .develop)
    check(tl.toolbarItems(.develop).first == .crop, "Zuschnitt ganz nach links")
    tl.moveToolbarItem(.crop, by: 9, station: .develop)
    check(tl.toolbar == nil, "und zurück")
    tl.setToolbar([.crop, .undo, .crop, .fullResolution], station: .light)
    check(tl.toolbar == [.crop, .undo], "nur Passendes, nichts doppelt")
    let tj = #"{"name":"T","stations":{"light":{"docks":{},"toolbar":["crop","zukunft","fullResolution","undo"]}}}"#
    check(try WorkspaceLayout.decode(Data(tj.utf8))[.light].toolbar == [.crop, .undo], "Datei: unbekannt und unpassend fallen weg")
}

private func checkStationToolbars(_ check: Checks) throws {
    let std = WorkspaceLayout.standard
    // Kombinieren und Export: eigene Einträge; Zusätzliche sind wählbar, stehen aber nicht im Standard.
    check(std[.combine].toolbarItems(.combine) == [.hand, .brush, .moveLayer, .maskColor, .momentBrush, .brushSettings,
                                                   .align, .undo, .redo, .status, .build],
          "Kombinieren: Leiste wie bisher")
    check(std[.export].toolbarItems(.export) == [.crop, .clipping, .status], "Export: Leiste wie bisher")
    var tc = std[.combine]
    tc.toggleToolbarItem(.difference, station: .combine)
    check(tc.toolbarItems(.combine).firstIndex(of: .difference) == 7, "Differenz steht zwischen Ausrichten und Rückgängig")
    tc.toggleToolbarItem(.difference, station: .combine)
    check(tc.toolbar == nil, "wieder ausgeblendet = Standard")
    tc.setToolbar([.build, .crop, .hand], station: .combine)
    check(tc.toolbar == [.build, .hand], "Zuschnitt passt nicht in Kombinieren")
    var te = std[.export]
    te.toggleToolbarItem(.undo, station: .export)
    check(te.toolbar == [.crop, .clipping, .undo, .status], "Export: Rückgängig dazu")
    var twl = std; twl.stations[.combine] = tc; twl.stations[.export] = te
    check(try WorkspaceLayout.decode(JSONEncoder().encode(twl)) == twl, "Leisten hin und zurück")
    var tlib = WorkspaceLibrary()
    tlib.current.stations[.light]?.toggleToolbarItem(.before, station: .light)
    check(tlib.isModified, "geänderte Werkzeugleiste ändert den Arbeitsbereich")
}

private func checkMirroring(_ check: Checks) {
    let std = WorkspaceLayout.standard
    // Einheitlich: Werkzeuge rechts in allen Stationen, gespiegelt links.
    check(StationID.allCases.filter { $0 != .library }.allSatisfy { !std[$0].toolsOnLeft && std[$0][.right] != nil },
          "Standard: Werkzeuge in allen Stationen rechts")
    let mir = std.mirrored()
    check(mir[.develop].toolsOnLeft && mir[.combine].toolsOnLeft && mir[.export].toolsOnLeft
          && mir[.develop][.right] == nil && mir.mirrored() == std,
          "gespiegelt: Werkzeuge links, zweimal = Standard")
    check(WorkspaceLayout.laptop[.combine] == std[.combine] && WorkspaceLayout.largeScreen[.export] == std[.export],
          "Kombinieren und Export gleich in allen mitgelieferten Arbeitsbereichen")
}

private func checkCrop(_ check: Checks) {
    // Zuschnitt ohne Engine (Einzelbild): Rand, Drehen, Einpassen.
    var c = CropRect(x: 0, y: 0, width: 1, height: 1)
    check(c.liesInside(width: 6000, height: 4000), "ganzes Bild liegt im Bild")
    c.angle = 3
    check(!c.liesInside(width: 6000, height: 4000), "gedreht nicht mehr")
    let f = c.fitted(width: 6000, height: 4000, grow: true)
    check(f.liesInside(width: 6000, height: 4000) && f.width > 0.85 && f.width < 0.95 && abs(f.centerX - 0.5) < 1e-9,
          String(format: "eingepasst um die Mitte (%.3f)", f.width))
    let sq = CropRect.centered(aspect: 1, baseAspect: 1.5)
    check(abs(sq.width * 6000 - sq.height * 4000) < 1e-6 && sq.height == 1, "1 : 1 mittig")
}
