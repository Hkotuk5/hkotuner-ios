import AVFoundation
import Combine

/// What makes the sound. A file goes through the equalizer, a stream through
/// AVPlayer, and a song YouTube refuses to hand over plays on its own page.
@MainActor
final class SoundOutput {
    enum Kind { case none, file, stream, page }

    private(set) var kind = Kind.none
    private(set) var length: Double = 0
    /// YouTube's page is showing an ad
    private(set) var ad = false
    var onPlaying: ((Bool) -> Void)?
    var onLength: ((Double) -> Void)?
    var onAd: ((Bool) -> Void)?
    var onFinish: (() -> Void)?
    var onFail: ((String) -> Void)?
    /// YouTube's page waits for the listener
    var onAsks: ((String) -> Void)?

    private let engine = EnginePlayer()
    private let page = WebPlayer.shared
    private var stream = AVPlayer()
    private var pageTime: Double = 0
    private var streamPlaying: AnyCancellable?
    private var streamFailed: AnyCancellable?
    private var ends = Set<AnyCancellable>()
    private var timing: Task<Void, Never>?
    private var reference: Double?
    private var streamEnd: Double?

    init() {
        engine.onFinish = { [weak self] in self?.onFinish?() }
        page.onState = { [weak self] in self?.pageMoved($0) }
        page.onEnded = { [weak self] in if self?.kind == .page { self?.onFinish?() } }
        page.onError = { [weak self] in if self?.kind == .page { self?.onFail?($0) } }
        page.onAsks = { [weak self] in if self?.kind == .page { self?.onAsks?($0) } }
        let center = NotificationCenter.default
        center.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: DispatchQueue.main).sink { [weak self] note in
            guard let self, self.kind == .stream, let item = note.object as? AVPlayerItem, item === self.stream.currentItem else { return }
            self.onFinish?()
        }.store(in: &ends)
        center.publisher(for: .AVPlayerItemFailedToPlayToEndTime).receive(on: DispatchQueue.main).sink { [weak self] note in
            guard let self, self.kind == .stream, let item = note.object as? AVPlayerItem, item === self.stream.currentItem else { return }
            self.onFail?("воспроизведение прервалось")
        }.store(in: &ends)
        follow()
    }

    /// the playing file, for hearing its beats ahead
    var file: URL? { kind == .file ? engine.url : nil }

    var time: Double {
        switch kind {
        case .none: return 0
        case .file: return engine.currentTime
        case .page: return pageTime
        case .stream:
            let seconds = stream.currentTime().seconds
            return seconds.isFinite ? min(seconds, streamEnd ?? seconds) : 0
        }
    }

    // MARK: starting

    func open(_ found: SongLoader.Found, length known: Double?, level: Float, fade: Float, at start: Double) {
        stop()
        length = known ?? 0
        if case .file(let url) = found.source {
            do {
                try engine.open(url)
                engine.setLevel(level)
                engine.setFade(fade)
                try engine.play(from: start)
                kind = .file
                setLength(engine.duration)
                onPlaying?(true)
                return
            } catch {
                // a file the engine cannot read may still play in AVPlayer
                engine.stop()
            }
        }
        let item: AVPlayerItem
        if let warm = found.warm, let ready = warm.player.currentItem, ready.status != .failed {
            warm.release()
            stream = warm.player
            follow()
            item = ready
        } else {
            item = AVPlayerItem(url: found.source.url)
            item.preferredPeakBitRate = Double(AudioQuality.current.rawValue * 1000)
            stream.replaceCurrentItem(with: item)
        }
        kind = .stream
        if case .stream(_, let duration) = found.source { reference = StreamTiming.valid(duration) ?? StreamTiming.valid(known) }
        setLength(reference ?? 0)
        streamFailed = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] status in
            guard status == .failed, let self, let item, item === self.stream.currentItem else { return }
            self.onFail?(item.error?.localizedDescription ?? "ошибка воспроизведения")
        }
        stream.volume = fade
        if start > 0, reference.map({ start < $0 }) ?? true {
            stream.seek(to: CMTime(seconds: start, preferredTimescale: 600))
            stream.play()
        } else if item.status == .readyToPlay, item.isPlaybackLikelyToKeepUp {
            stream.playImmediately(atRate: 1)
        } else {
            stream.play()
        }
        let url = found.source.url
        if reference == nil, url.scheme == "https", url.pathExtension.lowercased() == "m3u8" {
            timing = Task { [weak self, weak item] in
                guard let duration = await HLSPlaylistTiming.read(url), !Task.isCancelled,
                      let self, let item, item === self.stream.currentItem else { return }
                self.reference = duration
                self.measure()
            }
        }
    }

    func openPage(_ videoId: String, at start: Double?) {
        stop()
        kind = .page
        pageTime = start ?? 0
        page.play(videoId: videoId, at: start)
    }

    func stop() {
        if kind == .page { page.stop() }
        kind = .none
        engine.stop()
        stream.pause()
        stream.replaceCurrentItem(with: nil)
        streamFailed = nil
        timing?.cancel()
        reference = nil
        streamEnd = nil
        length = 0
        if ad { ad = false; onAd?(false) }
    }

    // MARK: controls

    func play() throws {
        switch kind {
        case .none: break
        case .file: try engine.play(); onPlaying?(true)
        case .stream: stream.play()
        case .page: page.setPlaying(true)
        }
    }

    func pause() {
        switch kind {
        case .none: break
        case .file: engine.pause()
        case .stream: stream.pause()
        case .page: page.setPlaying(false)
        }
        onPlaying?(false)
    }

    func seek(to seconds: Double) {
        switch kind {
        case .none: break
        case .file: engine.seek(to: seconds)
        case .stream: stream.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        case .page: pageTime = seconds; page.seek(to: seconds)
        }
    }

    func setLevel(_ value: Float) { engine.setLevel(value) }
    func setEqualizer(on: Bool, gains: [Double]) { engine.setEqualizer(on: on, gains: gains) }

    func setFade(_ value: Float) {
        engine.setFade(value)
        stream.volume = value
    }

    func refreshPage() { if kind == .page { page.refreshPlaybackState() } }

    /// a stream reports its length late and sometimes wrong
    func measure() {
        guard kind == .stream, let item = stream.currentItem else { return }
        let found = StreamTiming(reported: item.duration.seconds, reference: reference)
        if streamEnd != found.end {
            streamEnd = found.end
            item.forwardPlaybackEndTime = found.end.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .invalid
        }
        setLength(found.length)
    }

    // MARK: listening to the backends

    private func setLength(_ value: Double) {
        guard value > 0, abs(value - length) > 0.5 else { return }
        length = value
        onLength?(value)
    }

    private func follow() {
        stream.automaticallyWaitsToMinimizeStalling = true
        stream.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        let watched = stream
        streamPlaying = watched.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self, weak watched] status in
            guard let self, self.kind == .stream, watched === self.stream else { return }
            self.onPlaying?(status != .paused)
        }
    }

    private func pageMoved(_ state: WebPlayer.State) {
        guard kind == .page else { return }
        if state.ad != ad { ad = state.ad; onAd?(ad) }
        if !state.ad {
            pageTime = state.time
            setLength(state.duration)
        }
        // until the first second sounds the page is still loading
        if state.paused || state.ad || state.time > 0 { onPlaying?(!state.paused) }
    }
}
