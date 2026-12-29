import XCTest
@testable import hkotuner

final class WaterTests: XCTestCase {
    func testABeatMakesOneRingThatSpreadsAndCalmsDown() {
        let pool = Pool()
        pool.fit(song: 7, wide: 76, high: 76)
        func energy() -> Float { pool.now.reduce(0) { $0 + $1 * $1 } }
        func wet() -> Int { pool.now.filter { abs($0) > 0.02 }.count }
        pool.drop(x: 38, y: 38, radius: 4.2, power: 2.3)
        let loud = energy(), first = wet()
        XCTAssertGreaterThan(loud, 1)
        for i in 0..<30 { pool.run(at: Double(i) / 30, playing: false, clock: 0, beats: BeatMap(), guest: false) }
        XCTAssertGreaterThan(wet(), first * 3, "the ring spreads")
        for i in 30..<600 { pool.run(at: Double(i) / 30, playing: false, clock: 0, beats: BeatMap(), guest: true) }
        XCTAssertTrue(pool.now.allSatisfy(\.isFinite))
        XCTAssertLessThan(energy(), loud * 0.05, "and calms down")
        XCTAssertEqual(pool.cat, 1, "the cat came on the pause")
    }

    func testTheWaterMovesWithoutBeatsToo() {
        let pool = Pool()
        pool.fit(song: 1, wide: 76, high: 60)
        for i in 0..<60 { pool.run(at: 100 + Double(i) / 30, playing: true, clock: Double(i) / 30, beats: BeatMap(), guest: false) }
        XCTAssertGreaterThan(pool.now.filter { abs($0) > 0.02 }.count, 50)
        XCTAssertGreaterThan(CatDots.spots.count, 300)
        XCTAssertTrue(CatDots.spots.contains { $0.eye != nil })
        // the drawing is even: as many dots on the left as on the right
        let left = CatDots.spots.filter { $0.x < -0.02 }.count, right = CatDots.spots.filter { $0.x > 0.02 }.count
        XCTAssertLessThan(abs(left - right), 60)
    }

    @MainActor
    func testWithoutNetworkOnlySongsOnThePhonePlay() async {
        let offline = Offline.shared, player = Player.shared
        offline.chosen = true
        defer { offline.chosen = false }
        let away = Track.youtube(id: "zzzzzzzzzzz", title: "Away", artist: "Band")
        XCTAssertFalse(offline.canPlay(away))
        player.play([away])
        XCTAssertFalse(player.isLoading, "no network is waited for")
        XCTAssertNotNil(player.message)
        do {
            _ = try await YTMusic.search("song")
            XCTFail("a request went out")
        } catch {}
    }

    func testWaveWords() {
        XCTAssertEqual(WaveTuning.words(genre: "", mood: 50, energy: 50), "Под твой вкус")
        XCTAssertEqual(WaveTuning.words(genre: "Рок", mood: 20, energy: 80), "Рок, грустное, с драйвом")
    }
}
