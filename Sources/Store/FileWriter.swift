import Foundation

/// Writes JSON files one after another off the main thread. Of several changes
/// in a row only the last one has to reach the disk.
final class FileWriter: @unchecked Sendable {
    enum Reading<T> {
        case value(T), none
        /// the file cannot be opened now; it may be whole
        case locked
        /// the file opened and made no sense; it is kept under another name
        case broken
    }

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var newest = 0
    var onError: ((String) -> Void)?

    init(label: String) { queue = DispatchQueue(label: label, qos: .utility) }

    func write<T: Encodable>(_ value: T, to url: URL) {
        let mine = turn()
        queue.async {
            guard mine == self.current else { return }
            do { try JSONEncoder().encode(value).write(to: url, options: .atomic) } catch { self.onError?(error.localizedDescription) }
        }
    }

    func writeNow<T: Encodable>(_ value: T, to url: URL) throws {
        _ = turn()
        try queue.sync { try JSONEncoder().encode(value).write(to: url, options: .atomic) }
    }

    func wait() { queue.sync {} }

    private func turn() -> Int {
        lock.lock()
        defer { lock.unlock() }
        newest += 1
        return newest
    }

    private var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return newest
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> Reading<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        guard let data = try? Data(contentsOf: url) else { return .locked }
        if let value = try? JSONDecoder().decode(type, from: data) { return .value(value) }
        let kept = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
        do { try FileManager.default.moveItem(at: url, to: kept) } catch { return .locked }
        return .broken
    }
}
