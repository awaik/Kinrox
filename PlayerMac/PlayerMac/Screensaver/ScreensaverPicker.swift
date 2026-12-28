import RemoteProtocol
import SwiftUI

/// Popover listing every screensaver with its real still frame; a click starts it.
struct ScreensaverPicker: View {
    var current: Screensaver = .off
    let start: (Screensaver) -> Void

    private let columns = Array(repeating: GridItem(.fixed(196), spacing: 14), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text("Screensavers")).font(KinroxFont.title)
                    .foregroundStyle(Palette.textPrimary)
                Text(L10n.text("Visuals move with the music playing in Kinrox."))
                    .font(KinroxFont.caption).foregroundStyle(Palette.textSecondary)
            }
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Screensaver.catalog, id: \.self) { kind in card(kind) }
            }
            Text(L10n.text("Esc exits. A playing movie pauses; music keeps playing."))
                .font(KinroxFont.caption).foregroundStyle(Palette.textTertiary)
        }
        .padding(18)
        .frame(width: 18 * 2 + 196 * 3 + 14 * 2)
        .background(Palette.elevated)
        .preferredColorScheme(.dark)
    }

    private func card(_ kind: Screensaver) -> some View {
        Button {
            start(kind)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ScreensaverThumbnail(kind: kind)
                    .frame(width: 196, height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(
                                kind == current ? Palette.flame : Palette.strokeGlass,
                                lineWidth: kind == current ? 2 : 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(KinroxFont.bodyStrong)
                        .foregroundStyle(Palette.textPrimary)
                    Text(kind.tagline).font(KinroxFont.caption)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScreensaverCardStyle())
        .accessibilityLabel(L10n.format("Start %@", kind.title))
        .accessibilityHint(kind.tagline)
        .accessibilityIdentifier("screensaver-\(kind.rawValue)")
    }
}

private struct ScreensaverCardStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(6)
            .background(
                hovering || configuration.isPressed ? Palette.glassStrong : .clear,
                in: RoundedRectangle(cornerRadius: 14)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .onHover { hovering = $0 }
    }
}

/// Opens the picker in a popover; used by the video controls, Home and the Spotify deck.
struct ScreensaverPickerPopover: ViewModifier {
    @Binding var isPresented: Bool
    let current: Screensaver
    let start: (Screensaver) -> Void

    func body(content: Content) -> some View {
        content.popover(isPresented: $isPresented, arrowEdge: .top) {
            ScreensaverPicker(current: current) { kind in
                isPresented = false
                // Let the popover close before the screensaver covers the window.
                Task { @MainActor in start(kind) }
            }
            .popoverContent()
        }
    }
}

extension View {
    func screensaverPicker(
        isPresented: Binding<Bool>, current: Screensaver, start: @escaping (Screensaver) -> Void
    ) -> some View {
        modifier(ScreensaverPickerPopover(isPresented: isPresented, current: current, start: start))
    }
}
