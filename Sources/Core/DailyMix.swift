import Foundation

/// Local port of hk-app/dashboard.rs. The shelf and the detail view share these exact tracks.
struct DailyMix {
    let title: String
    let tracks: [Track]

    init(title: String, tracks: [Track]) {
        self.title = title
        self.tracks = tracks
    }

    var cover: URL? {
        for track in tracks {
            if let url = track.thumbnailURL, url.scheme == "https" { return url }
        }
        for track in tracks where track.isYouTube {
            if let id = track.videoId { return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg") }
        }
        return nil
    }

    var countText: String {
        let n = tracks.count
        let form: String
        switch (n % 100, n % 10) {
        case (11...14, _): form = "треков"
        case (_, 1): form = "трек"
        case (_, 2...4): form = "трека"
        default: form = "треков"
        }
        return "\(n) \(form)"
    }

    struct Stat {
        var plays = 0
        var lastMS: Int64?
    }

    static func day(_ date: Date, zone: TimeZone = .current) -> Int {
        let local = date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))
        return 719163 + Int(floor(local / 86400))
    }

    private struct Recording: Hashable {
        let artist: String
        let title: String
    }

    private struct Seen {
        var ids = Set<String>()
        var lengths: [Recording: [Double]] = [:]
        mutating func insert(_ t: Track) -> Bool {
            guard ids.insert(t.id).inserted else { return false }
            guard t.source == "youtube" || t.source == "soundcloud",
                  let seconds = t.duration, seconds.isFinite, seconds > 0 else { return true }
            let key = Recording(artist: normalized(t.artist), title: normalized(t.title))
            guard !key.artist.isEmpty && !key.title.isEmpty else { return true }
            if lengths[key]?.contains(where: { abs($0 - seconds) <= 2 }) == true { return false }
            lengths[key, default: []].append(seconds)
            return true
        }
    }

    private static func normalized(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private struct Ranked {
        let score: Int
        let track: Track
    }

    private struct Candidate {
        let key: String
        let weight: Int
        let songs: [Ranked]
    }

    private static func rotated<T>(_ values: [T], day: Int, span: Int, limit: Int) -> [T] {
        guard !values.isEmpty else { return [] }
        let start = day % min(span, values.count)
        return (0..<min(limit, values.count)).map { values[(start + $0) % values.count] }
    }

    private init(_ title: String, _ pool: [Ranked], _ day: Int) {
        self.title = title
        let sorted = pool.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.track.id.utf8.lexicographicallyPrecedes(b.track.id.utf8)
        }
        tracks = Self.rotated(sorted, day: day, span: 12, limit: 40).map(\.track)
    }

    static func make(library: Library, local: [String: Stat], remote: ListeningSummary, day: Int) -> [DailyMix] {
        var stats = local
        for year in remote.years.values {
            for (id, song) in year.tracks {
                var value = stats[id] ?? Stat()
                value.plays = Int(clamping: UInt64(value.plays) + min(song.plays, UInt64(Int.max)))
                if let time = song.last, time > 0 {
                    value.lastMS = max(value.lastMS ?? 0, Int64(clamping: time))
                }
                stats[id] = value
            }
        }
        let liked = Set(library.liked.map(\.id))
        let recent = Set(library.history.prefix(100).map(\.id))
        let history = Set(library.history.map(\.id))
        let followed = Set(library.artists.map { normalized($0.name) })
        let cutoff = Int64(day - 719163 - 30) * 86_400_000
        var seen = Seen()
        for song in library.disliked { _ = seen.insert(song) }
        var artists: [String: [Ranked]] = [:], genres: [String: [Ranked]] = [:]
        var personal: [Ranked] = [], repeats: [Ranked] = [], unheard: [Ranked] = [], forgotten: [Ranked] = []
        let songs = library.liked + library.history + library.playlists.flatMap(\.tracks) + library.local
        for t in songs {
            let artist = normalized(t.artist)
            guard !artist.isEmpty, seen.insert(t) else { continue }
            let stat = stats[t.id] ?? Stat()
            var score = min(30, stat.plays)
            if liked.contains(t.id) { score += 4 }
            if recent.contains(t.id) { score += 1 }
            if followed.contains(artist) { score += 2 }
            let row = Ranked(score: score, track: t)
            if score > 0 { personal.append(row) }
            if stat.plays >= 3 { repeats.append(Ranked(score: stat.plays, track: t)) }
            if stat.plays > 0, let last = stat.lastMS, last < cutoff { forgotten.append(row) }
            if stat.plays == 0 && !history.contains(t.id) && !liked.contains(t.id) { unheard.append(row) }
            artists[artist, default: []].append(row)
            for genre in remote.genres[artist] ?? [] { genres[genre, default: []].append(row) }
        }

        guard !personal.isEmpty else { return [] }
        var cards: [DailyMix] = [], extra: [DailyMix] = []
        for (index, groups) in [artists, genres].enumerated() {
            var candidates: [Candidate] = []
            for (key, pool) in groups where pool.count >= 2 {
                let weight = pool.reduce(0) { $0 + $1.score }
                if weight > 0 { candidates.append(Candidate(key: key, weight: weight, songs: pool)) }
            }
            candidates.sort { a, b in
                if a.weight != b.weight { return a.weight > b.weight }
                return b.key.utf8.lexicographicallyPrecedes(a.key.utf8)
            }
            for (slot, group) in rotated(candidates, day: day, span: 6, limit: 3).enumerated() {
                let title = index == 0 ? group.songs[0].track.artist : group.key
                let mix = DailyMix(title, group.songs, day)
                if slot == 0 { cards.append(mix) } else { extra.append(mix) }
            }
        }
        // Match eq_ignore_ascii_case on the desktop's original artist labels.
        func label(_ row: Ranked) -> [UInt8] {
            row.track.artist.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
        }
        if personal.count >= 2 && personal.contains(where: { label($0) != label(personal[0]) }) {
            cards.append(DailyMix("Для тебя", personal, day))
        }
        for (name, pool) in [("Ещё не слышал", unheard), ("Давно не слышал", forgotten), ("На повторе", repeats)] where pool.count >= 3 {
            cards.append(DailyMix(name, pool, day))
        }
        var result: [DailyMix] = []
        var previous: [Set<String>] = []
        for mix in cards + extra {
            let ids = Set(mix.tracks.map(\.id))
            if previous.contains(where: { other in
                let common = ids.intersection(other).count
                return 4 * common >= 3 * (ids.count + other.count - common)
            }) { continue }
            result.append(mix)
            previous.append(ids)
            if result.count == 9 { break }
        }
        return result
    }
}
