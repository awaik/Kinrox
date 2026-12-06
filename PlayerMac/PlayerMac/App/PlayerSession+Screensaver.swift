import Foundation
import RemoteProtocol

extension PlayerSession {
    /// Screensavers run over every mode; music keeps playing and drives them.
    @discardableResult
    func startScreensaver(_ kind: Screensaver) -> Bool {
        guard let model, canStartScreensaver else { return false }
        return model.startScreensaver(kind)
    }

    var canStartScreensaver: Bool {
        guard let model else { return false }
        return !model.isLoading && !model.isClosing && !isOpenPanelShown && pairing.prompt == nil
            && !model.trackController.isChoosingFile
    }

    func configureScreensaverAudio() {
        screensaverAudio.isMusicAudible = { [weak self] in
            guard let self else { return false }
            let spotify =
                self.music.currentTrack != nil && !self.music.paused && self.music.volume > 0
            let local =
                self.localAudio.currentTrack != nil && !self.localAudio.paused
                && self.localAudio.volume > 0
            return spotify || local
        }
    }
}
