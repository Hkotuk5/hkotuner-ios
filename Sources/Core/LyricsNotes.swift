import Foundation
import Observation

/// What the listener changed in the words: their own text for a song, and how
/// much later than written its lines are sung. Kept only on this phone.
@MainActor
@Observable
final class LyricsNotes {
    static let shared = LyricsNotes(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("lyrics-notes.json"))

    private struct Kept: Codable {
        var own: [String: String] = [:]
        var shifts: [String: Double] = [:]
    }

    /// more than any song has: not words but some other text by mistake
    private static let limit = 100_000
    private var kept = Kept()
    private let file: URL

    init(file: URL) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(Kept.self, from: data) {
            kept = saved
        } else {
            // unreadable: put aside, or the next save would wipe it
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("bad"))
        }
    }

    func shift(_ id: String) -> Double { kept.shifts[id] ?? 0 }

    func move(_ id: String, by seconds: Double) {
        let now = min(60, max(-60, shift(id) + seconds))
        kept.shifts[id] = now == 0 ? nil : now
        // unsaved, it still holds until the app is closed
        try? save(kept)
    }

    func own(_ id: String) -> Lyrics? { kept.own[id].map(Lyrics.init(own:)) }

    /// keeps the listener's own words for a song, or forgets them
    func setOwn(_ id: String, _ text: String?) throws {
        var next = kept
        if let text {
            let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}").union(.whitespacesAndNewlines))
            guard !clean.isEmpty, clean.utf8.count <= Self.limit else { throw HKError("В буфере обмена нет текста песни") }
            next.own[id] = clean
        } else {
            next.own[id] = nil
        }
        try save(next)
        kept = next
    }

    private func save(_ value: Kept) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}
