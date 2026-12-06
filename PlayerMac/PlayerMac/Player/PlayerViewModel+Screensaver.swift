import Foundation
import RemoteProtocol

extension PlayerViewModel {
    /// Shows `kind` once mpv confirms the movie is paused; keeps position and fullscreen.
    /// Music keeps playing: every screensaver moves to it. Switching between running
    /// screensavers is immediate.
    @discardableResult
    func startScreensaver(_ kind: Screensaver, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard kind.isActive, !isClosing, !isLoading else {
            completion?(false)
            return false
        }
        if screensaver.isActive {
            if screensaver != kind {
                screensaver = kind
                screensaverPresentation.start()
                notifyPlayback()
            }
            completion?(true)
            return true
        }
        if isStartingScreensaver {
            if pendingScreensaver == kind {
                if let completion { screensaverStartCompletions.append(completion) }
                return true
            }
            let superseded = takeScreensaverStartCompletions()
            pendingScreensaver = kind
            if let completion { screensaverStartCompletions.append(completion) }
            for previous in superseded { previous(false) }
            return true
        }
        pendingScreensaver = kind
        if let completion { screensaverStartCompletions.append(completion) }
        isStartingScreensaver = true
        cancelEOFRefresh()
        isStartingHome = false
        isShowingConnectPhone = false
        trackController.presentation = nil
        return waitForScreensaverPause()
    }

    private func waitForScreensaverPause() -> Bool {
        if !hasMedia || (paused && requestedPause != false) {
            activateScreensaver()
            return true
        }
        guard setPaused(true) else {
            stopScreensaver()
            return false
        }
        screensaverPauseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, !Task.isCancelled, self.isStartingScreensaver else { return }
            self.stopScreensaver()
            self.errorMessage = L10n.text("The movie could not be paused. Try again.")
        }
        return true
    }

    func activateScreensaver() {
        screensaverPauseTask?.cancel()
        screensaverPauseTask = nil
        isStartingScreensaver = false
        screensaver = pendingScreensaver.isActive ? pendingScreensaver : .matrix
        screensaverPresentation.start()
        let completions = takeScreensaverStartCompletions()
        notifyPlayback()
        for completion in completions { completion(true) }
    }

    @discardableResult
    func stopScreensaver() -> Bool {
        screensaverPauseTask?.cancel()
        screensaverPauseTask = nil
        let changed = isScreensaverEngaged
        isStartingScreensaver = false
        screensaver = .off
        screensaverPresentation.stop()
        let completions = takeScreensaverStartCompletions()
        if changed { notifyPlayback() }
        for completion in completions { completion(false) }
        return true
    }

    private func takeScreensaverStartCompletions() -> [(Bool) -> Void] {
        let completions = screensaverStartCompletions
        screensaverStartCompletions.removeAll()
        return completions
    }
}
