import Foundation
import Combine
import Security

private final class AccountTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class TunerAccount: ObservableObject {
    struct Session: Codable {
        let username: String
        let token: String
    }
    struct MailStatus: Decodable {
        let verified: String?
        let pending: String?
    }

    static let shared = TunerAccount()
    @Published private(set) var session: Session?
    @Published private(set) var mail: MailStatus?
    private let network = URLSession(configuration: .ephemeral, delegate: AccountTransport(), delegateQueue: nil)
    private init() { reloadSession() }

    func reloadSession() {
        let current = OnlineAccount.load()
        if current?.token != session?.token { mail = nil }
        session = current.map { Session(username: $0.username, token: $0.token) }
    }

    @discardableResult
    func request(_ route: String, _ fields: [String: String]? = nil, signed: Bool = false) async throws -> Data {
        let saved = signed ? OnlineAccount.load() : nil
        let server = saved.flatMap { $0.server.host == "146.103.57.133" ? nil : $0.server } ?? URL(string: "https://api.hkot.uk")!
        var req = URLRequest(url: server.appendingPathComponent("v1").appendingPathComponent(route))
        if signed {
            guard let session, saved?.token == session.token else { throw HKError("Войди в аккаунт hkotuner") }
            req.setValue("Bearer " + session.token, forHTTPHeaderField: "Authorization")
        }
        if let fields {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(fields)
        }
        let (data, response) = try await network.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw HKError("Нет ответа от сервера") }
        guard (200..<300).contains(http.statusCode) else {
            let reason = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            switch reason {
            case "weak_password": throw HKError("Пароль должен содержать минимум 12 символов и отличаться от логина")
            case "bad_username": throw HKError("Логин должен содержать от 3 до 24 латинских букв, цифр, точек, дефисов или подчёркиваний")
            case "bad_email": throw HKError("Проверь адрес почты")
            case "email_in_use": throw HKError("Эта почта уже привязана к другому аккаунту")
            default: break
            }
            switch http.statusCode {
            case 401:
                if route == "email", fields == nil, req.value(forHTTPHeaderField: "Authorization") == session.map({ "Bearer " + $0.token }) {
                    mail = nil
                    throw HKError("Срок сессии закончился. Войди снова.")
                }
                throw HKError("Проверь данные для входа или код из последнего письма")
            case 404: throw HKError("Эта функция пока недоступна на сервере")
            case 409: throw HKError("Эти данные уже используются")
            case 429: throw HKError("Слишком много попыток. Попробуй позже")
            default: throw HKError("Сервер отклонил запрос (\(http.statusCode))")
            }
        }
        return data
    }

    func signIn(name: String, password: String, email: String?) async throws {
        try await DeviceSync.shared.authenticateOnline(username: name, password: password, registering: email != nil, email: email)
        reloadSession()
        try await refresh()
    }

    func refresh() async throws {
        let token = session?.token
        let data = try await request("email", signed: true)
        if session?.token == token { mail = try JSONDecoder().decode(MailStatus.self, from: data) }
    }

    func signOut() async throws {
        defer { reloadSession() }
        try await DeviceSync.shared.signOutOnline()
    }
}
