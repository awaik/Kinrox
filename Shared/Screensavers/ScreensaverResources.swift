import CoreGraphics
import Foundation
import Metal
import RemoteProtocol

/// One Metal device, queue, glyph atlas and compiled pipeline per screensaver for the
/// whole process. Created on first use; nothing is allocated until a screensaver shows.
@MainActor
final class ScreensaverResources {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// Feedback history keeps half floats so slow fades never band.
    static let historyFormat = MTLPixelFormat.rgba16Float
    private static var instance: ScreensaverResources?

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private var pipelines: [Screensaver: MTLRenderPipelineState] = [:]
    private var atlasTexture: MTLTexture?
    private var emptyHistoryTexture: MTLTexture?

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
        if kind.usesFeedback { descriptor.colorAttachments[1].pixelFormat = Self.historyFormat }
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

    /// Previous and next frame of a feedback screensaver, swapped after every frame.
    final class History {
        private(set) var read: MTLTexture
        private(set) var write: MTLTexture
        var width: Int { read.width }
        var height: Int { read.height }

        fileprivate init(read: MTLTexture, write: MTLTexture) {
            self.read = read
            self.write = write
        }

        func swap() { (read, write) = (write, read) }
    }

    /// Two cleared history textures for a feedback screensaver of this pixel size.
    func makeHistory(width: Int, height: Int) -> History? {
        guard width > 0, height > 0, let read = historyTexture(width: width, height: height),
            let write = historyTexture(width: width, height: height),
            let commands = queue.makeCommandBuffer()
        else { return nil }
        for texture in [read, write] {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            pass.colorAttachments[0].storeAction = .store
            commands.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        }
        commands.commit()
        return History(read: read, write: write)
    }

    private func historyTexture(width: Int, height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.historyFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    /// A black 1×1 history for frames without a previous one (previews, first frames).
    private var emptyHistory: MTLTexture? {
        if let emptyHistoryTexture { return emptyHistoryTexture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.historyFormat, width: 1, height: 1, mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var black: [UInt16] = [0, 0, 0, 0x3C00]
        texture.replace(
            region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &black,
            bytesPerRow: 8)
        emptyHistoryTexture = texture
        return texture
    }

    /// Draws one frame of `kind` into `target`. A feedback screensaver reads
    /// `history.read` and writes `history.write`; the caller swaps afterwards. Without a
    /// history it draws from black into a scratch texture, which previews use.
    func render(
        _ kind: Screensaver, uniforms: ScreensaverUniforms, target: MTLTexture,
        history: History?, commands: MTLCommandBuffer
    ) -> Bool {
        guard let pipeline = pipeline(for: kind) else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var previous: MTLTexture?
        var values = uniforms
        if kind.usesFeedback {
            let usable = history.flatMap {
                $0.width == target.width && $0.height == target.height ? $0 : nil
            }
            guard
                let write = usable?.write
                    ?? historyTexture(width: target.width, height: target.height),
                let read = usable?.read ?? emptyHistory
            else { return false }
            pass.colorAttachments[1].texture = write
            pass.colorAttachments[1].loadAction = .dontCare
            pass.colorAttachments[1].storeAction = .store
            previous = read
            if usable == nil { values.frameDelta = 0 }
        }
        let glyphAtlas = kind.usesGlyphAtlas ? atlas : nil
        if kind.usesGlyphAtlas, glyphAtlas == nil { return false }
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            return false
        }
        defer { encoder.endEncoding() }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(
            &values, length: MemoryLayout<ScreensaverUniforms>.stride, index: 0)
        if let glyphAtlas { encoder.setFragmentTexture(glyphAtlas, index: 0) }
        if let previous { encoder.setFragmentTexture(previous, index: 1) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return true
    }

    /// Renders one frame off screen, for picker thumbnails and verification images. A
    /// history lets verification tools render a feedback sequence; it is swapped here.
    func snapshot(
        _ kind: Screensaver, width: Int, height: Int, motion: ScreensaverMotion,
        history: History? = nil
    ) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor),
            let commands = queue.makeCommandBuffer()
        else { return nil }
        guard
            render(
                kind,
                uniforms: motion.uniforms(
                    resolution: CGSize(width: width, height: height),
                    hasHistory: history != nil),
                target: target, history: history, commands: commands)
        else { return nil }
        history?.swap()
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
