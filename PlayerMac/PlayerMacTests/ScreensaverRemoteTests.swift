import Foundation
import MetaBrainzAPI
import RemoteProtocol
import Testing

@testable import Kinrox

@Suite("Matrix remote transport", .timeLimit(.minutes(1)))
@MainActor struct ScreensaverRemoteTests {
    @Test("Secure remote start and stop publish actual state without resuming the movie")
    func roundTrip() async throws {
        let h = try RemoteServerHarness()
        try await h.start()
        let client = try await h.pair()
        try await h.loaded()
        h.model.receive(.property(.position, .number(42)))
        let header = Message.Header()
        try await client.send(.command(header, .setScreensaver(screensaver: .matrix)))
        // A second command is a transport barrier: Matrix must not block the receive loop.
        _ = try await h.command(.setVolume(volume: 0), client: client)
        #expect(h.reply(to: header.id) == nil)
        #expect(h.model.isStartingScreensaver)
        #expect(h.model.screensaver == .off)
        h.model.receive(.property(.paused, .flag(true)))
        try await waitForRemote { h.reply(to: header.id) != nil }
        if case .ack = h.reply(to: header.id) {} else { Issue.record("Start was rejected") }
        try await waitForRemote {
            h.messages.contains {
                if case .state(_, let s) = $0 {
                    s.screensaver == .matrix && s.paused
                } else {
                    false
                }
            }
        }
        let stopped = try await h.command(.setScreensaver(screensaver: .off), client: client)
        if case .ack = stopped {} else { Issue.record("Stop was rejected") }
        #expect(h.model.screensaver == .off)
        #expect(h.model.paused && h.model.position == 42)
        #expect(!h.engine.commands.contains(.paused(false)))
        await h.stop()
    }

    @Test(
        "Failed or cancelled Matrix starts return one error to the requesting phone",
        arguments: ["failure", "timeout", "stop", "open", "shutdown"])
    func failedStart(reason: String) async throws {
        let h = try RemoteServerHarness()
        try await h.start()
        let client = try await h.pair()
        try await h.loaded()
        let header = Message.Header()
        try await client.send(.command(header, .setScreensaver(screensaver: .matrix)))
        _ = try await h.command(.setVolume(volume: 0), client: client)
        #expect(h.reply(to: header.id) == nil)
        switch reason {
        case "failure": h.model.receive(.failure("Pause failed"))
        case "stop": _ = try await h.command(.setScreensaver(screensaver: .off), client: client)
        case "open": h.model.open(url: h.folder.appendingPathComponent("2.mkv"))
        case "shutdown": await h.model.shutdown()
        default: break  // Exercise the real five-second timeout.
        }
        try await waitForRemote {
            if case .closed(let failure) = client.state { throw failure }
            return h.reply(to: header.id) != nil
        }
        if case .error(_, let error) = h.reply(to: header.id) {
            #expect(error.code == .internal)
        } else {
            Issue.record("Failed start was acknowledged as successful")
        }
        h.model.receive(.property(.paused, .flag(true)))
        #expect(h.model.screensaver == .off)
        #expect(
            h.messages.filter {
                if case .error(_, let error) = $0 { error.replyTo == header.id } else { false }
            }.count == 1)
        await h.stop()
    }

    @Test("Screensaver transitions publish immediately even inside the position throttle")
    func immediateState() {
        var sent: [PlayerState] = []
        let publisher = RemoteStatePublisher(now: { 0 }, publish: { sent.append($0) })
        var state = PlayerState(
            title: "", position: 0, duration: 0, paused: true,
            volume: 0, fullscreen: false, hasMedia: false,
            canNext: false, canPrevious: false, screensaver: .off)
        publisher.update(state)
        state.screensaver = .matrix
        publisher.update(state)
        #expect(sent.count == 2)
        #expect(sent.last?.screensaver == .matrix)
    }

    @Test("Picker remotes see every screensaver; older remotes see any of them as Matrix")
    func pickerProjection() async throws {
        let h = try RemoteServerHarness()
        try await h.start()
        let client = try await h.pair()
        try await h.loaded()
        h.model.receive(.property(.paused, .flag(true)))
        let started = try await h.command(.setScreensaver(screensaver: .nebula), client: client)
        if case .ack = started {} else { Issue.record("Nebula start was rejected") }
        #expect(h.model.screensaver == .nebula)
        try await waitForRemote {
            h.messages.contains {
                if case .state(_, let s) = $0 {
                    s.screensaver == .matrix && s.screensavers == nil
                } else {
                    false
                }
            }
        }
        try await client.send(
            .requestState(.init(), .init(features: [Screensaver.pickerFeature])))
        try await waitForRemote {
            h.messages.contains {
                if case .state(_, let s) = $0 {
                    s.screensaver == .nebula && s.screensavers == Screensaver.catalog
                } else {
                    false
                }
            }
        }
        let switched = try await h.command(.setScreensaver(screensaver: .bubbles), client: client)
        if case .ack = switched {} else { Issue.record("Switch was rejected") }
        #expect(h.model.screensaver == .bubbles)
        #expect(!h.engine.commands.contains(.paused(false)))
        await h.stop()
    }

    @Test("Conflicting pending screensaver requests fail superseded callers; same kind coalesces")
    func concurrentPendingScreensaverRequests() async throws {
        let h = try RemoteServerHarness()
        try await h.start()
        let first = try await h.pair()
        let second = try await h.pair()
        try await h.loaded()

        // Different kinds before pause confirms: first is superseded with error, second succeeds.
        let aurora = Message.Header()
        let bloom = Message.Header()
        try await first.send(.command(aurora, .setScreensaver(screensaver: .aurora)))
        _ = try await h.command(.setVolume(volume: 0), client: first)
        #expect(h.reply(to: aurora.id) == nil)
        try await second.send(.command(bloom, .setScreensaver(screensaver: .bloom)))
        try await waitForRemote { h.reply(to: aurora.id) != nil }
        if case .error(_, let error) = h.reply(to: aurora.id) {
            #expect(error.code == .internal)
        } else {
            Issue.record("Superseded Aurora request must fail")
        }
        #expect(h.reply(to: bloom.id) == nil)
        h.model.receive(.property(.paused, .flag(true)))
        try await waitForRemote { h.reply(to: bloom.id) != nil }
        if case .ack = h.reply(to: bloom.id) {} else { Issue.record("Bloom start was rejected") }
        #expect(h.model.screensaver == .bloom)

        // Reset to playing movie and verify identical pending requests coalesce and both ack.
        _ = try await h.command(.setScreensaver(screensaver: .off), client: second)
        h.model.receive(.property(.paused, .flag(false)))
        let firstNebula = Message.Header()
        let secondNebula = Message.Header()
        try await first.send(.command(firstNebula, .setScreensaver(screensaver: .nebula)))
        try await second.send(.command(secondNebula, .setScreensaver(screensaver: .nebula)))
        _ = try await h.command(.setVolume(volume: 0), client: second)
        #expect(h.reply(to: firstNebula.id) == nil && h.reply(to: secondNebula.id) == nil)
        h.model.receive(.property(.paused, .flag(true)))
        try await waitForRemote {
            h.reply(to: firstNebula.id) != nil && h.reply(to: secondNebula.id) != nil
        }
        if case .ack = h.reply(to: firstNebula.id) {} else { Issue.record("First Nebula failed") }
        if case .ack = h.reply(to: secondNebula.id) {} else { Issue.record("Second Nebula failed") }
        #expect(h.model.screensaver == .nebula)
        await h.stop()
    }

    @Test("Local-music capability preserves music state under a screensaver and merges features")
    func localMusicFeatureProjectionAndMerge() async throws {
        let h = try RemoteServerHarness()
        let root = h.folder
        let trackURL = root.appendingPathComponent("01.flac")
        try Data([0]).write(to: trackURL)
        let now = Date()
        let file = MediaLibraryFile(
            path: VideoFiles.key(trackURL), size: 100, modified: now, added: now,
            audio: LocalAudioTags(
                title: "Horizon Song", artist: "Mira", album: "Horizon", year: 2025,
                track: 1, disc: 1, duration: 180, codec: "FLAC", sampleRate: 48_000,
                bitDepth: 16, isLossless: true))
        let library = MediaLibraryStore(limiter: MusicBrainzRateLimiter(), storage: (root, root))
        library.snapshot = MediaLibraryDatabase.Snapshot(files: [file])
        let audio = LocalAudioViewModel(artwork: library.artwork, initialVolume: 0) { _ in
            FakeScreensaverAudioEngine()
        }
        h.server.connectLocalAudio(audio) { audio.currentTrack != nil }
        h.server.connectLibrary(library)
        try await h.start()
        let client = try await h.pair()

        #expect(audio.play(library.audioTracks, at: 0, shuffled: false))
        #expect(h.model.startScreensaver(.aurora))

        // Without localMusic.v1 or library.v1, local music projects as video + legacy Matrix.
        try await waitForRemote {
            h.messages.contains {
                if case .state(_, let s) = $0 {
                    s.source == .video && s.music == nil && s.screensaver == .matrix
                } else {
                    false
                }
            }
        }

        // Declaring localMusic.v1 and screensavers.v2 separately merges both capabilities.
        try await client.send(
            .requestState(.init(), .init(features: [MusicState.localFeature])))
        try await client.send(
            .requestState(.init(), .init(features: [Screensaver.pickerFeature])))
        try await waitForRemote {
            h.messages.contains {
                if case .state(_, let s) = $0 {
                    s.source == .music && s.music?.origin == .local
                        && s.music?.track?.title == "Horizon Song"
                        && s.screensaver == .aurora && s.screensavers == Screensaver.catalog
                } else {
                    false
                }
            }
        }
        await h.stop()
    }
}

@MainActor
private final class FakeScreensaverAudioEngine: LocalAudioEngine {
    let events: AsyncStream<LocalAudioEvent>
    let continuation: AsyncStream<LocalAudioEvent>.Continuation

    init() { (events, continuation) = AsyncStream.makeStream() }

    func load(_ url: URL, id: UUID, position: Double) throws {
        continuation.yield(.loaded(id))
    }

    func setPaused(_ paused: Bool) throws { continuation.yield(.paused(paused)) }
    func seek(_ position: Double) throws { continuation.yield(.position(position)) }
    func setVolume(_ volume: Double) throws {}
    func shutdown() async { continuation.finish() }
}
