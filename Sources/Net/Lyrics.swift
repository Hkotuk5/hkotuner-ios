import Foundation

struct Lyrics: Equatable {
    var synced: String?
    var plain: String?
    /// given by the listener, not found
    var own = false
}

extension Lyrics {
    /// plain words, or lines with times (`[mm:ss.xx]`)
    init(own text: String) {
        let timed = text.split(whereSeparator: \.isNewline).filter { LyricsService.stamped($0) != nil }.count
        self.init(synced: timed >= 2 ? text : nil, plain: timed >= 2 ? nil : text, own: true)
    }
}

struct LyricLine: Identifiable, Equatable {
    struct Word: Equatable {
        let text: String
        let offset: Double?
    }

    let id: Int
    let time: Double
    let words: [Word]
    let end: Double?

    var text: String { words.map(\.text).joined(separator: " ") }

    var letters: Int { words.reduce(0) { $0 + $1.text.count } }

    /// Where the words may break into rows. Writing without spaces breaks at any
    /// letter. `start` counts letters from the line's beginning.
    var pieces: [(text: String, start: Int, joined: Bool)] {
        var out: [(text: String, start: Int, joined: Bool)] = []
        var start = 0
        for word in words {
            if word.text.unicodeScalars.contains(where: { (0x3040...0x9fff).contains($0.value) || (0x0e00...0x0e7f).contains($0.value) }) {
                for (i, letter) in word.text.enumerated() { out.append((String(letter), start + i, i > 0)) }
            } else {
                out.append((word.text, start, false))
            }
            start += word.text.count
        }
        return out
    }

    private func sungEnd(span: Double) -> Double {
        let lastMark = words.compactMap(\.offset).max() ?? 0
        let estimate = min(10, Double(words.count) * 0.6 + 0.6)
        return max(lastMark, min(span, end ?? max(estimate, lastMark + 0.35)))
    }

    /// how many letters are sung `elapsed` seconds into the line
    func sungLetters(at elapsed: Double, span: Double) -> Double {
        // without marks the ink goes evenly for as long as the line is sung
        if !words.contains(where: { $0.offset != nil }) { return Double(letters) * min(1, max(0, elapsed / span)) }
        let onsets = wordOnsets(span: span)
        var done = 0.0
        for (i, from) in onsets.enumerated() where elapsed > from {
            let lasts = (i + 1 < onsets.count ? onsets[i + 1] : sungEnd(span: span)) - from
            done += Double(words[i].text.count) * (lasts > 0 ? min(1, (elapsed - from) / lasts) : 1)
        }
        return done
    }

    func wordOnsets(span: Double) -> [Double] {
        guard !words.isEmpty else { return [] }
        let limit = sungEnd(span: span)
        var first = 0
        var from = words.first?.offset ?? 0
        var onsets: [Double] = []
        for index in 1...words.count {
            guard let mark = index == words.count ? limit : words[index].offset else { continue }
            let to = max(from, mark)
            let weights = words[first..<index].map { max(1, $0.text.count) }
            let total = Double(weights.reduce(0, +))
            var elapsed = from
            for weight in weights {
                onsets.append(elapsed)
                elapsed += (to - from) * Double(weight) / total
            }
            first = index
            from = to
        }
        return onsets
    }
}

/// Lyrics from LRCLIB (lrclib.net), a free open lyrics database: synced
/// (`[mm:ss.xx] line`) when it has them, plain text otherwise. The same lookup
/// as crates/hk-core/src/lyrics.rs.
actor LyricsService {
    static let shared = LyricsService()
    static let api = "https://lrclib.net/api"

    private var found: [String: Lyrics?] = [:]

    func find(_ track: Track) async -> Lyrics? {
        if let hit = found[track.id] { return hit }
        let guesses = Self.guesses(track)
        guard let (artist, song) = guesses.first else { return nil }
        var query = [URLQueryItem(name: "track_name", value: song), URLQueryItem(name: "artist_name", value: artist)]
        if let d = track.duration { query.append(URLQueryItem(name: "duration", value: String(Int(d.rounded())))) }
        // an exact match first, then the closest search result
        let exact = await Self.get("get", query)
        var complete = exact != nil
        let instrumental = (exact as? [String: Any])?["instrumental"] as? Bool == true
        var best = exact.flatMap(Self.record).map { (rank: 5, lyrics: $0) }
        var picked = exact as? [String: Any]
        var records: [[String: Any]] = []
        if best == nil && !instrumental {
            // "Song - Artist" is rare: left to the last, free search
            var searches = guesses.prefix(3).map { guess in
                (query: [URLQueryItem(name: "track_name", value: guess.song), URLQueryItem(name: "artist_name", value: guess.artist)], song: guess.song, sure: true)
            }
            // the artist may be written otherwise there
            searches.append((query: [URLQueryItem(name: "q", value: "\(artist) \(song)")], song: song, sure: false))
            for search in searches {
                let answer = await Self.get("search", search.query)
                complete = complete && answer != nil
                records = answer as? [[String: Any]] ?? []
                for record in records {
                    let judged = search.sure ? Self.judge(record, track, search.song, sure: true)
                        : guesses.compactMap { Self.judge(record, track, $0.song, sure: false) }.max { $0.rank < $1.rank }
                    if let judged, judged.rank > best?.rank ?? 0 {
                        best = judged
                        picked = record
                    }
                }
                if let best, best.rank >= 2 { break }
            }
        } else if best?.lyrics.synced != nil {
            records = await Self.get("search", Array(query.prefix(2))) as? [[String: Any]] ?? []
        }
        if let rank = best?.rank, rank >= 4, best?.lyrics.synced != nil, let picked, let length = track.duration,
           let better = Self.record(Self.settle(records, picked, length: length)) {
            best?.lyrics = better
        }
        // a timeout should not hide the words on the next play of this song
        if best != nil || complete {
            if found.count > 200 { found.removeAll() }
            found[track.id] = .some(best?.lyrics)
        }
        return best?.lyrics
    }

    /// the answer; `NSNull` when there is nothing, nil when it was not given
    private static func get(_ path: String, _ query: [URLQueryItem]) async -> Any? {
        var comps = URLComponents(string: "\(api)/\(path)")!
        comps.queryItems = query
        guard let url = comps.url else { return nil }
        for attempt in 0..<3 {
            do {
                return try await HTTP.getJSON(url, headers: ["User-Agent": HTTP.appAgent], what: "LRCLIB", timeout: 12)
            } catch let error as HTTPStatusError where error.code == 404 {
                return NSNull()
            } catch let error as HTTPStatusError where error.code == 429 && attempt < 2 {
                // asked too often
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return nil }
            } catch {
                return nil
            }
        }
        return nil
    }

    /// words that end a title on SoundCloud: what follows is about the upload
    private static let tail: Set<String> = ["prod", "feat", "ft", "slowed", "sped", "speed", "reverb", "nightcore", "free", "official", "премьера", "bpm"]

    /// "Song prod. by X" → "Song"
    static func withoutTail(_ title: String) -> String {
        func solid(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        var out: [Substring] = []
        for word in title.replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace) {
            let bare = word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            if !out.isEmpty && (tail.contains(bare.lowercased()) || word == "|" || word == "//") { break }
            out.append(word)
        }
        while out.count > 1, let last = out.last, !last.contains(where: solid) { out.removeLast() }
        return out.joined(separator: " ")
    }

    /// Who sings what, the likeliest first. On SoundCloud the uploader is often not
    /// the artist, and the title holds both: "Artist - Song (prod. X) [free dl]".
    static func guesses(_ track: Track) -> [(artist: String, song: String)] {
        let title = withoutTail(cleanTitle(track.title))
        let uploader = mainArtist(track.artist)
        var out = [(artist: uploader, song: cleanTitle(track.title)), (artist: uploader, song: title)]
        if let dash = [" - ", " – ", " — ", " ~ ", "- ", " -"].lazy.compactMap({ title.range(of: $0) }).first {
            let artist = mainArtist(withoutTail(String(title[..<dash.lowerBound])))
            let song = title[dash.upperBound...].trimmingCharacters(in: .whitespaces)
            out.insert((artist: artist, song: song), at: track.isSoundCloud ? 0 : 2)
            out.append((artist: song, song: artist))
        }
        var seen = Set<[String]>()
        return out.filter { !$0.artist.isEmpty && !$0.song.isEmpty && seen.insert(words($0.artist) + ["-"] + words($0.song)).inserted }
    }

    /// lower-case words without punctuation, "ё" read as "е"
    private static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// a slowed or sped up upload: the words are the song's, their times are not
    private static func retimed(_ title: String) -> Bool {
        let title = title.lowercased()
        return ["slowed", "sped up", "speed up", "spedup", "nightcore", "замедл", "ускор"].contains { title.contains($0) }
    }

    /// a line's time and the rest of it
    static func stamped(_ row: Substring) -> (time: Double, rest: Substring)? {
        let row = row.drop { $0 == " " || $0 == "\t" }
        guard row.first == "[", let close = row.firstIndex(of: "]"), let time = seconds(row[row.index(after: row.startIndex)..<close]) else { return nil }
        return (time, row[row.index(after: close)...])
    }

    /// The words `record` gives `track`, and how good they are. `sure`: the search
    /// asked for this artist and song; another's record of the same length will do.
    static func judge(_ record: [String: Any], _ track: Track, _ song: String, sure: Bool) -> (rank: Int, lyrics: Lyrics)? {
        guard var lyrics = Self.record(record) else { return nil }
        let length = record["duration"] as? Double
        var close = sure
        if let a = track.duration, let length { close = abs(a - length) <= 4 }
        let around = Set(words("\(track.title) \(track.artist)"))
        let singer = words(mainArtist(record["artistName"] as? String ?? ""))
        let same = words(withoutTail(cleanTitle(record["trackName"] as? String ?? ""))) == words(song)
            && !singer.isEmpty && singer.allSatisfy(around.contains)
        if close && (sure || same) { return (lyrics.synced != nil ? 4 : 2, lyrics) }
        guard same else { return nil }
        if retimed(track.title), let a = track.duration, let length, length > 0, (0.6..<1.7).contains(a / length), let lrc = lyrics.synced {
            lyrics.synced = rescale(lrc, by: a / length)
            return (3, lyrics)
        }
        // another cut of the song: the words fit, their times would not
        lyrics.plain = lyrics.plain ?? lyrics.synced.map { lrc in
            lrc.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { (stamped($0)?.rest ?? $0).trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        }
        lyrics.synced = nil
        return (1, lyrics)
    }

    /// every line's time multiplied by `k`
    private static func rescale(_ lrc: String, by k: Double) -> String {
        lrc.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { row in
            guard let line = stamped(row) else { return String(row) }
            let hundredths = Int((line.time * k * 100).rounded())
            return String(format: "[%02d:%02d.%02d]", hundredths / 6000, hundredths / 100 % 60, hundredths % 100) + String(line.rest)
        }.joined(separator: "\n")
    }

    /// The record whose times suit a song of this length. The same lines are often
    /// filed under several lengths with times made for one of them. Times that are
    /// seen at other lengths too were likely copied to this one; those seen only
    /// here were made for it.
    static func settle(_ records: [[String: Any]], _ picked: [String: Any], length: Double) -> [String: Any] {
        func name(_ record: [String: Any]) -> [String] {
            words(record["trackName"] as? String ?? "") + ["-"] + words(mainArtist(record["artistName"] as? String ?? ""))
        }
        let song = name(picked), id = picked["id"] as? Int
        let others = records.filter { $0["id"] as? Int != id && name($0) == song }
        let timed = ([picked] + others).compactMap { record -> (off: Double, last: Double, record: [String: Any])? in
            guard let lrc = record["syncedLyrics"] as? String, let duration = record["duration"] as? Double,
                  let last = lrc.split(whereSeparator: \.isNewline).compactMap({ stamped($0)?.time }).max() else { return nil }
            return (abs(duration - length), last, record)
        }
        var best: (score: Double, off: Double, record: [String: Any])?
        for one in timed where one.off <= 4 {
            let alike = timed.filter { abs($0.last - one.last) < 1 }
            // a lone record is weak proof either way
            let score = Double(alike.filter { $0.off <= 4 }.count + 1) / Double(alike.count + 2)
            if let now = best, score < now.score || (score == now.score && one.off >= now.off) { continue }
            best = (score, one.off, one.record)
        }
        return best?.record ?? picked
    }

    static func record(_ value: Any) -> Lyrics? {
        guard let dict = value as? [String: Any], dict["instrumental"] as? Bool != true else { return nil }
        func text(_ key: String) -> String? {
            guard let s = (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        let lyrics = Lyrics(synced: text("syncedLyrics"), plain: text("plainLyrics"))
        return lyrics.synced == nil && lyrics.plain == nil ? nil : lyrics
    }

    /// "Song (Official Video) [4K]" → "Song": upload decorations confuse the lookup
    static func cleanTitle(_ title: String) -> String {
        var out = ""
        var depth = 0
        for c in title {
            switch c {
            case "(", "[": depth += 1
            case ")", "]": depth = max(0, depth - 1)
            default: if depth == 0 { out.append(c) }
            }
        }
        let clean = out.trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? title.trimmingCharacters(in: .whitespaces) : clean
    }

    /// "A, B & C" → "A": the database lists the main artist
    static func mainArtist(_ artist: String) -> String {
        String(artist.split(whereSeparator: { $0 == "," || $0 == "&" }).first ?? Substring(artist))
            .trimmingCharacters(in: .whitespaces)
    }

    /// "[01:02.50] words" lines in time order; a line may carry several stamps
    static func parseSynced(_ text: String) -> [LyricLine] {
        let rows = text.split(whereSeparator: \.isNewline)
        let offset = rows.lazy.compactMap { row -> Double? in
            let tag = row.trimmingCharacters(in: .whitespaces)
            guard tag.hasPrefix("[offset:"), tag.hasSuffix("]"),
                  let ms = Int(tag.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces))
            else { return nil }
            return Double(ms) / 1000
        }.first ?? 0
        var timed: [LyricLine] = []
        for raw in rows {
            var rest = Substring(raw).drop(while: { $0 == " " })
            var stamps: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let stamp = rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: close)...]
                if let t = seconds(stamp) { stamps.append(t) }
            }
            guard let start = stamps.first else { continue }
            let cue = parseWords(rest, start: start)
            for time in stamps {
                timed.append(LyricLine(id: timed.count, time: time - offset, words: cue.words, end: cue.end))
            }
        }
        return timed.sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
            .enumerated().map { id, line in LyricLine(id: id, time: line.time, words: line.words, end: line.end) }
    }

    private static func parseWords(_ text: Substring, start: Double) -> (words: [LyricLine.Word], end: Double?) {
        var words: [LyricLine.Word] = []
        var cue: Double?
        var segment = text.startIndex
        func append(_ part: Substring) {
            for word in part.split(whereSeparator: \.isWhitespace) {
                words.append(LyricLine.Word(text: String(word), offset: cue))
                cue = nil
            }
        }
        for opening in text.indices where text[opening] == "<" {
            let after = text.index(after: opening)
            guard let closing = text[after...].firstIndex(of: ">"),
                  let stamp = seconds(text[after..<closing]) else { continue }
            append(text[segment..<opening])
            cue = max(0, stamp - start)
            segment = text.index(after: closing)
        }
        append(text[segment...])
        return (words, cue)
    }

    /// "01:02.50" → 62.5
    private static func seconds(_ stamp: Substring) -> Double? {
        let parts = stamp.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        let time = m * 60 + s
        return time.isFinite && time >= 0 ? time : nil
    }

    /// Split a shared timestamp among its rows in their original order.
    static func displayTimeline(_ lines: [LyricLine], duration: Double) -> [LyricLine] {
        var timed = lines
        var start = lines.startIndex
        while start < lines.endIndex {
            let time = lines[start].time
            var end = start + 1
            while end < lines.endIndex, lines[end].time == time { end += 1 }
            if end > start + 1 && lines[start..<end].allSatisfy({ $0.words.allSatisfy { $0.offset == nil } }) {
                let span = lineSpan(lines[start], in: lines, duration: duration)
                for index in (start + 1)..<end {
                    let line = lines[index]
                    let offset = span * Double(index - start) / Double(end - start)
                    timed[index] = LyricLine(id: line.id, time: time + offset, words: line.words, end: line.end)
                }
            }
            start = end
        }
        return timed
    }

    /// Length of the highlight sweep for a line from a line-timed transcript.
    static func lineSpan(_ line: LyricLine, in lines: [LyricLine], duration: Double) -> Double {
        let next = lines.first { $0.time > line.time }?.time
        if let next { return next - line.time }
        return duration.isFinite && duration > line.time ? duration - line.time : 3
    }

    /// How many seconds each line is sung for. Only its start is known: a line lasts
    /// as long as its length asks at this song's own pace, and ends before the next.
    static func sungFor(_ lines: [LyricLine]) -> [Double] {
        func gap(_ i: Int) -> Double? { i + 1 < lines.count ? lines[i + 1].time - lines[i].time : nil }
        let letters = lines.map { Double($0.text.count) }
        let paces = lines.indices.compactMap { i -> Double? in
            guard letters[i] > 0, let gap = gap(i), gap > 0.3 else { return nil }
            return gap / letters[i]
        }.sorted()
        let pace = paces.isEmpty ? 0.08 : paces[paces.count / 2]
        return lines.indices.map { i in
            // a pause lasts until the next line
            if letters[i] == 0 { return max(0.05, gap(i) ?? 4) }
            // marked word by word: the marks know better
            if lines[i].words.contains(where: { $0.offset != nil }) { return max(0.05, gap(i) ?? .infinity) }
            return max(0.05, min(letters[i] * pace * 1.1 + 0.2, (gap(i) ?? .infinity) * 0.95))
        }
    }

    /// the line being sung at `time`
    static func current(_ lines: [LyricLine], at time: Double) -> Int? {
        var found: Int?
        for line in lines {
            if line.time <= time { found = line.id } else { break }
        }
        return found
    }
}
