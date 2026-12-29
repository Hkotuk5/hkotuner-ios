import Foundation
import SwiftUI

/// What was listened to on this phone: plays and minutes per song, minutes
/// per day, plays per month. The rules of the desktop's stats.rs and smart.rs,
/// in a file of its own (Application Support/stats.json).
@MainActor
@Observable
final class StatsStore {
    static let shared = StatsStore()
    static let maxTracks = 3000
    static let maxDays = 400
    static let maxMonths = 14

    struct TrackStat: Codable {
        var track: Track
        var plays: Int = 0
        var seconds: Double = 0
        /// when it was last counted, seconds since 1970
        var last: Double = 0
    }

    private struct Saved: Codable {
        var tracks: [String: TrackStat] = [:]
        var days: [String: Double] = [:]
        var months: [String: [String: Int]] = [:]
        var years: [String: ListeningSummary.Year]?
    }

    private var data = Saved()
    /// what the other devices heard, and its songs as this phone keeps them
    private var remote = ListeningSummary()
    private var remoteTracks: [String: TrackStat] = [:]
    @ObservationIgnored var onChange: (() -> Void)?
    private let fileURL: URL
    /// seconds heard and not yet counted into `data`: a playing song must not redraw the screens
    @ObservationIgnored private var heard: (track: Track, seconds: Double)?
    /// the file is there and cannot be opened now: it is not written over
    @ObservationIgnored private var locked = false
    private let writer = FileWriter(label: "uk.hkot.hkotuner.stats")

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("stats.json")
        load()
    }

    private func load() {
        locked = false
        switch FileWriter.read(Saved.self, from: fileURL) {
        case .value(let saved): data = saved
        case .none, .broken: break
        case .locked: locked = true
        }
        if data.years == nil { migrateYears() }
    }

    /// the app came to the screen: the phone is unlocked now
    func reloadIfLocked() { if locked { load() } }

    private func migrateYears() {
        var years: [String: ListeningSummary.Year] = [:]
        for (day, seconds) in data.days { years[String(day.prefix(4)), default: .init()].seconds += seconds }
        for (month, counts) in data.months {
            let key = String(month.prefix(4))
            for (id, count) in counts where count > 0 {
                let plays = UInt64(count)
                years[key, default: .init()].plays += plays
                guard let track = data.tracks[id]?.track else { continue }
                years[key, default: .init()].tracks[id, default: .init(track)].plays += plays
                let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if !artist.isEmpty { years[key, default: .init()].artists[artist, default: .init()].plays += plays }
            }
        }
        if years.count == 1, let key = years.keys.first {
            for (id, stat) in data.tracks {
                years[key, default: .init()].tracks[id, default: .init(stat.track)].seconds = stat.seconds
                let artist = stat.track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if !artist.isEmpty { years[key, default: .init()].artists[artist, default: .init()].seconds += stat.seconds }
            }
        }
        data.years = years
    }

    private func updateYear(for track: Track, seconds: Double, plays: UInt64, at date: Date) {
        let key = String(Self.dayKey(date).prefix(4))
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        var year = data.years?[key] ?? .init()
        year.seconds += seconds
        year.plays += plays
        year.tracks[track.id, default: .init(track)].seconds += seconds
        year.tracks[track.id, default: .init(track)].plays += plays
        if plays > 0 { year.tracks[track.id]?.last = UInt64(date.timeIntervalSince1970 * 1000) }
        if !artist.isEmpty {
            year.artists[artist, default: .init()].add(.init(plays: plays, seconds: seconds))
        }
        if data.years == nil { data.years = [:] }
        data.years?[key] = year
    }

    // MARK: counting

    var mixStats: [String: DailyMix.Stat] {
        data.tracks.mapValues { stat in
            let last = stat.last > 0 ? Int64(stat.last * 1000) : nil
            return DailyMix.Stat(plays: max(0, stat.plays), lastMS: last)
        }
    }

    var played: [TrackStat] { Array(tracks.values) }

    var localListening: ListeningSummary {
        var years = data.years ?? [:]
        // plays counted before the years kept their time
        for key in years.keys {
            for (id, song) in years[key]?.tracks ?? [:] where song.last == nil {
                guard let last = data.tracks[id]?.last, last > 0,
                      Self.dayKey(Date(timeIntervalSince1970: last)).hasPrefix(key) else { continue }
                years[key]?.tracks[id]?.last = UInt64(last * 1000)
            }
        }
        return ListeningSummary(years: years, days: data.days)
    }

    /// when each song was last counted here, in milliseconds
    var lastHeard: [String: UInt64] {
        data.tracks.compactMapValues { $0.last > 0 ? UInt64($0.last * 1000) : nil }
    }

    func listen(_ track: Track, seconds: Double) {
        guard seconds > 0 else { return }
        if let now = heard, now.track.id != track.id { settle() }
        let total = (heard?.seconds ?? 0) + seconds
        heard = (track: track, seconds: total)
        if total >= 30 { save() }
    }

    private func settle() {
        guard let now = heard else { return }
        heard = nil
        let track = now.track, seconds = now.seconds
        let day = Self.dayKey(Date())
        updateYear(for: track, seconds: seconds, plays: 0, at: Date())
        data.days[day, default: 0] += seconds
        var stat = data.tracks[track.id] ?? TrackStat(track: track)
        stat.seconds += seconds
        stat.track = track
        data.tracks[track.id] = stat
    }

    func countPlay(_ track: Track) {
        updateYear(for: track, seconds: 0, plays: 1, at: Date())
        var stat = data.tracks[track.id] ?? TrackStat(track: track)
        stat.plays += 1
        stat.last = Date().timeIntervalSince1970
        stat.track = track
        data.tracks[track.id] = stat
        data.months[Self.monthKey(Date()), default: [:]][track.id, default: 0] += 1
        save()
    }

    func save() {
        settle()
        prune()
        guard !locked else { return }
        writer.write(data, to: fileURL)
        onChange?()
    }

    func flush() {
        save()
        writer.wait()
    }

    func reset() {
        heard = nil
        data = Saved()
        save()
    }

    private func prune() {
        if let years = data.years {
            data.years = years.filter { $0.key >= String(Calendar.current.component(.year, from: Date()) - 2) }
            for (key, year) in data.years ?? [:] where year.tracks.count > Self.maxTracks {
                let keep = year.tracks.sorted { ($0.value.plays, $0.value.seconds) > ($1.value.plays, $1.value.seconds) }.prefix(Self.maxTracks)
                data.years?[key]?.tracks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
        }
        if data.tracks.count > Self.maxTracks {
            let keep = data.tracks.sorted { ($0.value.plays, $0.value.last) > ($1.value.plays, $1.value.last) }.prefix(Self.maxTracks)
            data.tracks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if data.days.count > Self.maxDays {
            for key in data.days.keys.sorted().prefix(data.days.count - Self.maxDays) { data.days[key] = nil }
        }
        if data.months.count > Self.maxMonths {
            for key in data.months.keys.sorted().prefix(data.months.count - Self.maxMonths) { data.months[key] = nil }
        }
    }

    // MARK: reading

    /// what the account's other devices heard; the pages count it together with this phone
    func setRemote(_ listening: ListeningSummary) {
        guard remote != listening else { return }
        remote = listening
        remoteTracks = listening.songs.reduce(into: [:]) { all, item in
            guard let track = item.value.track(item.key) else { return }
            all[item.key] = TrackStat(track: track, plays: Int(clamping: item.value.plays), seconds: item.value.seconds,
                                      last: Double(item.value.last ?? 0) / 1000)
        }
    }

    /// the songs of all devices
    private var tracks: [String: TrackStat] {
        data.tracks.merging(remoteTracks) { here, there in
            var both = here
            both.plays += there.plays
            both.seconds += there.seconds
            both.last = max(here.last, there.last)
            return both
        }
    }

    private func heard(on day: Date) -> Double {
        let key = Self.dayKey(day)
        return (data.days[key] ?? 0) + (remote.days?[key] ?? 0)
    }

    var isEmpty: Bool { data.tracks.isEmpty && remoteTracks.isEmpty }

    /// everything ever heard on all devices
    var total: ListeningSummary.Count {
        var all = ListeningSummary(years: data.years ?? [:]).total
        all.add(remote.total)
        return all
    }

    /// listened seconds over the last `days` days, today included
    func seconds(lastDays days: Int, now: Date = Date()) -> Double {
        (0..<days).reduce(0) { sum, back in
            let day = Calendar.current.date(byAdding: .day, value: -back, to: now) ?? now
            return sum + heard(on: day)
        }
    }

    /// each of the last 7 days, oldest first
    func week(now: Date = Date()) -> [(day: Date, seconds: Double)] {
        (0..<7).reversed().map { back in
            let day = Calendar.current.date(byAdding: .day, value: -back, to: now) ?? now
            return (day, heard(on: day))
        }
    }

    /// days in a row, up to today, with at least a minute of music
    func streak(now: Date = Date()) -> Int {
        var count = 0
        var day = now
        if heard(on: day) < 60 {
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        }
        while heard(on: day) >= 60 {
            count += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return count
    }

    func topTracks(_ limit: Int = 10) -> [TrackStat] {
        Array(tracks.values.filter { $0.plays > 0 }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
            .prefix(limit))
    }

    /// the year's most played songs, with their plays
    func topTracks(year: Int, limit: Int = 10) -> [(track: Track, plays: Int)] {
        var all = data.years?[String(year)] ?? .init()
        if let there = remote.years[String(year)] { all.add(there) }
        let known = tracks
        return all.tracks.filter { $0.value.plays > 0 }
            .sorted { ($0.value.plays, $0.value.seconds) > ($1.value.plays, $1.value.seconds) }
            .prefix(limit)
            .compactMap { id, song in (known[id]?.track ?? song.track(id)).map { ($0, Int(clamping: song.plays)) } }
    }

    func topArtists(_ limit: Int = 8) -> [(name: String, seconds: Double)] {
        var by: [String: Double] = [:]
        for stat in tracks.values {
            let name = LyricsService.mainArtist(stat.track.artist)
            if !name.isEmpty { by[name, default: 0] += stat.seconds }
        }
        return by.sorted { $0.value > $1.value }.prefix(limit).map { (name: $0.key, seconds: $0.value) }
    }

    func plays(_ track: Track) -> Int { tracks[track.id]?.plays ?? 0 }

    var totalSeconds: Double { data.days.values.reduce(0, +) }

    // MARK: playlists the app fills by itself (smart.rs)

    /// heard most often
    func frequent(hidden: Set<String>) -> [Track] {
        Array(tracks.values.filter { $0.plays >= 3 && !hidden.contains($0.track.id) }
            .sorted { ($0.plays, $0.last) > ($1.plays, $1.last) }
            .prefix(50)).map(\.track)
    }

    /// liked songs and old favourites not heard for a month
    func forgotten(liked: [Track], hidden: Set<String>, now: Date = Date()) -> [Track] {
        let cutoff = now.timeIntervalSince1970 - 30 * 86400
        var out: [Track] = []
        var seen = Set<String>()
        let tracks = tracks
        for track in liked where !hidden.contains(track.id) {
            let last = tracks[track.id]?.last ?? 0
            // only songs heard here before: a fresh phone has not "forgotten" anything
            if tracks[track.id] != nil && last < cutoff && seen.insert(track.id).inserted { out.append(track) }
        }
        for stat in tracks.values.sorted(by: { $0.plays > $1.plays }) where stat.plays >= 3 && stat.last < cutoff {
            if !hidden.contains(stat.track.id) && seen.insert(stat.track.id).inserted { out.append(stat.track) }
        }
        return Array(out.prefix(50))
    }

    static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func monthKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
}
