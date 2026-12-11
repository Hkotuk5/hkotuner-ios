import AVFoundation
import XCTest
@testable import hkotuner

final class CompressionTests: XCTestCase {
    func testCompactCopyIsSmallerAndContainsWholeSong() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
            pcm.frameLength = 44100
            for i in 0..<44100 { pcm.floatChannelData![0][i] = Float(sin(Double(i) * 0.1) * 0.5) }
            for _ in 0..<3 { try file.write(from: pcm) }
        }
        XCTAssertNil(try OfflineCompression.compact(url, bitrate: 0))
        let compact = try XCTUnwrap(OfflineCompression.compact(url, bitrate: 64000))
        defer { try? FileManager.default.removeItem(at: compact) }
        let result = try AVAudioFile(forReading: compact)
        XCTAssertEqual(Double(result.length) / result.processingFormat.sampleRate, 3, accuracy: 0.12)
        XCTAssertLessThan(try Data(contentsOf: compact).count, try Data(contentsOf: url).count)
    }
}
