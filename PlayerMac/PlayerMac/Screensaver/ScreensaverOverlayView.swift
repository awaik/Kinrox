import AppKit
import SwiftUI

/// Full-window screensaver above every mode. Esc exits; clicks are absorbed so nothing
/// underneath reacts. The movie stays paused while music keeps playing.
struct ScreensaverOverlayView: View {
    let model: PlayerViewModel
    let audio: ScreensaverAudioMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScreensaverSurface(
            kind: model.screensaver, levels: audio.levels, animated: !reduceMotion,
            onAnimationStateChanged: { active in
                if active { audio.start() } else { audio.stop() }
            }
        )
        .background(.black)
        .contentShape(Rectangle())
        .onTapGesture {}
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if audio.showsPermissionHint { permissionHint }
                if model.screensaverPresentation.showsHint { exitHint }
            }
            .padding(.bottom, 28)
        }
        .animation(.easeOut(duration: 0.25), value: audio.showsPermissionHint)
        .onDisappear { audio.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            L10n.format("%@ screensaver. Press Escape to exit.", model.screensaver.title))
    }

    private var exitHint: some View {
        Text(
            model.hasMedia ? L10n.text("Esc — exit · Movie paused") : L10n.text("Esc — exit")
        )
        .font(KinroxFont.bodyStrong)
        .foregroundStyle(Palette.textPrimary)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.strokeGlass))
        .allowsHitTesting(false)
    }

    private var permissionHint: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.slash").foregroundStyle(Palette.flame)
            Text(L10n.text("To move with the music, allow Kinrox to record system audio."))
                .font(KinroxFont.body)
                .foregroundStyle(Palette.textPrimary)
            Button(L10n.text("Open Settings")) { Self.openAudioCapturePrivacy() }
                .buttonStyle(.borderedProminent)
                .tint(Palette.ember)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.black.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.strokeGlass))
        .transition(.opacity)
    }

    static func openAudioCapturePrivacy() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
