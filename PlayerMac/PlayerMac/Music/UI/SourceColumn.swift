import MusicCore
import SwiftUI

struct SourceColumn: View {
    @Bindable var model: MusicViewModel
    @State private var hoveredRow = MusicRowHoverState()

    var body: some View {
        VStack(spacing: 0) {
            if model.leftSection != .home {
                expandedHeader
                Rectangle().fill(Palette.hairline).frame(height: 1)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    switch model.leftSection {
                    case .home: homeContent
                    case .playlists:
                        ForEach(model.filteredLeftPlaylists) { playlistRow($0) }
                        remotePlaylistRows
                    case .artists:
                        ForEach(model.filteredLeftArtists) { artistRow($0) }
                    case .albums:
                        ForEach(model.filteredLeftAlbums) { albumRow($0) }
                    }
                }.padding(.horizontal, 8).padding(.vertical, 10)
            }
        }
        .font(.system(size: 13)).foregroundStyle(Palette.textPrimary).background(Palette.canvas)
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.text("Library"))
    }

    private var expandedHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.collapseLeftSection()
            } label: {
                HStack(spacing: 6) {
                    Text(L10n.text("‹ Back to library"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.flame)
                    Spacer(minLength: 4)
                    Text("Esc").font(KinroxFont.monoDigits(10)).foregroundStyle(
                        Palette.textTertiary)
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Palette.glassStrong, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.strokeGlass))
                .contentShape(Rectangle())
            }.buttonStyle(.plainFullArea)

            HStack(spacing: 6) {
                Text(expandedSectionTitle)
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 4)
                Text(expandedSectionCount.formatted())
                    .font(KinroxFont.monoDigits(11)).foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Palette.glass, in: Capsule())
                if let list = expandedSectionList {
                    LibraryListRefreshButton(model: model, list: list)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(
                    Palette.textTertiary)
                TextField(L10n.text("Search"), text: $model.leftFilterQuery)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .onChange(of: model.leftFilterQuery) { _, _ in model.searchPlaylists() }
                if !model.leftFilterQuery.isEmpty {
                    Button {
                        model.leftFilterQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                            .foregroundStyle(Palette.textTertiary)
                    }.buttonStyle(.plainFullArea).accessibilityLabel(L10n.text("Clear search"))
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(Palette.glass, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.strokeGlass))

            if model.leftSection == .playlists {
                playlistFilters
            } else if model.leftSection == .albums {
                albumFilters
            }
        }
        .padding(10).background(Palette.elevated.opacity(0.6))
    }

    private var playlistFilters: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                filterPill(title: L10n.text("All"), active: model.playlistFilter == .all) {
                    model.playlistFilter = .all
                }
                filterPill(title: L10n.text("Mine"), active: model.playlistFilter == .mine) {
                    model.playlistFilter = .mine
                }
                filterPill(
                    title: L10n.text("Subscribed"), active: model.playlistFilter == .subscribed
                ) {
                    model.playlistFilter = .subscribed
                }
            }
            Text(L10n.text("Themes")).font(.system(size: 9, weight: .semibold)).tracking(0.7)
                .textCase(.uppercase).foregroundStyle(Palette.textTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(MusicViewModel.playlistThemes, id: \.self) { theme in
                        let selected = model.selectedPlaylistTheme == theme
                        Button {
                            model.selectPlaylistTheme(theme)
                        } label: {
                            Text(theme).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(selected ? Palette.flame : Palette.textSecondary)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(
                                    selected ? Palette.ember.opacity(0.18) : Palette.glass,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        selected ? Palette.ember.opacity(0.5) : Palette.hairline))
                        }.buttonStyle(.plainFullArea)
                    }
                }
            }
        }
    }

    private var albumFilters: some View {
        HStack(spacing: 4) {
            filterPill(title: L10n.text("Saved"), active: model.albumsFilterSavedOnly) {
                model.albumsFilterSavedOnly = true
            }
            filterPill(title: L10n.text("All"), active: !model.albumsFilterSavedOnly) {
                model.albumsFilterSavedOnly = false
            }
            Spacer(minLength: 4)
            Button {
                model.sortAlbumsByArtist.toggle()
            } label: {
                Text(model.sortAlbumsByArtist ? L10n.text("By artist") : L10n.text("By title"))
                    .font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
            }.buttonStyle(.plainFullArea)
        }
    }

    private func filterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View
    {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Palette.textPrimary : Palette.textSecondary)
                .padding(.horizontal, 8).frame(height: 24)
                .background(
                    active ? Palette.glassStrong : Palette.glass,
                    in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plainFullArea)
    }

    @ViewBuilder
    private var homeContent: some View {
        if !model.query.isEmpty {
            heading(L10n.text("Search"))
            row(
                .search(model.query), title: model.query, symbol: "magnifyingglass",
                count: model.contents.tracks.count)
        }
        heading(L10n.text("Library"))
        row(
            .similar, title: L10n.text("Similar & discovery"), symbol: "sparkles",
            count: nil, accent: true
        ) {
            model.focusedColumn = .source
            model.openSimilar()
        }
        row(
            .liked, title: L10n.text("Liked tracks"), symbol: "checkmark.circle.fill",
            count: model.library.likedTrackIDs.count)
        HStack(spacing: 4) {
            Button {
                model.focusedColumn = .source
                model.openAlbumsOverview()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "opticaldisc").frame(width: 14)
                    Text(L10n.text("All albums")).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(model.library.savedAlbumIDs.count.formatted())
                        .monospacedDigit().foregroundStyle(Palette.textTertiary)
                }
                .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plainFullArea)
            .accessibilityAddTraits(
                model.selection.source == .albums && model.isAlbumsOverview ? .isSelected : [])
            LibraryListRefreshButton(model: model, list: .albums)
            Button {
                model.expandLeftSection(.albums)
            } label: {
                Text(L10n.text("Show all  →")).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.flame).padding(.horizontal, 6).frame(height: 24)
                    .contentShape(Rectangle())
            }.buttonStyle(.plainFullArea)
        }
        .background(
            model.selection.source == .albums && model.isAlbumsOverview
                ? Palette.glassStrong : .clear,
            in: RoundedRectangle(cornerRadius: 6))

        sectionHeader(
            L10n.text("Playlists"), count: model.library.playlists.count, list: .playlists
        ) {
            model.expandLeftSection(.playlists)
        }
        ForEach(model.library.playlists.prefix(6)) { playlistRow($0) }

        sectionHeader(
            L10n.text("Artists"),
            count: model.catalog.artists.filter { !$0.isVariousArtists }.count, list: .artists
        ) {
            model.expandLeftSection(.artists)
        }
        ForEach(model.catalog.artists.filter { !$0.isVariousArtists }.prefix(6)) {
            artistRow($0)
        }
    }

    private func albumRow(_ album: MusicAlbum) -> some View {
        HStack(spacing: 6) {
            Button {
                model.focusedColumn = .albums
                model.selectAlbum(album.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title).lineLimit(1).fontWeight(.medium)
                        .foregroundStyle(
                            model.selection.albumID == album.id
                                ? Palette.flame : Palette.textPrimary)
                    Text("\(album.artistNames) · \(album.year)").font(.system(size: 11))
                        .foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
                .contentShape(Rectangle())
            }.buttonStyle(.plainFullArea)
            Button {
                model.insertAlbumInQueue(album)
            } label: {
                Image(systemName: "plus.circle").font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary).frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .hoverHelp(
                        L10n.text("Add to queue"), active: hoveredRow.id == "album:" + album.id)
            }.buttonStyle(.plainFullArea).accessibilityLabel(L10n.text("Add to queue"))
        }
        .padding(.horizontal, 10)
        .background(
            model.selection.albumID == album.id && !model.isAlbumsOverview
                ? Palette.glassStrong : .clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .onHover { hoveredRow.update("album:" + album.id, hovering: $0) }
        .draggable("album:\(album.id)")
        .contextMenu {
            Button(L10n.text("Play album")) { model.playAlbum(album) }
            Button(L10n.text("Add to queue")) { model.insertAlbumInQueue(album) }
            Button(L10n.text("Similar")) { model.openSimilar(album: album) }
            Divider()
            SpotifyContentLink(kind: "album", id: album.id)
        }
    }

    @ViewBuilder
    private var remotePlaylistRows: some View {
        let matches = model.remotePlaylistMatches
        if !matches.isEmpty {
            heading("Spotify")
            ForEach(matches) { playlistRow($0) }
        } else if let error = model.visiblePlaylistSearchError {
            heading("Spotify")
            VStack(alignment: .leading, spacing: 6) {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.textSecondary)
                Button(L10n.text("Retry"), action: model.retryPlaylistSearch)
                    .buttonStyle(.plainFullArea).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.flame)
            }.padding(.horizontal, 10).padding(.vertical, 4)
        } else if model.showsNoPlaylistResults {
            Text(L10n.text("No results")).foregroundStyle(Palette.textSecondary).padding(10)
        }
        if model.showsSpotifyOwnedPlaylistNote {
            Text(
                L10n.text(
                    "Playlists made by Spotify don’t appear here: Spotify doesn’t share them with other apps."
                )
            )
            .font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
            .padding(.horizontal, 10).padding(.top, 10)
        }
    }

    private func playlistRow(_ playlist: MusicPlaylist) -> some View {
        let selected = model.selection.source == .playlist(playlist.id)
        return HStack(spacing: 4) {
            Button {
                model.focusedColumn = .source
                model.select(.playlist(playlist.id))
            } label: {
                HStack(spacing: 8) {
                    Image(
                        systemName: playlist.isEditable(by: model.library.userID)
                            ? "music.note.list" : "dot.radiowaves.left.and.right"
                    )
                    .font(.system(size: 11)).foregroundStyle(Palette.textTertiary).frame(width: 14)
                    Text(playlist.title).lineLimit(1)
                    Spacer(minLength: 4)
                    if tracksReadable(playlist) {
                        Text(
                            model.isPlaylistMembershipKnown(playlist) || !playlist.trackIDs.isEmpty
                                ? playlist.trackIDs.count.formatted() : "—"
                        )
                        .monospacedDigit().foregroundStyle(Palette.textTertiary)
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 9))
                            .foregroundStyle(Palette.textTertiary)
                            .hoverHelp(
                                L10n.text(
                                    "Spotify only provides tracks for playlists you own or collaborate on."
                                ),
                                active: hoveredRow.id == "playlist:" + playlist.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 30)
                .contentShape(Rectangle())
            }.buttonStyle(.plainFullArea).accessibilityAddTraits(selected ? .isSelected : [])

            Button {
                model.insertPlaylistInQueue(playlist)
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary).frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .hoverHelp(
                        playlist.itemsAvailable
                            ? L10n.text("Add to queue")
                            : L10n.text(
                                "Spotify only provides tracks for playlists you own or collaborate on."
                            ),
                        active: hoveredRow.id == "playlist:" + playlist.id)
            }
            .buttonStyle(.plainFullArea)
            .disabled(!playlist.itemsAvailable)
            .accessibilityLabel(L10n.text("Add to queue"))
        }
        .padding(.horizontal, 10)
        .background(selected ? Palette.glassStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hoveredRow.update("playlist:" + playlist.id, hovering: $0) }
        .draggable("playlist:\(playlist.id)")
        .contextMenu {
            Button(L10n.text("Add to queue")) { model.insertPlaylistInQueue(playlist) }
                .disabled(!playlist.itemsAvailable)
            Button(L10n.text("Similar")) { model.openSimilar(playlist: playlist) }
            Divider()
            SpotifyContentLink(kind: "playlist", id: playlist.id)
        }
    }

    /// Spotify returns tracks only for playlists the user owns or collaborates on.
    private func tracksReadable(_ playlist: MusicPlaylist) -> Bool {
        playlist.itemsAvailable
            && (playlist.isEditable(by: model.library.userID) || !playlist.trackIDs.isEmpty)
    }

    private func artistRow(_ artist: MusicArtist) -> some View {
        HStack(spacing: 4) {
            Button {
                model.focusedColumn = .source
                model.select(.artist(artist.id))
            } label: {
                Text(artist.name).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 30)
                    .contentShape(Rectangle())
            }.buttonStyle(.plainFullArea)
            MusicHeart(
                liked: model.library.followedArtistIDs.contains(artist.id), title: artist.name
            ) {
                model.toggleArtist(artist)
            }.disabled(!model.canMutate)
        }
        .padding(.horizontal, 10)
        .background(
            model.selection.source == .artist(artist.id) ? Palette.glassStrong : .clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .contextMenu {
            Button(L10n.text("Similar")) { model.openSimilar(artist: artist) }
            Divider()
            SpotifyContentLink(kind: "artist", id: artist.id)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.8).textCase(.uppercase)
            .foregroundStyle(Palette.textTertiary).padding(.top, 16).padding(.bottom, 6)
            .padding(.leading, 10)
    }

    private func sectionHeader(
        _ title: String, count: Int, list: MusicLibraryList, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10, weight: .semibold)).tracking(0.8).textCase(
                .uppercase
            )
            .foregroundStyle(Palette.textTertiary)
            Text(count.formatted()).font(KinroxFont.monoDigits(10)).foregroundStyle(
                Palette.textTertiary)
            LibraryListRefreshButton(model: model, list: list)
            Spacer(minLength: 4)
            Button(action: action) {
                Text(L10n.text("Show all  →")).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.flame).contentShape(Rectangle())
            }.buttonStyle(.plainFullArea)
        }
        .padding(.top, 18).padding(.bottom, 6).padding(.horizontal, 10)
    }

    private func row(
        _ source: MusicSource, title: String, symbol: String? = nil, count: Int?,
        accent: Bool = false, customAction: (() -> Void)? = nil
    ) -> some View {
        let isSelected =
            model.selection.source == source && (source != .albums || !model.isAlbumsOverview)
        return Button {
            if let customAction {
                customAction()
            } else {
                model.focusedColumn = .source
                model.select(source)
            }
        } label: {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(accent ? Palette.flame : Palette.textSecondary)
                        .frame(width: 14)
                }
                Text(title).lineLimit(1)
                    .foregroundStyle(accent && isSelected ? Palette.flame : Palette.textPrimary)
                Spacer(minLength: 4)
                if let count {
                    Text(count.formatted()).monospacedDigit().foregroundStyle(
                        Palette.textTertiary)
                }
            }
            .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
            .background(
                isSelected ? Palette.glassStrong : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plainFullArea).accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var expandedSectionTitle: String {
        switch model.leftSection {
        case .home: L10n.text("Library")
        case .playlists: L10n.text("Playlists")
        case .artists: L10n.text("Artists")
        case .albums: L10n.text("Albums")
        }
    }

    private var expandedSectionList: MusicLibraryList? {
        switch model.leftSection {
        case .home: nil
        case .playlists: .playlists
        case .artists: .artists
        case .albums: .albums
        }
    }

    private var expandedSectionCount: Int {
        switch model.leftSection {
        case .home: 0
        case .playlists: model.filteredLeftPlaylists.count
        case .artists: model.filteredLeftArtists.count
        case .albums: model.filteredLeftAlbums.count
        }
    }
}
