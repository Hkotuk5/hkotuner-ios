import Foundation

// Empty catalog fields keep statistics requests compatible with the original sync endpoint.
struct SharedLibrary: Encodable {
    let liked: [Track] = []
    let playlists: [Playlist] = []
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

        mutating func add(_ other: Self) {
            plays += other.plays
            seconds += other.seconds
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
}
