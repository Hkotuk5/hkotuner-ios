import CryptoKit
import Foundation
import Security

struct OnlineAccount: Codable, Equatable {
    private static let serverAddress = "https://api.hkot.uk"
    let server: URL
    let username: String
    private let token: String

    var identity: String {
        // Retain the device journal across the move to the public API hostname.
        let origin = server.absoluteString == Self.serverAddress ? "https://146.103.57.133" : server.absoluteString
        let hash = SHA256.hash(data: Data("\(origin)|\(username.lowercased())".utf8))
        return "online-" + hash.prefix(12).map { String(format: "%02x", $0) }.joined()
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
        guard reply.token.utf8.count == 43, !reply.username.isEmpty else { throw Failure.server }
        return Self(server: url, username: reply.username, token: reply.token)
    }

    func createPlaylistLink(name: String, tracks: [Track]) async throws -> URL {
        struct Snapshot: Encodable { let name: String; let tracks: [Track] }
        struct Reply: Decodable { let code: String }
        let body = try JSONEncoder().encode(Snapshot(name: name, tracks: tracks))
        let data = try await Self.send("shares", server: server, token: token, body: body)
        let code = try JSONDecoder().decode(Reply.self, from: data).code
        let text = ShareCodec.shortBase + code
        guard ShareCodec.shortCode(text) == code, let url = URL(string: text) else { throw Failure.server }
        return url
    }

    func exchange(_ payload: Data) async throws -> Data {
        guard payload.count <= 24 * 1024 * 1024 else { throw Failure.tooLarge }
        return try await Self.send("sync", server: server, token: token, body: payload)
    }

    @MainActor
    func receiveUpdates(device: String, changed: () -> Void) async throws {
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
        let endpoint = server.appendingPathComponent("v1").appendingPathComponent(action)
        let url = action == "sync" ? endpoint.appending(queryItems: [URLQueryItem(name: "scope", value: "listening")]) : endpoint
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        if action == "playback" { request.timeoutInterval = 8 }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await http.data(for: request)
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
        case 404 where action == "register": throw HKError("Для регистрации обнови сервер hkotuner.")
        case 404 where action == "playback":
            if let error = try? JSONDecoder().decode([String: String].self, from: data),
               error["error"] == "device_unavailable" {
                throw HKError("Компьютер уже не в сети.")
            }
            throw HKError("Для выбора ПК обнови сервер hkotuner.")
        case 409 where action == "shares": throw HKError("Хранилище ссылок аккаунта заполнено.")
        case 400 where action == "shares": throw HKError("Сервер не принял песни в этом плейлисте.")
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
        guard let saved = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        if saved.server.absoluteString == "https://146.103.57.133", let publicServer = URL(string: serverAddress) {
            return Self(server: publicServer, username: saved.username, token: saved.token)
        }
        return saved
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
