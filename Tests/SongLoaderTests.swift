import AVFoundation
import XCTest
@testable import hkotuner

@MainActor
final class SongLoaderTests: XCTestCase {
    /// YouTube refuses the plain file: the song still starts, from its playlist
    func testARefusedFileLeavesTheStream() async throws {
        let sound = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: sound) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 5))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: sound, settings: format.settings).write(from: buffer)

        // nothing listens on port 1, so the file is refused at once
        let refused = try XCTUnwrap(URL(string: "https://127.0.0.1:1/song.m4a"))
        let address = SongLoader.Address(url: refused, format: "m4a", hls: false, duration: 5, stream: sound)
        let began = Date()
        let found = try await SongLoader.first(address, "refusedfile")
        XCTAssertEqual(found.source.url, sound)
        XCTAssertEqual(found.address?.url, sound)
        XCTAssertNotNil(found.warm)
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }
}

/// YouTube's page waits for the listener: the song stays, with the reason and the way out
@MainActor
final class PageAsksTests: XCTestCase {
    func testTheSongWaitsForTheListener() {
        let player = Player.shared
        player.autoContinue = false
        player.play([.youtube(id: "agecheck001", title: "Test", artist: "Test"), .youtube(id: "agecheck002", title: "Next", artist: "Test")])
        defer { player.pause(); player.clearUpcoming() }
        player.pageWaits("ask")
        XCTAssertEqual(player.current?.videoId, "agecheck001")
        XCTAssertEqual(player.pageAsks, "ask")
        XCTAssertEqual(player.message, "ask")
        XCTAssertFalse(player.isLoading)
        player.pageAnswered()
        XCTAssertNil(player.pageAsks)
        XCTAssertTrue(player.isLoading)
    }
}

/// Starting YouTube's page interrupts the app's own sound: the page must go on
@MainActor
final class PageInterruptionTests: XCTestCase {
    func testThePageIsNotSilencedByItsOwnStart() {
        let before = UserDefaults.standard.object(forKey: "web.mode")
        UserDefaults.standard.set("always", forKey: "web.mode")
        let player = Player.shared
        player.autoContinue = false
        defer {
            player.pause()
            player.clearUpcoming()
            UserDefaults.standard.set(before, forKey: "web.mode")
        }
        player.play([.youtube(id: "interrupt01", title: "Test", artist: "Test")])
        XCTAssertEqual(player.kind, .page)
        player.interruption(began: true)
        XCTAssertEqual(player.kind, .page)
        XCTAssertTrue(player.isLoading)
    }
}
