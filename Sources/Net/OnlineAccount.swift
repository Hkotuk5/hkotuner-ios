import CryptoKit
import Foundation
import Security

struct OnlineAccount: Codable, Equatable {
    private static let serverAddress = "https://api.hkot.uk"
    let server: URL
    let username: String
    private let token: String

    var identity: String {
        let hash = SHA256.hash(data: Data("\(server.absoluteString)|\(username.lowercased())".utf8))
        return "online-" + hash.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func movedToCurrentServer() throws -> Self {
        let current = try Self.endpoint(Self.serverAddress)
        if server == current { return self }
        // Only migrate credentials from the server shipped in the previous release.
        let previous = SHA256.hash(data: Data(server.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard previous == "69a27f8ab3a1d85487bfdcdf0dbf3b8d5c27b7238e66bd605a9e97f41f9ab073" else { throw Failure.expired }
        return Self(server: current, username: username, token: token)
    }

    struct DiscordProfile: Decodable, Equatable {
        let username: String
        let displayName: String

        enum CodingKeys: String, CodingKey {
            case username
            case displayName = "display_name"
        }

        var caption: String {
            displayName == username ? "@\(username)" : "\(displayName) · @\(username)"
        }
    }

    struct DiscordFlow {
        let url: URL
        fileprivate let state: String
        fileprivate let proof: String
        let expiresAt: TimeInterval
    }

    enum DiscordResult {
        case pending, ready(DiscordProfile), linked, signedIn(OnlineAccount), unlinked
    }

    struct Community: Decodable, Equatable {
        struct Identity: Decodable, Equatable {
            let id: String
            let name: String
            let discordAvatar: String?

            enum CodingKeys: String, CodingKey {
                case id, name
                case discordAvatar = "discord_avatar"
            }
        }

        let identity: Identity
        let discordProfile: DiscordProfile?
        let canLinkDiscord: Bool?

        enum CodingKeys: String, CodingKey {
            case identity
            case discordProfile = "discord_profile"
            case canLinkDiscord = "can_link_discord"
        }
    }

    private struct DiscordAuthorization: Decodable {
        let url: URL
        let state: String
    }

    private struct DiscordStartReply: Decodable {
        let authorization: DiscordAuthorization
        let proof: String
    }

    private struct DiscordRequest: Encodable {
        let state: String
        let confirm: Bool
    }

    private struct DiscordReply: Decodable {
        let status: String
        let profile: DiscordProfile?
        let username: String?
        let token: String?
    }

    private struct Social: Decodable {
        let playlists: [Playlist]
    }

    private struct Credentials: Encodable {
        let username: String
        let password: String
    }

    private struct Login: Decodable {
        let username: String
        let token: String
    }

    enum Failure: LocalizedError {
        case credentials
        case badUsername
        case weakPassword
        case usernameTaken
        case expired
        case tooManyAttempts
        case server
        case invalidAddress
        case tooLarge
        case tooManyDevices
        case discordExpired
        case discordCancelled
        case discordUnavailable
        case discordConflict

        var errorDescription: String? {
            switch self {
            case .credentials: return "Неверный логин или пароль"
            case .badUsername: return "Логин: 3–24 латинские буквы, цифры или символы . _ -"
            case .weakPassword: return "Пароль должен быть от 12 символов, до 256 байт и отличаться от логина"
            case .usernameTaken: return "Этот логин уже занят"
            case .expired: return "Сессия закончилась. Войди в аккаунт снова."
            case .tooManyAttempts: return "Слишком много попыток. Попробуй позже."
            case .server: return "Сервер синхронизации сейчас недоступен"
            case .invalidAddress: return "Неверный HTTPS-адрес сервера"
            case .tooLarge: return "Слишком много данных для одной синхронизации"
            case .tooManyDevices: return "Достигнут лимит устройств этого аккаунта"
            case .discordExpired: return "Время подтверждения Discord истекло. Попробуй ещё раз."
            case .discordCancelled: return "Авторизация Discord отменена."
            case .discordUnavailable: return "Не удалось связаться с Discord. Попробуй ещё раз."
            case .discordConflict: return "Этот Discord уже привязан к другому аккаунту hkotuner."
            }
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static let events: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 35
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func endpoint(_ input: String) throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = value.contains("://") ? value : "https://" + value
        guard var fields = URLComponents(string: address), fields.scheme?.lowercased() == "https",
              let host = fields.host, !host.isEmpty, fields.user == nil, fields.password == nil,
              (fields.path.isEmpty || fields.path == "/"), fields.query == nil, fields.fragment == nil else {
            throw Failure.invalidAddress
        }
        fields.scheme = "https"
        fields.host = host.lowercased()
        if fields.port == 443 { fields.port = nil }
        fields.path = ""
        guard let url = fields.url else { throw Failure.invalidAddress }
        return url
    }

    static func authenticate(username: String, password: String, registering: Bool) async throws -> Self {
        let url = try endpoint(serverAddress)
        let body = try JSONEncoder().encode(Credentials(username: username, password: password))
        let data = try await send(registering ? "register" : "login", server: url, token: nil, body: body)
        let reply = try JSONDecoder().decode(Login.self, from: data)
        return try session(server: url, username: reply.username, token: reply.token)
    }

    private static func session(server: URL, username: String, token: String) throws -> Self {
        guard !username.isEmpty, validProof(token) else { throw Failure.server }
        return Self(server: server, username: username, token: token)
    }

    private static func validProof(_ value: String) -> Bool {
        value.utf8.count == 43 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func isDiscordAuthorization(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "discord.com" && url.path == "/oauth2/authorize"
            && url.user == nil && url.password == nil && url.port == nil && url.fragment == nil
    }

    static func beginDiscord(linking account: Self? = nil) async throws -> DiscordFlow {
        let server = try endpoint(serverAddress)
        let expiresAt = ProcessInfo.processInfo.systemUptime + 300
        let start: DiscordStartReply
        if let account {
            guard account.server == server else { throw Failure.expired }
            let data = try await request("discord/link", server: server, token: account.token, method: "POST")
            start = DiscordStartReply(authorization: try JSONDecoder().decode(DiscordAuthorization.self, from: data),
                                      proof: account.token)
        } else {
            let data = try await request("discord/login", server: server, method: "POST")
            start = try JSONDecoder().decode(DiscordStartReply.self, from: data)
        }
        let authorization = start.authorization
        guard isDiscordAuthorization(authorization.url), validProof(start.proof), validProof(authorization.state)
        else { throw Failure.discordUnavailable }
        return DiscordFlow(url: authorization.url, state: authorization.state, proof: start.proof, expiresAt: expiresAt)
    }

    static func finishDiscord(_ flow: DiscordFlow, confirm: Bool) async throws -> DiscordResult {
        guard ProcessInfo.processInfo.systemUptime < flow.expiresAt else { throw Failure.discordExpired }
        let server = try endpoint(serverAddress)
        let body = try JSONEncoder().encode(DiscordRequest(state: flow.state, confirm: confirm))
        let data = try await request("discord/finish", server: server, token: flow.proof, body: body, method: "POST")
        let reply = try JSONDecoder().decode(DiscordReply.self, from: data)
        switch reply.status {
        case "pending": return .pending
        case "ready":
            guard let profile = reply.profile else { throw Failure.discordUnavailable }
            return .ready(profile)
        case "linked": return .linked
        case "signed_in":
            guard let username = reply.username, let token = reply.token else { throw Failure.discordUnavailable }
            return .signedIn(try session(server: server, username: username, token: token))
        case "unlinked": return .unlinked
        case "declined": throw Failure.discordCancelled
        case "conflict": throw Failure.discordConflict
        default: throw Failure.discordUnavailable
        }
    }

    func community() async throws -> Community {
        let data = try await Self.request("community", server: server, token: token)
        return try JSONDecoder().decode(Community.self, from: data)
    }

    func discordAvatar(for identity: Community.Identity) async throws -> Data? {
        guard let revision = identity.discordAvatar else { return nil }
        let data = try await Self.request("community/discord/avatar", server: server, token: token,
            query: [URLQueryItem(name: "id", value: identity.id), URLQueryItem(name: "revision", value: revision)],
            maximumBytes: 96 * 1024)
        guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw Failure.server }
        return data
    }

    func sharedPlaylists() async throws -> [Playlist] {
        let data = try await Self.request("social", server: server, token: token)
        return try JSONDecoder().decode(Social.self, from: data).playlists
    }

    func exchange(_ payload: Data) async throws -> Data {
        guard payload.count <= 24 * 1024 * 1024 else { throw Failure.tooLarge }
        return try await Self.send("sync", server: server, token: token, body: payload)
    }

    @MainActor
    func receiveUpdates(device: String, changed: () -> Void, socialChanged: () -> Void) async throws {
        let endpoint = server.appendingPathComponent("v1").appendingPathComponent("sync").appendingPathComponent("events")
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { throw Failure.server }
        components.queryItems = [URLQueryItem(name: "device", value: device)]
        guard let url = components.url else { throw Failure.server }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await Self.events.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure.server }
        if response.statusCode == 401 { throw Failure.expired }
        guard response.statusCode == 200,
              response.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/event-stream") == true else {
            throw Failure.server
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if line == "data: expired" { throw Failure.expired }
            if line == "data: sync" { changed() }
            if line == "data: social" { socialChanged() }
        }
    }

    func playback(_ command: DesktopPlaybackRequest) async throws -> DesktopPlaybackReply {
        let body = try JSONEncoder().encode(command)
        let response = try await Self.send("playback", server: server, token: token, body: body)
        return try JSONDecoder().decode(DesktopPlaybackReply.self, from: response)
    }

    func signOut() async throws {
        _ = try await Self.send("logout", server: server, token: token, body: nil)
    }

    private static func send(_ action: String, server: URL, token: String?, body: Data?) async throws -> Data {
        try await request(action, server: server, token: token, body: body, method: "POST")
    }

    private static func request(_ action: String, server: URL, token: String? = nil, body: Data? = nil,
                                query: [URLQueryItem] = [], method: String = "GET",
                                maximumBytes: Int? = nil) async throws -> Data {
        let endpoint = action.split(separator: "/").reduce(server.appendingPathComponent("v1")) {
            $0.appendingPathComponent(String($1))
        }
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { throw Failure.server }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw Failure.server }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if action == "playback" || action.hasPrefix("discord/") { request.timeoutInterval = 8 }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: URLResponse
        if let maximumBytes {
            let (stream, reply) = try await http.bytes(for: request)
            response = reply
            var received = Data()
            if (reply as? HTTPURLResponse)?.statusCode == 200 {
                for try await byte in stream {
                    guard received.count < maximumBytes else { throw Failure.tooLarge }
                    received.append(byte)
                }
            }
            data = received
        } else {
            (data, response) = try await http.data(for: request)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw Failure.server }
        switch status {
        case 200, 204: return data
        case 201 where action == "register": return data
        case 400 where action == "register":
            let code = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            if code == "bad_username" { throw Failure.badUsername }
            if code == "weak_password" { throw Failure.weakPassword }
            throw HKError("Проверь логин и пароль")
        case 401: throw token == nil ? Failure.credentials : Failure.expired
        case 404 where action == "discord/finish": throw Failure.discordExpired
        case 404 where action == "discord/login" || action == "discord/link": throw Failure.discordUnavailable
        case 503 where action == "discord/login" || action == "discord/link": throw Failure.discordUnavailable
        case 404 where action == "register": throw HKError("Для регистрации обнови сервер hkotuner.")
        case 404 where action == "playback":
            if let error = try? JSONDecoder().decode([String: String].self, from: data),
               error["error"] == "device_unavailable" {
                throw HKError("Компьютер уже не в сети.")
            }
            throw HKError("Для выбора ПК обнови сервер hkotuner.")
        case 409: throw action == "register" ? Failure.usernameTaken : Failure.tooManyDevices
        case 413: throw Failure.tooLarge
        case 429: throw Failure.tooManyAttempts
        default: throw Failure.server
        }
    }

    private static let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "uk.hkot.hkotuner.online",
        kSecAttrAccount as String: "session"
    ]

    static func load() -> Self? {
        let options = keychainQuery.merging([kSecReturnData as String: true]) { _, requested in requested }
        var result: CFTypeRef?
        guard SecItemCopyMatching(options as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let status = SecItemUpdate(Self.keychainQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = Self.keychainQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            try Self.checkKeychain(SecItemAdd(query as CFDictionary, nil))
        } else {
            try Self.checkKeychain(status)
        }
    }

    static func remove() throws {
        let status = SecItemDelete(keychainQuery as CFDictionary)
        if status != errSecItemNotFound { try checkKeychain(status) }
    }

    private static func checkKeychain(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw HKError("Не удалось изменить сессию в связке ключей") }
    }
}
