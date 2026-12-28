import MusicCore
import SwiftUI

/// A row's "Artist · Album" subtitle where each name is a link: one click opens that
/// artist or album in the library (owner request 2026-12-10). The rest of the row keeps
/// its own clicks, so only the names themselves take the pointer.
struct TrackRowLinks: View {
    @Bindable var model: MusicViewModel
    let track: MusicTrack
    var showsAlbum = true

    var body: some View {
        HStack(spacing: 0) {
            if track.artists.isEmpty {
                Text(track.artistNames)
            } else {
                ForEach(Array(track.artists.enumerated()), id: \.offset) { index, artist in
                    if index > 0 { Text(", ") }
                    TrackRowLink(title: artist.name, hint: L10n.text("Go to artist")) {
                        model.navigateToArtist(artist)
                    }
                    .disabled(artist.id.isEmpty)
                }
            }
            if showsAlbum, !track.albumTitle.isEmpty {
                Text(" · ")
                TrackRowLink(title: track.albumTitle, hint: L10n.text("Go to album")) {
                    model.navigateToAlbum(albumID: track.albumID, trackID: track.id)
                }
                .disabled(track.albumID.isEmpty)
                .layoutPriority(-1)
            }
        }
        .lineLimit(1)
    }
}

private struct TrackRowLink: View {
    let title: String
    let hint: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        let active = hovered && isEnabled
        Button(action: action) {
            Text(title)
                .underline(active)
                .foregroundStyle(active ? Palette.textPrimary : Palette.textSecondary)
                .lineLimit(1)
        }
        .buttonStyle(.plainFullArea)
        .onHover { hovered = $0 }
        .accessibilityHint(hint)
    }
}
