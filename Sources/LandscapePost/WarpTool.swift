import LandscapeCore
import LandscapeEditor
import SwiftUI
import simd

// Verformen in „Ausrichten prüfen“: ein Gitter im Bild ziehen, zusätzlich zur
// Automatik. Gespeichert wird es als `Layer.meshWarp`.

/// Laufender Zug am Gitter.
struct WarpDrag {
    var start: SIMD2<Double>       // Anteile der Bildgröße
    var mesh: MeshWarp
    var node: Int?
    var moved = false
}

extension CombineModel {
    /// Verformt werden kann jede Ebene über der Basis, außer Bildelementen, Panoramen und Himmelsstapeln (die
    /// Aufnahmen behalten dort ihre Lage).
    func canWarp(_ l: Layer, _ p: Project) -> Bool {
        p.layers.first?.pano == nil && p.layers.dropFirst().contains { $0.id == l.id }
            && l.element != true && l.pano == nil && l.stack?.skyOnly != true
    }

    func setWarping(_ on: Bool, _ app: AppModel) {
        guard on else { warping = false; return }
        guard let p = app.project, let l = alignLayer(p), canWarp(l, p) else { return }
        aligning = true
        warping = true
    }

    func endWarpingIfImpossible(_ app: AppModel) {
        guard warping, let p = app.project else { return }
        if alignLayer(p).map({ !canWarp($0, p) }) ?? true { warping = false }
    }

    /// Gitter der Ebene; ohne eigenes ein unverformtes in der gewählten Dichte.
    func grid(_ l: Layer, _ app: AppModel) -> MeshWarp {
        if let m = l.meshWarp, m.isValid { return m }
        let (W, H) = fullSize(app)
        let (c, r) = warpDensity.grid(aspect: W / max(H, 1))
        return MeshWarp(cols: c, rows: r)
    }

    /// Gitter speichern; ohne Versatz bleibt die Variante ohne Gitter.
    private func store(_ m: MeshWarp, _ i: Int, _ app: AppModel) {
        app.project?.layers[safe: i]?.meshWarp = m.isIdentity ? nil : m
    }

    private func warpTarget(_ app: AppModel) -> (i: Int, layer: Layer)? {
        guard let p = app.project, let l = alignLayer(p), canWarp(l, p),
              let i = p.layers.firstIndex(where: { $0.id == l.id }) else { return nil }
        return (i, l)
    }

    /// Zug im Bild (Arbeitspixel): am Knoten bewegt er ihn, dazwischen die vier umliegenden. Ein Klick wählt den
    /// Knoten; daneben setzt er wie sonst den Prüfpunkt. Je Zug genau ein Rückgängig-Schritt.
    func warpStroke(_ phase: StrokePhase, _ pt: CGPoint, _ app: AppModel) {
        guard let t = warpTarget(app), let o = output else { return }
        let size = SIMD2(Double(o.width), Double(o.height))
        let q = SIMD2(pt.x, pt.y) / size
        switch phase {
        case .began:
            let mesh = grid(t.layer, app)
            let node = warpGrab.flatMap { mesh.dx.indices.contains($0) ? $0 : nil }
            warpGrab = nil
            warpNode = node
            warpDrag = WarpDrag(start: q, mesh: mesh, node: node)
        case .moved, .ended:
            guard var d = warpDrag else { return }
            if simd_length((q - d.start) * size) > 3 { d.moved = true; if !warpDrag!.moved { app.checkpoint() } }
            if d.moved {
                var m = d.mesh
                if let k = d.node { m.move(node: k, by: q - d.start) } else { m.drag(at: m.source(of: d.start), by: q - d.start) }
                store(m, t.i, app)
            }
            if phase == .ended {
                if !d.moved, d.node == nil { setCheckPoint(pt); render(app) }
                warpDrag = nil
            } else {
                warpDrag = d
            }
        }
    }

    /// Pfeiltasten: gewählten Knoten um `step` Pixel der vollen Auflösung verschieben.
    func nudgeNode(_ k: Int, _ dir: (x: Double, y: Double), step: Double, _ app: AppModel) {
        guard let t = warpTarget(app) else { return }
        var m = grid(t.layer, app)
        let (W, H) = fullSize(app)
        app.checkpoint()
        m.move(node: k, by: SIMD2(dir.x * step / W, dir.y * step / max(H, 1)))
        store(m, t.i, app)
    }

    /// Doppelklick: diesen Knoten zurücksetzen.
    func resetNode(_ k: Int, _ app: AppModel) {
        warpNode = k
        guard let t = warpTarget(app), var m = t.layer.meshWarp, m.dx.indices.contains(k), m.dx[k] != 0 || m.dy[k] != 0 else { return }
        app.checkpoint()
        m.dx[k] = 0; m.dy[k] = 0
        store(m, t.i, app)
    }

    /// Dichte wechseln; ein vorhandenes Gitter behält seine Form so gut wie möglich.
    func setDensity(_ d: MeshDensity, _ app: AppModel) {
        warpDensity = d
        warpNode = nil
        guard let p = app.project, let id = selectedLayer, let i = p.layers.firstIndex(where: { $0.id == id }),
              let m = p.layers[i].meshWarp else { render(app); return }
        let (W, H) = fullSize(app)
        let (c, r) = d.grid(aspect: W / max(H, 1))
        guard c != m.cols || r != m.rows else { return }
        app.checkpoint()
        store(m.resampled(cols: c, rows: r), i, app)
    }

    /// Gitterlinien und Knoten in Arbeitspixeln.
    func meshMarks(_ app: AppModel) -> MeshMarks? {
        guard let t = warpTarget(app), let o = output else { return nil }
        let m = grid(t.layer, app)
        let W = Double(o.width), H = Double(o.height)
        func point(_ u: Double, _ v: Double) -> CGPoint {
            let d = m.offset(at: SIMD2(u, v))
            return CGPoint(x: (u + d.x) * W, y: (v + d.y) * H)
        }
        let vertical = (0..<m.cols).map { i in
            let n = (m.rows - 1) * 12
            return (0...n).map { point(Double(i) / Double(m.cols - 1), Double($0) / Double(n)) }
        }
        let horizontal = (0..<m.rows).map { j in
            let n = (m.cols - 1) * 12
            return (0...n).map { point(Double($0) / Double(n), Double(j) / Double(m.rows - 1)) }
        }
        let knots = m.dx.indices.map { k in
            let p = m.position(node: k)
            return CGPoint(x: p.x * W, y: p.y * H)
        }
        return MeshMarks(lines: vertical + horizontal, knots: knots, selected: warpNode)
    }
}

/// Zeile „Gitter“ in der Seitenleiste (Abschnitt Ausrichten): Dichte und Zurücksetzen.
struct MeshControls: View {
    @Bindable var app: AppModel
    @Bindable var model: CombineModel
    let layer: Layer

    var body: some View {
        IconRow("squareshape.split.3x3", tr("Gitter")) {
            Picker("Gitter", selection: Binding { layer.meshWarp.map(MeshDensity.nearest) ?? model.warpDensity }
                   set: { model.setDensity($0, app) }) {
                Text("Grob").tag(MeshDensity.coarse)
                Text("Mittel").tag(MeshDensity.medium)
                Text("Fein").tag(MeshDensity.fine)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0).layoutPriority(1)
            IconButton("arrow.uturn.backward", tr("Gitter zurücksetzen")) {
                guard let i = app.project?.layers.firstIndex(where: { $0.id == layer.id }) else { return }
                app.checkpoint()
                app.project?.layers[safe: i]?.meshWarp = nil
                model.warpNode = nil
            }
            .disabled(layer.meshWarp == nil)
        }
    }
}
