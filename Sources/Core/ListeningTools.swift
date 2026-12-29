import Foundation

enum ListeningTools {
    static func unique(_ tracks: [Track]) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }
    }

    static func matches(_ query: String, in library: Library, downloads: [Track]) -> [Track] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return [] }
        let hidden = Set(library.disliked.map(\.id))
        let all = downloads + library.local + library.liked + library.playlists.flatMap(\.tracks) + library.history
        return unique(all).filter { track in
            guard !hidden.contains(track.id) else { return false }
            let fields = [track.title, track.artist, track.album ?? "", track.composer ?? ""].joined(separator: " ")
            return terms.allSatisfy {
                fields.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    static func duration(_ tracks: [Track]) -> String? {
        let known = tracks.compactMap(\.duration).filter { $0.isFinite && $0 > 0 }
        guard !known.isEmpty else { return nil }
        return Track.clock(known.reduce(0, +)) + (known.count < tracks.count ? "+" : "")
    }
}
