import Foundation
import MusicCore

extension MusicViewModel {
    func syncPinnedPlaylist() {
        guard let spotify = store as? SpotifyLibraryStore else { return }
        if case .playlist(let id) = selection.source {
            spotify.pinnedPlaylistID = id
        } else {
            spotify.pinnedPlaylistID = nil
        }
    }

    func isPlaylistMembershipKnown(_ playlist: MusicPlaylist) -> Bool {
        guard let store = store as? SpotifyLibraryStore else { return true }
        return store.isPlaylistComplete(playlist.id)
    }

    /// Re-reads the open playlist; unchanged ones cost a single metadata request.
    func reloadOpenPlaylist() {
        guard case .playlist(let id) = selection.source, selection.albumID == nil else { return }
        loadSelection(playlistID: id)
    }

    /// Picks up playlist changes made in Spotify while Kinrox was already running.
    /// The first load belongs to `syncLibrary`; this only rechecks a list loaded before.
    func refreshPlaylistsIfStale() {
        guard let store = store as? SpotifyLibraryStore, store.isConnected, !store.isRestoring,
            !isRefreshing, playlistRefreshTask == nil, store.resources["playlists"] != nil,
            !store.fresh("playlists") || store.hasIncompleteEditablePlaylists
        else { return }
        let detailVersionsBefore = store.playlistDetailVersions
        playlistRefreshTask = Task { [weak self] in
            // The shown list stays valid on failure; the next visit or ⌘R tries again.
            let succeeded: Bool
            do {
                try await store.refreshPlaylists()
                succeeded = true
            } catch {
                succeeded = false
            }
            guard let self, self.store === store, !Task.isCancelled else { return }
            self.playlistRefreshTask = nil
            if succeeded {
                _ = self.reloadOpenPlaylistIfNeeded(
                    ifUnchangedSince: detailVersionsBefore, in: store, recordError: false)
            }
        }
    }

    var playlistSearchQuery: String {
        leftFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var allowsRemotePlaylistSearch: Bool {
        leftSection == .playlists && playlistFilter == .all
    }

    /// Spotify catalog matches for the current query that are not already listed from the library.
    var remotePlaylistMatches: [MusicPlaylist] {
        let query = playlistSearchQuery
        guard allowsRemotePlaylistSearch, !query.isEmpty, foundPlaylistsQuery == query else {
            return []
        }
        let listed = Set(filteredLeftPlaylists.map(\.id))
        let saved = Set(library.playlists.map(\.id))
        return
            foundPlaylists
            .filter { !listed.contains($0.id) && !saved.contains($0.id) }
            .map { library.playlist(id: $0.id) ?? $0 }
    }

    /// Spotify leaves its own playlists out of both the library and the search it gives other
    /// apps (Web API change of 2024-11-27), so a missing one needs an explanation.
    var showsSpotifyOwnedPlaylistNote: Bool {
        allowsRemotePlaylistSearch && !playlistSearchQuery.isEmpty
            && (store as? SpotifyLibraryStore)?.isConnected == true
    }

    var visiblePlaylistSearchError: String? {
        guard allowsRemotePlaylistSearch, !playlistSearchQuery.isEmpty else { return nil }
        return playlistSearchError
    }

    /// True once the library and any applicable Spotify search both have nothing for the query.
    var showsNoPlaylistResults: Bool {
        let query = playlistSearchQuery
        let searched =
            !(store is SpotifyLibraryStore) || !allowsRemotePlaylistSearch
            || foundPlaylistsQuery == query
        return !query.isEmpty && searched && visiblePlaylistSearchError == nil
            && filteredLeftPlaylists.isEmpty && remotePlaylistMatches.isEmpty
    }

    func searchPlaylists(immediate: Bool = false) {
        playlistSearchTask?.cancel()
        playlistSearchTask = nil
        let query = playlistSearchQuery
        guard leftSection == .playlists, !query.isEmpty,
            let store = store as? SpotifyLibraryStore, store.isConnected
        else {
            clearPlaylistSearch()
            return
        }
        guard allowsRemotePlaylistSearch else {
            playlistSearchError = nil
            return
        }
        if !immediate, query == foundPlaylistsQuery, playlistSearchError == nil { return }
        playlistSearchError = nil
        playlistSearchTask = Task { [weak self] in
            do {
                if !immediate {
                    try await Task.sleep(for: .milliseconds(300))
                }
                let found = try await store.searchPlaylists(query)
                try Task.checkCancellation()
                guard let self, self.store === store, self.playlistSearchQuery == query,
                    self.allowsRemotePlaylistSearch
                else { return }
                self.foundPlaylists = found
                self.foundPlaylistsQuery = query
                self.playlistSearchError = nil
                self.playlistSearchTask = nil
            } catch is CancellationError {} catch {
                guard let self, !Task.isCancelled, self.store === store,
                    self.playlistSearchQuery == query, self.allowsRemotePlaylistSearch
                else { return }
                self.foundPlaylists = []
                self.foundPlaylistsQuery = ""
                self.playlistSearchError = SpotifyStatus.message(error)
                self.playlistSearchTask = nil
            }
        }
    }

    func retryPlaylistSearch() {
        searchPlaylists(immediate: true)
    }

    func clearPlaylistSearch() {
        playlistSearchTask?.cancel()
        playlistSearchTask = nil
        foundPlaylists = []
        foundPlaylistsQuery = ""
        playlistSearchError = nil
    }
}
