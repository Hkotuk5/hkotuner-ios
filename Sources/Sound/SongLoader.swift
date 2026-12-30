import AVFoundation
import Combine

/// Finds the sound of a song: a file on the phone, or an address that streams.
/// Brings the next song to the phone early, so it starts without a pause.
@MainActor
final class SongLoader {
    typealias Address = EmbeddedAudioResolver.AudioAddress

    struct Found {
        let source: PlaybackSource
        var warm: WarmStream?
        /// the address can be reused for a download while it lives
        var address: Address?
    }

    /// a stream that has already filled its first seconds
    final class WarmStream {
        let address: Address
        let player: AVPlayer
        private var readiness: AnyCancellable?

        init(_ address: Address) {
            self.address = address
            let item = AVPlayerItem(url: address.url)
            item.preferredPeakBitRate = Double(address.quality.rawValue * 1000)
            item.preferredForwardBufferDuration = 3
            let player = AVPlayer(playerItem: item)
            self.player = player
            readiness = player.publisher(for: \.status)
                .receive(on: DispatchQueue.main)
                .filter { $0 == .readyToPlay }
                .prefix(1)
                .sink { [weak player] _ in player?.preroll(atRate: 1) { _ in } }
        }

        var isReady: Bool { player.currentItem.map { $0.status == .readyToPlay && $0.isPlaybackLikelyToKeepUp } ?? false }

        func release() {
            readiness?.cancel()
            player.cancelPendingPrerolls()
            player.currentItem?.preferredForwardBufferDuration = 0
        }
    }

    private typealias Request = Task<Address, Error>
    private var prepared: (id: String, url: String, at: Date, request: Request)?
    /// the next song when it can only be streamed
    private var stream: WarmStream?
    /// how long a whole file is waited for before the stream may start
    private static let patience = 1.0

    static func isOnPhone(_ track: Track) -> Bool {
        if track.isLocal || Downloads.shared.source(for: track) != nil { return true }
        guard let id = track.videoId else { return false }
        return AudioCache.localFile(id) != nil
    }

    static func isLimited(_ error: Error) -> Bool {
        error is BotCheckError || (error as? HTTPStatusError)?.code == 429
    }

    /// `soon`: the next song starts within a minute, so a stream's short-lived address may be asked for
    func warm(_ next: Track?, soon: Bool) {
        guard let next, next.isYouTube || next.isSoundCloud || next.isAudioStream, !Self.isOnPhone(next) else { return cool() }
        if let prepared, next.id == prepared.id, next.url == prepared.url {
            // an address lives two minutes
            if !soon || Date().timeIntervalSince(prepared.at) < 110 { return }
        }
        cool()
        guard soon || next.isYouTube else { return }
        let request = Task(priority: .utility) {
            if let url = next.audioStreamURL {
                return Address(url: url, format: nil, hls: url.pathExtension.lowercased() == "m3u8", duration: next.duration)
            }
            return try await EmbeddedAudioResolver.address(for: next, download: false)
        }
        prepared = (next.id, next.url, Date(), request)
        Task(priority: .utility) {
            guard let address = try? await request.value, prepared?.request == request else { return }
            if Self.isFile(address), let id = next.videoId {
                if (try? await AudioCache.shared.cachePlayback(address.url, videoId: id)) != nil { return }
                guard prepared?.request == request else { return }
            }
            stream = WarmStream(address.streamed)
        }
    }

    func cool() {
        prepared?.request.cancel()
        prepared = nil
        stream = nil
    }

    private static func isFile(_ address: Address) -> Bool { !address.hls && address.format?.lowercased() == "m4a" }

    /// `refused`: YouTube has just asked for a bot check, so it is left alone for a while
    func find(_ track: Track, refused: Bool = false) async throws -> Found {
        await AudioCache.shared.keepOnly(track.videoId)
        let request = prepared?.id == track.id && prepared?.url == track.url ? prepared?.request : nil
        let warm = request == nil ? nil : stream
        if request == nil { prepared?.request.cancel() }
        prepared = nil
        stream = nil

        if let saved = Downloads.shared.source(for: track) { return Found(source: saved) }
        if track.isLocal {
            let file = LocalFiles.fileURL(track)
            guard FileManager.default.fileExists(atPath: file.path) else { throw HKError("файла больше нет на телефоне") }
            return Found(source: .file(file))
        }
        if track.isAudioStream {
            guard let url = track.audioStreamURL else { throw HKError("нужна прямая HTTPS-ссылка на аудио") }
            return Found(source: .stream(url), warm: warm,
                         address: Address(url: url, format: url.pathExtension, hls: url.pathExtension.lowercased() == "m3u8"))
        }
        let id = track.videoId
        guard track.isSoundCloud || id != nil else { throw HKError("этот трек играет только на компьютере") }
        if let id, let file = AudioCache.localFile(id) { return Found(source: .file(file)) }
        do {
            if refused, !track.isSoundCloud { throw BotCheckError() }
            let address: Address
            if let known = try await Self.ready(request) { address = known }
            else { address = try await EmbeddedAudioResolver.address(for: track, download: false) }
            if let id, Self.isFile(address) { return try await Self.first(address, id, warm: warm) }
            return Found(source: .stream(address.url, duration: address.duration),
                         warm: warm?.address.url == address.url ? warm : nil, address: address)
        } catch {
            try Task.checkCancellation()
            guard let id, !track.isSoundCloud, !Self.isLimited(error), !(error is AgeCheckError) else { throw error }
            let source = try await AudioCache.shared.playable(videoId: id, preferStream: true)
            return Found(source: source, address: source.url.isFileURL ? nil : Address(url: source.url, format: nil, hls: true))
        }
    }

    /// The file and the stream are asked for together. The file is better (the
    /// equalizer works on it), but on a slow network the music does not wait for it.
    static func first(_ address: Address, _ id: String, warm: WarmStream? = nil) async throws -> Found {
        let stream = warm ?? WarmStream(address.streamed), began = Date()
        var refused: Error?
        Task { do { _ = try await AudioCache.shared.cachePlayback(address.url, videoId: id) } catch { refused = error } }
        while true {
            if let file = AudioCache.localFile(id) { return Found(source: .file(file)) }
            let waited = Date().timeIntervalSince(began)
            if stream.isReady, refused != nil || waited > patience {
                return Found(source: .stream(stream.address.url, duration: address.duration), warm: stream,
                             address: refused == nil ? address : stream.address)
            }
            if let refused, stream.player.currentItem?.status == .failed || waited > 12 { throw refused }
            if waited > 25 { throw HKError("сеть слишком медленная") }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    /// the address found ahead, if it is still good
    private static func ready(_ request: Request?) async throws -> Address? {
        guard let request else { return nil }
        let result = await withTaskCancellationHandler { await request.result } onCancel: { request.cancel() }
        try Task.checkCancellation()
        switch result {
        case .success(let address):
            return address.quality == AudioQuality.current && address.reuseDeadline > Date() ? address : nil
        case .failure(let error):
            if isLimited(error) { throw error }
            return nil
        }
    }
}
