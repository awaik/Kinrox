import Foundation
import RemoteProtocol
import Testing

@Suite("Screensaver capability compatibility")
struct ScreensaverProtocolTests {
    @Test("Legacy state has no screensaver capability and retains its exact bytes")
    func legacyState() throws {
        let data = try FixtureSamples.data("state")
        guard case .state(_, let state) = try Codec.decode(data) else {
            Issue.record("Expected player state")
            return
        }
        #expect(state.screensaver == nil)
        #expect(try Codec.encode(.state(FixtureSamples.header, state)) == data)
    }

    @Test("Off and active states and commands round trip", arguments: Screensaver.allCases)
    func roundTrip(_ value: Screensaver) throws {
        var state = FixtureSamples.state
        state.screensaver = value
        let message = Message.state(FixtureSamples.header, state)
        #expect(try Codec.decode(Codec.encode(message)) == message)
        let command = Message.command(FixtureSamples.header, .setScreensaver(screensaver: value))
        #expect(try Codec.decode(Codec.encode(command)) == command)
    }
}

@Suite("Screensaver picker compatibility")
struct ScreensaverPickerProtocolTests {
    @Test("Visualizers read as Matrix for older remotes; off stays off")
    func legacyProjection() {
        #expect(Screensaver.off.legacy == .off)
        for value in Screensaver.catalog { #expect(value.legacy == .matrix) }
        #expect(!Screensaver.catalog.contains(.off))
        #expect(Set(Screensaver.catalog).count == Screensaver.allCases.count - 1)
    }

    @Test("Catalog round trips and the feature fits requestState limits")
    func catalogRoundTrip() throws {
        var state = FixtureSamples.state
        state.screensaver = .nebula
        state.screensavers = Screensaver.catalog
        let message = Message.state(FixtureSamples.header, state)
        #expect(try Codec.decode(Codec.encode(message)) == message)
        let request = Message.requestState(
            FixtureSamples.header, .init(features: [Screensaver.pickerFeature]))
        #expect(try Codec.decode(Codec.encode(request)) == request)
    }

    @Test("A catalog containing off or duplicates is rejected")
    func invalidCatalog() throws {
        for invalid: [Screensaver] in [[.matrix, .off], [.aurora, .aurora]] {
            var state = FixtureSamples.state
            state.screensavers = invalid
            let message = Message.state(FixtureSamples.header, state)
            #expect(throws: (any Error).self) { try Codec.decode(Codec.encode(message)) }
        }
    }
}
