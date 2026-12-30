import AVFoundation
import UniformTypeIdentifiers
import XCTest
@testable import hkotuner

/// Songs that come as a list of parts are saved as one file the player opens.
final class PlaylistDownloadTests: XCTestCase {
    private final class PartServer: URLProtocol {
        nonisolated(unsafe) static var files: [String: Data] = [:]
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let data = Self.files[request.url!.lastPathComponent]
            let response = HTTPURLResponse(url: request.url!, statusCode: data == nil ? 403 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data { client?.urlProtocol(self, didLoad: data) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private final class Segments: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
        var header = Data(), parts: [Data] = []
        func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData data: Data, segmentType: AVAssetSegmentType) {
            if segmentType == .initialization { header = data } else { parts.append(data) }
        }
    }

    private let rate = 44_100.0

    private func tone(seconds: Double) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)))
        buffer.frameLength = buffer.frameCapacity
        // quiet first, loud later: the parts differ in size as in a real song
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = i < 88_200 ? 0 : Float.random(in: -0.4...0.4) }
        return buffer
    }

    private func save(_ playlist: String) async throws -> (format: String, seconds: Double) {
        PartServer.files["list.m3u8"] = Data(playlist.utf8)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PartServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let format = try await PlaylistDownload.fetch(URL(string: "https://audio.test/list.m3u8")!, to: temp, session: session)
        let file = temp.appendingPathExtension(format)
        try FileManager.default.moveItem(at: temp, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let playable = try await AVURLAsset(url: file).load(.isPlayable)
        XCTAssertTrue(playable)
        // the engine reads it to the end, and knows how long it is
        let audio = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 65_536))
        var frames = 0
        while audio.framePosition < audio.length {
            try audio.read(into: buffer)
            if buffer.frameLength == 0 { break }
            frames += Int(buffer.frameLength)
        }
        XCTAssertEqual(Double(audio.length) / rate, Double(frames) / rate, accuracy: 0.2)
        return (format, Double(frames) / rate)
    }

    func testYouTubePartsBecomeOneFile() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aac")
        defer { try? FileManager.default.removeItem(at: source) }
        do {
            let file = try AVAudioFile(forWriting: source, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                                                    AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
            try file.write(from: tone(seconds: 8))
        }
        // cut it at a frame, and give each half the tag YouTube puts there
        let bytes = [UInt8](try Data(contentsOf: source))
        var at = 0
        while at < bytes.count / 2 { at += Int(bytes[at + 3] & 3) << 11 | Int(bytes[at + 4]) << 3 | Int(bytes[at + 5]) >> 5 }
        let tag = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 5, 1, 2, 3, 4, 5])
        PartServer.files = ["a": tag + Data(bytes[..<at]), "b": tag + Data(bytes[at...])]
        let saved = try await save("#EXTM3U\n#EXTINF:4,\nhttps://audio.test/a\n#EXTINF:4,\nb\n#EXT-X-ENDLIST\n")
        XCTAssertEqual(saved.format, "aac")
        XCTAssertEqual(saved.seconds, 8, accuracy: 0.3)
    }

    func testSoundCloudPartsBecomeOneFile() async throws {
        let segments = Segments()
        let writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: 2, preferredTimescale: 1)
        writer.initialSegmentStartTime = .zero
        writer.delegate = segments
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let buffer = try tone(seconds: 8)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try block(buffer), formatDescription: buffer.format.formatDescription,
            sampleCount: CMItemCount(buffer.frameLength), presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
        XCTAssertTrue(input.append(try XCTUnwrap(sample)))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertGreaterThan(segments.parts.count, 1)

        PartServer.files = ["head": segments.header]
        var playlist = "#EXTM3U\n#EXT-X-MAP:URI=\"head\"\n"
        for (i, part) in segments.parts.enumerated() {
            PartServer.files["p\(i)"] = part
            playlist += "#EXTINF:2,\np\(i)\n"
        }
        let saved = try await save(playlist + "#EXT-X-ENDLIST\n")
        XCTAssertEqual(saved.format, "m4a")
        XCTAssertEqual(saved.seconds, 8, accuracy: 0.3)
    }

    private func block(_ buffer: AVAudioPCMBuffer) throws -> CMBlockBuffer {
        let count = Int(buffer.frameLength) * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let made = try XCTUnwrap(block)
        XCTAssertEqual(CMBlockBufferReplaceDataBytes(with: buffer.floatChannelData![0], blockBuffer: made, offsetIntoDestination: 0, dataLength: count), noErr)
        return made
    }

    func testProtectedMasterAndCutPlaylistsAreLeftAlone() {
        let url = URL(string: "https://audio.test/list.m3u8")!
        for text in ["#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\na\n#EXT-X-ENDLIST", "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\na\n#EXT-X-ENDLIST",
                     "#EXTM3U\n#EXTINF:4,\na", "<html>"] {
            XCTAssertThrowsError(try PlaylistDownload.parts(of: text, at: url)) { XCTAssertTrue($0 is PlaylistDownload.Unsupported) }
        }
    }
}
