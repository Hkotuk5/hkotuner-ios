import XCTest
@testable import hkotuner

final class DownloadTests: XCTestCase {
    func testChoicesStartWithTheSameLengthAndLeavePreviewsOut() {
        let song = Track.youtube(id: "original001", title: "Song", artist: "A", duration: 236)
        let found = [("original001", 236.0), ("remix000001", 95), ("preview0001", 30), ("sameone0001", 235), ("unknown0001", 0)]
            .map { Track.youtube(id: $0.0, title: "x", artist: "y", duration: $0.1 == 0 ? nil : $0.1) }
        XCTAssertEqual(Downloads.choices(for: song, among: found).map(\.videoId), ["sameone0001", "remix000001", "unknown0001"])
    }

    @MainActor
    func testBatchSkipsAnUncachedYouTubeTrackAfterVerification() async {
        let track = Track.youtube(id: "testBlock42", title: "Test track", artist: "Test artist")
        let downloads = Downloads.shared
        XCTAssertNil(downloads.source(for: track))

        do {
            try await downloads.keep(track, youtubeBlock: .verificationRequired)
            XCTFail("An uncached track should report the YouTube block")
        } catch YouTubeDownloadBlock.verificationRequired {
            XCTAssertFalse(downloads.running.contains(track.id))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
