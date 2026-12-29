import Foundation

/// Catalog entries travel between devices. File paths and covers chosen on one device stay there.
struct SharedLibrary: Codable, Equatable {
    var liked: [Track] = []
    var playlists: [Playlist] = []
    /// nil comes from an app or a server that does not know the field: it says nothing about the list
    var artists: [FollowedArtist]?
    var disliked: [Track]?

    init() {}

    init(_ library: Library) {
        liked = library.liked.filter(Self.portable)
        playlists = library.playlists.map { playlist in
            var copy = playlist
            copy.tracks = playlist.tracks.filter(Self.portable)
            copy.cover = nil
            return copy
        }
        artists = library.artists
        disliked = library.disliked.filter(Self.portable)
    }

    /// the same as an answer whose sender may not know every field
    func agrees(with answer: Self) -> Bool {
        liked == answer.liked && playlists == answer.playlists
            && (answer.artists == nil || artists == answer.artists)
            && (answer.disliked == nil || disliked == answer.disliked)
    }

    func apply(to library: inout Library) {
        library.liked = Self.includeLocal(liked, from: library.liked)
        let old = Self.entries(library.playlists)
        library.playlists = playlists.map { playlist in
            var copy = playlist
            if let existing = old[playlist.id] {
                copy.tracks = Self.includeLocal(playlist.tracks, from: existing.tracks)
                copy.cover = existing.cover
            }
            return copy
        }
        if let artists { library.artists = artists }
        if let disliked { library.disliked = Self.includeLocal(disliked, from: library.disliked) }
        let likes = Set(library.liked.map(\.id))
        library.disliked.removeAll { likes.contains($0.id) }
    }

    static func merge(base: Self, local: Self, incoming: Self) -> Self {
        var result = Self()
        result.liked = mergeRows(base.liked, local.liked, incoming.liked, merging: prefer)
        result.playlists = mergeRows(base.playlists, local.playlists, incoming.playlists, merging: mergePlaylist)
        result.artists = mergeKnown(base.artists, local.artists, incoming.artists)
        result.disliked = mergeKnown(base.disliked, local.disliked, incoming.disliked)
        return result
    }

    private static func mergeKnown<Row: Identifiable & Equatable>(_ base: [Row]?, _ local: [Row]?, _ incoming: [Row]?) -> [Row]? {
        guard let local, let incoming else { return local ?? incoming }
        return mergeRows(base ?? [], local, incoming, merging: prefer)
    }

    private static func portable(_ track: Track) -> Bool { track.isYouTube || track.isSoundCloud }

    private static func includeLocal(_ shared: [Track], from old: [Track]) -> [Track] {
        var tracks = shared
        for (index, track) in old.enumerated() where !portable(track) {
            tracks.insert(track, at: min(index, tracks.count))
        }
        return tracks
    }

    private static func entries<Row: Identifiable>(_ rows: [Row]) -> [Row.ID: Row] {
        Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func prefer<Row: Equatable>(_ base: Row?, _ local: Row?, _ incoming: Row?) -> Row? {
        incoming == base ? local : incoming
    }

    private static func mergePlaylist(_ base: Playlist?, _ local: Playlist?, _ incoming: Playlist?) -> Playlist? {
        guard var merged = local, let incoming else { return prefer(base, local, incoming) }
        if base?.name != incoming.name { merged.name = incoming.name }
        if merged.createdAt == 0 { merged.createdAt = incoming.createdAt }
        merged.tracks = mergeRows(base?.tracks ?? [], merged.tracks, incoming.tracks, merging: prefer)
        return merged
    }

    private static func mergeRows<Row: Identifiable>(
        _ base: [Row], _ local: [Row], _ incoming: [Row],
        merging: (Row?, Row?, Row?) -> Row?
    ) -> [Row] {
        let baseMap = entries(base)
        let localMap = entries(local)
        let incomingMap = entries(incoming)
        let retained = incoming.map(\.id).filter { baseMap[$0] != nil }
        let oldOrder = base.map(\.id).filter { incomingMap[$0] != nil }
        let useIncoming = !base.isEmpty && (retained.count != incoming.count || retained != oldOrder)
        var seen = Set<Row.ID>()
        return (useIncoming ? incoming + local : local + incoming).map(\.id).compactMap { id in
            guard seen.insert(id).inserted else { return nil }
            return merging(baseMap[id], localMap[id], incomingMap[id])
        }
    }
}

struct ListeningSummary: Codable, Equatable {
    struct Count: Codable, Equatable {
        var plays: UInt64 = 0
        var seconds: Double = 0

        mutating func add(_ other: Self) {
            plays += other.plays
            seconds += other.seconds
        }
    }

    struct Song: Codable, Equatable {
        var title: String
        var artist: String
        var thumbnail: String?
        var plays: UInt64 = 0
        var seconds: Double = 0
        var last: UInt64?

        init(_ track: Track) {
            title = track.title
            artist = track.artist
            thumbnail = track.thumbnail
        }

        /// the song itself, read back from its id
        func track(_ id: String) -> Track? {
            if id.hasPrefix("yt:"), Track.isVideoId(String(id.dropFirst(3))) {
                return .youtube(id: String(id.dropFirst(3)), title: title, artist: artist, thumbnail: thumbnail)
            }
            guard id.hasPrefix("sc:") else { return nil }
            return Track(id: id, source: "soundcloud", title: title, artist: artist, thumbnail: thumbnail, url: String(id.dropFirst(3)))
        }

        mutating func add(_ other: Self) {
            plays += other.plays
            seconds += other.seconds
            last = [last, other.last].compactMap { $0 }.max()
        }
    }

    struct Year: Codable, Equatable {
        var seconds: Double = 0
        var plays: UInt64 = 0
        var tracks: [String: Song] = [:]
        var artists: [String: Count] = [:]

        mutating func add(_ other: Self) {
            plays += other.plays
            seconds += other.seconds
            for (id, song) in other.tracks {
                if tracks[id] == nil { tracks[id] = song }
                else { tracks[id]?.add(song) }
            }
            for (artist, count) in other.artists { artists[artist, default: Count()].add(count) }
        }
    }

    var years: [String: Year] = [:]
    var genres: [String: [String]] = [:]
    /// everything ever heard: the years go only three back
    var lifetime: Count?
    /// "2026-11-14": seconds heard that day; nil from a server that does not know the field
    var days: [String: Double]?

    /// the songs of all years as one
    var songs: [String: Song] {
        years.values.reduce(into: [:]) { all, year in
            for (id, song) in year.tracks { if all[id] == nil { all[id] = song } else { all[id]?.add(song) } }
        }
    }

    var total: Count {
        lifetime ?? years.values.reduce(into: Count()) { $0.add(Count(plays: $1.plays, seconds: $1.seconds)) }
    }
}

/// The history of all devices: the songs of this phone and those the shared statistics heard elsewhere,
/// newest first. The desktop's lan_sync.rs `merge_history`.
enum SharedHistory {
    /// `here`: when a song was last heard on this phone (ms); `playing` was started just now and is not counted yet
    static func merge(_ library: Library, here: [String: UInt64], remote: ListeningSummary, playing: String?, limit: Int) -> [Track] {
        var elsewhere = remote.songs.filter { $0.value.last != nil }
        // a song without a time stands right above the older one under it
        var under: UInt64 = 0
        var rows: [(at: UInt64, track: Track)] = library.history.reversed().map { track in
            let there = elsewhere.removeValue(forKey: track.id)?.last
            under = here[track.id] ?? there ?? under
            return (playing == track.id ? .max : max(under, there ?? 0), track)
        }
        rows.reverse()
        let known = Dictionary((library.liked + library.playlists.flatMap(\.tracks)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let others = elsewhere.compactMap { id, song -> (at: UInt64, track: Track)? in
            guard let at = song.last, at > library.historySince ?? 0, let track = known[id] ?? song.track(id) else { return nil }
            return (at, track)
        }
        rows += others.sorted { ($0.at, $1.track.id) > ($1.at, $0.track.id) }.prefix(limit)
        // the order of equal times is kept
        return rows.enumerated().sorted { ($0.element.at, $1.offset) > ($1.element.at, $0.offset) }
            .prefix(limit).map(\.element.track)
    }
}
