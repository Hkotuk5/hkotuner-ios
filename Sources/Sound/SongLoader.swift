import AVFoundation
import Combine

/// Finds the sound of a song: a file on the phone, or an address that streams.
/// Keeps the next song warm, so it starts without a pause.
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

        func release() {
            readiness?.cancel()
            player.cancelPendingPrerolls()
            player.currentItem?.preferredForwardBufferDuration = 0
        }
    }

    private typealias Request = Task<WarmStream, Error>
    private var prepared: (id: String, url: String, request: Request)?

    var isWarm: Bool { prepared != nil }

    static func isOnPhone(_ track: Track) -> Bool {
        if track.isLocal || Downloads.shared.source(for: track) != nil { return true }
        guard let id = track.videoId else { return false }
        return AudioCache.localFile(id) != nil
    }

    static func isLimited(_ error: Error) -> Bool {
        error is BotCheckError || (error as? HTTPStatusError)?.code == 429
    }

    func warm(_ next: Track?) {
        if let prepared {
            if next?.id == prepared.id, next?.url == prepared.url { return }
            cool()
        }
        guard let next, next.isYouTube || next.isSoundCloud || next.isAudioStream, !Self.isOnPhone(next) else { return }
        let request = Task(priority: .utility) {
            let address: Address
            if let url = next.audioStreamURL {
                address = Address(url: url, format: nil, hls: url.pathExtension.lowercased() == "m3u8", duration: next.duration)
            } else {
                address = try await EmbeddedAudioResolver.address(for: next, download: false)
            }
            try Task.checkCancellation()
            return WarmStream(address)
        }
        prepared = (next.id, next.url, request)
    }

    func cool() {
        prepared?.request.cancel()
        prepared = nil
    }

    func find(_ track: Track) async throws -> Found {
        var request: Request?
        if let prepared, prepared.id == track.id, prepared.url == track.url {
            request = prepared.request
            self.prepared = nil
        } else {
            cool()
        }
        defer { request?.cancel() }

        if let saved = Downloads.shared.source(for: track) { return Found(source: saved) }
        if track.isLocal {
            let file = LocalFiles.fileURL(track)
            guard FileManager.default.fileExists(atPath: file.path) else { throw HKError("файла больше нет на телефоне") }
            return Found(source: .file(file))
        }
        if track.isAudioStream {
            guard let url = track.audioStreamURL else { throw HKError("нужна прямая HTTPS-ссылка на аудио") }
            let warm = try await Self.ready(request)
            return Found(source: .stream(url), warm: warm,
                         address: Address(url: url, format: url.pathExtension, hls: url.pathExtension.lowercased() == "m3u8"))
        }
        let id = track.videoId
        guard track.isSoundCloud || id != nil else { throw HKError("этот трек играет только на компьютере") }
        if let id, let file = AudioCache.localFile(id) { return Found(source: .file(file)) }
        do {
            if let warm = try await Self.ready(request) {
                return Found(source: .stream(warm.address.url, duration: warm.address.duration), warm: warm, address: warm.address)
            }
            let address = try await EmbeddedAudioResolver.address(for: track, download: false)
            if let id, !address.hls, address.format?.lowercased() == "m4a",
               let file = try? await AudioCache.shared.cachePlayback(address.url, videoId: id) {
                return Found(source: .file(file))
            }
            return Found(source: .stream(address.url, duration: address.duration), address: address)
        } catch {
            try Task.checkCancellation()
            guard let id, !track.isSoundCloud, !Self.isLimited(error) else { throw error }
            let source = try await AudioCache.shared.playable(videoId: id, preferStream: true)
            return Found(source: source, address: source.url.isFileURL ? nil : Address(url: source.url, format: nil, hls: true))
        }
    }

    private static func ready(_ request: Request?) async throws -> WarmStream? {
        guard let request else { return nil }
        let result = await withTaskCancellationHandler { await request.result } onCancel: { request.cancel() }
        try Task.checkCancellation()
        switch result {
        case .success(let warm):
            return warm.address.quality == AudioQuality.current && warm.address.reuseDeadline > Date() ? warm : nil
        case .failure(let error):
            if isLimited(error) { throw error }
            return nil
        }
    }
}
