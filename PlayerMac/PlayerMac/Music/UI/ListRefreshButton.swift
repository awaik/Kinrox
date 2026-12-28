import SwiftUI

/// Figma 377:319: a small refresh arrow beside a Spotify list title.
struct ListRefreshButton: View {
    let isRefreshing: Bool
    let isEnabled: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if isRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(
                            isHovered && isEnabled ? Palette.textPrimary : Palette.textTertiary)
                }
            }
            .frame(width: 22, height: 22)
            .background(
                isHovered && isEnabled && !isRefreshing ? Palette.glassStrong : .clear,
                in: RoundedRectangle(cornerRadius: 6)
            )
            .hoverHelp(L10n.text("Refresh list"), active: isHovered)
        }
        .buttonStyle(.plainFullArea)
        .disabled(!isEnabled || isRefreshing)
        .onHover { isHovered = $0 }
        .accessibilityLabel(L10n.text("Refresh list"))
    }
}

/// Reads the model in its own body, so a refresh does not redraw the surrounding column.
struct LibraryListRefreshButton: View {
    let model: MusicViewModel
    let list: MusicLibraryList

    var body: some View {
        ListRefreshButton(
            isRefreshing: model.isRefreshingList(list), isEnabled: model.canRefreshLists
        ) {
            model.refreshList(list)
        }
    }
}

/// The button for the collection shown in the center column, when it is a Spotify list.
struct CollectionRefreshButton: View {
    let model: MusicViewModel

    var body: some View {
        if model.selection.albumID == nil {
            switch model.selection.source {
            case .liked: LibraryListRefreshButton(model: model, list: .liked)
            case .playlist:
                ListRefreshButton(
                    isRefreshing: model.isRefreshingOpenPlaylist, isEnabled: model.canRefreshLists,
                    action: model.refreshOpenPlaylist)
            default: EmptyView()
            }
        }
    }
}
