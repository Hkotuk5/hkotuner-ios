import XCTest
@testable import hkotuner

/// What must never be lost: the library and the numbers on the disk.
@MainActor
final class StoreFileTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private var file: URL { dir.appendingPathComponent("library.json") }
    private let song = Track.youtube(id: "dQw4w9WgXcQ", title: "T", artist: "A")

    override func setUpWithError() throws {
        UserDefaults.standard.set(false, forKey: "offlineLikes")
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func testChangesReachTheDiskAndComeBack() throws {
        let store = LibraryStore(fileURL: file)
        store.toggleLike(song)
        let id = store.createPlaylist("  Road ", tracks: [song])
        store.pushHistory(song)
        store.flush()
        let again = LibraryStore(fileURL: file)
        XCTAssertEqual(again.liked, [song])
        XCTAssertTrue(again.isLiked(song))
        XCTAssertEqual(again.playlist(id)?.name, "Road")
        XCTAssertEqual(again.history, [song])
    }

    /// the file the old app left behind
    func testTheOldFormatIsRead() throws {
        var old = Library()
        old.liked = [song]
        old.playlists = [Playlist(id: "pl-1", name: "Old", tracks: [song], createdAt: 1)]
        try JSONEncoder().encode(old).write(to: file)
        let store = LibraryStore(fileURL: file)
        XCTAssertEqual(store.liked, [song])
        XCTAssertEqual(store.playlists.map(\.name), ["Old"])
        XCTAssertFalse(store.lost)
    }

    func testABrokenFileIsKeptAside() throws {
        try Data("{oops".utf8).write(to: file)
        let store = LibraryStore(fileURL: file)
        XCTAssertTrue(store.lost)
        XCTAssertNotNil(store.lastError)
        store.toggleLike(song)
        store.flush()
        let kept = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("broken") }
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [Data("{oops".utf8)])
        XCTAssertEqual(LibraryStore(fileURL: file).liked, [song])
    }

    /// a folder in the file's place opens as little as a file on a locked phone
    func testAFileThatDoesNotOpenIsNotWrittenOver() throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let store = LibraryStore(fileURL: file)
        XCTAssertTrue(store.locked)
        store.toggleLike(song)
        XCTAssertTrue(store.liked.isEmpty)
        try FileManager.default.removeItem(at: file)
        var saved = Library()
        saved.liked = [song]
        try JSONEncoder().encode(saved).write(to: file)
        store.reloadIfLocked()
        XCTAssertFalse(store.locked)
        XCTAssertEqual(store.liked, [song])
    }

    func testListenedSecondsAreCountedInPortions() {
        let stats = StatsStore(fileURL: dir.appendingPathComponent("stats.json"))
        for _ in 0..<20 { stats.listen(song, seconds: 0.5) }
        XCTAssertEqual(stats.seconds(lastDays: 1), 0, "a playing song does not redraw the screens")
        stats.flush()
        XCTAssertEqual(StatsStore(fileURL: dir.appendingPathComponent("stats.json")).seconds(lastDays: 1), 10, accuracy: 0.01)
    }
}
