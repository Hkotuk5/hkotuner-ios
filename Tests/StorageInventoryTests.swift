import XCTest
@testable import hkotuner

final class StorageInventoryTests: XCTestCase {
    func testCountsCompletedMediaAndOwnedBackups() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func file(_ path: String, _ bytes: Int) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: url)
        }
        try file("offline/legacy.m4a", 5)
        try file("offline/downloads.json", 11)
        try file("album.movpkg/audio/segment", 8)
        try file("cache/test.m4a", 3)
        try file("cache/playing.part", 9)
        try file("backups/hkotuner-iphone-2026-12-10.json", 4)
        try file("backups/my-library.json", 6)
        try file("tmp/hkotuner-iphone-2026-12-11.json", 2)
        let result = try StorageInventory.scan(offline: root.appendingPathComponent("offline"),
            packages: [root.appendingPathComponent("album.movpkg")], backups: root.appendingPathComponent("backups"),
            temporary: root.appendingPathComponent("tmp"), cache: root.appendingPathComponent("cache"))
        XCTAssertEqual(result.items[.songs]?.map(\.bytes).sorted(), [5, 8])
        XCTAssertEqual(result.items[.cache]?.map(\.bytes), [3])
        XCTAssertEqual(result.items[.backups]?.map(\.bytes).sorted(), [2, 4])
    }
}
