import SwiftUI

struct PlayerRootView: View {
    static let modePickerWidth: CGFloat = 216
    static let navLeadingPadding: CGFloat = 92

    static func leftNavBudget(for width: CGFloat) -> CGFloat {
        max(0, (width - modePickerWidth) / 2 - navLeadingPadding - 12)
    }

    static func rightNavBudget(for width: CGFloat) -> CGFloat {
        max(0, (width - modePickerWidth) / 2 - 20)
    }

    @Bindable var session: PlayerSession
    let video: PlayerView
    let modeChanged: (AppMode) -> Void

    var body: some View {
        // Under a screensaver nothing below may hold keyboard focus: AppKit draws the focus
        // ring above every layer, and Space or Tab would reach the hidden control.
        let covered = video.model.screensaver.isActive
        ZStack {
            VStack(spacing: 0) {
                if !video.model.isFullscreen {
                    GeometryReader { proxy in
                        let leftBudget = Self.leftNavBudget(for: proxy.size.width)
                        ZStack {
                            AppModePicker(session: session).frame(width: Self.modePickerWidth)
                            HStack {
                                if video.model.hasMedia, !video.model.isScreensaverEngaged {
                                    TitlebarVideoNavButton(
                                        model: video.model, availableWidth: leftBudget)
                                } else if leftBudget >= 60 {
                                    Text("Kinrox").font(KinroxFont.bodyStrong)
                                        .allowsHitTesting(false)
                                }
                                Spacer(minLength: 0)
                                if session.isOnHome {
                                    HomeTitlebarControls(
                                        session: session,
                                        budget: Self.rightNavBudget(for: proxy.size.width),
                                        iconOnly: proxy.size.width < 720,
                                        connect: { video.model.isShowingConnectPhone = true })
                                }
                            }
                            .padding(.leading, Self.navLeadingPadding)
                            .padding(.trailing, 12)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background { TitlebarMouseArea() }
                    .background(Palette.elevated)
                    .onContinuousHover { phase in
                        guard !video.model.isScreensaverEngaged else { return }
                        switch phase {
                        case .active:
                            video.overlay.set(.titlebar, active: true)
                            video.overlay.activity()
                        case .ended:
                            if !video.chrome.isPointerInTitlebar() {
                                video.overlay.set(.titlebar, active: false)
                            }
                        }
                    }
                }
                video.videoMode(session.mode == .video)
            }.opacity(session.mode == .video ? 1 : 0)
                .allowsHitTesting(session.mode == .video).accessibilityHidden(
                    session.mode != .video || covered
                )
                .disabled(covered).focusEffectDisabled(covered)
            if session.mode == .music {
                MusicView(session: session, model: session.music)
                    .accessibilityHidden(covered)
                    .disabled(covered).focusEffectDisabled(covered)
            }
            if video.model.screensaver.isActive {
                ScreensaverOverlayView(model: video.model, audio: session.screensaverAudio)
            }
            if let pairing = video.pairing, let prompt = pairing.prompt {
                PairingCodeView(prompt: prompt) { pairing.decline() }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }.ignoresSafeArea().preferredColorScheme(.dark)
            // No blue focus rings around buttons anywhere in the window (owner request
            // 2026-12-10); sheets and popovers inherit this.
            .focusEffectDisabled()
            .animation(.spring(duration: 0.35), value: video.pairing?.prompt)
            .onChange(of: session.mode, initial: true) { _, mode in modeChanged(mode) }
            .onChange(of: session.isOnHome) { _, home in
                if !home { session.leaveHomeSearch() }
            }
    }
}

struct AppModePicker: View {
    @Bindable var session: PlayerSession
    var body: some View {
        HStack(spacing: 2) {
            modeButton(.video, title: L10n.text("Home"), icon: "square.grid.2x2.fill")
            modeButton(.music, title: "Spotify")
        }.padding(2).frame(height: 30)
            .background(Palette.glass, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.text("Playback mode"))
    }

    private func modeButton(_ mode: AppMode, title: String, icon: String? = nil) -> some View {
        Button {
            if mode == .video { session.selectHome() } else { session.mode = mode }
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).foregroundStyle(Palette.flame) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(session.mode == mode ? Palette.textPrimary : Palette.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .background(
                session.mode == mode ? Palette.glassStrong : .clear,
                in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plainFullArea).accessibilityAddTraits(
            session.mode == mode ? .isSelected : [])
    }
}

struct TitlebarVideoNavButton: View {
    let model: PlayerViewModel
    var availableWidth: CGFloat = 360

    var body: some View {
        if model.isShowingHome {
            let fullTitle = L10n.format(
                "%@ · %@", L10n.text("Back to Video"), TimeFormat.string(model.position))
            Button {
                _ = model.returnToVideo()
            } label: {
                ViewThatFits(in: .horizontal) {
                    returnPill(text: fullTitle)
                    returnPill(text: TimeFormat.string(model.position))
                    returnPill(text: nil)
                }
            }
            .buttonStyle(.plainFullArea)
            .help(fullTitle)
            .accessibilityLabel(fullTitle)
            .accessibilityIdentifier("titlebar-return-video-button")
            .frame(maxWidth: availableWidth, alignment: .leading)
        } else {
            let fullTitle = L10n.text("Home & Recent")
            Button {
                _ = model.showHome()
            } label: {
                ViewThatFits(in: .horizontal) {
                    homePill(text: fullTitle)
                    homePill(text: L10n.text("Recent"))
                    homePill(text: nil)
                }
            }
            .buttonStyle(.plainFullArea)
            .help(fullTitle)
            .accessibilityLabel(fullTitle)
            .accessibilityIdentifier("titlebar-video-home-button")
            .frame(maxWidth: availableWidth, alignment: .leading)
        }
    }

    private func returnPill(text: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "play.fill")
                .font(.system(size: 10, weight: .bold))
            if let text {
                Text(text)
                    .font(KinroxFont.caption.monospacedDigit())
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(Palette.flame)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Palette.glassStrong, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Palette.ember.opacity(0.45), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }

    private func homePill(text: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .semibold))
            if let text {
                Text(text)
                    .font(KinroxFont.caption)
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(Palette.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Palette.glass, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Palette.strokeGlass, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
