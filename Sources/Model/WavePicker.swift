import Foundation

/// How «Моя волна» picks songs: the rules of the desktop's radio.rs. It starts
/// from songs the listener chose, trusts artists several of them lead to, and
/// keeps an artist from coming twice in a row.
struct WavePicker {
    /// how many of the listener's own songs one batch starts from
    static let seedCount = 8
    private static let day: Double = 86_400

    let library: Library
    let stats: [StatsStore.TrackStat]
    /// when a song was last skipped, seconds since 1970
    let skips: [String: Double]
    let now: Double
    private let loved: Set<String>
    private var songs: [String: Double] = [:]
    private var artists: [String: Double] = [:]
    private var last: [String: Double] = [:]

    init(library: Library, stats: [StatsStore.TrackStat], skips: [String: Double] = [:], now: Double = Date().timeIntervalSince1970) {
        self.library = library
        self.stats = stats
        self.skips = skips
        self.now = now
        // A song the wave played once is not a taste, or the wave would drift after itself.
        let own = library.liked + library.playlists.flatMap(\.tracks)
        loved = Set((own + stats.filter { $0.plays >= 3 }.map(\.track)).map(Self.song))
        for stat in stats where stat.plays > 0 {
            let name = Self.song(stat.track)
            var score = log1p(Double(min(stat.plays, 30))) + log1p(min(max(0, stat.seconds) / 60, 120)) * 0.5
            if now - stat.last < 14 * Self.day { score += 0.8 }
            if !loved.contains(name) { score *= 0.2 }
            songs[name, default: 0] += score
            artists[Self.lead(stat.track.artist), default: 0] += score
            last[name] = max(last[name] ?? 0, stat.last)
        }
        for track in library.liked {
            songs[Self.song(track), default: 0] += 4
            artists[Self.lead(track.artist), default: 0] += 2
        }
        for track in library.disliked { artists[Self.lead(track.artist), default: 0] -= 3 }
        artists[""] = nil
    }

    // MARK: names

    private static func cut(_ text: String, at marks: [String]) -> String {
        let ends = marks.compactMap { text.range(of: $0)?.lowerBound }.filter { $0 > text.startIndex }
        return String(text[..<(ends.min() ?? text.endIndex)])
    }

    /// the first of the artists in a byline: whose song it is
    static func lead(_ artist: String) -> String {
        cut(artist.lowercased(), at: [",", "&", " feat", " ft."]).trimmingCharacters(in: .whitespaces)
    }

    private static func plain(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// the same song under two ids
    static func song(_ track: Track) -> String { plain(track.artist + track.title) }

    /// one name for a song and its slowed, live, official-video versions
    static func version(_ track: Track) -> String {
        let marks = ["(", "[", " slowed", " sped up", " speed up", " nightcore", " feat", " ft."]
        return plain(lead(track.artist) + cut(track.title.lowercased(), at: marks))
    }

    // MARK: picking

    func isLoved(_ track: Track) -> Bool { loved.contains(Self.song(track)) }

    func isSkipped(_ track: Track) -> Bool { now - (skips[track.id] ?? 0) < 14 * Self.day }

    private func score(_ track: Track) -> Double {
        (songs[Self.song(track)] ?? 0) + 2.5 * tanh((artists[Self.lead(track.artist)] ?? 0) / 8)
    }

    /// the best first; close choices vary from start to start
    private func ranked(_ tracks: [Track], _ extra: (Int, Track) -> Double) -> [Track] {
        tracks.enumerated()
            .map { (score($1) + Double.random(in: 0..<3) + extra($0, $1), $1) }
            .sorted { $0.0 > $1.0 }
            .map(\.1)
    }

    /// One song from each of the favourite artists. With nothing chosen yet, the whole history counts.
    func seeds() -> [Track] {
        let hidden = Set(library.disliked.map(Self.song))
        let pool = (library.liked + library.history + library.playlists.flatMap(\.tracks))
            .filter { $0.isYouTube && !hidden.contains(Self.song($0)) && !isSkipped($0) }
        let chosen = pool.filter(isLoved)
        var seen = Set<String>()
        let top = ranked(chosen.isEmpty ? pool : chosen) { _, _ in 0 }.filter { seen.insert(Self.lead($0.artist)).inserted }
        return Array(top.prefix(20).shuffled().prefix(Self.seedCount))
    }

    /// The seeds' radios as one list. Artists that several seeds lead to come
    /// first: one seed alone often strays, two seldom stray to the same place.
    static func agreed(_ lists: [[Track]]) -> [Track] {
        var seeds: [String: Int] = [:]
        for list in lists {
            for artist in Set(list.map { lead($0.artist) }) { seeds[artist, default: 0] += 1 }
        }
        return lists.enumerated()
            .flatMap { n, list -> [(seeds: Int, at: Int, list: Int, track: Track)] in
                list.enumerated().map { at, track in (seeds: seeds[lead(track.artist)] ?? 0, at: at, list: n, track: track) }
            }
            .sorted { a, b in (b.seeds, a.at, a.list) < (a.seeds, b.at, b.list) }
            .map(\.track)
    }

    /// `familiar` of the `limit` songs are ones heard or collected before.
    /// Without `own` only what was found counts (a genre was chosen).
    func batch(_ found: [Track], after queue: [Track], limit: Int, familiar: Int, own: Bool = true) -> [Track] {
        let mine = library.history + library.liked + library.playlists.flatMap(\.tracks)
        let heard = Set((mine + stats.filter { $0.plays > 0 }.map(\.track)).map(Self.song))
        var seen = Set((queue + library.disliked).map(Self.song))
        var ids = Set((queue + library.disliked).map(\.id))
        // an hour-long mix or a clip is not a song
        let songsFound = found.filter { track in
            guard let seconds = track.duration, seconds > 0 else { return true }
            return (45...900).contains(seconds)
        }
        var old: [Track] = [], new: [Track] = []
        for track in songsFound + (own ? mine.filter(\.isYouTube) : []) {
            let name = Self.song(track)
            guard !ids.contains(track.id), seen.insert(name).inserted else { continue }
            ids.insert(track.id)
            if heard.contains(name) { old.append(track) } else { new.append(track) }
        }
        let recent = Set(library.history.prefix(5).map(\.id))
        // a song heard just now rests, and is itself again in four days
        old = ranked(old) { _, track in
            let rest = max(0, 1 - (now - (last[Self.song(track)] ?? 0)) / (4 * Self.day))
            var extra = -10 * rest
            if !isLoved(track) { extra -= 100 }
            if isSkipped(track) { extra -= 50 }
            if recent.contains(track.id) { extra -= 25 }
            return extra
        }
        // three places down weigh about one point of taste: agreement leads
        new = ranked(new) { place, track in
            let agreement = -0.3 * Double(place)
            return isSkipped(track) ? agreement - 50 : agreement
        }

        var versions = Set(queue.map(Self.version))
        old = old.filter { versions.insert(Self.version($0)).inserted }
        new = new.filter { versions.insert(Self.version($0)).inserted }
        var leads = queue.suffix(5).map { Self.lead($0.artist) }
        var out: [Track] = []
        var oldCount = 0
        while out.count < limit {
            let target = Int((Double((out.count + 1) * familiar) / Double(limit)).rounded())
            let fromOld = !old.isEmpty && (oldCount < target || new.isEmpty)
            guard let track = fromOld ? Self.nextSpaced(&old, leads) : Self.nextSpaced(&new, leads) else { break }
            if fromOld { oldCount += 1 }
            leads.append(Self.lead(track.artist))
            out.append(track)
        }
        return out
    }

    /// The best song whose artist was not just heard. A pool of one artist
    /// still plays: the rule gives way, the pool does not run dry.
    private static func nextSpaced(_ pool: inout [Track], _ leads: [String]) -> Track? {
        let near = Set(leads.suffix(5)), nearest = Set(leads.suffix(2))
        let counts = Dictionary(leads.suffix(20).map { ($0, 1) }, uniquingKeysWith: +)
        let at = pool.firstIndex { !near.contains(lead($0.artist)) && counts[lead($0.artist), default: 0] < 3 }
            ?? pool.firstIndex { !nearest.contains(lead($0.artist)) }
            ?? pool.indices.first
        return at.map { pool.remove(at: $0) }
    }

    /// After a skip the wave's own upcoming songs by that artist go. After two
    /// in a row it is on the wrong track: only two more stay, and the wave asks
    /// again. What the listener queued by hand is not touched.
    static func afterSkip(_ queue: [Track], at index: Int, picks: Set<String>, inARow: Bool) -> [Track] {
        guard queue.indices.contains(index) else { return queue }
        let who = lead(queue[index].artist)
        var left = 0
        return queue.enumerated().filter { i, track in
            if i <= index || !picks.contains(track.id) { return true }
            if lead(track.artist) == who || (inARow && left == 2) { return false }
            left += 1
            return true
        }.map(\.element)
    }

    // MARK: asking

    /// Every seed's radio, asked for at once. Once there is something to play,
    /// a slow answer does not hold the start.
    static func radios(_ seeds: [Track]) async throws -> [[Track]] {
        let ids = seeds.compactMap(\.videoId)
        return try await withThrowingTaskGroup(of: (Int, Result<[Track], Error>)?.self) { group in
            for (i, id) in ids.enumerated() {
                group.addTask {
                    let result: Result<[Track], Error>
                    do { result = .success(try await YTMusic.radio(videoId: id)) } catch { result = .failure(error) }
                    return (i, result)
                }
            }
            var lists: [Int: [Track]] = [:]
            var failure: Error?
            var answers = 0
            while answers < ids.count, let done = try await group.next() {
                guard let (i, result) = done else { break }
                answers += 1
                switch result {
                case .success(let list) where !list.isEmpty:
                    if lists.isEmpty {
                        group.addTask { try? await Task.sleep(nanoseconds: 2_000_000_000); return nil }
                    }
                    lists[i] = list
                case .success: break
                case .failure(let error): failure = error
                }
            }
            group.cancelAll()
            if lists.isEmpty, let failure { throw failure }
            return lists.sorted { $0.key < $1.key }.map(\.value)
        }
    }
}
