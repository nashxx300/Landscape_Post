import Foundation
import LandscapeCore
import Metal

/// Verbindet die Entwicklung (LandscapeCore) mit den gemalten Masken der Fenster: Ebenen einer Aufnahme
/// werden überall dort gerechnet, wo sie entwickelt wird (Kombinieren, Export, HDR, Panorama).
public enum FrameLayerBridge {
    private final class Box { weak var engine: LightEngine?; init(_ e: LightEngine) { engine = e } }
    nonisolated(unsafe) private static var boxes: [Box] = []

    public static func register(_ e: LightEngine) {
        boxes.removeAll { $0.engine == nil || $0.engine === e }
        boxes.append(Box(e))
        Developer.frameLayers = { cb, tex, f, img in
            guard let e = engine(for: f) else { return }
            do { try e.encodeFrame(cb, tex, f.adjustments, skySource: img.texture, scale: Double(img.scale)) }
            catch { NSLog("Ebenen der Aufnahme: \(error)") }
        }
        Developer.frameLayerKey = { f in
            guard let e = engine(for: f) else { return 0 }
            var h = Hasher()
            for a in f.adjustments { h.combine(e.revision(a.id)) }
            return h.finalize()
        }
    }

    /// Fenster, das die Masken dieser Aufnahme hält (sonst irgendeines – ohne Malen reicht das).
    private static func engine(for f: Frame) -> LightEngine? {
        let ids = Set(f.adjustments.map(\.id))
        let live = boxes.compactMap(\.engine)
        return live.first { e in e.withLock { ids.contains { e.paintMasks[$0] != nil || e.paints[$0] != nil } } } ?? live.last
    }
}
