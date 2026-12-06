import Foundation
import RemoteProtocol
import Testing

@testable import RemoteiOS

@Suite("Remote screensaver controls")
@MainActor struct ScreensaverRemoteTests {
    @Test("Legacy Mac does not receive unsupported commands")
    func legacyMac() async {
        let h = RemoteModelHarness()
        h.connect()
        var result: Bool?
        h.model.setScreensaver(.matrix) { result = $0 }
        await settleTasks()
        #expect(result == false)
        #expect(!h.model.supportsScreensavers)
        #expect(h.current.commands.isEmpty)
        h.model.stop()
    }

    @Test("Ack does not invent active state; Mac state controls the screen and position")
    func confirmedState() async {
        let h = RemoteModelHarness()
        h.connect()
        var state = RemoteModelHarness.playing
        state.screensaver = .off
        h.current.emit(state)
        h.model.setScreensaver(.matrix) { _ in }
        await settleTasks()
        #expect(h.current.commands == [.setScreensaver(screensaver: .matrix)])
        #expect(h.model.state.screensaver == .off)
        state.screensaver = .matrix
        state.paused = true
        h.current.emit(state)
        h.clock.advance(10)
        #expect(h.model.position == state.position)
        h.model.setScreensaver(.off) { _ in }
        await settleTasks()
        #expect(h.current.commands.last == .setScreensaver(screensaver: .off))
        #expect(h.model.state.screensaver == .matrix)
        h.model.stop()
    }

    @Test("Opening a recent movie exits Matrix in demo mode")
    func demoOpen() {
        let h = RemoteModelHarness(demo: true)
        h.model.select(h.model.players[0])
        h.model.setScreensaver(.matrix) { #expect($0) }
        let next = h.model.recents[1]
        h.model.open(next) { #expect($0) }
        #expect(h.model.state.title == next.title)
        #expect(h.model.state.screensaver == .off)
        #expect(!h.model.state.paused)
        #expect(h.connections.isEmpty)
        h.model.stop()
    }

    @Test("Demo cannot resume, seek, or skip a movie under Matrix")
    func demoPlaybackWhileActive() {
        let demo = RemoteDemoStore()
        demo.setScreensaver(.matrix)
        let state = demo.state
        demo.togglePause()
        demo.seek(by: 10)
        demo.seek(to: 0)
        demo.next()
        demo.previous()
        #expect(demo.state == state)
    }

    @Test("Demo start pauses, stop retains position, and no network connection is made")
    func demo() {
        let h = RemoteModelHarness(demo: true)
        h.model.select(h.model.players[0])
        h.model.setScreensaver(.matrix) { #expect($0) }
        let position = h.model.state.position
        #expect(h.model.state.paused && h.model.state.screensaver == .matrix)
        h.model.setScreensaver(.off) { #expect($0) }
        #expect(h.model.state.paused && h.model.state.screensaver == .off)
        #expect(h.model.state.position == position)
        #expect(h.connections.isEmpty)
        h.model.stop()
    }

    @Test("The picker asks for the catalog once per connection; older Macs offer Matrix alone")
    func catalog() async {
        let h = RemoteModelHarness()
        h.connect()
        var state = RemoteModelHarness.playing
        state.screensaver = .off
        h.current.emit(state)
        #expect(h.model.screensaverChoices == [.matrix])
        h.model.requestScreensaverCatalog()
        h.model.requestScreensaverCatalog()
        await settleTasks()
        let requests = h.current.messages.filter {
            if case .requestState(_, let request) = $0 {
                request.features == RemoteAppModel.supportedFeatures
            } else {
                false
            }
        }
        #expect(requests.count == 1)
        state.screensavers = Screensaver.catalog
        h.current.emit(state)
        #expect(h.model.screensaverChoices == Screensaver.catalog)
        h.model.setScreensaver(.nebula) { _ in }
        await settleTasks()
        #expect(h.current.commands.last == .setScreensaver(screensaver: .nebula))
        h.model.stop()
    }

    @Test("Music keeps its clock under a screensaver; a movie's position freezes")
    func musicClock() throws {
        let h = RemoteModelHarness(demo: true)
        h.model.select(try #require(h.model.players.first))
        h.model.enableMusicDemo()
        h.model.setScreensaver(.aurora) { #expect($0) }
        #expect(h.model.state.screensaver == .aurora)
        #expect(h.model.state.source == .music)
        #expect(!h.model.state.paused)
        #expect(h.model.screensaverChoices == Screensaver.catalog)
        h.model.stop()
    }

    @Test("Projected local-audio state stays on music remote and Lock Screen under a screensaver")
    func localMusicUnderScreensaver() {
        let h = RemoteModelHarness()
        h.connect()
        let track = RemoteMusicTrack(
            id: "t_local_1", title: "Night Drive", artists: ["Mira"], album: "Horizon",
            year: "2025", duration: 240, albumID: "a_local_1", format: "FLAC · 24/96")
        let music = MusicState(
            track: track, nextTrack: nil, liked: false, shuffle: false, repeatMode: .off,
            queueCount: 3, queueRevision: UUID(), libraryRevision: UUID(), outputName: "Mac",
            disallowedActions: ["like", "similar"], origin: .local)
        let localState = PlayerState(
            title: track.title, position: 30, duration: 240, paused: false, volume: 60,
            fullscreen: false, hasMedia: true, canNext: true, canPrevious: true,
            screensaver: .aurora, source: .music, music: music, screensavers: Screensaver.catalog)
        h.current.emit(localState)
        #expect(h.model.supportsMusic)
        #expect(h.model.isLocalMusic)
        #expect(!h.model.musicAllows("like"))
        #expect(!h.model.musicAllows("similar"))
        #expect(h.model.supportsScreensaverCatalog)
        #expect(h.model.supportsScreensaversForCurrentMode)
        h.clock.advance(5)
        #expect(h.model.position == 35)
        let card = h.model.lockScreenContent
        #expect(card?.media == .music)
        #expect(card?.paused == false)
        #expect(card?.title == "Night Drive")
        #expect(card?.subtitle == "Mira")
        h.model.stop()
    }

    @Test("Matrix-only Mac gates music-mode screensavers while retaining video-mode Matrix")
    func matrixOnlyMacGating() async {
        let h = RemoteModelHarness()
        h.connect()
        let track = RemoteMusicTrack(
            id: "spotify_1", title: "Track", artists: ["Artist"], album: "Album",
            year: "2024", duration: 180)
        let music = MusicState(
            track: track, nextTrack: nil, liked: false, shuffle: false, repeatMode: .off,
            queueCount: 1, queueRevision: UUID(), libraryRevision: UUID(), outputName: "Mac")
        let olderMusicState = PlayerState(
            title: track.title, position: 10, duration: 180, paused: false, volume: 50,
            fullscreen: false, hasMedia: true, canNext: true, canPrevious: true,
            screensaver: .off, source: .music, music: music, screensavers: nil)
        h.current.emit(olderMusicState)
        #expect(h.model.supportsScreensavers)
        #expect(!h.model.supportsScreensaverCatalog)
        #expect(!h.model.supportsScreensaversForCurrentMode)
        let musicControls = ScreensaverControls(store: h.model)
        #expect(musicControls.context == L10n.text("Update Kinrox on Mac to use screensavers."))
        #expect(musicControls.footnote != L10n.text("Music keeps playing; the visuals follow it."))
        var musicStart: Bool?
        h.model.setScreensaver(.matrix) { musicStart = $0 }
        await settleTasks()
        #expect(musicStart == false)
        #expect(h.current.commands.isEmpty)

        // Video mode on the same Matrix-only Mac still allows starting Matrix.
        var olderVideoState = RemoteModelHarness.playing
        olderVideoState.screensaver = .off
        olderVideoState.screensavers = nil
        h.current.emit(olderVideoState)
        #expect(h.model.supportsScreensaversForCurrentMode)
        let videoControls = ScreensaverControls(store: h.model)
        #expect(videoControls.context == L10n.text("Update Kinrox on Mac for more screensavers."))
        h.model.setScreensaver(.matrix) { _ in }
        await settleTasks()
        #expect(h.current.commands == [.setScreensaver(screensaver: .matrix)])
        h.model.stop()
    }
}
