import SwiftUI

struct HomeTitlebarControls: View {
    /// Width of the 30 pt screensaver button plus the 8 pt HStack spacing next to it.
    static let screensaverButtonSlot: CGFloat = 38
    static let remoteSlot: CGFloat = 118

    static func searchBudget(for budget: CGFloat) -> CGFloat {
        max(0, budget - screensaverButtonSlot)
    }

    static func usesIconOnly(budget: CGFloat, iconOnly: Bool) -> Bool {
        iconOnly || searchBudget(for: budget) < 160
    }

    static func showsFullRemote(budget: CGFloat) -> Bool {
        searchBudget(for: budget) >= 360
    }

    static func searchFieldWidth(for budget: CGFloat) -> CGFloat {
        let available = searchBudget(for: budget)
        return min(296, max(0, available - (available >= 360 ? remoteSlot : 0)))
    }

    @Bindable var session: PlayerSession
    let budget: CGFloat
    let iconOnly: Bool
    let connect: () -> Void
    @State private var showsScreensavers = false

    var body: some View {
        HStack(spacing: 8) {
            screensaverButton
            if Self.usesIconOnly(budget: budget, iconOnly: iconOnly) {
                Button {
                    if session.isHomeSearchShown {
                        session.leaveHomeSearch()
                    } else {
                        session.focusHomeSearch()
                    }
                } label: {
                    TitlebarIconLabel(systemName: "magnifyingglass")
                }
                .buttonStyle(.plainFullArea)
                .accessibilityLabel(L10n.text("Search Library"))
                remoteIndicator(compact: true)
            } else {
                HomeSearchField(session: session, inline: false)
                    .frame(width: Self.searchFieldWidth(for: budget))
                if Self.showsFullRemote(budget: budget) { remoteIndicator(compact: false) }
            }
        }
    }

    private var screensaverButton: some View {
        Button {
            showsScreensavers.toggle()
        } label: {
            TitlebarIconLabel(systemName: "sparkles.tv", isActive: showsScreensavers)
        }
        .buttonStyle(.plainFullArea)
        .help(L10n.text("Screensavers"))
        .accessibilityLabel(L10n.text("Screensavers"))
        .accessibilityIdentifier("home-screensaver-button")
        .screensaverPicker(
            isPresented: $showsScreensavers, current: session.model?.screensaver ?? .off
        ) { session.startScreensaver($0) }
    }

    @ViewBuilder
    private func remoteIndicator(compact: Bool) -> some View {
        if let remote = session.remote {
            Button(action: connect) {
                HStack(spacing: 6) {
                    Circle().fill(remote.isOnline ? Palette.online : Palette.textTertiary)
                        .frame(width: 6, height: 6)
                    if compact {
                        Image(systemName: "iphone")
                    } else {
                        Text(L10n.text("Remote")).lineLimit(1)
                    }
                }
                .font(KinroxFont.caption)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Palette.glass, in: Capsule())
            }
            .buttonStyle(.plainFullArea)
            .help(L10n.text("Connect iPhone"))
            .accessibilityLabel(L10n.text("Connect iPhone"))
        }
    }
}

struct HomeSearchField: View {
    @Bindable var session: PlayerSession
    let inline: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary)
            TextField(
                L10n.text("Search movies, series, tracks, and genres"),
                text: $session.homeFilter.query
            )
            .textFieldStyle(.plain)
            .focused($focused)
            .accessibilityIdentifier("home-search-field")
            if !session.homeFilter.query.isEmpty {
                Button {
                    session.homeFilter.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plainFullArea)
                .accessibilityLabel(L10n.text("Clear Search"))
            }
            if !inline { Text("⌘F").foregroundStyle(Palette.textTertiary) }
        }
        .font(KinroxFont.caption)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Palette.glass, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
        .onAppear {
            if inline { focused = session.isHomeSearchShown }
        }
        .onChange(of: session.searchFocusRequest) { _, _ in focused = true }
        .onChange(of: focused) { _, focus in session.isHomeSearchFocused = focus }
        .onChange(of: session.isHomeSearchFocused) { _, focus in if !focus { focused = false } }
        .onDisappear { if focused { session.isHomeSearchFocused = false } }
    }
}

/// Icon label for titlebar buttons. The whole 30-point square takes clicks; a plain
/// button otherwise responds only where the glyph has drawn pixels.
struct TitlebarIconLabel: View {
    let systemName: String
    var isActive = false
    @State private var isHovering = false

    var body: some View {
        Image(systemName: systemName)
            .frame(width: 30, height: 30)
            .background(
                isHovering || isActive ? Palette.glassStrong : .clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onHover { isHovering = $0 }
    }
}
