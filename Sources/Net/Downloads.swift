import AVFoundation
import CryptoKit
import SwiftUI

enum YouTubeDownloadBlock: LocalizedError {
    case verificationRequired
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .verificationRequired:
            return "YouTube запросил подтверждение и не отдал файл для скачивания."
        case .rateLimited:
            return "YouTube временно ограничил скачивание. Попробуй позже."
        }
    }
}

@MainActor
final class Downloads: ObservableObject {
    static let shared = Downloads()

    struct Entry: Codable {
        let track: Track
        let path: String
        let hls: Bool

        var url: URL {
            if hls {
                return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(path)
            }
            return Downloads.folder.appendingPathComponent(path)
        }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var activeTracks: [Track] = []
    @Published private(set) var cancelling: Set<String> = []
    private var transfers: [String: Task<Void, Error>] = [:]
    private var assetTasks: [String: URLSessionTask] = [:]
    private var restoration: Task<Void, Never>?
    private var pendingPackages: [Int: URL] = [:]
    private var waiters: [Int: CheckedContinuation<Void, Error>] = [:]
    private let delegate = AssetDelegate()
    private var playbackAudio: (id: String, audio: EmbeddedAudioResolver.AudioAddress)?

    func rememberPlayback(_ audio: EmbeddedAudioResolver.AudioAddress, for track: Track) {
        playbackAudio = (track.id, audio)
    }

    nonisolated private static let folder = AudioCache.offlineDir
    private let manifest = folder.appendingPathComponent("downloads.json")

    private lazy var session = AVAssetDownloadURLSession(
        configuration: .background(withIdentifier: "uk.hkot.hkotuner.downloads"),
        assetDownloadDelegate: delegate, delegateQueue: .main
    )

    private init() {
        if let raw = try? Data(contentsOf: manifest),
           let saved = try? JSONDecoder().decode([Entry].self, from: raw) {
            entries = saved.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
        delegate.store = self
    }

    func restoreSession() {
        guard restoration == nil else { return }
        restoration = Task {
            for task in await session.allTasks where task.state == .running || task.state == .suspended {
                guard let track = Self.track(from: task), assetTasks[track.id] == nil,
                      transfers[track.id] == nil, source(for: track) == nil else { continue }
                assetTasks[track.id] = task
                activeTracks.append(track)
            }
        }
    }

    func onBackgroundEvents(_ completion: @escaping () -> Void) {
        delegate.backgroundCompletion = completion
        restoreSession()
    }

    static func supports(_ track: Track) -> Bool { track.isYouTube || track.isSoundCloud || track.audioStreamURL != nil }

    func source(for track: Track) -> PlaybackSource? {
        if let entry = entries.first(where: { $0.track.id == track.id }),
           FileManager.default.fileExists(atPath: entry.url.path) {
            return entry.hls ? .stream(entry.url) : .file(entry.url)
        }
        if let id = track.videoId, AudioCache.isOffline(id) { return .file(AudioCache.offlineFile(id)) }
        return nil
    }

    func tracks(in library: Library) -> [Track] {
        var result = entries.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.track)
        var seen = Set(result.map(\.id))
        for track in library.liked + library.history + library.playlists.flatMap(\.tracks)
            where source(for: track) != nil && seen.insert(track.id).inserted {
            result.append(track)
        }
        return result
    }

    func keep(_ track: Track, youtubeBlock: YouTubeDownloadBlock? = nil) async throws {
        guard Self.supports(track) else { return }
        try await runTransfer(for: track) { [self] in
            try await fetch(track, youtubeBlock: youtubeBlock)
        }
    }

    func keepFile(_ file: URL, for track: Track) async throws {
        let format = file.pathExtension.lowercased()
        guard file.isFileURL, Self.offlineAudioFormats.contains(format) else {
            throw HKError("Выбери аудиофайл, например MP3, M4A, WAV или FLAC.")
        }
        try await runTransfer(for: track) { [self] in
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            try saveFile(file, for: track, format: format, move: false)
        }
    }

    func keepRecording(_ recording: Track, for track: Track) async throws {
        guard recording.isSoundCloud else { throw HKError("Выбери запись SoundCloud") }
        try await runTransfer(for: track) { [self] in
            let audio = try await EmbeddedAudioResolver.address(for: recording, download: true)
            try Task.checkCancellation()
            try await storeAudio(audio, for: track, fromYouTube: false)
        }
    }

    func keepFromLink(_ link: String, for track: Track) async throws {
        let url = try Self.offlineAudioURL(link)
        try await runTransfer(for: track) { [self] in
            try await fetchAudioFile(url, for: track, format: url.pathExtension.lowercased(), fromYouTube: false)
        }
    }

    private static let offlineAudioFormats = LocalFiles.extensions.subtracting(["mp4"])

    static func offlineAudioURL(_ link: String) throws -> URL {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else {
            throw HKError("Нужна прямая HTTPS-ссылка на аудиофайл.")
        }
        parts.scheme = "https"
        parts.fragment = nil
        guard let url = parts.url, offlineAudioFormats.contains(url.pathExtension.lowercased()) else {
            throw HKError("Вставь ссылку на сам аудиофайл, а не на страницу песни.")
        }
        return url
    }

    private func runTransfer(for track: Track, operation: @escaping @MainActor () async throws -> Void) async throws {
        await restoration?.value
        try Task.checkCancellation()
        guard source(for: track) == nil else { return }
        guard !activeTracks.contains(where: { $0.id == track.id }) else {
            throw HKError("Эта песня уже скачивается.")
        }
        activeTracks.append(track)
        let transfer = Task { try await operation() }
        transfers[track.id] = transfer
        defer {
            transfers[track.id] = nil
            clearActivity(for: track.id)
        }
        do {
            try await withTaskCancellationHandler {
                try await transfer.value
            } onCancel: {
                transfer.cancel()
            }
        } catch {
            if transfer.isCancelled || cancelling.contains(track.id) { throw CancellationError() }
            throw error
        }
    }

    func cancel(_ track: Track) {
        guard source(for: track) == nil, activeTracks.contains(where: { $0.id == track.id }),
              cancelling.insert(track.id).inserted else { return }
        transfers[track.id]?.cancel()
        assetTasks[track.id]?.cancel()
    }

    private func clearActivity(for id: String) {
        activeTracks.removeAll { $0.id == id }
        cancelling.remove(id)
    }

    private func fetch(_ track: Track, youtubeBlock: YouTubeDownloadBlock?) async throws {
        try Task.checkCancellation()

        // Save the same rendition that the native player already opened. An expired
        // or unusable address falls back to the normal download resolver.
        if youtubeBlock == nil, let playing = playbackAudio, playing.id == track.id,
           playing.audio.reuseDeadline > Date(), track.videoId.flatMap(AudioCache.localFile) == nil {
            do {
                try await storeAudio(playing.audio, for: track)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch let block as YouTubeDownloadBlock {
                throw block
            } catch {
                try Task.checkCancellation()
            }
        }

        let remote: EmbeddedAudioResolver.AudioAddress
        if track.isYouTube, let id = track.videoId {
            if let file = AudioCache.localFile(id) {
                try saveFile(file, for: track, format: "m4a", move: false)
                return
            }
            if let youtubeBlock { throw youtubeBlock }
            do {
                // Start with the same native resolver as playback, requesting a file
                // for this exact recording rather than matching by artist/title.
                do {
                    remote = try await EmbeddedAudioResolver.address(for: track, download: true)
                } catch where !(error is CancellationError) && !(error is BotCheckError)
                    && (error as? HTTPStatusError)?.code != 429 {
                    try Task.checkCancellation()
                    switch try await AudioCache.shared.playable(videoId: id, forOffline: true) {
                    case .file(let file):
                        try saveFile(file, for: track, format: "m4a", move: false)
                        return
                    case .stream(let url, _):
                        remote = .init(url: url, format: nil, hls: true)
                    }
                }
            } catch is BotCheckError {
                throw YouTubeDownloadBlock.verificationRequired
            } catch let error as HTTPStatusError where error.code == 429 {
                throw YouTubeDownloadBlock.rateLimited
            }
        } else if let url = track.audioStreamURL {
            remote = .init(url: url, format: url.pathExtension.lowercased(), hls: url.pathExtension.lowercased() == "m3u8")
        } else {
            remote = try await EmbeddedAudioResolver.address(for: track, download: true)
        }
        try Task.checkCancellation()
        try await storeAudio(remote, for: track)
    }

    private func storeAudio(_ remote: EmbeddedAudioResolver.AudioAddress, for track: Track, fromYouTube: Bool? = nil) async throws {
        if remote.hls {
            try await downloadHLS(remote.url, track: track)
        } else {
            try await fetchAudioFile(remote.url, for: track, format: remote.format ?? "m4a", fromYouTube: fromYouTube ?? track.isYouTube)
        }
    }

    private func fetchAudioFile(_ url: URL, for track: Track, format: String, fromYouTube: Bool) async throws {
        let (temp, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: temp) }
        if fromYouTube, (response as? HTTPURLResponse)?.statusCode == 429 {
            throw YouTubeDownloadBlock.rateLimited
        }
        try Self.validateFileResponse(response)
        try saveFile(temp, for: track, format: format, move: true)
    }

    static func validateFileResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
            throw HKError("Сервер не вернул аудиофайл по HTTPS")
        }
        guard http.statusCode == 200 else {
            throw HKError("Сервер не отдал полный аудиофайл (HTTP \(http.statusCode))")
        }
    }

    private func saveFile(_ source: URL, for track: Track, format: String, move: Bool) throws {
        try Task.checkCancellation()
        guard Self.offlineAudioFormats.contains(format) else { throw HKError("Этот формат нельзя скачать") }
        let digest = SHA256.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
        let entry = Entry(track: track, path: "\(digest).\(format)", hls: false)
        if FileManager.default.fileExists(atPath: entry.url.path) {
            try FileManager.default.removeItem(at: entry.url)
        }
        if move { try FileManager.default.moveItem(at: source, to: entry.url) }
        else { try FileManager.default.copyItem(at: source, to: entry.url) }
        do {
            guard let audio = try? AVAudioFile(forReading: entry.url), audio.length > 0 else {
                throw HKError("В файле нет аудио, которое можно воспроизвести.")
            }
            try Task.checkCancellation()
            try save([entry] + entries.filter { $0.track.id != track.id })
        }
        catch { try? FileManager.default.removeItem(at: entry.url); throw error }
    }

    func remove(_ track: Track) throws {
        if let entry = entries.first(where: { $0.track.id == track.id }) {
            if FileManager.default.fileExists(atPath: entry.url.path) {
                try FileManager.default.removeItem(at: entry.url)
            }
            try save(entries.filter { $0.track.id != track.id })
        }
        if let id = track.videoId, AudioCache.isOffline(id) {
            try FileManager.default.removeItem(at: AudioCache.offlineFile(id))
            objectWillChange.send()
        }
    }

    private func save(_ updated: [Entry]) throws {
        try JSONEncoder().encode(updated).write(to: manifest, options: .atomic)
        entries = updated
    }

    private func downloadHLS(_ url: URL, track: Track) async throws {
        try Task.checkCancellation()
        let config = AVAssetDownloadConfiguration(asset: AVURLAsset(url: url), title: track.title)
        let task = session.makeAssetDownloadTask(downloadConfiguration: config)
        task.taskDescription = String(decoding: try JSONEncoder().encode(track), as: UTF8.self)
        assetTasks[track.id] = task
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[task.taskIdentifier] = continuation
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
    }

    nonisolated private static func track(from task: URLSessionTask) -> Track? {
        task.taskDescription.flatMap { try? JSONDecoder().decode(Track.self, from: Data($0.utf8)) }
    }

    private func finish(_ task: URLSessionTask, error: Error?) {
        let package = pendingPackages.removeValue(forKey: task.taskIdentifier)
        let waiter = waiters.removeValue(forKey: task.taskIdentifier)
        let track = Self.track(from: task)
        let result = Result<Void, Error> {
            if let error { throw error }
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path + "/"
            guard let package, let track,
                  package.standardizedFileURL.path.hasPrefix(home) else {
                throw HKError("Не удалось сохранить поток для офлайна")
            }
            if cancelling.contains(track.id) || transfers[track.id]?.isCancelled == true {
                throw CancellationError()
            }
            let entry = Entry(track: track, path: String(package.standardizedFileURL.path.dropFirst(home.count)), hls: true)
            // A recovered background task may finish after another copy was saved.
            if source(for: track) != nil {
                if !entries.contains(where: { $0.url.standardizedFileURL.path == entry.url.standardizedFileURL.path }) {
                    try? FileManager.default.removeItem(at: package)
                }
                return
            }
            try save([entry] + entries.filter { $0.track.id != track.id })
        }
        if case .failure = result, let package { try? FileManager.default.removeItem(at: package) }
        if let id = track?.id, assetTasks[id]?.taskIdentifier == task.taskIdentifier {
            assetTasks[id] = nil
            if waiter == nil { clearActivity(for: id) }
        }
        waiter?.resume(with: result)
    }

    private final class AssetDelegate: NSObject, AVAssetDownloadDelegate {
        weak var store: Downloads?
        var backgroundCompletion: (() -> Void)?

        func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
            MainActor.assumeIsolated {
                store?.pendingPackages[assetDownloadTask.taskIdentifier] = location
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            MainActor.assumeIsolated { store?.finish(task, error: error) }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            MainActor.assumeIsolated {
                backgroundCompletion?()
                backgroundCompletion = nil
            }
        }
    }
}
