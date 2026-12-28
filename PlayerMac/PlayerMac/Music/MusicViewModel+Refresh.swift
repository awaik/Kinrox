import Foundation
import MusicCore

/// A Spotify library list with its own refresh button; raw values are store resource keys.
enum MusicLibraryList: String, CaseIterable {
    case playlists, albums, artists, liked
}

/// Identifies a single library list or open playlist for targeted refresh tracking and retry.
enum MusicRefreshTarget: Hashable {
    case list(MusicLibraryList)
    case playlist(String)

    var resourceKey: String {
        switch self {
        case .list(let list): list.rawValue
        case .playlist(let id): "playlist:" + id
        }
    }
}

/// The latest refresh error tied to the specific resource and request that failed, kept separate
/// from favorite mutations and playback retries.
struct MusicListRefreshError: Equatable {
    let target: MusicRefreshTarget
    let requestID: UUID
    let message: String
}

/// Figma 377:304: each list refreshes on its own; ⌘R still refreshes the whole library.
extension MusicViewModel {
    var canRefreshLists: Bool {
        guard let store = store as? SpotifyLibraryStore else { return false }
        return store.isConnected && !store.isRestoring
    }

    func isRefreshingList(_ list: MusicLibraryList) -> Bool {
        isRefreshing || listRefreshTasks[list.rawValue] != nil
    }

    func isRefreshingPlaylist(_ id: String) -> Bool {
        isRefreshing || listRefreshTasks[MusicRefreshTarget.playlist(id).resourceKey] != nil
    }

    var isRefreshingOpenPlaylist: Bool {
        guard case .playlist(let id) = selection.source else { return false }
        return isRefreshingPlaylist(id)
    }

    func isRefreshingTarget(_ target: MusicRefreshTarget) -> Bool {
        switch target {
        case .list(let list): isRefreshingList(list)
        case .playlist(let id): isRefreshingPlaylist(id)
        }
    }

    /// Re-reads one list even when its cached copy is still fresh. The shown rows stay until
    /// the new ones arrive.
    func refreshList(_ list: MusicLibraryList) {
        guard canRefreshLists, !isRefreshingList(list),
            let store = store as? SpotifyLibraryStore
        else { return }
        let target = MusicRefreshTarget.list(list)
        let key = target.resourceKey
        let requestID = UUID()
        listRefreshRequestIDs[key] = requestID
        let detailVersionsBefore = store.playlistDetailVersions
        listRefreshTasks[key] = Task { [weak self] in
            var failure: String?
            do {
                try await store.refreshList(key)
            } catch is CancellationError {} catch {
                failure = SpotifyStatus.message(error)
            }
            guard let self, self.store === store, !Task.isCancelled else { return }
            self.finishListRefresh(target: target, requestID: requestID, failure: failure)
            if failure == nil {
                // Rows kept on screen after an unlike are dropped by an explicit refresh.
                if list == .liked, self.selection.source == .liked {
                    self.refreshContents()
                }
                if list == .playlists {
                    if case .playlist(let id) = self.listRefreshError?.target,
                        store.playlistDetailVersions[id] != detailVersionsBefore[id],
                        store.isPlaylistComplete(id)
                    {
                        self.clearListRefreshError(for: .playlist(id))
                    }
                    if let followUp = self.reloadOpenPlaylistIfNeeded(
                        ifUnchangedSince: detailVersionsBefore, in: store, recordError: true)
                    {
                        await followUp.value
                    }
                }
            }
            guard self.store === store, !Task.isCancelled else { return }
            if self.listRefreshRequestIDs[key] == requestID {
                self.listRefreshTasks[key] = nil
            }
        }
    }

    func refreshOpenPlaylist() {
        guard canRefreshLists, !isRefreshingOpenPlaylist, selection.albumID == nil,
            case .playlist(let id) = selection.source,
            let store = store as? SpotifyLibraryStore
        else { return }
        _ = startPlaylistRefresh(id, in: store, recordError: true)
    }

    /// Retries only the list or playlist whose refresh failed, without touching pending writes or
    /// playback retries.
    func retryListRefresh() {
        guard canRefreshLists, let error = listRefreshError,
            !isRefreshingTarget(error.target),
            let store = store as? SpotifyLibraryStore
        else { return }
        switch error.target {
        case .list(let list):
            refreshList(list)
        case .playlist(let id):
            _ = startPlaylistRefresh(id, in: store, recordError: true)
        }
    }

    /// Reloads the open playlist after a list refresh unless that refresh already re-read it.
    /// Runs in a playlist-specific task so it never cancels an in-flight `browsingTask`.
    @discardableResult
    func reloadOpenPlaylistIfNeeded(
        ifUnchangedSince versions: [String: UInt64], in store: SpotifyLibraryStore,
        recordError: Bool = true
    ) -> Task<Void, Never>? {
        guard case .playlist(let id) = selection.source, selection.albumID == nil,
            store.playlistDetailVersions[id] == versions[id] || !store.isPlaylistComplete(id)
        else { return nil }
        return startPlaylistRefresh(id, in: store, recordError: recordError)
    }

    @discardableResult
    func startPlaylistRefresh(
        _ id: String, in store: SpotifyLibraryStore, recordError: Bool
    ) -> Task<Void, Never> {
        let target = MusicRefreshTarget.playlist(id)
        let key = target.resourceKey
        if recordError { listRefreshReportErrors.insert(key) }
        if let existing = listRefreshTasks[key] {
            return existing
        }
        let requestID = UUID()
        listRefreshRequestIDs[key] = requestID
        let task = Task { [weak self] in
            var failure: String?
            do {
                try await store.ensurePlaylistLoaded(id)
            } catch is CancellationError {} catch {
                failure = SpotifyStatus.message(error)
            }
            guard let self, self.store === store, !Task.isCancelled else { return }
            let isCurrent = self.listRefreshRequestIDs[key] == requestID
            let shouldReport = isCurrent && self.listRefreshReportErrors.remove(key) != nil
            let isStillSelected =
                self.selection.source == .playlist(id) && self.selection.albumID == nil
            if let failure {
                if isStillSelected {
                    self.catalog = store.catalog
                    self.library = store.library
                    self.refreshContents()
                    if shouldReport {
                        if failure
                            == L10n.text(
                                "Spotify only provides tracks for playlists you own or collaborate on."
                            ),
                            self.statusMessage == failure
                        {
                            self.statusMessage = nil
                        }
                        self.finishListRefresh(
                            target: target, requestID: requestID, failure: failure)
                    }
                }
            } else {
                self.finishListRefresh(target: target, requestID: requestID, failure: nil)
                if isStillSelected {
                    self.catalog = store.catalog
                    self.library = store.library
                    if self.statusMessage
                        == L10n.text(
                            "Spotify only provides tracks for playlists you own or collaborate on.")
                    {
                        self.statusMessage = nil
                    }
                    self.refreshContents()
                }
            }
            if isCurrent {
                self.listRefreshTasks[key] = nil
            }
        }
        listRefreshTasks[key] = task
        return task
    }

    func clearListRefreshError(for target: MusicRefreshTarget) {
        if listRefreshError?.target == target {
            listRefreshError = nil
        }
    }

    func clearStalePlaylistRefreshError() {
        if case .playlist(let id) = listRefreshError?.target,
            selection.source != .playlist(id) || selection.albumID != nil
        {
            listRefreshError = nil
        }
    }

    private func finishListRefresh(
        target: MusicRefreshTarget, requestID: UUID, failure: String?
    ) {
        guard listRefreshRequestIDs[target.resourceKey] == requestID else { return }
        if let failure {
            listRefreshError = MusicListRefreshError(
                target: target, requestID: requestID, message: failure)
        } else {
            clearListRefreshError(for: target)
        }
    }

    func cancelListRefreshes() {
        for task in listRefreshTasks.values { task.cancel() }
        listRefreshTasks.removeAll()
        listRefreshRequestIDs.removeAll()
        listRefreshReportErrors.removeAll()
        listRefreshError = nil
    }
}
