import AVFoundation
import Combine
import SwiftUI

/// The queue and its controls. Finding a song is SongLoader's work, making the
/// sound is SoundOutput's. Each property is watched by itself: `position` moves
/// twice a second and redraws only the progress line that reads it.
@MainActor
@Observable
final class Player {
    static let shared = Player()

    enum Repeat: String { case off, all, one }

    private(set) var queue: [Track] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var position: Double = 0
    private(set) var length: Double = 0
    private(set) var isWave = false
    private(set) var kind = SoundOutput.Kind.none
    private(set) var ad = false
    /// the playing file, nil while a stream or YouTube's page plays
    private(set) var file: URL?
    private(set) var sleepAt: Date?
    private(set) var sleepAfterTrack = false
    var repeatMode = Repeat.off
    /// similar songs follow when the queue ends
    var autoContinue = true
    /// one line for the listener, shown over any screen
    var message: String?
    /// what YouTube's page wants from the listener before this song can play
    private(set) var pageAsks: String?

    @ObservationIgnored let output = SoundOutput()
    @ObservationIgnored private let loader = SongLoader()
    @ObservationIgnored private let lockScreen = LockScreen()
    @ObservationIgnored private let wave = Wave()
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var extending: Task<Void, Never>?
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var address: (id: String, value: SongLoader.Address)?
    /// after a bot check YouTube is not asked for songs for a while
    @ObservationIgnored private var refusedUntil = Date.distantPast
    /// YouTube's page did not start: it is not waited for again for a while
    @ObservationIgnored private var pageBrokenUntil = Date.distantPast
    /// why the current song could not be found; nil until that happens
    @ObservationIgnored private var refusal: Error?
    /// the song that had its second attempt, and where in the song that was
    @ObservationIgnored private var retried: (id: String, at: Double)?
    /// seconds a playing stream has stood still
    @ObservationIgnored private var stuck: Double = 0
    /// where a song that is not loaded yet will start
    @ObservationIgnored private var resumeAt: Double?
    @ObservationIgnored private var failures = 0
    /// changes when a song is loaded or paused: a wait begun before that is over
    @ObservationIgnored private var turn = 0
    /// the listener wants music now, whatever the sound is doing
    @ObservationIgnored private var wanted = false
    /// a call stopped the music, not the listener
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var heard: Double = 0
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var sinceSave: Double = 0
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var bag = Set<AnyCancellable>()

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var upcoming: [Track] { index + 1 < queue.count ? Array(queue[(index + 1)...]) : [] }

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        output.setEqualizer(on: AudioSettings.shared.eqOn, gains: AudioSettings.shared.gains)
        output.onPlaying = { [weak self] in self?.playing($0) }
        output.onLength = { [weak self] in self?.length = $0; self?.tellLockScreen() }
        output.onAd = { [weak self] in self?.ad = $0 }
        output.onFinish = { [weak self] in self?.finished() }
        output.onFail = { [weak self] in self?.soundFailed($0) }
        output.onAsks = { [weak self] in self?.pageWaits($0) }
        watchAudioSession()
        restoreSession()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    // MARK: what to play

    /// a list from one of its songs
    func play(_ tracks: [Track], at start: Int = 0) {
        guard tracks.indices.contains(start) else { return }
        begin(tracks, at: start, wave: false)
    }

    /// one song; similar ones follow it
    func playSingle(_ track: Track) {
        autoContinue = true
        begin([track], at: 0, wave: false)
    }

    func shuffle(_ tracks: [Track]) { play(tracks.shuffled()) }

    func startWave() {
        starting?.cancel()
        loading?.cancel()
        turn += 1
        resumeAt = position
        output.stop()
        refreshKind()
        isPlaying = false
        isWave = true
        autoContinue = true
        isLoading = true
        message = nil
        starting = Task {
            do {
                let songs = try await wave.start()
                try Task.checkCancellation()
                starting = nil
                begin(songs, at: 0, wave: true)
            } catch {
                guard !Task.isCancelled else { return }
                starting = nil
                isLoading = false
                isWave = false
                message = error.localizedDescription
            }
        }
    }

    private func begin(_ tracks: [Track], at start: Int, wave: Bool) {
        if !wave {
            starting?.cancel()
            starting = nil
        }
        extending?.cancel()
        extending = nil
        isWave = wave
        queue = tracks
        index = start
        failures = 0
        load()
    }

    // MARK: the queue

    func playNext(_ track: Track) {
        guard let now = current else { return playSingle(track) }
        guard track.id != now.id else { return }
        var rest = upcoming
        rest.removeAll { $0.id == track.id }
        queue = Array(queue[...index]) + [track] + rest
        warmNext()
    }

    func addToQueue(_ tracks: [Track]) {
        guard current != nil else { return play(tracks) }
        let waiting = Set(queue[index...].map(\.id))
        queue += tracks.filter { !waiting.contains($0.id) }
        warmNext()
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        load()
    }

    /// `offsets` count from the first upcoming song
    func removeUpcoming(at offsets: IndexSet) {
        var rest = upcoming
        rest.remove(atOffsets: offsets)
        setUpcoming(rest)
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        var rest = upcoming
        rest.move(fromOffsets: source, toOffset: destination)
        setUpcoming(rest)
    }

    func clearUpcoming() { setUpcoming([]) }

    private func setUpcoming(_ rest: [Track]) {
        guard current != nil else { return }
        queue = Array(queue[...index]) + rest
        warmNext()
    }

    // MARK: controls

    func toggle() {
        if isPlaying || isLoading {
            pause()
        } else if kind == .none {
            if current != nil { load(at: resumeAt) }
        } else {
            resume()
        }
    }

    func pause() {
        wanted = false
        interrupted = false
        if kind == .none || kind == .page && isLoading {
            // the song is still being looked for: it must not start by itself
            loading?.cancel()
            output.stop()
            refreshKind()
            if let starting {
                starting.cancel()
                self.starting = nil
                isWave = false
            }
            resumeAt = position
        }
        output.pause()
        isPlaying = false
        turn += 1
        isLoading = false
        tellLockScreen()
        saveSession()
    }

    private func resume() {
        wanted = true
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try output.play() } catch { message = "Звук не включился: \(error.localizedDescription)" }
    }

    func next() {
        noteSkip()
        advance()
    }

    private func canPlay(_ i: Int) -> Bool { Offline.shared.canPlay(queue[i]) }

    private func advance() {
        if let i = queue.indices.dropFirst(index + 1).first(where: canPlay) {
            index = i
            load()
        } else if repeatMode == .all, let i = queue.indices.first(where: canPlay) {
            index = i
            load()
        } else if Offline.shared.on, isWave {
            startWave()
        } else if autoContinue, !Offline.shared.on, queue.contains(where: \.isYouTube) {
            turn += 1
            let mine = turn
            output.pause()
            isLoading = true
            Task {
                await extend()
                guard turn == mine else { return }
                isLoading = false
                if index + 1 < queue.count {
                    index += 1
                    load()
                } else {
                    pause()
                }
            }
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        if position <= 3, let i = queue.indices.prefix(index).last(where: canPlay) {
            index = i
            load()
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        position = max(0, seconds)
        if kind == .none { resumeAt = position } else { output.seek(to: position) }
        tellLockScreen()
    }

    /// the song's clock between the ticks, for words and beats
    var clock: Double { isPlaying && kind != .page && kind != .none ? output.time : position }

    func cycleRepeat() {
        repeatMode = repeatMode == .off ? .all : repeatMode == .all ? .one : .off
    }

    func levelChanged() {
        guard let track = current else { return }
        output.setLevel(level(of: track))
    }

    private func level(of track: Track) -> Float { AudioSettings.shared.normalize ? Loudness.gain(for: track) : 1 }

    func refreshPage() { output.refreshPage() }

    /// the address of the playing song, so a download need not ask for it again
    func playingAddress(for track: Track) -> SongLoader.Address? { address?.id == track.id ? address?.value : nil }

    static func isOnPhone(_ track: Track) -> Bool { SongLoader.isOnPhone(track) }

    // MARK: sleep timer

    func sleep(minutes: Int) { setSleep(at: Date().addingTimeInterval(Double(minutes) * 60), afterTrack: false) }
    func sleepAtTrackEnd() { setSleep(at: nil, afterTrack: true) }
    func cancelSleep() { setSleep(at: nil, afterTrack: false) }

    private func setSleep(at date: Date?, afterTrack: Bool) {
        sleepAt = date
        sleepAfterTrack = afterTrack
        output.setFade(1)
    }

    private var fade: Float { sleepAt.map { Float(min(1, max(0, $0.timeIntervalSinceNow / 12))) } ?? 1 }

    // MARK: loading

    private func load(at start: Double? = nil) {
        loading?.cancel()
        turn += 1
        guard let track = current else { return }
        output.stop()
        refreshKind()
        guard canPlay(index) else {
            if let i = queue.indices.dropFirst(index + 1).first(where: canPlay) {
                index = i
                return load()
            }
            isPlaying = false
            isLoading = false
            resumeAt = start
            message = "Нет сети, а «\(track.title)» нет на телефоне"
            return
        }
        wanted = true
        address = nil
        refusal = nil
        pageAsks = nil
        stuck = 0
        resumeAt = nil
        message = nil
        isPlaying = false
        isLoading = true
        position = start ?? 0
        length = track.duration ?? 0
        heard = 0
        counted = false
        tellLockScreen()
        saveSession()
        if pageFirst(for: track) { return openPage(track, at: start) }

        // a song changed on the lock screen must finish loading in the background
        let background = UIApplication.shared.beginBackgroundTask(withName: "hkotuner.load")
        loading = Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                let found = try await loader.find(track, refused: refusedUntil > Date())
                guard !Task.isCancelled, current?.id == track.id else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                address = found.address.map { (track.id, $0) }
                isLoading = false
                // the place may have been moved while the song was being looked for
                output.open(found, length: track.duration, level: level(of: track), fade: fade, at: resumeAt ?? start ?? 0)
                resumeAt = nil
                started(track)
            } catch {
                guard !Task.isCancelled, current?.id == track.id else { return }
                if SongLoader.isLimited(error), refusedUntil < Date() { refusedUntil = Date().addingTimeInterval(5 * 60) }
                refusal = error
                if WebPlayer.mode != "off", pageBrokenUntil < Date() || error is AgeCheckError, track.videoId != nil,
                   error is AgeCheckError || error is BotCheckError || error is HKError || error is HTTPStatusError {
                    openPage(track, at: resumeAt ?? start)
                } else {
                    failed(track, error)
                }
            }
        }
    }

    private func pageFirst(for track: Track) -> Bool {
        track.isYouTube && WebPlayer.mode == "always" && !SongLoader.isOnPhone(track)
    }

    private func openPage(_ track: Track, at start: Double?) {
        guard let id = track.videoId else { return }
        loader.cool()
        try? AVAudioSession.sharedInstance().setActive(true)
        isLoading = true
        output.openPage(id, at: start)
        started(track)
    }

    private func started(_ track: Track) {
        refreshKind()
        LibraryStore.shared.pushHistory(track)
        tellLockScreen()
        warmNext()
        if autoContinue, queue.count - index <= 2 { Task { await extend() } }
    }

    private func refreshKind() {
        if kind != output.kind { kind = output.kind }
        if file != output.file { file = output.file }
    }

    private func playing(_ on: Bool) {
        if on, kind == .page, !ad { isLoading = false }
        guard on != isPlaying else { return }
        isPlaying = on
        tellLockScreen()
        if !on { saveSession() }
    }

    private func soundFailed(_ reason: String) {
        guard let track = current else { return }
        let at = position, wasPage = kind == .page
        output.stop()
        refreshKind()
        isPlaying = false
        resumeAt = at
        // a broken cached copy would fail again next time
        if let id = track.videoId, !AudioCache.isOffline(id) { try? FileManager.default.removeItem(at: AudioCache.cacheFile(id)) }
        // only the page can play this song: say what it said, and show the way there
        if wasPage, refusal is AgeCheckError { return pageWaits(reason) }
        if wasPage { pageBrokenUntil = Date().addingTimeInterval(10 * 60) }
        // a broken stream gets a fresh address and goes on from the same place
        if refusal == nil, retried?.id != track.id || at > (retried?.at ?? 0) + 20 {
            retried = (track.id, at)
            let played = heard, known = counted
            load(at: at)
            heard = played
            counted = known
            return
        }
        failed(track, refusal ?? HKError(reason))
    }

    /// The song waits until the listener has answered YouTube on its page. With
    /// the phone in the pocket nobody can answer, so the music goes on.
    func pageWaits(_ text: String) {
        guard let track = current else { return }
        output.stop()
        refreshKind()
        isPlaying = false
        guard UIApplication.shared.applicationState == .active else { return failed(track, HKError(text)) }
        isLoading = false
        resumeAt = position
        tellLockScreen()
        pageAsks = text
        message = text
    }

    func pageAnswered() {
        pageBrokenUntil = .distantPast
        guard pageAsks != nil else { return }
        WebPlayer.shared.answered = true
        load(at: resumeAt)
    }

    private func failed(_ track: Track, _ error: Error) {
        isLoading = false
        failures += 1
        resumeAt = position
        tellLockScreen()
        if error is URLError {
            // the network is gone, not the song: the next one would fail too
            message = "«\(track.title)» ждёт сеть: \(error.localizedDescription)"
            return
        }
        if error is BotCheckError {
            message = "«\(track.title)» YouTube сейчас не отдал. \(error.localizedDescription)"
            // other YouTube songs would be refused too: go to one that does not ask it
            guard let i = queue.indices.dropFirst(index + 1).first(where: {
                queue[$0].isSoundCloud || queue[$0].isAudioStream || SongLoader.isOnPhone(queue[$0])
            }) else { return }
            index = i
        } else {
            message = "«\(track.title)» не включился: \(error.localizedDescription)"
            guard failures < 3, index + 1 < queue.count else { return }
            index += 1
        }
        let said = message
        load()
        message = said
    }

    private func finished() {
        if sleepAfterTrack {
            cancelSleep()
            pause()
            seek(to: 0)
        } else if repeatMode == .one {
            seek(to: 0)
            heard = 0
            counted = false
            resume()
        } else {
            advance()
        }
    }

    private func warmNext() {
        guard !Offline.shared.on, kind != .none, !isLoading, index + 1 < queue.count, !pageFirst(for: queue[index + 1]),
              !queue[index + 1].isYouTube || refusedUntil < Date() else { return loader.cool() }
        loader.warm(queue[index + 1], soon: length - position <= 60)
    }

    /// more songs like the ones in the queue; one search at a time
    private func extend() async {
        if Offline.shared.on { return }
        if let extending { return await extending.value }
        guard let seed = queue.last(where: \.isYouTube)?.videoId else { return }
        let task = Task {
            do {
                let songs: [Track]
                if isWave {
                    songs = try await wave.more(after: queue, at: index)
                } else {
                    let radio = try await YTMusic.radio(videoId: seed)
                    var known = LibraryStore.shared.dislikedIDs.union(queue.map(\.id))
                    songs = Array(radio.filter { known.insert($0.id).inserted }.prefix(20))
                }
                try Task.checkCancellation()
                queue += songs
                warmNext()
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                message = "Не удалось подобрать похожие: \(error.localizedDescription)"
            }
        }
        extending = task
        await task.value
        if extending == task { extending = nil }
    }

    private func noteSkip() {
        guard let track = current, isPlaying, !isLoading, position >= 1,
              position < (length > 0 ? min(length / 2, 30) : 30) else { return }
        wave.noteSkip(track)
        if isWave { queue = wave.afterSkip(queue, at: index) }
    }

    // MARK: the clock

    private func tick() {
        let now = Date()
        let passed = min(2, now.timeIntervalSince(lastTick))
        lastTick = now
        guard kind != .none else { return }
        output.measure()
        let time = output.time
        if abs(time - position) > 0.01 { position = time; stuck = 0 }
        else if kind == .stream, isPlaying {
            stuck += passed
            if stuck > 15 { return soundFailed("звук не идёт") }
        }
        if let sleepAt {
            if sleepAt <= now {
                pause()
                cancelSleep()
            } else if sleepAt.timeIntervalSince(now) < 13 {
                output.setFade(fade)
            }
        }
        guard isPlaying, !ad, let track = current else { return }
        heard += passed
        StatsStore.shared.listen(track, seconds: passed)
        if heard >= 5 { failures = 0 }
        if !counted, heard >= min(30, max(10, length / 2)) {
            counted = true
            StatsStore.shared.countPlay(track)
        }
        sinceSave += passed
        if sinceSave >= 10 {
            sinceSave = 0
            warmNext()
            saveSession()
        }
    }

    private func tellLockScreen() { lockScreen.show(current, position: position, length: length, playing: isPlaying) }

    // MARK: the last session, back after a restart (paused)

    private struct Session: Codable {
        var queue: [Track]
        var index: Int
        var position: Double
        var wave: Bool
    }

    func saveSession() {
        guard !queue.isEmpty else { return }
        let from = max(0, index - 50)
        let session = Session(queue: Array(queue[from..<min(queue.count, index + 150)]), index: index - from, position: position, wave: isWave)
        if let data = try? JSONEncoder().encode(session) { UserDefaults.standard.set(data, forKey: "session.v1") }
    }

    private func restoreSession() {
        guard let data = UserDefaults.standard.data(forKey: "session.v1"),
              let session = try? JSONDecoder().decode(Session.self, from: data), session.queue.indices.contains(session.index) else { return }
        queue = session.queue
        index = session.index
        isWave = session.wave
        position = session.position > 5 ? session.position : 0
        resumeAt = position
        length = queue[index].duration ?? 0
        tellLockScreen()
    }

    // MARK: calls and headphones

    func interruption(began: Bool, resumes: Bool = false) {
        if began {
            // YouTube's page sounds in a process of its own, and starting it interrupts
            // the app: pausing here would silence the very song that is starting.
            // A real call pauses the page without our help.
            guard kind != .page else { return }
            let was = wanted
            if was { pause() }
            interrupted = was
        } else {
            if interrupted, resumes { resume() }
            interrupted = false
        }
    }

    private func watchAudioSession() {
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main).sink { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            self.interruption(began: AVAudioSession.InterruptionType(rawValue: raw) == .began,
                              resumes: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
        }.store(in: &bag)
        center.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.pause()
        }.store(in: &bag)
    }

}
