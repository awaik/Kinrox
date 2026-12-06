import Foundation
import Observation

/// Something that captures Kinrox's own audio into an `AudioLevelsBox`.
protocol ScreensaverAudioCapture: AnyObject {
    func start()
    func stop()
}

@available(macOS 14.2, *)
extension SystemAudioTap: ScreensaverAudioCapture {}

/// Owns audio capture while a screensaver is visible and notices when music plays but the
/// capture stays silent, which usually means audio recording permission was denied.
@MainActor @Observable
final class ScreensaverAudioMonitor {
    static let permissionHintDelay: Duration = .seconds(5)

    private(set) var isListening = false
    private(set) var showsPermissionHint = false
    @ObservationIgnored let box = AudioLevelsBox()
    /// True while Kinrox plays music at a non-zero volume.
    @ObservationIgnored var isMusicAudible: () -> Bool = { false }
    @ObservationIgnored private let makeCapture: (AudioLevelsBox) -> (any ScreensaverAudioCapture)?
    @ObservationIgnored private var capture: (any ScreensaverAudioCapture)?
    @ObservationIgnored private var watch: Task<Void, Never>?

    init(
        makeCapture: @escaping (AudioLevelsBox) -> (any ScreensaverAudioCapture)? = { box in
            if #available(macOS 14.2, *) { SystemAudioTap(output: box) } else { nil }
        }
    ) {
        self.makeCapture = makeCapture
    }

    /// Reads the latest levels from any thread.
    nonisolated var levels: @Sendable () -> AudioLevels { { [box] in box.levels } }

    func start() {
        guard !isListening else { return }
        box.reset()
        capture = makeCapture(box)
        capture?.start()
        isListening = capture != nil
        guard isListening else { return }
        watch = Task { [weak self] in
            var audibleFor: Duration = .zero
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if self.box.heardSignal {
                    self.showsPermissionHint = false
                    audibleFor = .zero
                } else if self.isMusicAudible() {
                    audibleFor += .seconds(1)
                    if audibleFor >= Self.permissionHintDelay { self.showsPermissionHint = true }
                } else {
                    audibleFor = .zero
                    self.showsPermissionHint = false
                }
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        capture?.stop()
        capture = nil
        isListening = false
        showsPermissionHint = false
        box.reset()
    }

    deinit {
        // `stop()` runs on screensaver exit; this only guards an abrupt teardown.
        watch?.cancel()
    }
}
