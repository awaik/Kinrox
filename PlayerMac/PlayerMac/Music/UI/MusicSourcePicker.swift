import MusicCore
import SwiftUI

struct MusicSourcePicker: View {
    @Bindable var model: MusicViewModel
    var body: some View {
        HStack(spacing: 8) {
            Picker(
                L10n.text("Library"),
                selection: Binding(
                    get: { model.selection.source },
                    set: { source in
                        if case .albums = source {
                            model.openAlbumsOverview()
                        } else if source == .similar {
                            model.openSimilar()
                        } else {
                            model.select(source)
                        }
                    })
            ) {
                Text(L10n.text("Similar & discovery")).tag(MusicSource.similar)
                Text(L10n.text("Liked tracks")).tag(MusicSource.liked)
                Text(L10n.text("All albums")).tag(MusicSource.albums)
                Text(L10n.text("Queue")).tag(MusicSource.queue)
                ForEach(model.library.playlists) { Text($0.title).tag(MusicSource.playlist($0.id)) }
                if case .playlist(let id) = model.selection.source,
                    let browsed = model.library.browsedPlaylists.first(where: { $0.id == id })
                {
                    Text(browsed.title).tag(MusicSource.playlist(id))
                }
                ForEach(model.catalog.artists.filter { !$0.isVariousArtists }) {
                    Text($0.name).tag(MusicSource.artist($0.id))
                }
                if !model.query.isEmpty { Text(model.query).tag(MusicSource.search(model.query)) }
            }.labelsHidden().pickerStyle(.menu).controlSize(.large)
            if model.selection.source == .albums && !model.isAlbumsOverview {
                Button {
                    model.openAlbumsOverview()
                } label: {
                    Text(L10n.text("All albums"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.flame)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Palette.glassStrong, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plainFullArea)
            }
        }
        .padding(8)
    }
}

extension MusicArtist {
    /// Spotify's placeholder credit for compilations; not a real artist to browse.
    var isVariousArtists: Bool {
        name.compare("Various Artists", options: [.caseInsensitive, .diacriticInsensitive])
            == .orderedSame
    }
}
