import XCTest
@testable import hkotuner

final class OfflineRecordingTests: XCTestCase {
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
