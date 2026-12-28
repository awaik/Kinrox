import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Kinrox

/// Clicks with real AppKit mouse events, so SwiftUI hit testing decides what is pressed.
/// AGENTS.md Section 9, "Button hit areas", explains the rule these tests guard.
@Suite("Buttons take clicks on their whole area")
@MainActor struct ButtonHitAreaTests {
    private final class Counter { var clicks = 0 }

    private static let width: CGFloat = 240
    private static let height: CGFloat = 80

    /// Hosts `content` centred in a borderless window and clicks at each offset from the
    /// centre. Returns how many clicks reached the button.
    private func clicks<Content: View>(
        at offsets: [(CGFloat, CGFloat)], _ content: (Counter) -> Content
    ) async -> Int {
        let counter = Counter()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: content(counter).frame(width: Self.width, height: Self.height))
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.close() }
        for (dx, dy) in offsets {
            let point = NSPoint(x: Self.width / 2 + dx, y: Self.height / 2 + dy)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                        clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                else { continue }
                window.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return counter.clicks
    }

    /// Corners of a 30-point icon square: inside the button, outside the glyph's pixels.
    private let iconCorners: [(CGFloat, CGFloat)] = [(-12, -12), (12, -12), (-12, 12), (12, 12)]
    /// The empty middle and the ends of a 200×40 row whose texts sit at its edges.
    private let rowGaps: [(CGFloat, CGFloat)] = [(0, 0), (40, 14), (-40, -14)]

    private func spacedRow() -> some View {
        HStack {
            Text("A")
            Spacer()
            Text("B")
        }
        .frame(width: 200, height: 40)
    }

    @Test("Full-area plain style takes clicks in a row's empty space")
    func fullAreaRow() async {
        let count = await clicks(at: rowGaps) { counter in
            Button {
                counter.clicks += 1
            } label: {
                spacedRow()
            }.buttonStyle(.plainFullArea)
        }
        #expect(count == rowGaps.count)
    }

    @Test("Control: SwiftUI's .plain ignores the same clicks")
    func plainRowControl() async {
        let count = await clicks(at: rowGaps) { counter in
            Button {
                counter.clicks += 1
            } label: {
                spacedRow()
            }.buttonStyle(.plain)
        }
        #expect(count == 0)
    }

    @Test("Full-area style set on a container covers every button inside")
    func containerStyle() async {
        let count = await clicks(at: rowGaps) { counter in
            HStack {
                Button {
                    counter.clicks += 1
                } label: {
                    spacedRow()
                }
            }
            .buttonStyle(.plainFullArea)
        }
        #expect(count == rowGaps.count)
    }

    @Test("Press-scale style takes clicks in its whole frame")
    func pressScaleStyle() async {
        let count = await clicks(at: rowGaps) { counter in
            Button {
                counter.clicks += 1
            } label: {
                spacedRow()
            }.buttonStyle(PressScaleStyle())
        }
        #expect(count == rowGaps.count)
    }

    @Test("Titlebar icon buttons respond at their corners, not only on the glyph")
    func titlebarCorners() async {
        let count = await clicks(at: [(0, 0)] + iconCorners + [(60, 0)]) { counter in
            Button {
                counter.clicks += 1
            } label: {
                TitlebarIconLabel(systemName: "sparkles.tv")
            }
            .buttonStyle(.plainFullArea)
        }
        #expect(count == 1 + iconCorners.count)
    }

    @Test("List refresh button responds at its corners, and not while refreshing")
    func listRefreshCorners() async {
        let corners: [(CGFloat, CGFloat)] = [(0, 0), (-9, -9), (9, -9), (-9, 9), (9, 9)]
        let count = await clicks(at: corners) { counter in
            ListRefreshButton(isRefreshing: false, isEnabled: true) { counter.clicks += 1 }
        }
        #expect(count == corners.count)
        let busy = await clicks(at: corners) { counter in
            ListRefreshButton(isRefreshing: true, isEnabled: true) { counter.clicks += 1 }
        }
        #expect(busy == 0)
    }

    @Test("Music deck action buttons respond at their edges")
    func deckButtonEdges() async {
        let width = NSHostingView(
            rootView: MusicActionButton(title: "Screensaver", symbol: "sparkles.tv") {}
        ).fittingSize.width
        #expect(width > 60)
        let half = width / 2 - 4
        let edges: [(CGFloat, CGFloat)] = [(-half, -14), (-half, 14), (half, -14), (half, 14)]
        let count = await clicks(at: edges) { counter in
            MusicActionButton(title: "Screensaver", symbol: "sparkles.tv") { counter.clicks += 1 }
        }
        #expect(count == edges.count)
    }

    // MARK: - Source guard

    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func appSources() -> [(path: String, text: String)] {
        let roots = [
            "PlayerMac/PlayerMac", "RemoteiOS/RemoteiOS",
            "RemoteiOS/LockScreenWidget", "RemoteiOS/LockScreenShared", "Shared",
        ]
        return roots.flatMap { root -> [(path: String, text: String)] in
            let url = repository.appendingPathComponent(root)
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            return (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
                .compactMap { file in
                    (try? String(contentsOf: file, encoding: .utf8)).map {
                        (String(file.path.dropFirst(repository.path.count + 1)), $0)
                    }
                }
        }
    }

    @Test("App sources use .plainFullArea instead of SwiftUI's .plain button style")
    func noPlainButtonStyle() {
        let sources = Self.appSources()
        #expect(sources.count > 100)
        let offenders = sources.filter { source in
            !source.path.hasSuffix("FullAreaButtonStyle.swift")
                && (source.text.contains(".buttonStyle(.plain)")
                    || source.text.contains("PlainButtonStyle()"))
        }.map(\.path)
        #expect(offenders.isEmpty, "Use .buttonStyle(.plainFullArea): \(offenders)")
    }

    @Test("Custom button styles give their label a content shape")
    func customStylesHaveContentShape() throws {
        let style = try Regex(#"struct \w+\s*:\s*ButtonStyle\s*\{"#)
        var offenders: [String] = []
        for source in Self.appSources() {
            for match in source.text.matches(of: style) {
                let body = source.text[match.range.upperBound...].prefix(800)
                let end = body.range(of: "\n}")?.lowerBound ?? body.endIndex
                if !body[..<end].contains("contentShape") {
                    offenders.append("\(source.path): \(source.text[match.range])")
                }
            }
        }
        #expect(offenders.isEmpty, "Add .contentShape inside makeBody: \(offenders)")
    }
}
