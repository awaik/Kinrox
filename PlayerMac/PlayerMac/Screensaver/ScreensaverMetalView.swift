import AppKit
import MetalKit
import RemoteProtocol
import SwiftUI

/// Full-window Metal surface for one screensaver. It renders below native resolution
/// for heavy fractals, follows the music through `levels`, and pauses while the window
/// is hidden so a covered screensaver costs nothing.
struct ScreensaverSurface: NSViewRepresentable {
    let kind: Screensaver
    let levels: @Sendable () -> AudioLevels
    var animated = true
    var onAnimationStateChanged: ((Bool) -> Void)? = nil

    func makeNSView(context: Context) -> ScreensaverMetalView {
        ScreensaverMetalView(
            kind: kind, levels: levels, animated: animated,
            onAnimationStateChanged: onAnimationStateChanged)
    }

    func updateNSView(_ view: ScreensaverMetalView, context: Context) {
        view.configure(
            kind: kind, levels: levels, animated: animated,
            onAnimationStateChanged: onAnimationStateChanged)
    }

    static func dismantleNSView(_ view: ScreensaverMetalView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class ScreensaverMetalView: MTKView, MTKViewDelegate {
    /// Longest drawable edge before the per-screensaver scale; keeps 5K/6K displays cheap.
    static let maximumEdge: CGFloat = 3840

    private(set) var kind: Screensaver
    private(set) var isAnimating = false
    private var levels: @Sendable () -> AudioLevels
    private var animated: Bool
    private var onAnimationStateChanged: ((Bool) -> Void)?
    private var motion = ScreensaverMotion()
    private var lastFrame: CFTimeInterval?
    private var occlusionObserver: NSObjectProtocol?

    init(
        kind: Screensaver, levels: @escaping @Sendable () -> AudioLevels, animated: Bool,
        onAnimationStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.kind = kind
        self.levels = levels
        self.animated = animated
        self.onAnimationStateChanged = onAnimationStateChanged
        let resources = ScreensaverResources.shared
        super.init(frame: .zero, device: resources?.device)
        colorPixelFormat = ScreensaverResources.pixelFormat
        framebufferOnly = true
        autoResizeDrawable = false
        preferredFramesPerSecond = 60
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        layer?.isOpaque = true
        layer?.magnificationFilter = .linear
        delegate = self
        if !animated { motion = .preview(at: 24) }
        applyPlayback()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(
        kind: Screensaver, levels: @escaping @Sendable () -> AudioLevels, animated: Bool,
        onAnimationStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.levels = levels
        if let onAnimationStateChanged { self.onAnimationStateChanged = onAnimationStateChanged }
        let changed = kind != self.kind || animated != self.animated
        self.kind = kind
        self.animated = animated
        guard changed else { return }
        motion = animated ? ScreensaverMotion() : .preview(at: 24)
        lastFrame = nil
        updateDrawableSize()
        applyPlayback()
    }

    func stop() {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        isPaused = true
        lastFrame = nil
        setAnimating(false)
    }

    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyPlayback() }
            }
        }
        updateDrawableSize()
        applyPlayback()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        var size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let longest = max(size.width, size.height)
        if longest > Self.maximumEdge {
            size = CGSize(
                width: size.width * Self.maximumEdge / longest,
                height: size.height * Self.maximumEdge / longest)
        }
        let target = CGSize(
            width: max(1, (size.width * kind.renderScale).rounded()),
            height: max(1, (size.height * kind.renderScale).rounded()))
        if drawableSize != target { drawableSize = target }
        if !animated { needsDisplay = true }
    }

    private func applyPlayback() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        let animating = animated && visible
        isPaused = !animating
        enableSetNeedsDisplay = !animated
        if !animated { needsDisplay = true }
        if isPaused { lastFrame = nil }
        setAnimating(animating)
    }

    private func setAnimating(_ active: Bool) {
        guard active != isAnimating else { return }
        isAnimating = active
        onAnimationStateChanged?(active)
    }

    // MARK: - MTKViewDelegate

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { renderFrame() }
    }

    private func renderFrame() {
        let now = CACurrentMediaTime()
        if animated {
            let step = lastFrame.map { now - $0 } ?? 1.0 / 60
            motion.advance(by: step, levels: levels())
        }
        lastFrame = now
        guard let resources = ScreensaverResources.shared,
            let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
            let commands = resources.queue.makeCommandBuffer()
        else { return }
        pass.colorAttachments[0].loadAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        _ = resources.encode(
            kind, uniforms: motion.uniforms(resolution: drawableSize), into: encoder)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}
