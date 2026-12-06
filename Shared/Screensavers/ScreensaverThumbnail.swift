import RemoteProtocol
import SwiftUI

/// Still frame of a screensaver, rendered once by its real shader and cached.
struct ScreensaverThumbnail: View {
    let kind: Screensaver
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: kind) { image = ScreensaverThumbnails.image(for: kind) }
    }
}

@MainActor
enum ScreensaverThumbnails {
    static let pixelSize = (width: 480, height: 270)
    private static var cache: [Screensaver: CGImage] = [:]

    static func image(for kind: Screensaver) -> CGImage? {
        if let cached = cache[kind] { return cached }
        guard
            let image = ScreensaverResources.shared?.snapshot(
                kind, width: pixelSize.width, height: pixelSize.height,
                motion: .preview(at: previewMoment(kind)))
        else { return nil }
        cache[kind] = image
        return image
    }

    /// Moments chosen for a representative frame of each screensaver.
    private static func previewMoment(_ kind: Screensaver) -> Float {
        switch kind {
        case .matrix: 61
        case .aurora: 45
        case .bloom: 45
        case .kaleido: 30
        case .nebula: 45
        case .bubbles: 45
        case .off: 0
        }
    }
}
