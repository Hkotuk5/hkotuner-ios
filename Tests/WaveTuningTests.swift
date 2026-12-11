import XCTest
@testable import hkotuner

final class WaveTuningTests: XCTestCase {
    func testWaveSettings() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        XCTAssertEqual(WaveTuning.query("", defaults: prefs), "")
        prefs.set("discover", forKey: "wave.mode")
        XCTAssertEqual(WaveTuning.familiarCount(20, defaults: prefs), 3)
        prefs.set(65.0, forKey: "wave.discovery")
        XCTAssertEqual(WaveTuning.familiarCount(20, defaults: prefs), 7)
        prefs.set(10.0, forKey: "wave.mood")
        prefs.set(80.0, forKey: "wave.energy")
        XCTAssertEqual(WaveTuning.query("pop", defaults: prefs), "pop melancholic energetic")
    }
}
