import AppKit
import Foundation
import MusicCore
import SwiftUI
import Testing

@testable import Kinrox

/// Artist and album names in Similar and queue rows open the artist or album with one click
/// (owner request 2026-12-10). Clicked with real AppKit mouse events, as in
/// `ButtonHitAreaTests`.
@Suite("Row artist and album links") @MainActor struct TrackRowLinksTests {
    private func model() throws -> MusicViewModel {
        let defaults = try #require(UserDefaults(suiteName: "app.kinrox.tests.rowlinks.\(UUID())"))
        return MusicViewModel(store: DemoMusicLibraryStore(), defaults: defaults)
    }

    /// Hosts the links left-aligned in a 600×30 window and clicks at `x` points from the left.
    private func click(_ content: some View, atX x: CGFloat) async {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 30),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: content.font(.system(size: 11)).fixedSize()
                .frame(width: 600, height: 30, alignment: .leading))
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.close() }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 15), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            else { continue }
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(80))
    }

    private func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
    }

    @Test func artistNameOpensTheArtist() async throws {
        let model = try model()
        let track = try #require(
            model.catalog.tracks.first { !$0.artists.isEmpty && !$0.albumID.isEmpty })
        let artist = track.artists[0]
        await click(TrackRowLinks(model: model, track: track), atX: 3)
        #expect(model.selection.source == .artist(artist.id))
    }

    @Test func albumNameOpensTheAlbum() async throws {
        let model = try model()
        let track = try #require(
            model.catalog.tracks.first {
                $0.artists.count == 1 && !$0.albumID.isEmpty && !$0.albumTitle.isEmpty
            })
        model.select(.liked)
        let x = width(of: track.artists[0].name + " · ") + 3
        await click(TrackRowLinks(model: model, track: track), atX: x)
        #expect(model.selection.source == .albums)
        #expect(model.selection.albumID == track.albumID)
    }

    @Test func queueRowsShowNoAlbumLink() async throws {
        let model = try model()
        let track = try #require(
            model.catalog.tracks.first { $0.artists.count == 1 && !$0.albumTitle.isEmpty })
        model.select(.liked)
        let x = width(of: track.artists[0].name + " · ") + 3
        await click(TrackRowLinks(model: model, track: track, showsAlbum: false), atX: x)
        #expect(model.selection.source == .liked)
    }
}
