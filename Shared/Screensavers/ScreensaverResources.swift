import CoreGraphics
import Foundation
import Metal
import RemoteProtocol

/// One Metal device, queue, glyph atlas and compiled pipeline per screensaver for the
/// whole process. Created on first use; nothing is allocated until a screensaver shows.
@MainActor
final class ScreensaverResources {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    private static var instance: ScreensaverResources?

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private var pipelines: [Screensaver: MTLRenderPipelineState] = [:]
    private var atlasTexture: MTLTexture?

    static var shared: ScreensaverResources? {
        if let instance { return instance }
        guard let device = MTLCreateSystemDefaultDevice(), let source = shaderSource(),
            let library = try? device.makeLibrary(source: source, options: nil)
        else { return nil }
        instance = ScreensaverResources(device: device, library: library)
        return instance
    }

    /// The bundled `Shaders` folder as one Metal source: the common header first, then
    /// every `.metal` file with its include of that header removed. Compiling at run time
    /// keeps the build free of the separately downloaded Metal toolchain; the system
    /// caches the compiled library, so later launches compile almost instantly.
    static func shaderSource(bundle: Bundle = .main) -> String? {
        guard let folder = bundle.url(forResource: "Shaders", withExtension: nil),
            let header = try? String(
                contentsOf: folder.appending(path: "ScreensaverShaderCommon.h"), encoding: .utf8),
            let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        let bodies = files.filter { $0.pathExtension == "metal" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        guard !bodies.isEmpty else { return nil }
        let strip: (String) -> String = { text in
            text.split(separator: "\n", omittingEmptySubsequences: false)
                .filter {
                    !$0.hasPrefix("#include \"ScreensaverShaderCommon.h\"")
                        && !$0.hasPrefix("#pragma once")
                }
                .joined(separator: "\n")
        }
        return ([strip(header)] + bodies.map(strip)).joined(separator: "\n")
    }

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.library = library
        self.queue = queue
        queue.label = "Kinrox screensaver"
    }

    func pipeline(for kind: Screensaver) -> MTLRenderPipelineState? {
        if let cached = pipelines[kind] { return cached }
        guard let name = kind.fragmentFunction,
            let vertex = library.makeFunction(name: "screensaverVertex"),
            let fragment = library.makeFunction(name: name)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = name
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        guard let state = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        pipelines[kind] = state
        return state
    }

    var atlas: MTLTexture? {
        if atlasTexture == nil {
            atlasTexture = ScreensaverGlyphAtlas.makeTexture(device: device, queue: queue)
        }
        return atlasTexture
    }

    /// Encodes one full-screen triangle; false when the screensaver cannot be drawn.
    func encode(
        _ kind: Screensaver, uniforms: ScreensaverUniforms, into encoder: MTLRenderCommandEncoder
    ) -> Bool {
        guard let pipeline = pipeline(for: kind) else { return false }
        encoder.setRenderPipelineState(pipeline)
        var values = uniforms
        encoder.setFragmentBytes(
            &values, length: MemoryLayout<ScreensaverUniforms>.stride, index: 0)
        if kind.usesGlyphAtlas {
            guard let atlas else { return false }
            encoder.setFragmentTexture(atlas, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return true
    }

    /// Renders one frame off screen, for picker thumbnails and verification images.
    func snapshot(_ kind: Screensaver, width: Int, height: Int, motion: ScreensaverMotion)
        -> CGImage?
    {
        guard width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor),
            let commands = queue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let drawn = encode(
            kind, uniforms: motion.uniforms(resolution: CGSize(width: width, height: height)),
            into: encoder)
        encoder.endEncoding()
        guard drawn else { return nil }
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        target.getBytes(
            &pixels, bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
