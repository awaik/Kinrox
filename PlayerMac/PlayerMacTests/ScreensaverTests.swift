import AppKit
import RemoteProtocol
import SwiftUI
import Testing

@testable import Kinrox

@Suite("Screensavers", .timeLimit(.minutes(1)))
@MainActor struct ScreensaverTests {
    @Test("Every screensaver compiles and draws a lit frame that changes with time and music")
    func shadersRender() throws {
        let resources = try #require(ScreensaverResources.shared)
        for kind in Screensaver.catalog {
            let early = try #require(
                resources.snapshot(kind, width: 160, height: 90, motion: .preview(at: 10)))
            let later = try #require(
                resources.snapshot(kind, width: 160, height: 90, motion: .preview(at: 20)))
            #expect(brightness(early) > 0.02, "\(kind) is black")
            #expect(pixels(early) != pixels(later), "\(kind) does not move")
            var quiet = ScreensaverMotion()
            var loud = ScreensaverMotion()
            for _ in 0..<90 {
                quiet.advance(by: 1.0 / 60, levels: .silent)
                loud.advance(
                    by: 1.0 / 60, levels: AudioLevels(bass: 1, mid: 1, treble: 1, energy: 1))
            }
            let silent = try #require(
                resources.snapshot(kind, width: 160, height: 90, motion: quiet))
            let music = try #require(resources.snapshot(kind, width: 160, height: 90, motion: loud))
            #expect(pixels(silent) != pixels(music), "\(kind) ignores music")
        }
    }

    @Test("The Metal surface animates only while its window is visible")
    func surfacePausesWhenHidden() async throws {
        let view = ScreensaverMetalView(kind: .aurora, levels: { .silent }, animated: true)
        #expect(view.isPaused)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while view.isPaused, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!view.isPaused)
        #expect(view.drawableSize.width <= 320 * 2 * Screensaver.aurora.renderScale + 1)
        window.orderOut(nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(view.isPaused)
        let still = ScreensaverMetalView(kind: .matrix, levels: { .silent }, animated: false)
        #expect(still.isPaused)
    }

    private func pixels(_ image: CGImage) -> Data {
        image.dataProvider?.data as Data? ?? Data()
    }

    private func brightness(_ image: CGImage) -> Double {
        let data = pixels(image)
        guard !data.isEmpty else { return 0 }
        return Double(data.reduce(0) { $0 + Int($1) }) / Double(data.count) / 255
    }

    @Test("Start waits for mpv pause; exit retains movie position and fullscreen")
    func pauseBeforeShowing() async {
        let engine = FakePlayerEngine()
        let model = PlayerViewModel(engine: engine)
        model.receive(.loaded)
        model.receive(.property(.position, .number(42)))
        model.isFullscreen = true
        #expect(model.startScreensaver(.matrix))
        #expect(engine.commands == [.paused(true)])
        #expect(model.isStartingScreensaver)
        #expect(model.screensaver == .off)
        #expect(!model.screensaverPresentation.showsHint)
        model.receive(.property(.paused, .flag(true)))
        #expect(model.screensaver == .matrix)
        #expect(model.screensaverPresentation.showsHint)
        #expect(!model.togglePause())
        #expect(!model.setPaused(false))
        #expect(!model.seek(by: 10))
        #expect(model.stopScreensaver())
        #expect(model.paused && model.isFullscreen && model.position == 42)
        #expect(engine.commands == [.paused(true)])
        #expect(!model.screensaverPresentation.showsHint)
        await model.shutdown()
    }

    @Test("Esc during pending pause prevents a late activation")
    func cancelPendingStart() async {
        let model = PlayerViewModel(engine: FakePlayerEngine())
        model.receive(.loaded)
        model.startScreensaver(.matrix)
        model.stopScreensaver()
        model.receive(.property(.paused, .flag(true)))
        #expect(model.paused)
        #expect(!model.isScreensaverEngaged)
        #expect(!model.screensaverPresentation.showsHint)
        await model.shutdown()
    }

    @Test("Start works without media, and the hint disappears once after 3 seconds")
    func oneShotHint() async throws {
        let engine = FakePlayerEngine()
        let model = PlayerViewModel(engine: engine)
        #expect(model.startScreensaver(.matrix))
        #expect(model.screensaver == .matrix)
        #expect(engine.commands.isEmpty)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(model.screensaverPresentation.showsHint)
        model.startScreensaver(.matrix)  // Repeated menu commands must not restart the hint timer.
        try await Task.sleep(for: .milliseconds(1700))
        #expect(!model.screensaverPresentation.showsHint)
        #expect(model.screensaver == .matrix)
        model.stopScreensaver()
        model.startScreensaver(.matrix)
        #expect(model.screensaverPresentation.showsHint)
        await model.shutdown()
        #expect(!model.isScreensaverEngaged)
        #expect(!model.screensaverPresentation.showsHint)
    }

    @Test("A pause error does not replace the movie with Matrix")
    func failedPause() async {
        let engine = FakePlayerEngine()
        engine.commandError = CocoaError(.fileReadUnknown)
        let model = PlayerViewModel(engine: engine)
        model.receive(.loaded)
        #expect(!model.startScreensaver(.matrix))
        #expect(!model.isScreensaverEngaged)
        #expect(model.errorMessage != nil)
        await model.shutdown()
    }

    @Test("EOF cannot auto-advance while a screensaver pause is pending or active")
    func endOfFile() async throws {
        let h = try RemoteServerHarness()
        try await h.loaded()
        let opened = h.engine.openedURLs
        h.model.startScreensaver(.matrix)
        h.model.receive(.property(.endReached, .flag(true)))
        #expect(h.engine.openedURLs == opened)
        h.model.receive(.property(.paused, .flag(true)))
        h.model.receive(.property(.endReached, .flag(false)))
        h.model.receive(.property(.endReached, .flag(true)))
        #expect(h.engine.openedURLs == opened)
        #expect(h.server.snapshot.hasMedia)
        #expect(h.server.snapshot.screensaver == .matrix)
        await h.stop()
    }

    @Test("A paused movie starts immediately; opening another file exits the screensaver")
    func pausedMovieAndOpen() async {
        let engine = FakePlayerEngine()
        let model = PlayerViewModel(engine: engine)
        model.receive(.loaded)
        model.receive(.property(.paused, .flag(true)))
        model.startScreensaver(.matrix)
        #expect(model.screensaver == .matrix)
        #expect(engine.commands.isEmpty)
        model.open(url: URL(fileURLWithPath: "/tmp/matrix-next.mkv"))
        #expect(!model.isScreensaverEngaged)
        #expect(!model.startScreensaver(.matrix))  // Wait until the new file finishes loading.
        await model.shutdown()
    }

    @Test("Audio capture follows visible animation across occlusion and Reduce Motion changes")
    func audioCaptureFollowsSurfaceAnimation() async throws {
        final class CounterCapture: ScreensaverAudioCapture {
            var started = 0
            var stopped = 0
            func start() { started += 1 }
            func stop() { stopped += 1 }
        }
        let capture = CounterCapture()
        let monitor = ScreensaverAudioMonitor { _ in capture }
        let view = ScreensaverMetalView(
            kind: .aurora, levels: monitor.levels, animated: false,
            onAnimationStateChanged: { active in
                if active { monitor.start() } else { monitor.stop() }
            })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer {
            view.stop()
            monitor.stop()
            window.close()
        }
        try await Task.sleep(for: .milliseconds(200))
        // Reduce Motion still never starts capture.
        #expect(!monitor.isListening && capture.started == 0)

        // Turning animation on starts capture once the window is visible.
        view.configure(kind: .aurora, levels: monitor.levels, animated: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !monitor.isListening, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(monitor.isListening && capture.started == 1)

        // Occluding the window stops capture; restoring it resumes capture.
        window.orderOut(nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!monitor.isListening && capture.stopped == 1)

        window.orderFront(nil)
        let resumeDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !monitor.isListening, ContinuousClock.now < resumeDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(monitor.isListening && capture.started == 2)

        // Live Reduce Motion toggle stops capture immediately while mounted.
        view.configure(kind: .aurora, levels: monitor.levels, animated: false)
        #expect(!monitor.isListening && capture.stopped == 2)
    }

    @Test("Incoming pairing prompt renders above a running screensaver in video and music modes")
    func pairingAppearsAboveRunningScreensaver() async throws {
        for mode in [AppMode.video, .music] {
            let recents = RecentFilesStore(
                fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("kinrox-pairing-ss-\(UUID().uuidString).json"))
            let session = PlayerSession(recents: recents, demoMusic: true)
            session.mode = mode
            let model = PlayerViewModel(engine: FakePlayerEngine(), recents: recents)
            session.model = model
            #expect(model.startScreensaver(.aurora))
            #expect(model.screensaver == .aurora)

            var declined = false
            session.pairing.onDecline = { declined = true }
            let root = PlayerRootView(
                session: session,
                video: PlayerView(
                    session: session, model: model, recents: recents, pairing: session.pairing,
                    videoLayer: { nil }, actions: PlayerActions(), chrome: WindowChrome()),
                modeChanged: { _ in })
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1024, height: 768),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: root)
            window.orderFrontRegardless()
            window.contentView?.layoutSubtreeIfNeeded()
            defer {
                window.close()
                session.screensaverAudio.stop()
            }

            // Pairing starts AFTER the screensaver is already running.
            session.pairing.show(
                PairingPrompt(
                    deviceName: "Test iPhone", code: "482910",
                    expiresAt: Date().addingTimeInterval(PairingPrompt.lifetime)))
            try await Task.sleep(for: .milliseconds(250))
            window.contentView?.layoutSubtreeIfNeeded()

            // Click the Reject button inside the centered pairing card; if the screensaver
            // covered the pairing card, its tap-absorbing overlay would swallow the click.
            let rejectPoint = NSPoint(x: 1024 / 2, y: 768 / 2 - 150)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: rejectPoint, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                {
                    window.sendEvent(event)
                    try await Task.sleep(for: .milliseconds(40))
                }
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(declined, "Pairing Reject button was covered by screensaver in \(mode) mode")
            await model.shutdown()
        }
    }
}
