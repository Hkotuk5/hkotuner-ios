import XCTest
@testable import hkotuner

final class ListeningToolsTests: XCTestCase {
    let a = Track.youtube(id: "12345678901", title: "Lumière", artist: "Antoine", duration: 123)
    let b = Track.youtube(id: "12345678902", title: "Ветер", artist: "Север")

    func testLibraryMatchesAcrossFieldsAndSources() {
        var library = Library()
        library.liked = [a]
        library.history = [a, b]
        XCTAssertEqual(ListeningTools.matches(" antoine   LUMIERE ", in: library, downloads: [a]), [a])
        XCTAssertEqual(ListeningTools.matches("вет", in: library, downloads: []), [b])
        library.disliked = [b]
        XCTAssertEqual(ListeningTools.matches("Север", in: library, downloads: [b]), [])
        XCTAssertTrue(ListeningTools.matches("  ", in: library, downloads: [a]).isEmpty)
    }

    func testQueuePreservesOrderAndMarksPartialTime() {
        XCTAssertEqual(ListeningTools.unique([b, a, b]), [b, a])
        XCTAssertEqual(ListeningTools.duration([a, b]), "2:03+")
        XCTAssertEqual(ListeningTools.duration([a, a]), "4:06")
        XCTAssertNil(ListeningTools.duration([b]))
    }
}
