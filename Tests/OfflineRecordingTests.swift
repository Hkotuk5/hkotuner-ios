import AVFoundation
import XCTest
@testable import hkotuner

final class OfflineRecordingTests: XCTestCase {
    @MainActor
    func testSaveFinishedPlaybackSurvivesCacheRemoval() async throws {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(11))
        let track = Track.youtube(id: id, title: "Offline test", artist: "hkotuner")
        let cache = AudioCache.cacheFile(id)
        defer {
            try? Downloads.shared.remove(track)
            try? FileManager.default.removeItem(at: cache)
        }
        do {
            let file = try AVAudioFile(forWriting: cache, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4410))
            buffer.frameLength = 4410
            try file.write(from: buffer)
        }
        try await Downloads.shared.keep(track)
        try FileManager.default.removeItem(at: cache)
        let saved = try XCTUnwrap(Downloads.shared.source(for: track))
        XCTAssertTrue(saved.url.isFileURL)
        XCTAssertTrue(Player.isOnPhone(track))
        let audio = try await AVURLAsset(url: saved.url).loadTracks(withMediaType: .audio)
        XCTAssertFalse(audio.isEmpty)
    }

    func testBackgroundSelectionRequiresArtistTitleAndCloseDuration() {
        let song = Track.youtube(id: "11111111111", title: "Test!", artist: "Singer", duration: 180)
        var candidate = Track.youtube(id: "22222222222", title: "test", artist: "SINGER", duration: 182)
        XCTAssertTrue(Downloads.matchesRecording(song, candidate))
        candidate.artist = "Another artist"
        XCTAssertFalse(Downloads.matchesRecording(song, candidate))
        candidate.artist = song.artist
        candidate.duration = 210
        XCTAssertFalse(Downloads.matchesRecording(song, candidate))
        candidate.duration = nil
        XCTAssertFalse(Downloads.matchesRecording(song, candidate))
    }
}
