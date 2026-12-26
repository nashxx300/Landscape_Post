import CoreImage
import Metal
import os

/// `LocalizedError`, damit auch `localizedDescription` die Erklärung liefert und nicht den allgemeinen Systemtext.
public enum LPError: LocalizedError, CustomStringConvertible {
    case noMetal
    case cannotLoad(URL)
    /// macOS kennt das RAW-Format dieser Kamera nicht.
    case rawUnsupported(URL)
    /// macOS öffnet die Datei, liefert aber nur ein winziges, falsches Bild (sehr breite Panorama-DNGs).
    case rawTooLarge(URL, width: Int, height: Int)
    case sizeMismatch(URL)
    case alignmentFailed(URL)
    case message(String)

    public var description: String {
        switch self {
        case .noMetal: tr("Kein Metal-Gerät gefunden")
        case .cannotLoad(let u): tr("Kann \(u.lastPathComponent) nicht laden")
        case .rawUnsupported(let u):
            tr("macOS kann \(u.lastPathComponent) nicht lesen: Diese Kamera oder RAW-Variante wird nicht unterstützt. Abhilfe: macOS aktualisieren oder die Datei in DNG umwandeln.")
        case .rawTooLarge(let u, let w, let h):
            tr("macOS kann \(u.lastPathComponent) nicht richtig öffnen: Das Bild ist mit \(w) × \(h) Pixeln zu groß. Abhilfe: als TIFF exportieren und dieses verwenden.")
        case .sizeMismatch(let u): tr("\(u.lastPathComponent) hat eine andere Größe als die Referenz")
        case .alignmentFailed(let u): tr("Ausrichten von \(u.lastPathComponent) fehlgeschlagen")
        case .message(let m): m
        }
    }

    public var errorDescription: String? { description }
}

/// Gemeinsames Metal-Gerät, Queue, Core-Image-Kontext und die zur Laufzeit kompilierten Kernels.
public final class MetalContext: @unchecked Sendable {

    static let metalLog = Logger(subsystem: "LandscapePost", category: "Metal")

    public static let shared: MetalContext = {
        do { return try MetalContext() } catch {
            let msg = tr("Metal-Start fehlgeschlagen (Gerät oder Shader-Bibliothek): \(error)")
            metalLog.fault("\(msg, privacy: .public)")
            fatalError(msg)
        }
    }()

    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public let ciContext: CIContext
    public let library: MTLLibrary
    public static let linearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    private var pipelines: [String: MTLComputePipelineState] = [:]
    private let lock = NSLock()

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw LPError.noMetal
        }
        self.device = device
        self.queue = queue
        self.library = try device.makeLibrary(source: Shaders.source + DevelopShaders.source + DevelopShaders2Color.source + DevelopShaders2.source + CompositeShaders.source + LightShaders.source + RepairShaders.source + ContentFillShaders.source + SeascapeShaders.source + RefineShaders.source + LayerCacheShaders.source + SkyShaders.source + SkyShaders2.source + StarShaders.source + HDRShaders.source + PanoShaders.source + NightShaders.source + AstroShaders.source + DepthShaders.source + SegmentShaders.source + AlignShaders.source + MontageShaders.source + DenoiseShaders.source, options: nil)
        self.ciContext = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: Self.linearSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ])
    }

    func pipeline(_ name: String) -> MTLComputePipelineState {
        lock.lock(); defer { lock.unlock() }
        if let p = pipelines[name] { return p }
        guard let fn = library.makeFunction(name: name) else {
            let msg = tr("Metal-Kernel „\(name)“ nicht in der Shader-Bibliothek gefunden")
            Self.metalLog.fault("\(msg, privacy: .public)")
            fatalError(msg)
        }
        let p: MTLComputePipelineState
        do { p = try device.makeComputePipelineState(function: fn) } catch {
            let msg = tr("Pipeline für Kernel „\(name)“ konnte nicht erstellt werden: \(error)")
            Self.metalLog.fault("\(msg, privacy: .public)")
            fatalError(msg)
        }
        pipelines[name] = p
        return p
    }

    public func makeTexture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba16Float,
                            storage: MTLStorageMode = .private, mipmapped: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: mipmapped)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        d.storageMode = storage
        return device.makeTexture(descriptor: d)!
    }

    /// Startet einen Compute-Kernel über die Größe von `grid` (oder der letzten Textur).
    func dispatch(_ cb: MTLCommandBuffer, _ name: String, _ textures: [MTLTexture],
                  grid: MTLTexture? = nil, setup: ((MTLComputeCommandEncoder) -> Void)? = nil) {
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(pipeline(name))
        for (i, t) in textures.enumerated() { enc.setTexture(t, index: i) }
        setup?(enc)
        let g = grid ?? textures.last!
        enc.dispatchThreads(MTLSize(width: g.width, height: g.height, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
    }

    /// Gauß-Unschärfe in zwei Durchgängen: waagrecht nach `tmp`, senkrecht nach `out` (ohne Angabe zurück nach `src`).
    func blur(_ cb: MTLCommandBuffer, _ src: MTLTexture, tmp: MTLTexture, out: MTLTexture? = nil, radius: Int32, sigma: Float) {
        dispatch(cb, "blur1", [src, tmp]) { e in e.set(SIMD2<Int32>(1, 0), 0); e.set(radius, 1); e.set(sigma, 2) }
        dispatch(cb, "blur1", [tmp, out ?? src]) { e in e.set(SIMD2<Int32>(0, 1), 0); e.set(radius, 1); e.set(sigma, 2) }
    }

    /// Kopiert die ganze Textur im vorhandenen Command Buffer.
    func encodeCopy(_ cb: MTLCommandBuffer, _ src: MTLTexture, to dst: MTLTexture) {
        let b = cb.makeBlitCommandEncoder()!
        b.copy(from: src, to: dst)
        b.endEncoding()
    }
}

extension MetalContext {
    /// Kernel starten (für Werkzeuge außerhalb des Kerns, z. B. lp-cli).
    public func dispatchPublic(_ cb: MTLCommandBuffer, _ name: String, _ textures: [MTLTexture],
                               setup: ((MTLComputeCommandEncoder) -> Void)? = nil) {
        dispatch(cb, name, textures, setup: setup)
    }
}

extension MTLComputeCommandEncoder {
    public func set<T: BitwiseCopyable>(_ value: T, _ index: Int) {
        var v = value
        setBytes(&v, length: MemoryLayout<T>.stride, index: index)
    }
}
