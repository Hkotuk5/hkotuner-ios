import Foundation

/// Saves a song that comes as a playlist of short parts (YouTube's stream, all
/// of SoundCloud) as one plain file. iOS's own offline downloader wants a master
/// playlist, and these are bare lists of parts.
enum PlaylistDownload {
    /// the playlist is not a plain list of audio parts: leave it to iOS
    struct Unsupported: Error {}

    /// returns the kind of file it wrote
    static func fetch(_ url: URL, to destination: URL, session: URLSession = HTTP.session,
                      progress: (@Sendable (Int, Int) async -> Void)? = nil) async throws -> String {
        let playlist = String(decoding: try await get(url, session: session), as: UTF8.self)
        let (header, addresses) = try parts(of: playlist, at: url)
        let all = (header.map { [$0] } ?? []) + addresses
        var pieces = [Data](repeating: Data(), count: all.count)
        var done = 0
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            func add(_ i: Int) { group.addTask { (i, try await get(all[i], session: session)) } }
            for i in 0..<min(4, all.count) { add(i) }
            var next = min(4, all.count)
            while let (i, data) = try await group.next() {
                pieces[i] = data
                done += 1
                await progress?(done, all.count)
                if next < all.count { add(next); next += 1 }
            }
        }
        if header == nil {
            pieces = pieces.map(withoutTag)
            // a bare AAC frame starts with twelve set bits and layer 0
            guard pieces.allSatisfy({ $0.count > 7 && $0[0] == 0xFF && $0[1] & 0xF6 == 0xF0 }) else { throw Unsupported() }
        }
        try Data(pieces.joined()).write(to: destination, options: .atomic)
        return header == nil ? "aac" : "m4a"
    }

    static func parts(of playlist: String, at url: URL) throws -> (header: URL?, parts: [URL]) {
        var header: URL?, parts: [URL] = [], ended = false
        guard playlist.hasPrefix("#EXTM3U") else { throw Unsupported() }
        for line in playlist.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-MAP:") {
                guard header == nil, !line.contains("BYTERANGE"),
                      let value = line.components(separatedBy: "URI=\"").dropFirst().first?.components(separatedBy: "\"").first,
                      let address = URL(string: value, relativeTo: url)?.absoluteURL else { throw Unsupported() }
                header = address
            } else if line == "#EXT-X-ENDLIST" {
                ended = true
            } else if line.hasPrefix("#EXT-X-KEY") || line.hasPrefix("#EXT-X-STREAM-INF") || line.hasPrefix("#EXT-X-BYTERANGE") {
                throw Unsupported()
            } else if !line.hasPrefix("#") {
                guard let address = URL(string: line, relativeTo: url)?.absoluteURL else { throw Unsupported() }
                parts.append(address)
            }
        }
        // without its end the song would be saved cut short
        guard ended, !parts.isEmpty, parts.count < 5000, (parts + [header].compactMap { $0 }).allSatisfy({ $0.scheme == "https" }) else {
            throw Unsupported()
        }
        return (header, parts)
    }

    /// every part carries an ID3 tag with its time; inside one file it is noise
    static func withoutTag(_ data: Data) -> Data {
        guard data.count > 10, data.starts(with: Data("ID3".utf8)) else { return data }
        let size = data.dropFirst(6).prefix(4).reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        return Data(data.dropFirst(10 + size))
    }

    private static func get(_ url: URL, session: URLSession) async throws -> Data {
        var last: Error = HKError("не удалось скачать трек")
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(400 * attempt)) }
            do {
                var request = URLRequest(url: url)
                request.setValue(HTTP.appAgent, forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 200, !data.isEmpty { return data }
                last = code == 429 ? HTTPStatusError(code: 429, what: "Источник") : HKError("Источник не отдал звук (\(code))")
                if code == 429 || code == 403 { break }
            } catch {
                try Task.checkCancellation()
                last = error
            }
        }
        throw last
    }
}
