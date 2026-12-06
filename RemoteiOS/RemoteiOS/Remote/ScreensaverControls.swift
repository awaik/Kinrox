import RemoteProtocol
import SwiftUI

/// Screensaver picker: real still frames of every screensaver the Mac offers, then one
/// action that starts, switches or stops it. Mac state decides what is running.
struct ScreensaverControls: View {
    @Bindable var store: RemoteAppModel
    @State private var isSending = false
    @State private var selection: Screensaver?

    private var active: Screensaver { store.state.screensaver ?? .off }
    private var choices: [Screensaver] { store.screensaverChoices }
    private var chosen: Screensaver {
        if let selection, choices.contains(selection) { return selection }
        return active.isActive ? active : choices.first ?? .matrix
    }
    private var macName: String { store.selected?.name ?? "Mac" }
    private var musicPlaying: Bool { store.state.source == .music && !store.state.paused }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text("Screensavers"))
                    .font(KinroxFont.titleLarge(22))
                    .foregroundStyle(Palette.textPrimary)
                Text(
                    active.isActive
                        ? L10n.format("%@ is running on %@", active.title, macName)
                        : L10n.format("On %@", macName)
                )
                .font(KinroxFont.body)
                .foregroundStyle(Palette.textSecondary)
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                ForEach(choices, id: \.self) { kind in card(kind) }
            }
            if !context.isEmpty {
                Text(context)
                    .font(KinroxFont.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 16) {
                actionButton
                Text(footnote)
                    .font(KinroxFont.caption)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 36)
        .task(id: store.controlsEnabled) { store.requestScreensaverCatalog() }
    }

    private func card(_ kind: Screensaver) -> some View {
        let isChosen = kind == chosen
        let isRunning = kind == active
        return Button {
            selection = kind
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ScreensaverThumbnail(kind: kind).aspectRatio(16.0 / 9, contentMode: .fit)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.title).font(KinroxFont.bodyStrong)
                        .foregroundStyle(Palette.textPrimary)
                    Text(isRunning ? L10n.text("Active on Mac") : kind.tagline)
                        .font(KinroxFont.caption)
                        .foregroundStyle(isRunning ? Palette.online : Palette.textSecondary)
                        .lineLimit(2, reservesSpace: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.glass)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(
                        isChosen ? Palette.flame : Palette.strokeGlass, lineWidth: isChosen ? 2 : 1)
            )
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(kind.title)
        .accessibilityHint(kind.tagline)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var actionButton: some View {
        let stops = active.isActive && chosen == active
        let allowed =
            store.controlsEnabled
            && (stops ? store.supportsScreensavers : store.supportsScreensaversForCurrentMode)
        return Button {
            isSending = true
            store.setScreensaver(stops ? .off : chosen) { _ in isSending = false }
        } label: {
            HStack {
                if isSending { ProgressView().tint(Palette.textPrimary) }
                Text(
                    stops
                        ? L10n.text("Turn Off Screensaver") : L10n.format("Start %@", chosen.title)
                )
                .font(KinroxFont.title)
            }
            .foregroundStyle(Palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background {
                if stops {
                    Capsule().fill(Palette.glassStrong)
                } else {
                    Capsule().fill(Palette.emberDiagonal)
                }
            }
            .overlay(Capsule().strokeBorder(Palette.strokeGlass))
        }
        .buttonStyle(PressableStyle())
        .disabled(!allowed || isSending)
        .opacity(allowed ? 1 : 0.4)
    }

    var footnote: String {
        if musicPlaying && store.supportsScreensaverCatalog {
            return L10n.text("Music keeps playing; the visuals follow it.")
        }
        if active.isActive && store.state.hasMedia && store.state.source != .music {
            return L10n.text("The movie stays paused.")
        }
        return L10n.text("On Mac: Esc exits the screensaver.")
    }

    var context: String {
        if store.hasState && !store.supportsScreensaversForCurrentMode {
            return L10n.text("Update Kinrox on Mac to use screensavers.")
        }
        if store.state.screensavers == nil {
            return L10n.text("Update Kinrox on Mac for more screensavers.")
        }
        guard store.state.hasMedia, store.state.source != .music else { return "" }
        if active.isActive {
            return L10n.format(
                "%@ · Paused at %@", store.state.title,
                TimeFormat.elapsed(store.state.position, duration: store.state.duration))
        }
        return L10n.text("Starting pauses the movie. Your position is preserved.")
    }
}

/// Compact entry on the music remote: opens the picker, or shows what runs on the Mac.
struct MusicScreensaverEntry: View {
    @Bindable var store: RemoteAppModel
    @State private var showsPicker = false
    @State private var isStopping = false

    var body: some View {
        let active = store.state.screensaver ?? .off
        HStack(spacing: 10) {
            Button {
                showsPicker = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles.tv")
                    Text(
                        active.isActive
                            ? L10n.format(
                                "%@ is running on %@", active.title, store.selected?.name ?? "Mac")
                            : L10n.text("Screensavers")
                    )
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Palette.glass, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.hairline))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plainFullArea)
            if active.isActive {
                Button {
                    isStopping = true
                    store.setScreensaver(.off) { _ in isStopping = false }
                } label: {
                    // Frame and background inside the label, so the whole tile takes taps.
                    Text(L10n.text("Turn Off"))
                        .font(.system(size: 15, weight: .medium))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .background(Palette.glassStrong, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plainFullArea)
                .disabled(isStopping || !store.controlsEnabled)
            }
        }
        .disabled(!store.hasState)
        .opacity(store.supportsScreensaverCatalog || active.isActive ? 1 : 0.4)
        .task(id: store.controlsEnabled) { store.requestScreensaverCatalog() }
        .sheet(isPresented: $showsPicker) {
            NavigationStack {
                ScrollView {
                    ScreensaverControls(store: store).padding(.horizontal, 24)
                }
                .background(EmberBackdrop())
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text("Done")) { showsPicker = false }
                    }
                }
            }
            .presentationDetents([.large])
        }
    }
}
