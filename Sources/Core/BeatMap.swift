import AVFoundation

/// The bass hits of a song, found ahead in its file: the kick meter of
/// crates/hk-audio/src/beat.rs, which hears the low end in 10 ms steps.
/// Knowing them ahead, the screen moves exactly with the sound.
struct BeatMap: Equatable {
    struct Beat: Equatable {
        let time: Double
        /// 0.45…1
        let power: Double
    }

    static let lifetime = 0.85
    private(set) var beats: [Beat] = []

    /// the beats still seen at `time`: how long ago and how hard
    func ages(at time: Double) -> [(age: Double, power: Double)] {
        var low = 0, high = beats.count
        while low < high {
            let middle = (low + high) / 2
            if beats[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        var out: [(age: Double, power: Double)] = []
        while low > 0, time - beats[low - 1].time < Self.lifetime {
            low -= 1
            out.append((time - beats[low].time, beats[low].power))
        }
        return out
    }

    /// the beats heard since `start`; none when the song was moved back or far ahead
    func beats(after start: Double, upTo end: Double) -> [Beat] {
        guard end > start, end - start < 1 else { return [] }
        var low = 0, high = beats.count
        while low < high {
            let middle = (low + high) / 2
            if beats[middle].time <= start { low = middle + 1 } else { high = middle }
        }
        return Array(beats[low...].prefix { $0.time <= end })
    }

    /// how far the beats push at `time`, 0…1: quickly out, slowly back
    func kick(at time: Double) -> Double {
        ages(at: time).map { beat in
            let back = max(0, 1 - (beat.age - 0.05) / 0.5)
            return (beat.age < 0.05 ? beat.age / 0.05 : back * back) * beat.power
        }.max() ?? 0
    }

    static func read(_ url: URL) -> BeatMap {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65_536) else { return BeatMap() }
        var meter = Meter(rate: file.processingFormat.sampleRate)
        while file.framePosition < file.length, !Task.isCancelled {
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            meter.listen(channels[0], channels[file.processingFormat.channelCount > 1 ? 1 : 0], count: Int(buffer.frameLength))
        }
        return BeatMap(beats: meter.beats)
    }

    struct Meter {
        private(set) var beats: [Beat] = []
        private let step: Int
        private let coef: Float
        private let envelope: Float
        private let usualK = Float(1 - exp(-0.01 / 1.5))
        private var low: (Float, Float) = (0, 0)
        private var energy: Float = 0
        private var broadband: Float = 0
        private var filled = 0
        private var steps = 0
        private var since = 1_000
        private var usual: Float?
        private var past: [Float] = [0, 0, 0]
        private var candidate: (age: Int, peak: Float, strength: Float)?

        init(rate: Double) {
            step = max(1, Int(rate * 0.01))
            coef = Float(1 - exp(-2 * Double.pi * 115 / rate))
            envelope = Float(1 - exp(-1 / (rate * 0.01)))
        }

        mutating func listen(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int) {
            for i in 0..<count {
                let l = left[i], r = right[i]
                // two one-pole low-passes in a row: 12 dB an octave above the cutoff
                low.0 += ((l + r) * 0.5 - low.0) * coef
                low.1 += (low.0 - low.1) * coef
                energy += (low.1 * low.1 - energy) * envelope
                broadband += ((l * l + r * r) * 0.5 - broadband) * envelope
                filled += 1
                if filled == step {
                    filled = 0
                    steps += 1
                    judge()
                }
            }
        }

        private mutating func judge() {
            since += 1
            let usual = self.usual ?? energy
            let before = past.min() ?? 0
            past.removeFirst()
            past.append(energy)
            // a short, decaying low transient; a bass note that just gets louder stays near its peak
            if let (age, highest, strength) = candidate {
                candidate = nil
                let peak = max(highest, energy)
                if age >= 2 && (energy < peak * 0.58 || (peak > 0.012 && energy < peak * 0.86)) {
                    since = age
                    beats.append(Beat(time: Double(steps - age) * 0.01, power: 0.45 + 0.55 * Double(strength)))
                } else if age < 8 {
                    candidate = (age + 1, peak, strength)
                }
            } else if since >= 25 && energy > before * 1.3 && energy > 1e-5 && energy > broadband * 0.17
                        && (energy > usual * 1.6 || (energy > 0.012 && energy > usual * 0.72)) {
                candidate = (1, energy, min(1, max(0, (energy / max(usual, 1e-5) - 1) / 3)))
            }
            self.usual = usual + (energy - usual) * usualK
        }
    }
}

/// The wave and the big player show the same song: its file is read once.
actor BeatReader {
    static let shared = BeatReader()
    private var last: (file: URL, reading: Task<BeatMap, Never>)?

    func map(of file: URL) async -> BeatMap {
        if let last, last.file == file { return await last.reading.value }
        last?.reading.cancel()
        let reading = Task.detached(priority: .utility) { BeatMap.read(file) }
        last = (file, reading)
        return await reading.value
    }
}
