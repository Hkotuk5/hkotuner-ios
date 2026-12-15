import XCTest
@testable import hkotuner

final class DailyMixTests: XCTestCase {
    let day = 739965
    func song(_ n: Int, _ artist: String = "A") -> Track {
        Track.youtube(id: String(format: "%011d", n), title: "Track \(n)", artist: artist, duration: 180)
    }
    func testRotationAndCover() {
        var lib = Library()
        lib.liked = (0..<45).map { song($0) }
        lib.liked[9].thumbnail = nil
        let now = DailyMix.make(library: lib, local: [:], remote: ListeningSummary(), day: day)
        XCTAssertEqual(now.map(\.title), ["A"])
        XCTAssertEqual(now.first?.tracks.count, 40)
        XCTAssertEqual(now.first?.countText, "40 треков")
        XCTAssertEqual(now.first?.tracks.first?.id, song(9).id)
        XCTAssertEqual(now.first?.cover, song(10).thumbnailURL)
        let next = DailyMix.make(library: lib, local: [:], remote: ListeningSummary(), day: day + 1)
        XCTAssertEqual(next.first?.tracks.first?.id, song(10).id)
    }
    func testHiddenAndDuplicateRecordings() {
        var lib = Library()
        let first = song(1)
        var duplicate = song(3)
        duplicate.title = first.title
        duplicate.duration = 182
        lib.liked = [first, duplicate]
        XCTAssertTrue(DailyMix.make(library: lib, local: [:], remote: ListeningSummary(), day: day).isEmpty)
        lib.disliked = [first]
        lib.liked += [song(2), song(4)]
        let cards = DailyMix.make(library: lib, local: [:], remote: ListeningSummary(), day: day)
        XCTAssertEqual(cards.first?.countText, "2 трека")
        XCTAssertEqual(Set(cards.first?.tracks.map(\.id) ?? []), Set([song(2).id, song(4).id]))
    }
    func testLibraryGroupsAndDuplicateSuppression() {
        var lib = Library()
        lib.playlists = [Playlist(id: "p", name: "P", tracks: [song(5), song(6), song(7)], createdAt: 0)]
        var remote = ListeningSummary()
        remote.genres = ["a": ["rock", "alternative"], "b": ["rock"]]
        XCTAssertTrue(DailyMix.make(library: lib, local: [:], remote: remote, day: day).isEmpty)
        lib.liked = [song(1), song(2, "B"), song(3, "C"), song(4, "D")]
        let cards = DailyMix.make(library: lib, local: [:], remote: remote, day: day)
        XCTAssertEqual(cards.map(\.title), ["A", "Для тебя"])
        XCTAssertEqual(cards.map { $0.tracks.count }, [4, 4])
    }
    func testGenreAndListening() {
        var lib = Library()
        lib.liked = (0..<9).map { song($0, "Band \($0)") }
        var remote = ListeningSummary()
        remote.genres = ["band 0": ["pop"], "band 1": ["pop"]]
        var stats: [String: DailyMix.Stat] = [:]
        for i in 0..<6 { stats[song(i).id] = .init(plays: i < 3 ? 5 : 1, lastMS: i < 3 ? 1797200000000 : 1) }
        let cards = DailyMix.make(library: lib, local: stats, remote: remote, day: day)
        XCTAssertEqual(cards.map(\.title), ["pop", "Для тебя", "Давно не слышал", "На повторе"])
        XCTAssertEqual(cards.map { $0.tracks.count }, [2, 9, 3, 3])
    }
}
