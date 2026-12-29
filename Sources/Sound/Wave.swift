import Foundation

/// «Моя волна»: where it starts from, what it adds and what it learnt from skips.
@MainActor
final class Wave {
    /// the queued songs the wave chose itself
    private var picks: Set<String> = []

    func start() async throws -> [Track] {
        if Offline.shared.on {
            let library = LibraryStore.shared
            let songs = Offline.shared.songs(in: library.library).filter { !library.dislikedIDs.contains($0.id) }
            guard !songs.isEmpty else { throw HKError("Нет сети, а на телефоне пока нет скачанных песен") }
            picks = Set(songs.map(\.id))
            return songs.shuffled()
        }
        let picker = picker
        let songs = batch(try await found(from: picker.seeds()), after: [], limit: 25)
        guard !songs.isEmpty else { throw HKError("Волна пустая, попробуй ещё раз") }
        picks = Set(songs.map(\.id))
        return songs
    }

    func more(after queue: [Track], at index: Int) async throws -> [Track] {
        let picker = picker
        var seeds = picker.seeds()
        // the wave follows what is being listened to now
        if let track = queue.prefix(index).suffix(5).last(where: { $0.isYouTube && picker.isLoved($0) && !picker.isSkipped($0) }) {
            seeds.removeAll { WavePicker.lead($0.artist) == WavePicker.lead(track.artist) }
            seeds = [track] + seeds.prefix(WavePicker.seedCount - 1)
        }
        let songs = batch(try await found(from: seeds), after: queue, limit: 20)
        picks.formUnion(songs.map(\.id))
        return songs
    }

    /// a song left in its first seconds is played less, and its artist too
    func noteSkip(_ track: Track) {
        let now = Date().timeIntervalSince1970
        var kept = skips.filter { now - $0.value < 14 * 86_400 }
        kept[track.id] = now
        skips = kept
    }

    func afterSkip(_ queue: [Track], at index: Int) -> [Track] {
        let now = Date().timeIntervalSince1970
        let inARow = index > 0 && now - (skips[queue[index - 1].id] ?? 0) < 600
        return WavePicker.afterSkip(queue, at: index, picks: picks, inARow: inARow)
    }

    private var genre: String { UserDefaults.standard.string(forKey: "wave.genre") ?? "" }

    private var skips: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "wave.skips") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "wave.skips") }
    }

    private var picker: WavePicker {
        WavePicker(library: LibraryStore.shared.library, stats: StatsStore.shared.played, skips: skips)
    }

    private func batch(_ found: [Track], after queue: [Track], limit: Int) -> [Track] {
        picker.batch(found, after: queue, limit: limit, familiar: WaveTuning.familiarCount(limit), own: genre.isEmpty)
    }

    /// A chosen genre leads the wave by itself; mood and energy only add to the taste.
    private func found(from taste: [Track]) async throws -> [Track] {
        let query = WaveTuning.query(genre)
        var seeds = genre.isEmpty ? taste : []
        let wanted = seeds.isEmpty ? 3 : 1
        if !query.isEmpty || seeds.isEmpty {
            let hidden = LibraryStore.shared.dislikedIDs
            do {
                let results = try await YTMusic.search(query.isEmpty ? "popular songs" : query + " songs", limit: 10)
                seeds += results.filter { !hidden.contains($0.id) }.shuffled().prefix(wanted)
            } catch where !seeds.isEmpty {
                try Task.checkCancellation()
            }
        }
        guard !seeds.isEmpty else { throw HKError("Не нашлось, с чего начать волну") }
        return WavePicker.agreed(try await WavePicker.radios(seeds))
    }
}
