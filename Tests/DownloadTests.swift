import AVFoundation
import Foundation
import XCTest
@testable import hkotuner

final class DownloadTests: XCTestCase {
    @MainActor
    func testBatchSkipsAnUncachedYouTubeTrackAfterVerification() async {
        let track = Track.youtube(id: "testBlock42", title: "Test track", artist: "Test artist")
        let downloads = Downloads.shared
        XCTAssertNil(downloads.source(for: track))

        do {
            try await downloads.keep(track, youtubeBlock: .verificationRequired)
            XCTFail("An uncached track should report the YouTube block")
        } catch YouTubeDownloadBlock.verificationRequired {
            XCTAssertFalse(downloads.activeTracks.contains { $0.id == track.id })
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testCancelledRequestDoesNotStartDownload() async {
        let track = Track.youtube(id: "testBlock43", title: "Test track", artist: "Test artist")
        let downloads = Downloads.shared
        let request = Task {
            try await downloads.keep(track, youtubeBlock: .verificationRequired)
        }
        request.cancel()

        do {
            try await request.value
            XCTFail("The cancelled operation should not start")
        } catch is CancellationError {
            XCTAssertFalse(downloads.activeTracks.contains { $0.id == track.id })
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testOnlyCompleteHTTPSAudioResponsesCanBeSaved() throws {
        let https = try XCTUnwrap(URL(string: "https://example.com/song.m4a"))
        let http = try XCTUnwrap(URL(string: "http://example.com/song.m4a"))
        func response(_ url: URL, _ code: Int) throws -> HTTPURLResponse {
            try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
        }

        XCTAssertNoThrow(try Downloads.validateFileResponse(response(https, 200)))
        XCTAssertThrowsError(try Downloads.validateFileResponse(response(https, 204)))
        XCTAssertThrowsError(try Downloads.validateFileResponse(response(https, 206)))
        XCTAssertThrowsError(try Downloads.validateFileResponse(response(https, 403)))
        XCTAssertThrowsError(try Downloads.validateFileResponse(response(http, 200)))
    }

    @MainActor
    func testAlternateLinkRequiresDirectHTTPSAudio() throws {
        let url = try Downloads.offlineAudioURL(" https://example.com/song.M4A?download=1#preview ")
        XCTAssertEqual(url.absoluteString, "https://example.com/song.M4A?download=1")
        XCTAssertThrowsError(try Downloads.offlineAudioURL("https://www.youtube.com/watch?v=testBlock42"))
        XCTAssertThrowsError(try Downloads.offlineAudioURL("http://example.com/song.mp3"))
        XCTAssertThrowsError(try Downloads.offlineAudioURL("https://user:password@example.com/song.mp3"))
        XCTAssertThrowsError(try Downloads.offlineAudioURL("https://example.com/movie.mp4"))
    }

    @MainActor
    func testLocalAudioSavesUnderOriginalCatalogTrack() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let id = String(UUID().uuidString.prefix(11))
        let track = Track.youtube(id: id, title: "Catalog title", artist: "Catalog artist")
        let downloads = Downloads.shared
        defer {
            try? downloads.remove(track)
            try? FileManager.default.removeItem(at: file)
        }

        try Data("not audio".utf8).write(to: file)
        do {
            try await downloads.keepFile(file, for: track)
            XCTFail("An invalid audio file must not be added")
        } catch {
            XCTAssertNil(downloads.source(for: track))
            XCTAssertFalse(downloads.activeTracks.contains { $0.id == track.id })
        }
        try FileManager.default.removeItem(at: file)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let silence = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128))
        silence.frameLength = 128
        let samples = try XCTUnwrap(silence.floatChannelData)
        for index in 0..<128 { samples[0][index] = 0 }
        do {
            let writer = try AVAudioFile(forWriting: file, settings: format.settings)
            try writer.write(from: silence)
        }

        try await downloads.keepFile(file, for: track)
        try FileManager.default.removeItem(at: file)
        let saved = try XCTUnwrap(downloads.source(for: track))
        XCTAssertTrue(saved.url.isFileURL)
        XCTAssertEqual(downloads.entries.first { $0.track.id == track.id }?.track, track)
        XCTAssertGreaterThan(try AVAudioFile(forReading: saved.url).length, 0)
    }
}
