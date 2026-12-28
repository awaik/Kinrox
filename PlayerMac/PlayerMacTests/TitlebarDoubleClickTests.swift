import AppKit
import SwiftUI
import Testing

@testable import Kinrox

/// Double-clicks with AppKit mouse events on the real player window. Only the second click
/// of a double-click is sent: a single press would start a window drag.
@Suite("Double-click on the window header", .serialized, .timeLimit(.minutes(1)))
@MainActor struct TitlebarDoubleClickTests {
    /// Points in the empty part of the header: distance from the left and top window edges.
    private static let emptyPoints: [(CGFloat, CGFloat)] = [
        (300, 8), (300, 26), (300, 46), (110, 26),
    ]

    private func doubleClick(_ window: NSWindow, x: CGFloat, top: CGFloat) async throws {
        let point = NSPoint(x: x, y: window.frame.height - top)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 2, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))
    }

    private func withWindow(
        mode: AppMode, _ body: (NSWindow) async throws -> Void
    ) async throws {
        // Pin the setting in memory, so results do not depend on this Mac's preferences.
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(
            arguments.merging([TitlebarDoubleClickAction.defaultsKey: "Maximize"]) { $1 },
            forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let session = PlayerSession(recents: RecentFilesStore(), demoMusic: true)
        session.mode = mode
        let controller = try PlayerWindowController(session: session) { _ in }
        controller.model.setVolume(0)
        controller.showWindow(nil)
        let result: Result<Void, any Error>
        do {
            try await Task.sleep(for: .milliseconds(300))
            try await body(#require(controller.window))
            result = .success(())
        } catch { result = .failure(error) }
        controller.close()
        await controller.model.shutdown()
        try result.get()
    }

    @Test("Empty header space zooms and restores the window", arguments: [AppMode.video, .music])
    func emptySpaceZooms(mode: AppMode) async throws {
        try await withWindow(mode: mode) { window in
            for (x, top) in Self.emptyPoints {
                let original = window.frame
                try await doubleClick(window, x: x, top: top)
                #expect(window.frame != original, "No zoom at \(x), \(top)")
                if window.frame != original {
                    try await doubleClick(window, x: x, top: top)
                    #expect(window.frame == original, "Not restored at \(x), \(top)")
                }
            }
        }
    }

    /// The mode picker is centred in both headers; its buttons must keep their clicks.
    @Test("Double-click on a header button does not zoom", arguments: [AppMode.video, .music])
    func buttonsDoNotZoom(mode: AppMode) async throws {
        try await withWindow(mode: mode) { window in
            let original = window.frame
            let current: CGFloat = mode == .video ? -50 : 50
            try await doubleClick(window, x: original.width / 2 + current, top: 26)
            #expect(window.frame == original)
        }
    }

    @Test("Double-click below the header does not zoom")
    func contentDoesNotZoom() async throws {
        try await withWindow(mode: .video) { window in
            let original = window.frame
            try await doubleClick(window, x: original.width / 2, top: 60)
            #expect(window.frame == original)
        }
    }

    @Test("The action follows the macOS title bar setting")
    func followsSystemSetting() {
        #expect(TitlebarDoubleClickAction(setting: "Maximize") == .zoom)
        #expect(TitlebarDoubleClickAction(setting: "Fill") == .zoom)
        #expect(TitlebarDoubleClickAction(setting: nil) == .zoom)
        #expect(TitlebarDoubleClickAction(setting: "Minimize") == .minimize)
        #expect(TitlebarDoubleClickAction(setting: "None") == .none)
    }
}
