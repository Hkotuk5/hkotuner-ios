import XCTest
@testable import hkotuner

final class SyncTests: XCTestCase {
    @MainActor
    func testOnlyLocalSharedEditsTriggerSync() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString).json")
        let store = LibraryStore(fileURL: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var changes = 0
        store.onSharedChange = { changes += 1 }

        let song = Track.youtube(id: "aaaaaaaaaaa", title: "A", artist: "Artist")
        store.pushHistory(song)
        XCTAssertEqual(changes, 0)
        store.createPlaylist("Local playlist", tracks: [song])
        XCTAssertEqual(changes, 1)

        var remote = SharedLibrary(store.library)
        remote.liked = [song]
        try store.applySync(remote)
        XCTAssertEqual(store.library.liked, [song])
        XCTAssertEqual(changes, 1)
    }

    func testOnlineEndpointRequiresAnHTTPSOrigin() throws {
        XCTAssertEqual(try OnlineAccount.endpoint("SYNC.example.com:443/").absoluteString, "https://sync.example.com")
        XCTAssertThrowsError(try OnlineAccount.endpoint("http://sync.example.com"))
        XCTAssertThrowsError(try OnlineAccount.endpoint("https://name:secret@sync.example.com"))
        XCTAssertThrowsError(try OnlineAccount.endpoint("https://sync.example.com/api?account=other"))
    }

    func testRemoteUnlikeAndLocalPlaylistAdditionBothSurvive() {
        let a = Track.youtube(id: "aaaaaaaaaaa", title: "A", artist: "Artist")
        let b = Track.youtube(id: "bbbbbbbbbbb", title: "B", artist: "Artist")
        let c = Track.youtube(id: "ccccccccccc", title: "C", artist: "Artist")
        var base = SharedLibrary()
        base.liked = [a, b]
        base.playlists = [Playlist(id: "p", name: "Old", tracks: [a], createdAt: 1)]
        var pc = base
        pc.liked = [a]
        pc.playlists[0].name = "Renamed on PC"
        var phone = base
        phone.liked.insert(c, at: 0)
        phone.playlists[0].tracks.append(c)

        let merged = SharedLibrary.merge(base: base, local: pc, incoming: phone)
        XCTAssertEqual(merged.liked, [c, a])
        XCTAssertEqual(merged.playlists[0].name, "Renamed on PC")
        XCTAssertEqual(merged.playlists[0].tracks, [a, c])
    }

    func testDesktopListeningJSONDecodesAndAddsPerDevice() throws {
        let raw = Data("""
            {"years":{"2026":{"seconds":60.0,"plays":1,"tracks":{"yt:aaaaaaaaaaa":
              {"title":"Song","artist":"Band","thumbnail":null,"plays":1,"seconds":60.0}},
              "artists":{"Band":{"plays":1,"seconds":60.0}}}},"genres":{"band":["rock"]}}
            """.utf8)
        let desktop = try JSONDecoder().decode(ListeningSummary.self, from: raw)
        var combined = try XCTUnwrap(desktop.years["2026"])
        var phone = ListeningSummary.Year()
        phone.plays = 1
        phone.seconds = 30
        let song = Track.youtube(id: "aaaaaaaaaaa", title: "Song", artist: "Band")
        phone.tracks[song.id] = ListeningSummary.Song(song)
        phone.tracks[song.id]?.plays = 1
        phone.tracks[song.id]?.seconds = 30
        combined.add(phone)
        XCTAssertEqual(combined.plays, 2)
        XCTAssertEqual(combined.seconds, 90)
        XCTAssertEqual(combined.tracks[song.id]?.plays, 2)
        XCTAssertEqual(desktop.genres["band"], ["rock"])
    }

    func testFollowedArtistsMergeAndAnOldServerCannotRemoveThem() throws {
        func with(_ ids: [String]) -> SharedLibrary {
            var library = SharedLibrary()
            library.artists = ids.map { FollowedArtist(id: $0, name: $0, thumbnail: nil) }
            return library
        }
        let old = try JSONDecoder().decode(SharedLibrary.self, from: Data(#"{"liked":[],"playlists":[]}"#.utf8))
        XCTAssertNil(old.artists)
        XCTAssertEqual(SharedLibrary.merge(base: old, local: with(["a"]), incoming: with(["b"])).artists?.map(\.id), ["a", "b"])
        XCTAssertEqual(SharedLibrary.merge(base: with(["a", "b"]), local: with(["a", "b"]), incoming: with(["b"])).artists?.map(\.id), ["b"])
        XCTAssertEqual(SharedLibrary.merge(base: with(["a"]), local: old, incoming: with(["a"])), with(["a"]))
        XCTAssertTrue(with(["a"]).agrees(with: old))
        XCTAssertFalse(with(["a"]).agrees(with: with(["b"])))
        var library = Library()
        library.artists = [FollowedArtist(id: "mine", name: "mine", thumbnail: nil)]
        old.apply(to: &library)
        XCTAssertEqual(library.artists.map(\.id), ["mine"])
    }

    private func remote(_ heard: [(id: String, last: UInt64)]) -> ListeningSummary {
        var year = ListeningSummary.Year()
        for (id, last) in heard {
            var song = ListeningSummary.Song(Track.youtube(id: String(id.dropFirst(3)), title: id, artist: "Band"))
            song.plays = 2
            song.seconds = 60
            song.last = last
            year.tracks[id] = song
        }
        year.plays = UInt64(heard.count * 2)
        year.seconds = Double(heard.count) * 60
        return ListeningSummary(years: ["2026": year])
    }

    func testHistoryTakesTheSongsOfOtherDevicesByTheirTime() {
        func track(_ id: String) -> Track { .youtube(id: String(repeating: id, count: 11), title: id, artist: "Band") }
        var library = Library()
        library.history = [track("n"), track("a"), track("s"), track("o")]
        let here = [track("a").id: UInt64(90), track("o").id: 10]
        let there = remote([(track("p").id, 50), (track("o").id, 95), ("local:file", 99)])
        func ids(_ remote: ListeningSummary, _ playing: String?) -> [String] {
            SharedHistory.merge(library, here: here, remote: remote, playing: playing, limit: 200).map { String($0.id.last!) }
        }
        XCTAssertEqual(ids(there, track("n").id), ["n", "o", "a", "p", "s"])
        XCTAssertEqual(ids(ListeningSummary(), nil), ["n", "a", "s", "o"])
        library.history = []
        library.historySince = 60
        XCTAssertEqual(ids(there, nil), ["o"])
    }

    @MainActor
    func testStatisticsCountEveryDevice() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("stats-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let stats = StatsStore(fileURL: file)
        let song = Track.youtube(id: "aaaaaaaaaaa", title: "A", artist: "Band")
        stats.listen(song, seconds: 40)
        stats.countPlay(song)
        var there = remote([(song.id, 5), ("yt:bbbbbbbbbbb", 6)])
        there.days = [StatsStore.dayKey(Date()): 120]
        stats.setRemote(there)
        XCTAssertEqual(stats.topTracks().map(\.plays), [3, 2])
        XCTAssertEqual(stats.seconds(lastDays: 1), 160)
        XCTAssertEqual(stats.total.plays, 5)
        XCTAssertEqual(stats.topArtists().first?.seconds, 160)
        XCTAssertNotNil(stats.localListening.years.values.first?.tracks[song.id]?.last)
    }
}
