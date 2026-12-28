import XCTest
@testable import hkotuner

final class WavePickerTests: XCTestCase {
    private let now: Double = 100 * 86_400

    /// `name` is the title too; the id is eleven characters, as YouTube's are
    private func track(_ name: String, by artist: String, title: String? = nil, duration: Double? = 180) -> Track {
        let id = String((name + "___________").prefix(11))
        return Track(id: "yt:" + id, source: "youtube", title: title ?? name, artist: artist, duration: duration, url: "https://example.com/" + id)
    }

    private func names(_ tracks: [Track]) -> [String] { tracks.map(\.title) }

    func testNamesOfArtistsAndVersions() {
        XCTAssertEqual(WavePicker.lead("Кино, Гость"), "кино")
        XCTAssertEqual(WavePicker.lead("A feat. B"), "a")
        XCTAssertEqual(WavePicker.version(track("1", by: "A", title: "Song (slowed + reverb)")), WavePicker.version(track("2", by: "A & B", title: "Song")))
        XCTAssertNotEqual(WavePicker.version(track("1", by: "A", title: "One")), WavePicker.version(track("2", by: "A", title: "Two")))
    }

    func testWhatTheWavePlayedOnceIsNotATaste() {
        var library = Library()
        library.history = (0..<30).map { track("h\($0)", by: "H\($0)") }
        let stats = library.history.enumerated().map { i, song in
            StatsStore.TrackStat(track: song, plays: i < 2 ? 4 : 1, seconds: 200, last: now - 86_400)
        }
        XCTAssertEqual(Set(names(WavePicker(library: library, stats: stats, now: now).seeds())), ["h0", "h1"])
        // a new listener has nothing else to go by
        XCTAssertEqual(WavePicker(library: library, stats: [], now: now).seeds().count, WavePicker.seedCount)
        let skipped = WavePicker(library: library, stats: stats, skips: [library.history[0].id: now - 60], now: now)
        XCTAssertEqual(names(skipped.seeds()), ["h1"])
    }

    func testArtistsSeveralSeedsLeadToComeFirst() {
        let found = WavePicker.agreed([
            [track("a", by: "A"), track("b", by: "B"), track("both1", by: "Both")],
            [track("c", by: "C")],
            [track("d", by: "D"), track("both2", by: "Both")],
        ])
        XCTAssertEqual(names(found), ["both2", "both1", "a", "c", "d", "b"])
    }

    func testArtistsAreSpacedAndVersionsAndLongMixesStayOut() {
        var found = (0..<12).map { track("a\($0)", by: $0 % 2 == 0 ? "A" : "A, Guest") }
        found += (0..<25).map { track("n\($0)", by: "N\($0)") }
        found.append(track("slow", by: "N1", title: "n1 (slowed)"))
        found.append(track("mix", by: "M", duration: 3600))
        let picker = WavePicker(library: Library(), stats: [], now: now)
        let out = picker.batch(found, after: [track("last", by: "A")], limit: 20, familiar: 0)
        XCTAssertEqual(out.count, 20)
        XCTAssertFalse(names(out).contains("mix"))
        XCTAssertLessThan(names(out).filter { ["n1", "n1 (slowed)"].contains($0) }.count, 2)
        let places = out.indices.filter { WavePicker.lead(out[$0].artist) == "a" }
        XCTAssertLessThanOrEqual(places.count, 3)
        XCTAssertGreaterThanOrEqual(places.first ?? 20, 5)
        XCTAssertTrue(zip(places, places.dropFirst()).allSatisfy { $1 - $0 > 5 })
        // one artist is all there is: the wave still plays
        XCTAssertEqual(picker.batch(Array(found.prefix(12)), after: [], limit: 10, familiar: 0).count, 10)
    }

    func testCollectedSongsAreNotDiscoveriesAndHeardOnesRest() {
        var library = Library()
        library.liked = (0..<30).map { track("l\($0)", by: "L\($0)") }
        library.disliked = [track("n0", by: "N0")]
        let stats = library.liked.prefix(15).map { StatsStore.TrackStat(track: $0, plays: 20, seconds: 4000, last: now - 1) }
        let picker = WavePicker(library: library, stats: stats, now: now)
        let found = (0..<21).map { track("n\($0)", by: "N\($0)") }
        let out = names(picker.batch(found, after: [], limit: 20, familiar: 10))
        XCTAssertEqual(out.filter { $0.hasPrefix("n") }.count, 10)
        XCTAssertFalse(out.contains("n0"))
        XCTAssertTrue(Set(out).isDisjoint(with: names(Array(library.liked.prefix(15)))))
        XCTAssertTrue(names(picker.batch(found, after: [], limit: 20, familiar: 10, own: false)).allSatisfy { $0.hasPrefix("n") })
    }

    func testASkipDropsThatArtistButNotWhatWasQueuedByHand() {
        let queue = [track("0", by: "X"), track("1", by: "A"), track("2", by: "A"), track("3", by: "B"),
                     track("mine", by: "A"), track("4", by: "C"), track("5", by: "D")]
        let picks = Set(queue.filter { $0.title != "mine" }.map(\.id))
        let once = WavePicker.afterSkip(queue, at: 1, picks: picks, inARow: false)
        XCTAssertEqual(names(once), ["0", "1", "3", "mine", "4", "5"])
        XCTAssertEqual(names(WavePicker.afterSkip(once, at: 1, picks: picks, inARow: true)), ["0", "1", "3", "mine", "4"])
    }
}
