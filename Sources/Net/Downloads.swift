import AVFoundation
import UIKit
import CryptoKit
import SwiftUI

enum YouTubeDownloadBlock: LocalizedError {
    case verificationRequired
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .verificationRequired:
            return "YouTube требует подтверждение и не разрешает скачивание. Для прослушивания онлайн открой «Плеер YouTube» в настройках."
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
    @Published private(set) var running: Set<String> = []
    @Published private(set) var percentages: [String: Int] = [:]

    private func updateProgress(_ id: String, bytes: Int64, total: Int64) {
        guard running.contains(id), total > 0 else { return }
        let percent = min(99, Int(Double(bytes) / Double(total) * 100))
        if percentages[id] != percent { percentages[id] = percent }
    }
    private var pendingPackages: [Int: URL] = [:]
    private var waiters: [Int: CheckedContinuation<Void, Error>] = [:]
    private let delegate = AssetDelegate()
    nonisolated static let filesID = "uk.hkot.hkotuner.offline-files"
    private let fileDelegate = FileDelegate()
    private lazy var fileSession: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.filesID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: fileDelegate, delegateQueue: .main)
    }()
    private struct FileJob: Codable {
        let track: Track
        let format: String
        var bitrate: Int?
    }
    private var fileWaiters: [Int: CheckedContinuation<Void, Error>] = [:]
    private var fileFinishing = 0
    private var fileEventsEnded = false
    private var fileEventsCompletion: (() -> Void)?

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
        fileDelegate.store = self
    }

    func restoreSession() {
        fileSession.getAllTasks { tasks in
            Task { @MainActor in
                for task in tasks where task.state == .running || task.state == .suspended {
                    if let job = Self.fileJob(task), self.source(for: job.track) == nil {
                        self.running.insert(job.track.id)
                    }
                }
            }
        }
        session.getAllTasks { tasks in
            let ids = tasks.compactMap { Self.track(from: $0)?.id }
            Task { @MainActor in self.running.formUnion(ids) }
        }
    }

    func onBackgroundEvents(_ completion: @escaping () -> Void) {
        delegate.backgroundCompletion = completion
        restoreSession()
    }

    func onFileEvents(_ completion: @escaping () -> Void) {
        fileEventsCompletion = completion
        _ = fileSession
        finishFileEventsIfReady()
    }

    private func finishFileEventsIfReady() {
        guard fileEventsEnded, fileFinishing == 0, let completion = fileEventsCompletion else { return }
        fileEventsCompletion = nil
        fileEventsEnded = false
        completion()
    }

    nonisolated private static func fileJob(_ task: URLSessionTask) -> FileJob? {
        task.taskDescription.flatMap { try? JSONDecoder().decode(FileJob.self, from: Data($0.utf8)) }
    }

    static func supports(_ track: Track) -> Bool { track.isYouTube || track.isSoundCloud || track.isAudioStream }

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

    func keep(_ track: Track, youtubeBlock: YouTubeDownloadBlock? = nil, playing: EmbeddedAudioResolver.AudioAddress? = nil) async throws {
        guard Self.supports(track), source(for: track) == nil, running.insert(track.id).inserted else { return }
        defer { running.remove(track.id); percentages[track.id] = nil }

        if let id = track.videoId, let file = try? await AudioCache.shared.pendingPlayback(id) {
            try await saveFile(file, for: track, format: "m4a", move: false)
            return
        }
        if let playing, playing.quality == AudioQuality.current, playing.reuseDeadline > Date() {
            try await store(playing, for: track)
            return
        }

        if track.isYouTube, let youtubeBlock { throw youtubeBlock }
        let remote: EmbeddedAudioResolver.AudioAddress
        if let url = track.audioStreamURL {
            remote = .init(url: url, format: url.pathExtension.lowercased(), hls: url.pathExtension.lowercased() == "m3u8")
        } else {
            // Resolve the URL while iOS grants execution time, then hand the transfer to its download service.
            let resolve = Task { try await EmbeddedAudioResolver.address(for: track, download: true) }
            var allowance = UIBackgroundTaskIdentifier.invalid
            func endPreparation() {
                if allowance != .invalid {
                    UIApplication.shared.endBackgroundTask(allowance)
                    allowance = .invalid
                }
            }
            allowance = UIApplication.shared.beginBackgroundTask(withName: "Prepare offline audio") {
                resolve.cancel()
                endPreparation()
            }
            defer { endPreparation() }
            do { remote = try await resolve.value }
            catch is BotCheckError { throw YouTubeDownloadBlock.verificationRequired }
            catch let error as HTTPStatusError where error.code == 429 { throw YouTubeDownloadBlock.rateLimited }
        }
        try await store(remote, for: track)
    }

    func keep(_ track: Track, recording: Track) async throws {
        guard recording.isSoundCloud else { throw HKError("Выбери запись SoundCloud") }
        guard source(for: track) == nil else { return }
        guard running.insert(track.id).inserted else { throw HKError("Песня уже скачивается") }
        defer { running.remove(track.id) }
        let address = try await EmbeddedAudioResolver.address(for: recording, download: true)
        try await store(address, for: track)
    }

    func keepForLibrary(_ track: Track) async throws {
        guard source(for: track) == nil, !running.contains(track.id) else { return }
        guard track.isYouTube, track.videoId.flatMap(AudioCache.localFile) == nil else {
            try await keep(track)
            return
        }
        let results = try await EmbeddedAudioResolver.searchSoundCloud("\(track.artist) \(track.title)")
        let matches = results.filter { Self.matchesRecording(track, $0) }
        guard matches.count == 1, let recording = matches.first else {
            throw HKError("Выбери запись или файл в меню песни")
        }
        try await keep(track, recording: recording)
    }

    nonisolated static func matchesRecording(_ original: Track, _ candidate: Track) -> Bool {
        func normalized(_ value: String) -> String {
            value.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        let artist = normalized(original.artist)
        let title = normalized(original.title)
        guard !artist.isEmpty, !title.isEmpty, let a = original.duration, let b = candidate.duration,
              a > 0, b > 0, abs(a - b) <= 3 else { return false }
        return artist == normalized(candidate.artist) && title == normalized(candidate.title)
    }

    func keep(_ track: Track, file: URL) async throws {
        guard source(for: track) == nil else { return }
        guard running.insert(track.id).inserted else { throw HKError("Песня уже скачивается") }
        defer { running.remove(track.id) }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        try await saveFile(file, for: track, format: file.pathExtension.lowercased(), move: false)
    }

    private func store(_ remote: EmbeddedAudioResolver.AudioAddress, for track: Track) async throws {
        if remote.hls {
            try await downloadHLS(remote.url, track: track)
        } else {
            var handoff = UIBackgroundTaskIdentifier.invalid
            func endHandoff() {
                guard handoff != .invalid else { return }
                UIApplication.shared.endBackgroundTask(handoff)
                handoff = .invalid
            }
            defer { endHandoff() }
            if track.isYouTube, UIApplication.shared.applicationState == .active {
                handoff = UIApplication.shared.beginBackgroundTask(withName: "Hand off offline audio") { endHandoff() }
                if try await saveInForeground(remote, track: track) { return }
            }
            let job = FileJob(track: track, format: remote.format ?? "m4a", bitrate: AudioQuality.offlineBitrate)
            let metadata = try JSONEncoder().encode(job)
            let task = fileSession.downloadTask(with: remote.url)
            task.priority = URLSessionTask.highPriority
            task.taskDescription = String(decoding: metadata, as: UTF8.self)
            try await withCheckedThrowingContinuation { continuation in
                fileWaiters[task.taskIdentifier] = continuation
                task.resume()
                endHandoff()
            }
        }
    }

    /// Fetch ranges immediately on screen. If the app leaves the foreground,
    /// cancel those requests and submit the original URL to the persistent session.
    private func saveInForeground(_ remote: EmbeddedAudioResolver.AudioAddress, track: Track) async throws -> Bool {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let transfer = Task {
            try await ChunkedDownload.fetch(remote.url, length: nil, userAgent: HTTP.appAgent, to: temp) { bytes, total in
                await self.updateProgress(track.id, bytes: Int64(bytes), total: Int64(total))
            }
        }
        let observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                              object: nil, queue: .main) { _ in transfer.cancel() }
        defer { NotificationCenter.default.removeObserver(observer) }
        do {
            try await withTaskCancellationHandler { try await transfer.value } onCancel: { transfer.cancel() }
        } catch {
            try Task.checkCancellation()
            if let http = error as? HTTPStatusError, http.code == 429 { throw error }
            if let err = error as? HKError, err.message.contains("403") { throw error }
            percentages[track.id] = nil
            return false
        }
        try await saveFile(temp, for: track, format: remote.format ?? "m4a", move: true)
        return true
    }

    private func saveFile(_ source: URL, for track: Track, format: String, move: Bool, bitrate: Int = AudioQuality.offlineBitrate) async throws {
        guard LocalFiles.extensions.contains(format) else { throw HKError("Этот формат аудио не поддерживается") }
        let compact = await Task.detached(priority: .utility) { try? OfflineCompression.compact(source, bitrate: bitrate * 1000) }.value
        defer { if let compact { try? FileManager.default.removeItem(at: compact) } }
        try Task.checkCancellation()
        let format = compact == nil ? format : "m4a"
        let digest = SHA256.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
        let entry = Entry(track: track, path: "\(digest).\(format)", hls: false)
        if FileManager.default.fileExists(atPath: entry.url.path) {
            try FileManager.default.removeItem(at: entry.url)
        }
        if let compact { try FileManager.default.moveItem(at: compact, to: entry.url) }
        else if move { try FileManager.default.moveItem(at: source, to: entry.url) }
        else { try FileManager.default.copyItem(at: source, to: entry.url) }
        do {
            let asset = AVURLAsset(url: entry.url)
            guard try await asset.load(.isPlayable), !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else {
                throw HKError("Не удалось прочитать скачанный аудиофайл")
            }
            try save([entry] + entries.filter { $0.track.id != track.id })
        }
        catch { try? FileManager.default.removeItem(at: entry.url); throw error }
    }

    var storagePackages: [URL] {
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/"
        return entries.filter(\.hls).map(\.url).filter {
            $0.pathExtension.lowercased() == "movpkg" && $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(home)
        }
    }

    @Published private(set) var compressing = false
    @Published private(set) var compressionStatus: String?

    func compressStoredSongs(_ files: [URL], kbps: Int) async {
        guard !compressing, running.isEmpty, [64, 128].contains(kbps) else { return }
        compressing = true
        defer { compressing = false }
        var saved: Int64 = 0
        var changed = 0
        var skipped = 0
        var failed = 0
        for (index, file) in files.enumerated() {
            compressionStatus = "Обработано \(index) из \(files.count)"
            guard file.deletingLastPathComponent().standardizedFileURL.path == Self.folder.standardizedFileURL.path,
                  LocalFiles.extensions.contains(file.pathExtension.lowercased()),
                  let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  properties.isRegularFile == true, properties.isSymbolicLink != true else { skipped += 1; continue }
            let indexed = entries.contains { !$0.hls && $0.url.standardizedFileURL == file.standardizedFileURL }
            let legacy = file.pathExtension.lowercased() == "m4a" && Track.isVideoId(file.deletingPathExtension().lastPathComponent)
            guard indexed || legacy else { skipped += 1; continue }
            do {
                let copy = try await Task.detached(priority: .utility) {
                    try OfflineCompression.compact(file, bitrate: kbps * 1000)
                }.value
                guard let copy else { skipped += 1; continue }
                defer { try? FileManager.default.removeItem(at: copy) }
                let bytes = try OfflineCompression.install(copy, replacing: file) { target in
                    let updated = self.entries.map { entry in
                        !entry.hls && entry.url.standardizedFileURL == file.standardizedFileURL
                            ? Entry(track: entry.track, path: target.lastPathComponent, hls: false) : entry
                    }
                    try self.save(updated)
                }
                if bytes > 0 { saved += bytes; changed += 1 } else { skipped += 1 }
            } catch { failed += 1 }
        }
        let size = saved == 0 ? "0 Б" : ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)
        compressionStatus = "Освобождено \(size). Сжато: \(changed). Пропущено: \(skipped)."
        if failed > 0 { compressionStatus? += " Ошибок: \(failed)." }
    }

    func clearStoredSongs(_ files: [URL]) throws {
        guard !compressing else { throw HKError("Дождись завершения сжатия.") }
        guard running.isEmpty else { throw HKError("Дождись завершения загрузок песен.") }
        let packages = Set(storagePackages.map(\.standardizedFileURL))
        let folder = Self.folder.standardizedFileURL.path
        defer { objectWillChange.send() }
        for file in files {
            let audioFile = file.deletingLastPathComponent().standardizedFileURL.path == folder
                && LocalFiles.extensions.contains(file.pathExtension.lowercased())
            guard audioFile || packages.contains(file.standardizedFileURL) else { continue }
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        try save(entries.filter { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    func remove(_ track: Track) throws {
        guard !compressing else { throw HKError("Дождись завершения сжатия.") }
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
        let config = AVAssetDownloadConfiguration(asset: AVURLAsset(url: url), title: track.title)
        let task = session.makeAssetDownloadTask(downloadConfiguration: config)
        task.taskDescription = String(decoding: try JSONEncoder().encode(track), as: UTF8.self)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[task.taskIdentifier] = continuation
                task.resume()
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
        let result = Result<Void, Error> {
            if let error { throw error }
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path + "/"
            guard let package, let track = Self.track(from: task),
                  package.standardizedFileURL.path.hasPrefix(home) else {
                throw HKError("Не удалось сохранить поток для офлайна")
            }
            let entry = Entry(track: track, path: String(package.standardizedFileURL.path.dropFirst(home.count)), hls: true)
            try save([entry] + entries.filter { $0.track.id != track.id })
        }
        if case .failure = result, let package { try? FileManager.default.removeItem(at: package) }
        if let id = Self.track(from: task)?.id { running.remove(id) }
        waiter?.resume(with: result)
    }

    private final class FileDelegate: NSObject, URLSessionDownloadDelegate {
        weak var store: Downloads?

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            MainActor.assumeIsolated {
                if let job = Downloads.fileJob(downloadTask) {
                    store?.updateProgress(job.track.id, bytes: totalBytesWritten, total: totalBytesExpectedToWrite)
                }
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            MainActor.assumeIsolated {
                guard let store, let job = Downloads.fileJob(downloadTask) else { return }
                let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                do {
                    guard let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 200,
                          http.url?.scheme == "https" else { throw HKError("Источник не отдал полный аудиофайл") }
                    try FileManager.default.moveItem(at: location, to: staging)
                } catch {
                    store.fileWaiters.removeValue(forKey: downloadTask.taskIdentifier)?.resume(throwing: error)
                    store.running.remove(job.track.id)
                    return
                }
                store.fileFinishing += 1
                Task { @MainActor in
                    defer {
                        try? FileManager.default.removeItem(at: staging)
                        store.running.remove(job.track.id)
                        store.fileFinishing -= 1
                        store.finishFileEventsIfReady()
                    }
                    let waiter = store.fileWaiters.removeValue(forKey: downloadTask.taskIdentifier)
                    do {
                        try await store.saveFile(staging, for: job.track, format: job.format, move: true, bitrate: job.bitrate ?? AudioQuality.offlineBitrate)
                        waiter?.resume()
                    } catch { waiter?.resume(throwing: error) }
                }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let error else { return }
            MainActor.assumeIsolated {
                guard let store else { return }
                if let job = Downloads.fileJob(task) { store.running.remove(job.track.id) }
                store.fileWaiters.removeValue(forKey: task.taskIdentifier)?.resume(throwing: error)
            }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            MainActor.assumeIsolated {
                store?.fileEventsEnded = true
                store?.finishFileEventsIfReady()
            }
        }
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
