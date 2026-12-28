import Foundation
import MusicCore

extension MusicViewModel {
    static let playlistThemes = ["#Cosmic", "#Harp", "#Psybient", "#Techno"]

    func expandLeftSection(_ section: LeftColumnSection) {
        dismissPopovers()
        leftSection = section
        leftFilterQuery = ""
        selectedPlaylistTheme = nil
        discoveredThemePlaylists = []
        clearPlaylistSearch()
        if section == .albums {
            openAlbumsOverview()
        }
        if section == .playlists { refreshPlaylistsIfStale() }
    }

    func collapseLeftSection() {
        leftSection = .home
        leftFilterQuery = ""
        selectedPlaylistTheme = nil
        discoveredThemePlaylists = []
        clearPlaylistSearch()
    }

    func openAlbumsOverview() {
        dismissPopovers()
        if statusMessage
            == L10n.text("Spotify only provides tracks for playlists you own or collaborate on.")
        {
            statusMessage = nil
        }
        isAlbumsOverview = true
        collectionFilterQuery = ""
        selection.select(source: .albums)
        if selection.albumID == nil {
            selection.select(
                albumID: catalog.albums.first { library.savedAlbumIDs.contains($0.id) }?.id)
        }
        persistSelection()
        refreshContents()
    }

    func toggleAlbumCardExpansion(_ albumID: String) {
        if expandedAlbumCardIDs.contains(albumID) {
            expandedAlbumCardIDs.remove(albumID)
        } else {
            expandedAlbumCardIDs.insert(albumID)
            loadSelection(albumID: albumID)
        }
    }

    var filteredLeftPlaylists: [MusicPlaylist] {
        var base = library.playlists
        switch playlistFilter {
        case .all:
            break
        case .mine:
            base = base.filter { $0.isEditable(by: library.userID) }
        case .subscribed:
            base = base.filter { !$0.isEditable(by: library.userID) }
        }
        if let theme = selectedPlaylistTheme {
            let keyword = theme.replacingOccurrences(of: "#", with: "").trimmingCharacters(
                in: .whitespacesAndNewlines)
            let localMatches = base.filter { $0.title.localizedStandardContains(keyword) }
            var combined = localMatches
            for remote in discoveredThemePlaylists
            where !combined.contains(where: { $0.id == remote.id }) {
                combined.append(library.playlist(id: remote.id) ?? remote)
            }
            base = combined.isEmpty ? base : combined
        }
        let filter = leftFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return base }
        return base.filter { $0.title.localizedStandardContains(filter) }
    }

    var filteredLeftArtists: [MusicArtist] {
        let filter = leftFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let artists = catalog.artists.filter { !$0.isVariousArtists }
        guard !filter.isEmpty else { return artists }
        return artists.filter { $0.name.localizedStandardContains(filter) }
    }

    var filteredLeftAlbums: [MusicAlbum] {
        let base =
            albumsFilterSavedOnly
            ? catalog.albums.filter { library.savedAlbumIDs.contains($0.id) }
            : catalog.albums
        let sorted = base.sorted {
            let lhs = sortAlbumsByArtist ? $0.artistNames : $0.title
            let rhs = sortAlbumsByArtist ? $1.artistNames : $1.title
            return lhs == rhs
                ? $0.year < $1.year : lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        let filter = leftFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedStandardContains(filter)
                || $0.artistNames.localizedStandardContains(filter)
        }
    }

    var overviewAlbums: [MusicAlbum] {
        let base =
            albumsFilterSavedOnly
            ? catalog.albums.filter { library.savedAlbumIDs.contains($0.id) }
            : catalog.albums
        let sorted = base.sorted {
            let lhs = sortAlbumsByArtist ? $0.artistNames : $0.title
            let rhs = sortAlbumsByArtist ? $1.artistNames : $1.title
            return lhs == rhs
                ? $0.year < $1.year : lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        let filter = collectionFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedStandardContains(filter)
                || $0.artistNames.localizedStandardContains(filter)
        }
    }

    func selectPlaylistTheme(_ theme: String?) {
        if selectedPlaylistTheme == theme {
            selectedPlaylistTheme = nil
            discoveredThemePlaylists = []
            return
        }
        selectedPlaylistTheme = theme
        discoveredThemePlaylists = []
        guard let theme, let store = store as? SpotifyLibraryStore else { return }
        let query = theme.replacingOccurrences(of: "#", with: "")
        Task { [weak self] in
            guard let self else { return }
            if let remote = try? await store.searchPlaylists(query),
                self.store === store, self.selectedPlaylistTheme == theme
            {
                self.discoveredThemePlaylists = remote
            }
        }
    }

    func openSimilar(
        forTrack track: MusicTrack? = nil,
        album: MusicAlbum? = nil,
        playlist: MusicPlaylist? = nil,
        artist: MusicArtist? = nil
    ) {
        let previousSeed = currentDiscoverySeed
        rememberDiscoverySeed(previousSeed)
        dismissPopovers()
        isAlbumsOverview = false
        collectionFilterQuery = ""
        discoverySeedAlbumID = nil
        discoverySeedPlaylistID = nil
        if let track {
            discoverySeedTrack = track
            discoverySeedArtist = track.artists.first
            discoverySeedTitle = "\(track.artistNames) — \(track.title)"
        } else if let album {
            let firstTrack = catalog.tracks(in: album).first
            discoverySeedTrack = firstTrack
            discoverySeedArtist = album.artists.first ?? firstTrack?.artists.first
            discoverySeedTitle = album.title
            if firstTrack == nil { discoverySeedAlbumID = album.id }
        } else if let playlist {
            let firstTrack = playlist.trackIDs.compactMap { catalog.track(id: $0) }.first
            discoverySeedTrack = firstTrack
            discoverySeedArtist = firstTrack?.artists.first
            discoverySeedTitle = playlist.title
            if firstTrack == nil, playlist.itemsAvailable { discoverySeedPlaylistID = playlist.id }
        } else if let artist {
            discoverySeedTrack = nil
            discoverySeedArtist = artist
            discoverySeedTitle = artist.name
        } else if let current = currentTrack {
            discoverySeedTrack = current
            discoverySeedArtist = current.artists.first
            discoverySeedTitle = "\(current.artistNames) — \(current.title)"
        } else {
            let fallback =
                catalog.tracks.first { library.likedTrackIDs.contains($0.id) }
                ?? catalog.tracks.first
            discoverySeedTrack = fallback
            discoverySeedArtist = fallback?.artists.first ?? catalog.artists.first
            discoverySeedTitle =
                fallback.map { "\($0.artistNames) — \($0.title)" }
                ?? L10n.text("Liked tracks")
        }
        if previousSeed != currentDiscoverySeed, !previousSeed.title.isEmpty,
            discoverySeedHistory.last != previousSeed
        {
            discoverySeedHistory.append(previousSeed)
            discoverySeedHistory = Array(discoverySeedHistory.suffix(10))
            pruneDiscoverySeedHistory()
        }
        discoverySnapshot = nil
        discoverySelectedGenre = nil
        selection.select(source: .similar)
        persistSelection()
        refreshDiscovery()
    }

    func setDiscoveryMode(_ mode: MusicDiscoveryMode) {
        guard discoveryMode != mode else { return }
        discoveryMode = mode
        refreshDiscovery()
    }

    func setDiscoveryGenre(_ genre: String?) {
        discoverySelectedGenre = discoverySelectedGenre == genre ? nil : genre
        refreshDiscovery()
    }

    func toggleDiscoveryHideLiked() {
        discoveryHideLiked.toggle()
        refreshDiscovery()
    }

    func addTracksToQueue(_ tracks: [MusicTrack], before destination: UUID? = nil) {
        let playable = tracks.filter { $0.isPlayable != false }
        guard !playable.isEmpty else { return }
        editQueue { _ = $0.insert(playable, before: destination) }
    }

    func insertTrackInQueue(trackID: String, before destination: UUID? = nil) {
        guard let track = catalog.track(id: trackID) else { return }
        addTracksToQueue([track], before: destination)
    }

    func insertAlbumInQueue(_ album: MusicAlbum, before destination: UUID? = nil) {
        let tracks = catalog.tracks(in: album)
        if !tracks.isEmpty,
            !(store is SpotifyLibraryStore) || tracks.count >= album.totalTrackCount
        {
            addTracksToQueue(tracks, before: destination)
            return
        }
        guard let store = store as? SpotifyLibraryStore else {
            addTracksToQueue(tracks, before: destination)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await store.loadAlbum(album.id)
                guard self.store === store else { return }
                self.catalog = store.catalog
                if let loaded = self.catalog.album(id: album.id) {
                    self.addTracksToQueue(self.catalog.tracks(in: loaded), before: destination)
                }
            } catch is CancellationError {} catch {
                self.statusMessage = SpotifyStatus.message(error)
            }
        }
    }

    func insertPlaylistInQueue(_ playlist: MusicPlaylist, before destination: UUID? = nil) {
        let resolved = library.playlist(id: playlist.id) ?? playlist
        let existing = resolved.trackIDs.compactMap { catalog.track(id: $0) }
        if !existing.isEmpty, !(store is SpotifyLibraryStore) {
            addTracksToQueue(existing, before: destination)
            return
        }
        guard let store = store as? SpotifyLibraryStore else {
            addTracksToQueue(existing, before: destination)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await store.ensurePlaylistLoaded(playlist.id)
                guard self.store === store else { return }
                self.catalog = store.catalog
                self.library = store.library
                let updated = self.library.playlist(id: playlist.id) ?? resolved
                let tracks = updated.trackIDs.compactMap { self.catalog.track(id: $0) }
                self.addTracksToQueue(tracks, before: destination)
            } catch is CancellationError {} catch {
                if self.store === store {
                    self.catalog = store.catalog
                    self.library = store.library
                    self.statusMessage = SpotifyStatus.message(error)
                }
            }
        }
    }

    /// Resolves a dragged playlist across saved, browsed, theme and current catalog search rows.
    func droppablePlaylist(id: String) -> MusicPlaylist? {
        library.playlist(id: id)
            ?? discoveredThemePlaylists.first(where: { $0.id == id })
            ?? remotePlaylistMatches.first(where: { $0.id == id })
    }

    @discardableResult
    func handleDiscoveryDrop(_ payload: String) -> Bool {
        if payload.hasPrefix("track:"),
            let track = catalog.track(id: String(payload.dropFirst(6)))
        {
            openSimilar(forTrack: track)
        } else if payload.hasPrefix("album:"),
            let album = catalog.album(id: String(payload.dropFirst(6)))
        {
            openSimilar(album: album)
        } else if payload.hasPrefix("playlist:"),
            let playlist = droppablePlaylist(id: String(payload.dropFirst(9)))
        {
            openSimilar(playlist: playlist)
        } else if let id = UUID(uuidString: payload),
            let item = queue.items.first(where: { $0.id == id })
        {
            openSimilar(forTrack: item.track)
        } else {
            return false
        }
        return true
    }

    @discardableResult
    func handleQueueDrop(_ payload: String, before destination: UUID? = nil) -> Bool {
        if payload.hasPrefix("track:") {
            insertTrackInQueue(trackID: String(payload.dropFirst(6)), before: destination)
            return true
        }
        if payload.hasPrefix("album:") {
            guard let album = catalog.album(id: String(payload.dropFirst(6))) else { return false }
            insertAlbumInQueue(album, before: destination)
            return true
        }
        if payload.hasPrefix("playlist:") {
            guard let playlist = droppablePlaylist(id: String(payload.dropFirst(9))) else {
                return false
            }
            insertPlaylistInQueue(playlist, before: destination)
            return true
        }
        if let sourceID = UUID(uuidString: payload) {
            guard queue.upcoming.contains(where: { $0.id == sourceID }) else { return false }
            moveQueue(sourceID, before: destination)
            return true
        }
        return false
    }

    func moveQueueOffset(_ id: UUID, by delta: Int) {
        editQueue { _ = $0.moveOffset(id, by: delta) }
    }
    func clearManualQueue() { editQueue { $0.clearManual() } }

}
