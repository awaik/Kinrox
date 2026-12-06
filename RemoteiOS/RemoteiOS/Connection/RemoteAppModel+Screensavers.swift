import Foundation
import RemoteProtocol
import RemoteTransport

extension RemoteAppModel {
    /// Additive capabilities this remote implements; sent together so no request clears another.
    static let supportedFeatures = [Screensaver.pickerFeature, MusicState.localFeature]

    /// Declares this remote's additive capabilities so the Mac sends its screensaver catalog
    /// and local-music state. Older Macs ignore unknown features. Sent once per connection.
    func requestScreensaverCatalog() {
        guard !isDemo, controlsEnabled, screensaverCatalogEpoch != epoch, let client else { return }
        let attempt = epoch
        screensaverCatalogEpoch = attempt
        let id = UUID()
        tasks[id] = Task { [weak self] in
            do {
                try await client.send(
                    .requestState(.init(), .init(features: Self.supportedFeatures)))
            } catch {
                if let self, self.epoch == attempt {
                    self.connectionLost(error as? TransportFailure ?? .closed)
                }
            }
            self?.tasks[id] = nil
        }
    }
}
