import AVFoundation

enum OfflineCompression {
    /// Publish the new filename before retiring the original so an interrupted update stays playable.
    static func install(_ copy: URL, replacing original: URL, updateIndex: (URL) throws -> Void) throws -> Int64 {
        let fm = FileManager.default
        let before = try fm.attributesOfItem(atPath: original.path)[.size] as? NSNumber
        let after = try fm.attributesOfItem(atPath: copy.path)[.size] as? NSNumber
        guard let before = before?.int64Value, let after = after?.int64Value else { throw CocoaError(.fileReadUnknown) }
        guard after > 0, after < before else { return 0 }
        if original.pathExtension.lowercased() == "m4a" {
            _ = try fm.replaceItemAt(original, withItemAt: copy)
        } else {
            let target = original.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".m4a")
            try fm.moveItem(at: copy, to: target)
            do { try updateIndex(target) }
            catch { try? fm.removeItem(at: target); throw error }
            try fm.removeItem(at: original)
        }
        return before - after
    }

    /// Returns a temporary AAC copy only when it saves space. The caller owns that copy.
    static func compact(_ source: URL, bitrate: Int) throws -> URL? {
        guard bitrate > 0 else { return nil }
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let seconds = Double(input.length) / format.sampleRate
        let original = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard seconds > 0, Double(original) > seconds * Double(bitrate) / 8 * 1.05,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384) else { return nil }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: destination) } }
        do {
            let output = try AVAudioFile(forWriting: destination, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: bitrate
            ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            while input.framePosition < input.length {
                try Task.checkCancellation()
                try input.read(into: buffer)
                guard buffer.frameLength > 0 else { return nil }
                try output.write(from: buffer)
            }
        }
        let bytes = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes > 0, bytes < original else { return nil }
        keep = true
        return destination
    }
}
