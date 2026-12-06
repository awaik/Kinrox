import CoreGraphics
import CoreText
import Foundation
import Metal

/// 8×8 grid of white glyphs on black used by the Matrix shader: katakana, digits and a few
/// cheerful symbols. Rendered once with Core Text; each mip level softens distant planes.
enum ScreensaverGlyphAtlas {
    static let grid = 8
    static let cell = 64
    static let glyphs: [String] =
        Array("アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン0123456789")
        .map(String.init) + ["★", "♥", "♪", "✦", "♡", "☆", "✿", "♫", "◆"].map { $0 + "\u{FE0E}" }

    /// Grayscale bitmap, top row first, `grid * cell` pixels square.
    static func bitmap() -> [UInt8] {
        let side = grid * cell
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            context.setFillColor(gray: 1, alpha: 1)
            context.setShouldAntialias(true)
            let font = CTFontCreateWithName(
                "HiraginoSans-W6" as CFString, CGFloat(cell) * 0.72, nil)
            for (index, glyph) in glyphs.prefix(grid * grid).enumerated() {
                let attributes: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):
                        true,
                ]
                let line = CTLineCreateWithAttributedString(
                    NSAttributedString(string: glyph, attributes: attributes))
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                let column = index % grid
                let row = index / grid
                // Bitmap memory starts at the top row; Core Graphics y grows upward.
                let originX =
                    CGFloat(column * cell) + (CGFloat(cell) - bounds.width) / 2 - bounds.minX
                let originY =
                    CGFloat(side - (row + 1) * cell) + (CGFloat(cell) - bounds.height) / 2
                    - bounds.minY
                context.textPosition = CGPoint(x: originX, y: originY)
                CTLineDraw(line, context)
            }
        }
        return pixels
    }

    static func makeTexture(device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let side = grid * cell
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: side, height: side, mipmapped: true)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pixels = bitmap()
        guard
            let staging = device.makeBuffer(
                bytes: pixels, length: pixels.count, options: .storageModeShared),
            let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { return nil }
        blit.copy(
            from: staging, sourceOffset: 0, sourceBytesPerRow: side,
            sourceBytesPerImage: side * side,
            sourceSize: MTLSize(width: side, height: side, depth: 1), to: texture,
            destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        commands.commit()
        return texture
    }
}
