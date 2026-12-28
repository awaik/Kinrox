import Testing

@testable import MusicCore

struct LibrarySnapshotTests {
    private func playlist(
        id: String, ownerID: String = "curator", collaborative: Bool = false,
        trackIDs: [String] = ["t1"], itemsAvailable: Bool = true
    ) -> MusicPlaylist {
        MusicPlaylist(
            id: id, uri: "spotify:playlist:\(id)", title: "Playlist \(id)",
            ownerID: ownerID, collaborative: collaborative, snapshotID: "s-\(id)",
            trackIDs: trackIDs, itemsAvailable: itemsAvailable)
    }

    @Test func foreignCollaborativePlaylistStaysBrowsedUntilInAccountList() {
        var library = LibrarySnapshot(userID: "me")
        let foreignCollab = playlist(id: "collab", ownerID: "stranger", collaborative: true)
        library.install(foreignCollab)
        #expect(library.playlists.isEmpty)
        #expect(library.editablePlaylists.isEmpty)
        #expect(library.browsedPlaylists.map(\.id) == ["collab"])

        var restricted = foreignCollab
        restricted.itemsAvailable = false
        library.install(restricted)
        #expect(library.playlists.isEmpty)
        #expect(library.browsedPlaylists.first?.itemsAvailable == false)

        // Once returned by the user's account list, updates stay in place and remain editable.
        library.replacePlaylists([foreignCollab])
        #expect(library.browsedPlaylists.isEmpty)
        #expect(library.playlists.map(\.id) == ["collab"])
        #expect(library.editablePlaylists.map(\.id) == ["collab"])

        let updated = playlist(
            id: "collab", ownerID: "stranger", collaborative: true, trackIDs: ["t1", "t2"])
        library.install(updated)
        #expect(library.playlists.first?.trackIDs == ["t1", "t2"])
        #expect(library.editablePlaylists.map(\.id) == ["collab"])
    }

    @Test func browsedEvictionReturnsRemovedIDsAndPreservesPinnedPlaylist() {
        var library = LibrarySnapshot(userID: "me")
        for index in 1...10 {
            let evicted = library.install(playlist(id: "p\(index)"), pinning: "p1")
            #expect(evicted.isEmpty)
        }
        let evicted = library.install(playlist(id: "p11"), pinning: "p1")
        #expect(evicted == ["p2"])
        #expect(library.playlist(id: "p1") != nil)
        #expect(library.playlist(id: "p2") == nil)
        #expect(library.playlist(id: "p11") != nil)
    }

    @Test func browsingChangesFullEqualityButNotRemoteLibraryState() {
        let before = LibrarySnapshot(
            userID: "me",
            likedTrackIDs: ["t1"],
            playlists: [playlist(id: "owned", ownerID: "me")])
        var after = before
        after.install(playlist(id: "remote", ownerID: "curator"))

        #expect(after != before)
        #expect(after.hasSameLibraryState(as: before))

        after.likedTrackIDs.insert("t2")
        #expect(!after.hasSameLibraryState(as: before))
    }
}
