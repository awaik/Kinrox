import Foundation

public struct LibrarySnapshot: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case userID, likedTrackIDs, savedAlbumIDs, followedArtistIDs, playlists
    }

    public var userID: String
    public var likedTrackIDs: Set<String>
    public var savedAlbumIDs: Set<String>
    public var followedArtistIDs: Set<String>
    public var playlists: [MusicPlaylist]
    /// Playlists opened from Spotify search. They are not in the user's library, so they are
    /// never persisted, counted or changed by favorites.
    public private(set) var browsedPlaylists: [MusicPlaylist] = []
    static let maxBrowsedPlaylists = 10

    public init(
        userID: String, likedTrackIDs: Set<String> = [], savedAlbumIDs: Set<String> = [],
        followedArtistIDs: Set<String> = [], playlists: [MusicPlaylist] = []
    ) {
        self.userID = userID
        self.likedTrackIDs = likedTrackIDs
        self.savedAlbumIDs = savedAlbumIDs
        self.followedArtistIDs = followedArtistIDs
        self.playlists = playlists
    }

    public var editablePlaylists: [MusicPlaylist] { playlists.filter { $0.isEditable(by: userID) } }

    public func playlist(id: String) -> MusicPlaylist? {
        playlists.first { $0.id == id } ?? browsedPlaylists.first { $0.id == id }
    }

    /// Updates a known playlist in place. An unknown one joins the library only when it is owned
    /// by the current user (with available items) or explicitly added on creation; otherwise it is
    /// kept as browsed, most recent last. Returns any browsed playlist IDs evicted by the cap.
    @discardableResult
    public mutating func install(
        _ playlist: MusicPlaylist, pinning pinnedID: String? = nil,
        allowLibraryAddition: Bool = false
    ) -> [String] {
        if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists[index] = playlist
            return []
        }
        if allowLibraryAddition
            || (!userID.isEmpty && playlist.ownerID == userID && playlist.itemsAvailable)
        {
            browsedPlaylists.removeAll { $0.id == playlist.id }
            playlists.append(playlist)
            return []
        }
        browsedPlaylists.removeAll { $0.id == playlist.id }
        browsedPlaylists.append(playlist)
        var evicted: [String] = []
        while browsedPlaylists.count > Self.maxBrowsedPlaylists {
            let removalIndex =
                browsedPlaylists.firstIndex { $0.id != pinnedID && $0.id != playlist.id } ?? 0
            evicted.append(browsedPlaylists.remove(at: removalIndex).id)
        }
        return evicted
    }

    /// True when persisted and remote-visible library state matches; ignores transient browsed
    /// playlists from Spotify search.
    public func hasSameLibraryState(as other: LibrarySnapshot) -> Bool {
        userID == other.userID
            && likedTrackIDs == other.likedTrackIDs
            && savedAlbumIDs == other.savedAlbumIDs
            && followedArtistIDs == other.followedArtistIDs
            && playlists == other.playlists
    }

    public mutating func replacePlaylists(_ values: [MusicPlaylist]) {
        playlists = values
        let ids = Set(values.map(\.id))
        browsedPlaylists.removeAll { ids.contains($0.id) }
    }

    public mutating func apply(_ mutations: [LibraryMutation]) {
        for mutation in mutations {
            switch mutation {
            case .trackLiked(let id, let value): Self.set(id, value, in: &likedTrackIDs)
            case .albumSaved(let id, let value): Self.set(id, value, in: &savedAlbumIDs)
            case .artistFollowed(let id, let value): Self.set(id, value, in: &followedArtistIDs)
            case .playlistRemove(let playlistID, let trackID):
                guard let index = editableIndex(playlistID) else { continue }
                playlists[index].trackIDs.removeAll { $0 == trackID }
            case .playlistInsert(let playlistID, let trackID, let positions):
                guard let index = editableIndex(playlistID) else { continue }
                for position in positions.sorted() {
                    let offset = min(max(0, position), playlists[index].trackIDs.count)
                    playlists[index].trackIDs.insert(trackID, at: offset)
                }
            }
        }
    }

    private func editableIndex(_ id: String) -> Int? {
        playlists.firstIndex { $0.id == id && $0.isEditable(by: userID) }
    }

    private static func set(_ id: String, _ value: Bool, in set: inout Set<String>) {
        if value { set.insert(id) } else { set.remove(id) }
    }
}

public enum LibraryMutation: Codable, Equatable, Sendable {
    case trackLiked(id: String, Bool)
    case albumSaved(id: String, Bool)
    case artistFollowed(id: String, Bool)
    case playlistRemove(playlistID: String, trackID: String)
    case playlistInsert(playlistID: String, trackID: String, positions: [Int])
}

public struct FavoriteChange: Equatable, Sendable {
    public let mutations: [LibraryMutation]
    public let undo: [LibraryMutation]
    public let opensLikeOptions: Bool

    public init(
        mutations: [LibraryMutation] = [], undo: [LibraryMutation] = [],
        opensLikeOptions: Bool = false
    ) {
        self.mutations = mutations
        self.undo = undo
        self.opensLikeOptions = opensLikeOptions
    }
}
