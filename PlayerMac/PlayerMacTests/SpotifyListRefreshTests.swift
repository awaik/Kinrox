import Foundation
import MusicCore
import SpotifyWebAPI
import Testing

@testable import Kinrox

/// The refresh buttons of single library lists. Extends the serialized suite because the HTTP
/// stub is shared.
extension SpotifyLibraryTests {
    private func playlist(_ id: String, version: String = "v1") -> String {
        #"{"id":"\#(id)","uri":"spotify:playlist:\#(id)","name":"List \#(id)","owner":{"id":"curator"},"snapshot_id":"\#(version)"}"#
    }
    private func page(_ values: String...) -> String {
        #"{"items":[\#(values.joined(separator: ","))],"next":null}"#
    }
    private var requestedPaths: [String?] { MusicHTTPStub.state.requests.map { $0.url?.path } }

    @Test func playlistButtonRefreshesOnlyPlaylistsEvenWhenFresh() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: page(playlist("old"), playlist("new")))]
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "old", uri: "spotify:playlist:old", title: "List old", ownerID: "curator")
        ]
        store.mark("playlists")
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)
        #expect(model.playlistRefreshTask == nil)

        model.refreshList(.playlists)
        #expect(model.isRefreshingList(.playlists))
        #expect(!model.isRefreshingList(.albums))
        let task = model.listRefreshTasks["playlists"]
        model.refreshList(.playlists)
        await task?.value
        #expect(!model.isRefreshingList(.playlists))
        #expect(model.library.playlists.map(\.id) == ["old", "new"])
        #expect(requestedPaths == ["/v1/me/playlists"])
        store.retire()
        await client.close()
    }

    @Test func failedListRefreshKeepsRowsAndClearsItsErrorLater() async throws {
        let client = routedClient([
            "GET /v1/me/playlists": [.init(status: 500), .init(body: page(playlist("old")))]
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "old", uri: "spotify:playlist:old", title: "List old", ownerID: "curator")
        ]
        let model = MusicViewModel(store: store)
        model.refreshList(.playlists)
        await model.listRefreshTasks["playlists"]?.value
        #expect(model.listRefreshError?.target == .list(.playlists))
        #expect(model.statusMessage == nil)
        #expect(model.library.playlists.map(\.id) == ["old"])
        #expect(!model.isRefreshingList(.playlists))

        model.refreshList(.playlists)
        await model.listRefreshTasks["playlists"]?.value
        #expect(model.listRefreshError == nil)
        store.retire()
        await client.close()
    }

    @Test func refreshRetryAfterFavoriteFailureRequestsOnlyAlbumsWithoutWriteOrPlayback()
        async throws
    {
        let emptyAlbums = #"{"items":[],"next":null}"#
        let client = routedClient([
            "PUT /v1/me/library": [.init(status: 403), .init(body: "")],
            "GET /v1/me/albums": [.init(status: 500), .init(body: emptyAlbums)],
            "GET /v1/me/tracks": [.init(body: emptyAlbums)],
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
        let engine = FakeMusicEngine()
        model.connect(engine: engine)
        model.retryPlayback = {
            engine.commands.append(.stop)
        }

        model.setTrackLiked(track, liked: true)
        try await waitFor { !model.isMutating }
        let favoriteError = try #require(model.statusMessage)
        #expect(model.retryChange != nil)

        model.refreshList(.albums)
        await model.listRefreshTasks["albums"]?.value
        let refreshError = try #require(model.listRefreshError)
        #expect(refreshError.target == .list(.albums))
        #expect(model.statusMessage == favoriteError)
        #expect(model.retryChange != nil)
        let statusView = MusicServiceStatus(model: model)
        #expect(statusView.visibleRefreshError == refreshError)
        #expect(statusView.showsRefreshAction(for: refreshError))
        #expect(!statusView.needsSettingsForRefresh(refreshError.message))

        let beforeRetry = MusicHTTPStub.state.requests.count
        model.retryListRefresh()
        await model.listRefreshTasks["albums"]?.value
        let retryRequests = Array(MusicHTTPStub.state.requests.dropFirst(beforeRetry))
        #expect(
            retryRequests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == [
                "GET /v1/me/albums"
            ])
        #expect(engine.commands.isEmpty)
        #expect(model.listRefreshError == nil)
        #expect(model.statusMessage == favoriteError)
        #expect(model.retryChange != nil)

        // Separate favorite retry still works afterward.
        model.retry()
        try await waitFor { !model.isMutating }
        #expect(model.retryChange == nil)
        #expect(model.statusMessage == nil)
        #expect(model.library.likedTrackIDs.contains("t1"))
        store.retire()
        await client.close()
    }

    @Test func latePlaylistSummaryDoesNotCancelPlayAlbum() async throws {
        let summaryGate = MusicResponseGate()
        let albumGate = MusicResponseGate()
        let albumBody =
            #"{"id":"alb1","uri":"spotify:album:alb1","name":"Night","release_date":"2026-01-01","total_tracks":1,"artists":[{"id":"a1","uri":"spotify:artist:a1","name":"Artist"}],"tracks":{"items":[{"id":"alb-t1","uri":"spotify:track:alb-t1","name":"Track 1","duration_ms":180000,"track_number":1,"artists":[{"id":"a1","uri":"spotify:artist:a1","name":"Artist"}]}],"next":null}}"#
        let client = routedClient([
            "GET /v1/me/playlists": [
                .init(body: page(playlist("followed", version: "v2")), gate: summaryGate)
            ],
            "GET /v1/playlists/followed": Array(
                repeating: .init(body: playlist("followed", version: "v2")), count: 2),
            "GET /v1/playlists/followed/items": [.init(body: itemPage(["P1", "P2"]))],
            "GET /v1/albums/alb1": [.init(body: albumBody, gate: albumGate)],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "followed", uri: "spotify:playlist:followed", title: "List followed",
                ownerID: "curator", snapshotID: "v1")
        ]
        store.mark("playlist:followed", snapshot: "v1")
        store.rebuildIndex()
        let model = MusicViewModel(store: store)
        let engine = FakeMusicEngine()
        model.connect(engine: engine)
        model.selection.select(source: .playlist("followed"))

        model.refreshList(.playlists)
        try await waitFor { self.requestedPaths.contains("/v1/me/playlists") }

        let album = MusicAlbum(
            id: "alb1", uri: "spotify:album:alb1", title: "Night",
            artists: [MusicArtist(id: "a1", uri: "spotify:artist:a1", name: "Artist")],
            year: "2026", trackIDs: [])
        model.playAlbum(album)
        try await waitFor { self.requestedPaths.contains("/v1/albums/alb1") }

        await summaryGate.release()
        await model.listRefreshTasks["playlists"]?.value
        #expect(model.contents.tracks.map(\.id) == ["P1", "P2"])

        await albumGate.release()
        await model.browsingTask?.value
        try await waitFor { !engine.commands.isEmpty }
        #expect(model.currentTrack?.id == "alb-t1")
        #expect(
            engine.commands.contains {
                if case .play = $0 { return true }
                return false
            })
        store.retire()
        await client.close()
    }

    @Test func failedPlaylistSummarySkipsFollowUpAndDoesNotCancelPlayAlbum() async throws {
        let summaryGate = MusicResponseGate()
        let albumGate = MusicResponseGate()
        let albumBody =
            #"{"id":"alb2","uri":"spotify:album:alb2","name":"Dawn","release_date":"2026-01-01","total_tracks":1,"artists":[{"id":"a1","uri":"spotify:artist:a1","name":"Artist"}],"tracks":{"items":[{"id":"alb-t2","uri":"spotify:track:alb-t2","name":"Track 2","duration_ms":180000,"track_number":1,"artists":[{"id":"a1","uri":"spotify:artist:a1","name":"Artist"}]}],"next":null}}"#
        let client = routedClient([
            "GET /v1/me/playlists": [.init(status: 500, gate: summaryGate)],
            "GET /v1/albums/alb2": [.init(body: albumBody, gate: albumGate)],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "followed", uri: "spotify:playlist:followed", title: "List followed",
                ownerID: "curator", snapshotID: "v1")
        ]
        let model = MusicViewModel(store: store)
        let engine = FakeMusicEngine()
        model.connect(engine: engine)
        model.selection.select(source: .playlist("followed"))

        model.refreshList(.playlists)
        try await waitFor { self.requestedPaths.contains("/v1/me/playlists") }

        let album = MusicAlbum(
            id: "alb2", uri: "spotify:album:alb2", title: "Dawn",
            artists: [MusicArtist(id: "a1", uri: "spotify:artist:a1", name: "Artist")],
            year: "2026", trackIDs: [])
        model.playAlbum(album)
        try await waitFor { self.requestedPaths.contains("/v1/albums/alb2") }

        await summaryGate.release()
        await model.listRefreshTasks["playlists"]?.value
        #expect(model.listRefreshError?.target == .list(.playlists))
        #expect(!requestedPaths.contains("/v1/playlists/followed"))

        await albumGate.release()
        await model.browsingTask?.value
        try await waitFor { !engine.commands.isEmpty }
        #expect(model.currentTrack?.id == "alb-t2")
        store.retire()
        await client.close()
    }

    @Test func refreshErrorsClearOnlyForTheirOwnResourceAndDetailRetry() async throws {
        let emptyAlbums = #"{"items":[],"next":null}"#
        let emptyArtists = #"{"artists":{"items":[],"next":null}}"#
        let albumsGate1 = MusicResponseGate()
        let artistsGate1 = MusicResponseGate()
        let albumsGate2 = MusicResponseGate()
        let artistsGate2 = MusicResponseGate()
        let client = routedClient([
            "GET /v1/me/albums": [
                .init(status: 500, gate: albumsGate1),
                .init(status: 500, gate: albumsGate2),
                .init(body: emptyAlbums),
            ],
            "GET /v1/me/following": [
                .init(body: emptyArtists, gate: artistsGate1),
                .init(body: emptyArtists, gate: artistsGate2),
                .init(body: emptyArtists),
                .init(body: emptyArtists),
            ],
            "GET /v1/playlists/open": [
                .init(status: 500),
                .init(body: playlist("open", version: "v2")),
                .init(body: playlist("open", version: "v2")),
            ],
            "GET /v1/playlists/open/items": [.init(body: itemPage(["A", "B"]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "open", uri: "spotify:playlist:open", title: "List open", ownerID: "curator",
                snapshotID: "v1")
        ]
        let model = MusicViewModel(store: store)

        // Order 1: Albums fails first, Artists succeeds second -> Albums error stays.
        model.refreshList(.albums)
        model.refreshList(.artists)
        await albumsGate1.release()
        await model.listRefreshTasks["albums"]?.value
        #expect(model.listRefreshError?.target == .list(.albums))
        await artistsGate1.release()
        await model.listRefreshTasks["artists"]?.value
        #expect(model.listRefreshError?.target == .list(.albums))

        // Order 2: Artists succeeds first, Albums fails second, later Artists success keeps error.
        model.refreshList(.albums)
        model.refreshList(.artists)
        await artistsGate2.release()
        await model.listRefreshTasks["artists"]?.value
        await albumsGate2.release()
        await model.listRefreshTasks["albums"]?.value
        #expect(model.listRefreshError?.target == .list(.albums))

        model.refreshList(.artists)
        await model.listRefreshTasks["artists"]?.value
        #expect(model.listRefreshError?.target == .list(.albums))

        model.refreshList(.albums)
        await model.listRefreshTasks["albums"]?.value
        #expect(model.listRefreshError == nil)

        // Open playlist detail fails (500), unrelated Artists success keeps it, detail retry clears.
        model.selection.select(source: .playlist("open"))
        model.refreshOpenPlaylist()
        await model.listRefreshTasks["playlist:open"]?.value
        #expect(model.listRefreshError?.target == .playlist("open"))

        model.refreshList(.artists)
        await model.listRefreshTasks["artists"]?.value
        #expect(model.listRefreshError?.target == .playlist("open"))

        model.retryListRefresh()
        await model.listRefreshTasks["playlist:open"]?.value
        #expect(model.contents.tracks.map(\.id) == ["A", "B"])
        #expect(model.listRefreshError == nil)
        store.retire()
        await client.close()
    }

    @Test func playlistsRefreshKeepsBothButtonsBusyDuringOpenPlaylistReload() async throws {
        let itemsGate = MusicResponseGate()
        let client = routedClient([
            "GET /v1/me/playlists": [.init(body: page(playlist("followed", version: "v2")))],
            "GET /v1/playlists/followed": Array(
                repeating: .init(body: playlist("followed", version: "v2")), count: 2),
            "GET /v1/playlists/followed/items": [
                .init(body: itemPage(["A", "B"]), gate: itemsGate)
            ],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "followed", uri: "spotify:playlist:followed", title: "List followed",
                ownerID: "curator", snapshotID: "v1")
        ]
        store.mark("playlist:followed", snapshot: "v1")
        store.rebuildIndex()
        let model = MusicViewModel(store: store)
        model.selection.select(source: .playlist("followed"))

        model.refreshList(.playlists)
        try await waitFor { self.requestedPaths.contains("/v1/playlists/followed/items") }

        #expect(model.isRefreshingList(.playlists))
        #expect(model.isRefreshingOpenPlaylist)

        // Repeat clicks on either button while the detail read is pending are ignored.
        model.refreshList(.playlists)
        model.refreshOpenPlaylist()

        await itemsGate.release()
        await model.listRefreshTasks["playlists"]?.value
        #expect(!model.isRefreshingList(.playlists))
        #expect(!model.isRefreshingOpenPlaylist)
        #expect(model.contents.tracks.map(\.id) == ["A", "B"])
        #expect(requestedPaths.filter { $0 == "/v1/me/playlists" }.count == 1)
        #expect(requestedPaths.filter { $0 == "/v1/playlists/followed/items" }.count == 1)
        store.retire()
        await client.close()
    }

    @Test func openPlaylistButtonReloadsItsTracks() async throws {
        let client = routedClient([
            "GET /v1/playlists/open": Array(
                repeating: .init(body: playlist("open", version: "v2")), count: 2),
            "GET /v1/playlists/open/items": [.init(body: itemPage(["A", "B"]))],
        ])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.library.playlists = [
            MusicPlaylist(
                id: "open", uri: "spotify:playlist:open", title: "List open", ownerID: "curator",
                snapshotID: "v1")
        ]
        let model = MusicViewModel(store: store)
        model.selection.select(source: .playlist("open"))
        model.refreshOpenPlaylist()
        #expect(model.isRefreshingOpenPlaylist)
        await model.listRefreshTasks["playlist:open"]?.value
        #expect(!model.isRefreshingOpenPlaylist)
        #expect(model.contents.tracks.map(\.id) == ["A", "B"])
        store.retire()
        await client.close()
    }

    @Test func refreshButtonsNeedAConnectionAndStopWithTheAccount() async throws {
        let client = routedClient([:])
        let store = SpotifyLibraryStore(client: client, profile: try profile, connected: false)
        let model = MusicViewModel(store: store)
        #expect(!model.canRefreshLists)
        model.refreshList(.albums)
        #expect(!model.isRefreshingList(.albums))
        #expect(MusicHTTPStub.state.requests.isEmpty)

        store.isConnected = true
        #expect(model.canRefreshLists)
        model.refreshList(.albums)
        model.replaceStore(DisconnectedMusicLibraryStore())
        #expect(model.listRefreshTasks.isEmpty)
        #expect(!model.canRefreshLists)
        store.retire()
        await client.close()
    }

    @Test func playlistSearchExplainsMissingSpotifyPlaylists() async throws {
        let client = routedClient([:])
        let store = SpotifyLibraryStore(client: client, profile: try profile)
        store.mark("playlists")
        let model = MusicViewModel(store: store)
        model.expandLeftSection(.playlists)
        #expect(!model.showsSpotifyOwnedPlaylistNote)
        model.leftFilterQuery = "massage"
        #expect(model.showsSpotifyOwnedPlaylistNote)
        model.playlistFilter = .mine
        #expect(!model.showsSpotifyOwnedPlaylistNote)
        store.retire()
        await client.close()
    }
}
