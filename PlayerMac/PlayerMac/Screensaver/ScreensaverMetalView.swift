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

/// Tracks frame steps snapped to whole display refreshes while carrying the fractional
/// remainder across frames, so callback jitter is smoothed without losing elapsed time
/// when frames arrive at a different rate than `preferredFramesPerSecond`.
struct ScreensaverFrameClock {
    private var lastTimestamp: Double?
    private var remainder: Double = 0

    mutating func reset() {
        lastTimestamp = nil
        remainder = 0
    }

    mutating func step(at now: Double, frameRate: Int) -> Double {
        let refresh = 1 / Double(max(frameRate, 1))
        guard let last = lastTimestamp else {
            lastTimestamp = now
            remainder = 0
            return refresh
        }
        lastTimestamp = now
        let elapsed = max(0, now - last)
        if elapsed > ScreensaverMotion.maximumStep {
            remainder = 0
            return ScreensaverMotion.maximumStep
        }
        let total = elapsed + remainder
        guard total > 0 else {
            remainder = total
            return 0
        }
        guard total >= 0.75 * refresh else {
            remainder = 0
            return total
        }
        let ticks = (total / refresh).rounded()
        let snapped = ticks * refresh
        remainder = total - snapped
        return snapped
    }
}

@MainActor
final class ScreensaverMetalView: MTKView, MTKViewDelegate {
    /// Longest drawable edge before the per-screensaver scale; keeps 5K/6K displays cheap.
    static let maximumEdge: CGFloat = 3840
    /// ProMotion displays animate at up to 120 Hz; others at their own rate.
    static let maximumFrameRate = 120

    private(set) var kind: Screensaver
    private(set) var isAnimating = false
    private var levels: @Sendable () -> AudioLevels
    private var animated: Bool
    private var onAnimationStateChanged: ((Bool) -> Void)?
    private var motion = ScreensaverMotion()
    private var frameClock = ScreensaverFrameClock()
    private var occlusionObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    /// Previous frame of a feedback screensaver; nil until the first frame is drawn.
    private var history: ScreensaverResources.History?
    private var historyPrimed = false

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
        frameClock.reset()
        dropHistory()
        updateDrawableSize()
        applyPlayback()
    }

    func stop() {
        removeObservers()
        isPaused = true
        frameClock.reset()
        dropHistory()
        setAnimating(false)
    }

    private func removeObservers() {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        occlusionObserver = nil
        screenObserver = nil
    }

    private func dropHistory() {
        history = nil
        historyPrimed = false
    }

    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyPlayback() }
            }
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateFrameRate()
                    self?.updateDrawableSize()
                }
            }
        }
        updateFrameRate()
        updateDrawableSize()
        applyPlayback()
    }

    /// Matches the display: 120 Hz on ProMotion, the panel's own rate elsewhere.
    private func updateFrameRate() {
        let screenRate = window?.screen?.maximumFramesPerSecond ?? 60
        preferredFramesPerSecond = min(max(screenRate, 30), Self.maximumFrameRate)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateFrameRate()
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
        if isPaused {
            frameClock.reset()
            historyPrimed = false
        }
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
            let step = frameClock.step(at: now, frameRate: preferredFramesPerSecond)
            if step > 0 { motion.advance(by: step, levels: levels()) }
        }
        guard let resources = ScreensaverResources.shared, let drawable = currentDrawable,
            let commands = resources.queue.makeCommandBuffer()
        else { return }
        encodeAndSubmit(
            resources: resources, target: drawable.texture, commands: commands,
            present: { commands.present(drawable) })
    }

    @discardableResult
    func encodeAndSubmit(
        resources: ScreensaverResources, target: MTLTexture, commands: MTLCommandBuffer,
        present: () -> Void
    ) -> Bool {
        if kind.usesFeedback, animated,
            history?.width != target.width || history?.height != target.height
        {
            history = resources.makeHistory(width: target.width, height: target.height)
            historyPrimed = false
        }
        let feedback = kind.usesFeedback && animated ? history : nil
        let uniforms = motion.uniforms(
            resolution: drawableSize, hasHistory: feedback != nil && historyPrimed)
        guard
            resources.render(
                kind, uniforms: uniforms, target: target, history: feedback, commands: commands)
        else { return false }
        feedback?.swap()
        historyPrimed = feedback != nil
        present()
        commands.commit()
        return true
    }
}
