import Foundation
import MusicCore
import SpotifyWebAPI
import Testing

@testable import Kinrox

/// Extends the serialized suite because the HTTP stub is shared.
extension SpotifyLibraryTests {
    private func followedMetadata(_ version: String, id: String = "followed") -> String {
        #"{"id":"\#(id)","uri":"spotify:playlist:\#(id)","name":"Calm \#(id)","owner":{"id":"curator"},"snapshot_id":"\#(version)"}"#
    }
    private func playlistPage(_ values: [String]) -> String {
        #"{"items":[\#(values.joined(separator: ","))],"next":null}"#
    }
    private func selectionDefaults(playlist id: String) throws -> UserDefaults {
        let defaults = try #require(UserDefaults(suiteName: "kinrox-playlists-\(UUID())"))
        defaults.set(
            try JSONEncoder().encode(BrowserSelection(source: .playlist(id))),
            forKey: MusicViewModel.selectionPreference)
        return defaults
    }
    private func seedFollowed(_ store: SpotifyLibraryStore, tracks: [String]) {
        store.catalog.merge(
            tracks: tracks.map {
                MusicTrack(
                    id: $0, uri: "spotify:track:" + $0, title: $0, artists: [], albumID: "album",
                    albumTitle: "Album", duration: 1)
            })
        store.library.playlists = [
            MusicPlaylist(
                id: "followed", uri: "spotify:playlist:followed", title: "Calm followed",
                ownerID: "curator", snapshotID: "v1", trackIDs: tracks)
        ]
        store.mark("playlist:followed", snapshot: "v1")
        store.mark("playlists", ttl: -1)
        store.rebuildIndex()
    }
    private func emptyLibraryRoutes() -> [String: [MusicHTTPStub.Reply]] {
        let empty = #"{"items":[],"next":null}"#
        return [
            "GET /v1/me/albums": [.init(body: empty)],
            "GET /v1/me/tracks": [.init(body: empty)],
            "GET /v1/me/following": [.init(body: #"{"artists":{"items":[],"next":null}}"#)],
        ]
    }

    @Test func syncReloadsOpenFollowedPlaylistRestoredBeforeConnection() async throws {
        var routes = emptyLibraryRoutes()
        routes["GET /v1/me/playlists"] = [.init(body: playlistPage([followedMetadata("v2")]))]
        routes["GET /v1/playlists/followed"] = Array(
            repeating: .init(body: followedMetadata("v2")), count: 4)
        routes["GET /v1/playlists/followed/items"] = [.init(body: itemPage(["A", "B", "C"]))]
        let client = routedClient(routes)
        let store = SpotifyLibraryStore(client: client, profile: try profile, connected: false)
        seedFollowed(store, tracks: ["A", "B"])
        let model = MusicViewModel(
            store: DisconnectedMusicLibraryStore(),
            defaults: try selectionDefaults(playlist: "followed"))
        model.replaceStore(store)
        await model.browsingTask?.value
        #expect(MusicHTTPStub.state.requests.isEmpty)
        #expect(model.contents.tracks.map(\.id) == ["A", "B"])

        store.isConnected = true
        model.syncLibrary()
        await model.syncTask?.value
        await model.browsingTask?.value
        #expect(model.contents.tracks.map(\.id) == ["A", "B", "C"])
        #expect(model.statusMessage == nil)
        store.retire()
        await client.close()
    }

    @Test func changedFollowedPlaylistKeepsTracksUntilReloaded() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: playlistPage([followedMetadata("v2")]))]
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        seedFollowed(store, tracks: ["A", "B"])
        try await store.loadCollection("playlists", force: true)
        #expect(store.library.playlist(id: "followed")?.trackIDs == ["A", "B"])
        #expect(store.resources["playlist:followed"] == nil)
        store.retire()
        await client.close()
    }

    @Test func openingPlaylistsRefreshesOnlyAStaleList() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [
                .init(
                    body: playlistPage([followedMetadata("v1"), followedMetadata("v1", id: "new")]))
            ]
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        seedFollowed(store, tracks: ["A"])
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)
        await model.playlistRefreshTask?.value
        #expect(model.filteredLeftPlaylists.map(\.id) == ["followed", "new"])
        #expect(model.playlistRefreshTask == nil)
        model.expandLeftSection(.playlists)
        #expect(model.playlistRefreshTask == nil)
        #expect(MusicHTTPStub.state.requests.count == 1)
        store.retire()
        await client.close()
    }

    @Test func playlistSearchAddsSpotifyMatchesWithoutChangingLibrary() async throws {
        let found = playlistPage([followedMetadata("v1"), followedMetadata("r1", id: "remote")])
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: playlistPage([followedMetadata("v1")]))],
            "GET /v1/search": [.init(body: #"{"playlists":\#(found)}"#)],
            "GET /v1/playlists/remote": Array(
                repeating: .init(body: followedMetadata("r1", id: "remote")), count: 2),
            "GET /v1/playlists/remote/items": [.init(body: itemPage(["X"]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        seedFollowed(store, tracks: ["A"])
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)
        await model.playlistRefreshTask?.value
        model.leftFilterQuery = "calm"
        model.searchPlaylists()
        await model.playlistSearchTask?.value
        #expect(model.filteredLeftPlaylists.map(\.id) == ["followed"])
        #expect(model.remotePlaylistMatches.map(\.id) == ["remote"])
        model.playlistFilter = .mine
        #expect(model.remotePlaylistMatches.isEmpty)
        model.playlistFilter = .all

        model.select(.playlist("remote"))
        await model.browsingTask?.value
        #expect(model.contents.tracks.map(\.id) == ["X"])
        #expect(model.library.playlists.map(\.id) == ["followed"])
        #expect(model.library.playlist(id: "remote")?.title == "Calm remote")

        model.leftFilterQuery = ""
        model.searchPlaylists()
        #expect(model.foundPlaylists.isEmpty)
        store.retire()
        await client.close()
    }

    private func ownedMetadata(
        _ version: String, id: String = "owned", owner: String = "owner",
        collaborative: Bool = false
    ) -> String {
        #"{"id":"\#(id)","uri":"spotify:playlist:\#(id)","name":"List \#(id)","owner":{"id":"\#(owner)"},"collaborative":\#(collaborative),"snapshot_id":"\#(version)"}"#
    }

    @Test func playlistSearchFailureKeepsFavoriteRetrySeparate() async throws {
        let client = routedClient([
            "PUT /v1/me/library": [.init(status: 403)],
            "GET /v1/search": [
                .init(status: 403),
                .init(body: #"{"playlists":\#(playlistPage([followedMetadata("r1", id: "r1")]))}"#),
            ],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.mark("albums")
        store.mark("liked")
        store.mark("playlists")
        let track = MusicTrack(
            id: "t1", uri: "spotify:track:t1", title: "Track", artists: [],
            albumID: "alb", albumTitle: "Album", duration: 60)
        store.catalog.merge(tracks: [track])
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)

        model.setTrackLiked(track, liked: true)
        for _ in 0..<200 where model.isMutating {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(!model.isMutating)
        let favoriteError = try #require(model.statusMessage)
        #expect(model.retryChange != nil)

        model.leftFilterQuery = "calm"
        model.searchPlaylists(immediate: true)
        await model.playlistSearchTask?.value
        #expect(model.visiblePlaylistSearchError != nil)
        #expect(model.statusMessage == favoriteError)
        #expect(model.retryChange != nil)

        let beforeRetry = MusicHTTPStub.state.requests.count
        model.retryPlaylistSearch()
        await model.playlistSearchTask?.value
        let retryRequests = Array(MusicHTTPStub.state.requests.dropFirst(beforeRetry))
        #expect(retryRequests.map { $0.url?.path } == ["/v1/search"])
        #expect(model.visiblePlaylistSearchError == nil)
        #expect(model.remotePlaylistMatches.map(\.id) == ["r1"])
        #expect(model.statusMessage == favoriteError)
        #expect(model.retryChange != nil)

        model.leftFilterQuery = ""
        model.searchPlaylists()
        #expect(model.statusMessage == favoriteError)
        #expect(model.retryChange != nil)
        store.retire()
        await client.close()
    }

    @Test func staleRefreshReloadsChangedNonselectedEditablePlaylist() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: playlistPage([ownedMetadata("v2")]))],
            "GET /v1/playlists/owned": Array(repeating: .init(body: ownedMetadata("v2")), count: 2),
            "GET /v1/playlists/owned/items": [.init(body: itemPage(["T1", "T2"]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.catalog.merge(
            tracks: ["T1", "T2"].map {
                MusicTrack(
                    id: $0, uri: "spotify:track:" + $0, title: $0, artists: [],
                    albumID: "alb", albumTitle: "Album", duration: 10)
            })
        store.library.playlists = [
            MusicPlaylist(
                id: "owned", uri: "spotify:playlist:owned", title: "List owned",
                ownerID: "owner", snapshotID: "v1", trackIDs: ["T1"])
        ]
        store.mark("playlist:owned", snapshot: "v1")
        store.mark("playlists", ttl: -1)
        store.rebuildIndex()

        let model = MusicViewModel(store: store)
        let coordinator = PlaybackCoordinator()
        coordinator.connect(video: nil, music: model)
        let bridge = RemoteMusicBridge(music: model, coordinator: coordinator)
        model.select(.liked)
        model.expandLeftSection(.playlists)
        await model.playlistRefreshTask?.value

        #expect(model.library.playlist(id: "owned")?.trackIDs == ["T1", "T2"])
        #expect(store.isPlaylistComplete("owned"))
        guard
            case .likeOptions(_, let options) = bridge.likeOptionsPage(
                .init(trackId: "T2"), replyTo: UUID())
        else {
            Issue.record("Missing like options")
            return
        }
        #expect(options.items.first { $0.id == "owned" }?.selected == true)
        bridge.disconnect()
        await coordinator.close()
        store.retire()
        await client.close()
    }

    @Test func lateSummaryDoesNotClearNewerOpenPlaylistDetail() async throws {
        let summaryGate = MusicResponseGate()
        let client = routedClient([
            "GET /v1/me/playlists": [
                .init(body: playlistPage([followedMetadata("v1")]), gate: summaryGate)
            ],
            "GET /v1/playlists/followed": Array(
                repeating: .init(body: followedMetadata("v2")), count: 4),
            "GET /v1/playlists/followed/items": [.init(body: itemPage(["A", "B", "C"]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        seedFollowed(store, tracks: ["A"])

        let summaryTask = Task { try await store.loadCollection("playlists", force: true) }
        for _ in 0..<50 where MusicHTTPStub.state.requests.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        try await store.ensurePlaylistLoaded("followed")
        #expect(store.library.playlist(id: "followed")?.trackIDs == ["A", "B", "C"])

        await summaryGate.release()
        try await summaryTask.value
        #expect(store.library.playlist(id: "followed")?.snapshotID == "v2")
        #expect(store.library.playlist(id: "followed")?.trackIDs == ["A", "B", "C"])
        #expect(store.resources["playlist:followed"]?.isComplete == true)
        #expect(store.playlistsNeedingLiveCheck.contains("followed"))

        // Revalidation confirms v2 via fast path without another items request.
        try await store.ensurePlaylistLoaded("followed")
        #expect(!store.playlistsNeedingLiveCheck.contains("followed"))
        #expect(
            MusicHTTPStub.state.requests.filter { $0.url?.path.hasSuffix("/items") == true }.count
                == 1)
        store.retire()
        await client.close()
    }

    @Test func failedEditableReloadRemainsIncompleteAndRetriesOnNextVisit() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: playlistPage([ownedMetadata("v2")]))],
            "GET /v1/playlists/owned": Array(repeating: .init(body: ownedMetadata("v2")), count: 3),
            "GET /v1/playlists/owned/items": [
                .init(status: 503), .init(body: itemPage(["T1", "T2"])),
            ],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "owned", uri: "spotify:playlist:owned", title: "List owned",
                ownerID: "owner", snapshotID: "v1", trackIDs: ["T1"])
        ]
        store.mark("playlist:owned", snapshot: "v1")
        store.mark("playlists", ttl: -1)
        store.rebuildIndex()

        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)
        await model.playlistRefreshTask?.value
        #expect(model.library.playlist(id: "owned")?.trackIDs == ["T1"])
        #expect(!store.isPlaylistComplete("owned"))
        #expect(store.hasIncompleteEditablePlaylists)

        model.expandLeftSection(.playlists)
        await model.playlistRefreshTask?.value
        #expect(model.library.playlist(id: "owned")?.trackIDs == ["T1", "T2"])
        #expect(store.isPlaylistComplete("owned"))
        store.retire()
        await client.close()
    }

    @Test func evictedBrowsedPlaylistRefetchesPrunedTracksAndPinnedPlaylistSurvives() async throws {
        var routes: [String: [MusicHTTPStub.Reply]] = [:]
        for n in 1...11 {
            let id = "p\(n)"
            routes["GET /v1/playlists/\(id)"] = Array(
                repeating: .init(body: followedMetadata("s\(n)", id: id)), count: 4)
            routes["GET /v1/playlists/\(id)/items"] = Array(
                repeating: .init(body: itemPage(["unique-\(n)"])), count: 2)
        }
        let client = routedClient(routes)
        let store = SpotifyLibraryStore(client: client, profile: try profile)

        for n in 1...11 { try await store.ensurePlaylistLoaded("p\(n)") }
        #expect(store.library.playlist(id: "p1") == nil)
        #expect(store.resources["playlist:p1"] == nil)
        #expect(store.index.trackIDs(playlistID: "p1", snapshotID: "s1") == nil)

        store.pruneDisposableCatalog()
        #expect(store.catalog.track(id: "unique-1") == nil)

        try await store.ensurePlaylistLoaded("p1")
        #expect(store.catalog.track(id: "unique-1") != nil)
        #expect(store.library.playlist(id: "p1")?.trackIDs == ["unique-1"])

        // Pinning the displayed playlist preserves it while queue additions load 10 other lists.
        let model = MusicViewModel(store: store)
        model.select(.playlist("p1"))
        await model.browsingTask?.value
        for n in 2...11 {
            try await store.ensurePlaylistLoaded("p\(n)")
        }
        #expect(store.library.playlist(id: "p1")?.trackIDs == ["unique-1"])
        store.retire()
        await client.close()
    }

    @Test func staleSearchResultsHideUnderNewQueryAndLibraryOnlyFilters() async throws {
        let gate = MusicResponseGate()
        let first = playlistPage([followedMetadata("r1", id: "ambient-remote")])
        let second = playlistPage([followedMetadata("r2", id: "techno-remote")])
        let client = routedClient([
            "GET /v1/search": [
                .init(body: #"{"playlists":\#(first)}"#),
                .init(body: #"{"playlists":\#(second)}"#, gate: gate),
            ]
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.mark("playlists")
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)

        model.leftFilterQuery = "ambient"
        model.searchPlaylists(immediate: true)
        await model.playlistSearchTask?.value
        #expect(model.remotePlaylistMatches.map(\.id) == ["ambient-remote"])

        // Changing query immediately hides old catalog results while the next request is in flight.
        model.leftFilterQuery = "techno"
        model.searchPlaylists(immediate: true)
        #expect(model.remotePlaylistMatches.isEmpty)
        #expect(!model.handleQueueDrop("playlist:ambient-remote"))
        #expect(!model.handleDiscoveryDrop("playlist:ambient-remote"))
        await gate.release()
        await model.playlistSearchTask?.value
        #expect(model.remotePlaylistMatches.map(\.id) == ["techno-remote"])

        // Subscribed and Mine skip catalog requests; switching back to All runs the search.
        let beforeFilter = MusicHTTPStub.state.requests.count
        model.playlistFilter = .subscribed
        #expect(model.remotePlaylistMatches.isEmpty)
        model.leftFilterQuery = "dub"
        model.searchPlaylists(immediate: true)
        #expect(model.playlistSearchTask == nil)
        #expect(MusicHTTPStub.state.requests.count == beforeFilter)

        model.playlistFilter = .all
        #expect(model.playlistSearchTask != nil)
        model.playlistSearchTask?.cancel()
        store.retire()
        await client.close()
    }

    @Test func catalogSearchRowReflectsAvailabilitySupportsDiscoveryDropAndArrows() async throws {
        let found = playlistPage([
            followedMetadata("r1", id: "openable"), followedMetadata("r2", id: "locked"),
            followedMetadata("r3", id: "freshdrop"),
        ])
        let client = routedClient([
            "GET /v1/search": [.init(body: #"{"playlists":\#(found)}"#)],
            "GET /v1/playlists/openable": Array(
                repeating: .init(body: followedMetadata("r1", id: "openable")), count: 2),
            "GET /v1/playlists/openable/items": [.init(body: itemPage(["X", "Y"]))],
            "GET /v1/playlists/locked": [.init(body: followedMetadata("r2", id: "locked"))],
            "GET /v1/playlists/locked/items": [.init(status: 403)],
            "GET /v1/playlists/freshdrop": [.init(body: followedMetadata("r3", id: "freshdrop"))],
            "GET /v1/playlists/freshdrop/items": [.init(status: 403)],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        seedFollowed(store, tracks: ["A"])
        store.mark("playlists")
        let model = MusicViewModel(store: store)
        let coordinator = PlaybackCoordinator()
        coordinator.connect(video: nil, music: model)
        let bridge = RemoteMusicBridge(music: model, coordinator: coordinator)
        let initialLibraryRev = bridge.libraryRevision
        let initialQueueRev = bridge.queueRevision

        model.expandLeftSection(.playlists)
        model.leftFilterQuery = "calm"
        model.searchPlaylists(immediate: true)
        await model.playlistSearchTask?.value

        // Unopened catalog search match can be dropped onto Similar.
        #expect(model.handleDiscoveryDrop("playlist:freshdrop"))
        #expect(model.selection.source == .similar)
        #expect(model.discoverySeedTitle == "Calm freshdrop")

        // Arrow navigation inside expanded Playlists moves into catalog matches and back.
        model.focusedColumn = .source
        model.select(.playlist("followed"))
        model.moveFocus(by: 1)
        #expect(model.selection.source == .playlist("openable"))
        await model.browsingTask?.value
        #expect(model.remotePlaylistMatches.first { $0.id == "openable" }?.trackIDs == ["X", "Y"])

        // Browsing a catalog playlist must not bump remote queue or library revisions.
        #expect(bridge.libraryRevision == initialLibraryRev)
        #expect(bridge.queueRevision == initialQueueRev)

        model.moveFocus(by: 1)
        #expect(model.selection.source == .playlist("locked"))
        await model.browsingTask?.value
        #expect(model.remotePlaylistMatches.first { $0.id == "locked" }?.itemsAvailable == false)

        model.moveFocus(by: -1)
        #expect(model.selection.source == .playlist("openable"))
        bridge.disconnect()
        await coordinator.close()
        store.retire()
        await client.close()
    }

    @Test func foreignCollaborativePlaylistIsNotPromotedUntilInAccountList() async throws {
        let collab = ownedMetadata("c1", id: "collab", owner: "stranger", collaborative: true)
        let client = routedClient([
            "GET /v1/playlists/collab": Array(repeating: .init(body: collab), count: 5),
            "GET /v1/playlists/collab/items": [.init(status: 403), .init(body: itemPage(["Z"]))],
            "GET /v1/me/playlists": [.init(body: playlistPage([collab]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)

        await #expect(throws: SpotifyPlaylistError.itemsUnavailable) {
            try await store.ensurePlaylistLoaded("collab")
        }
        #expect(store.library.playlists.isEmpty)
        #expect(store.library.browsedPlaylists.map(\.id) == ["collab"])

        try await store.ensurePlaylistLoaded("collab")
        #expect(store.library.playlists.isEmpty)
        #expect(store.library.editablePlaylists.isEmpty)

        try await store.loadCollection("playlists", force: true)
        #expect(store.library.playlists.map(\.id) == ["collab"])
        #expect(store.library.editablePlaylists.map(\.id) == ["collab"])
        store.retire()
        await client.close()
    }
}
