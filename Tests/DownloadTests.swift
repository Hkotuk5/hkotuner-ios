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
}
