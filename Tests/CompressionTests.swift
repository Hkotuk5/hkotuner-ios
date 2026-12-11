import AVFoundation
import XCTest
@testable import hkotuner

final class CompressionTests: XCTestCase {
    func testInstallingSmallerCopyCountsBytesAndKeepsOriginalOnIndexFailure() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let original = dir.appendingPathComponent("song.wav")
        let source = Data(repeating: 1, count: 1000)
        try source.write(to: original)
        let copy = dir.appendingPathComponent("small.m4a")
        let small = Data(repeating: 2, count: 125)
        try small.write(to: copy)
        XCTAssertThrowsError(try OfflineCompression.install(copy, replacing: original) { _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertEqual(try Data(contentsOf: original), source)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["song.wav"])

        try small.write(to: copy)
        var indexed: URL?
        XCTAssertEqual(try OfflineCompression.install(copy, replacing: original) { indexed = $0 }, 875)
        let final = try XCTUnwrap(indexed)
        XCTAssertEqual(try Data(contentsOf: final), small)
        XCTAssertFalse(fm.fileExists(atPath: original.path))

        try Data(repeating: 3, count: 80).write(to: copy)
        XCTAssertEqual(try OfflineCompression.install(copy, replacing: final) { _ in XCTFail("Filename changed") }, 45)
        XCTAssertEqual(try Data(contentsOf: final).count, 80)
    }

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
