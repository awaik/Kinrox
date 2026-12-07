import CoreGraphics
import RemoteProtocol

/// Presentation details shared by the Mac player and the iPhone picker.
extension Screensaver {
    var fragmentFunction: String? {
        switch self {
        case .off: nil
        case .matrix: "screensaverMatrix"
        case .aurora: "screensaverAurora"
        case .bloom: "screensaverBloom"
        case .kaleido: "screensaverKaleido"
        case .nebula: "screensaverNebula"
        case .bubbles: "screensaverBubbles"
        }
    }

    /// Fraction of the display resolution the shader renders at before smooth upscaling.
    /// Soft fields render coarser; thin lines and glyphs stay sharp.
    var renderScale: CGFloat {
        switch self {
        case .off, .matrix: 1
        case .aurora: 0.5
        case .bloom: 0.75
        case .kaleido, .bubbles: 0.8
        case .nebula: 0.5
        }
    }

    var usesGlyphAtlas: Bool { self == .matrix }

    /// Blends a warped copy of the previous frame into the new one, for silky trails.
    var usesFeedback: Bool {
        switch self {
        case .aurora, .kaleido, .nebula: true
        case .off, .matrix, .bloom, .bubbles: false
        }
    }

    var title: String {
        switch self {
        case .off: ""
        case .matrix: "Matrix"
        case .aurora: L10n.text("Aurora")
        case .bloom: L10n.text("Bloom")
        case .kaleido: L10n.text("Kaleidoscope")
        case .nebula: L10n.text("Nebula")
        case .bubbles: L10n.text("Bubbles")
        }
    }

    var tagline: String {
        switch self {
        case .off: ""
        case .matrix: L10n.text("Anime code rain in 3D.")
        case .aurora: L10n.text("Silky northern lights.")
        case .bloom: L10n.text("A Julia fractal in bloom.")
        case .kaleido: L10n.text("Neon kaleidoscope patterns.")
        case .nebula: L10n.text("A flight through a fractal nebula.")
        case .bubbles: L10n.text("Iridescent fractal bubbles.")
        }
    }

    /// SF Symbol for menus and compact controls.
    var symbol: String {
        switch self {
        case .off: "moon.zzz"
        case .matrix: "character.textbox"
        case .aurora: "wind"
        case .bloom: "camera.macro"
        case .kaleido: "hexagon"
        case .nebula: "sparkles"
        case .bubbles: "circle.hexagongrid"
        }
    }
}
