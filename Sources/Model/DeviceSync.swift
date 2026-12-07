import BackgroundTasks
import Foundation
import SwiftUI

struct ListenerProfile: Codable, Equatable {
    var name: String
    var avatar: String?

    var avatarBytes: Data? {
        guard let avatar, avatar.hasPrefix("data:image/"), let comma = avatar.firstIndex(of: ","),
              avatar[..<comma].hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(avatar[avatar.index(after: comma)...]))
    }
}

@MainActor
final class DeviceSync: ObservableObject {
    static let shared = DeviceSync()
    static let refreshID = "uk.hkot.hkotuner.account-sync"
    private static let guestKey = "welcome.continueAsGuest"

    @Published private(set) var profile: ListenerProfile?
    @Published private(set) var onlineUsername: String?
    @Published private(set) var needsAccount = true
    @Published private(set) var syncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var error: String?
    @Published private(set) var remoteListening = ListeningSummary()

    private struct Request: Encodable {
        let device: String
        let generation: UInt64
        let base: SharedLibrary
        let library: SharedLibrary
        let baseProfile: ListenerProfile?
        let profile: ListenerProfile?
        let listening: ListeningSummary
    }

    private struct Response: Codable {
        let profile: ListenerProfile?
        let listening: ListeningSummary
    }

    private struct LegacyPending: Codable {
        let generation: UInt64
    }

    private struct Journal: Codable {
        var device = UUID().uuidString.lowercased()
        var generation: UInt64 = 0
        var server: String?
        var baseProfile: ListenerProfile?
        var lastSync: Date?
        var pending: LegacyPending?
        var remoteListening = ListeningSummary()
        var localListening: ListeningSummary?
    }

    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private var journal = Journal()
    private var online: OnlineAccount?
    private var scheduledOnlineSync: Task<Void, Never>?
    private var onlineChangesPending = false
    private var onlineAllowedAt = 0.0
    private var journalURL: URL {
        let name = online.map { "\($0.identity).json" } ?? "guest-sync.json"
        return folder.appendingPathComponent(name)
    }
    private var profileURL: URL { folder.appendingPathComponent("profile.json") }

    private init() {
        profile = load(ListenerProfile.self, from: profileURL)
        if profile == nil, let name = UserDefaults.standard.string(forKey: "profile.name"), !name.isEmpty {
            profile = ListenerProfile(name: name, avatar: nil)
        }
        online = OnlineAccount.load()
        onlineUsername = online?.username
        needsAccount = online == nil && !UserDefaults.standard.bool(forKey: Self.guestKey)
        restoreJournal()
    }

    private func restoreJournal() {
        journal = load(Journal.self, from: journalURL) ?? Journal()
        let label = online?.identity
        lastSync = label != nil && journal.server == label ? journal.lastSync : nil
        remoteListening = label != nil && journal.server == label ? journal.remoteListening : ListeningSummary()
    }

    func authenticateOnline(username: String, password: String, registering: Bool) async throws {
        let account = try await OnlineAccount.authenticate(username: username, password: password, registering: registering)
        try Task.checkCancellation()
        try account.save()
        setOnline(account)
        schedule()
        onlineChanged()
    }

    func signOutOnline() async throws {
        guard let account = online else { return }
        try OnlineAccount.remove()
        returnToSignIn()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
        try await account.signOut()
    }

    func continueAsGuest() {
        guard online == nil else { return }
        UserDefaults.standard.set(true, forKey: Self.guestKey)
        needsAccount = false
        error = nil
        schedule()
    }

    private func returnToSignIn() {
        UserDefaults.standard.set(false, forKey: Self.guestKey)
        setOnline(nil)
    }

    private func setOnline(_ account: OnlineAccount?) {
        scheduledOnlineSync?.cancel()
        scheduledOnlineSync = nil
        onlineChangesPending = false
        onlineAllowedAt = 0
        online = account
        onlineUsername = account?.username
        needsAccount = account == nil
        restoreJournal()
        error = nil
    }

    func saveProfile(name: String, avatar: String?) throws {
        let visible = name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        }
        let cleaned = String(String.UnicodeScalarView(visible.prefix(32)))
        guard !cleaned.isEmpty else { throw HKError("Введи ник") }
        let updated = ListenerProfile(name: cleaned, avatar: avatar)
        guard updated != profile else { return }
        try setProfile(updated)
        onlineChanged()
    }

    private func setProfile(_ profile: ListenerProfile) throws {
        try save(profile, to: profileURL)
        self.profile = profile
    }

    func schedule() {
        guard !needsAccount, online != nil else { return }
        let task = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        task.earliestBeginDate = Date().addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(task)
    }

    func desktopPlayback(_ request: DesktopPlaybackRequest) async throws -> DesktopPlaybackReply {
        guard let account = online else { throw HKError("Войди в онлайн-аккаунт hkotuner.") }
        let reply = try await account.playback(request)
        guard account == online else { throw CancellationError() }
        return reply
    }

    func onlineChanged() {
        guard online != nil else { return }
        onlineChangesPending = true
        scheduleOnlineChanges()
    }

    func followOnlineEvents() async {
        guard let account = online else { return }
        let device = journal.device
        var delay = 1
        while !Task.isCancelled && online == account {
            do {
                try await account.receiveUpdates(device: device) {
                    guard self.online == account, !Task.isCancelled else { return }
                    delay = 1
                    self.onlineChanged()
                }
            } catch OnlineAccount.Failure.expired {
                if !Task.isCancelled { expireOnline(account) }
                return
            } catch is CancellationError {
                return
            } catch {
                // Reconnect after a network interruption and request any missed changes.
            }
            do { try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000) }
            catch { return }
            delay = min(delay * 2, 20)
        }
    }

    private func expireOnline(_ account: OnlineAccount) {
        guard online == account else { return }
        try? OnlineAccount.remove()
        returnToSignIn()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
        error = OnlineAccount.Failure.expired.localizedDescription
    }

    private func scheduleOnlineChanges() {
        guard online != nil, onlineChangesPending, scheduledOnlineSync == nil, !syncing else { return }
        let delay = max(0.75, onlineAllowedAt - ProcessInfo.processInfo.systemUptime)
        scheduledOnlineSync = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.scheduledOnlineSync = nil
            await self.sync()
        }
    }

    func sync() async {
        guard let account = online, !syncing else { return }
        let label = account.identity
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= onlineAllowedAt else {
            scheduleOnlineChanges()
            return
        }
        scheduledOnlineSync?.cancel()
        scheduledOnlineSync = nil
        onlineChangesPending = false
        onlineAllowedAt = now + 3
        syncing = true
        defer {
            syncing = false
            scheduleOnlineChanges()
        }
        do {
            var next = journal
            if next.server != label {
                next = Journal(device: journal.device, generation: journal.generation, server: label)
            }
            // Skip a legacy pending library transaction, even if its acknowledgement was lost.
            let listening = StatsStore.shared.localListening
            let changed = next.lastSync == nil || listening != next.localListening || profile != next.baseProfile
            let generation = next.pending.map { $0.generation + 1 } ?? (changed ? next.generation + 1 : next.generation)
            let sent = Request(device: next.device, generation: generation, base: SharedLibrary(),
                               library: SharedLibrary(), baseProfile: next.baseProfile, profile: profile, listening: listening)
            // Persist the high-water mark before sending: after a crash a different payload must use a new generation.
            next.generation = generation
            next.pending = nil
            next.lastSync = nil
            try persist(next)
            let data = try await account.exchange(JSONEncoder().encode(sent))
            try Task.checkCancellation()
            guard online == account else { return }
            let reply = try JSONDecoder().decode(Response.self, from: data)
            if sent.profile == profile, let updated = reply.profile, updated != profile { try setProfile(updated) }
            next.baseProfile = reply.profile
            next.remoteListening = reply.listening
            next.localListening = listening
            next.lastSync = Date()
            try persist(next)
            lastSync = next.lastSync
            remoteListening = reply.listening
            error = nil
        } catch is CancellationError {
        } catch OnlineAccount.Failure.expired {
            expireOnline(account)
        } catch {
            guard online == account else { return }
            onlineAllowedAt = ProcessInfo.processInfo.systemUptime + 25
            onlineChangesPending = true
            self.error = error.localizedDescription
        }
    }

    private func persist(_ updated: Journal) throws {
        try save(updated, to: journalURL)
        journal = updated
    }

    private func save<T: Encodable>(_ value: T, to file: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }

    private func load<T: Decodable>(_ type: T.Type, from file: URL) -> T? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
