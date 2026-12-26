import SwiftUI
import XCTest
@testable import hkotuner

@MainActor
final class LooksTests: XCTestCase {
    private func track(_ title: String, _ artist: String, _ length: Double, source: String = "soundcloud") throws -> Track {
        let json: [String: Any] = ["id": "sc:1", "title": title, "artist": artist, "duration": length, "source": source, "url": ""]
        return try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = Theme.light(a), y = Theme.light(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    // MARK: themes

    func testThemesAreReadable() {
        for look in ReadyLook.all {
            guard let own = look.own else { continue }
            for page in own.prefix(2) {
                XCTAssertGreaterThanOrEqual(contrast(own[2], page), 7, look.id)
                XCTAssertGreaterThanOrEqual(contrast(own[3], page), 4.5, look.id)
                XCTAssertGreaterThanOrEqual(contrast(look.accent, page), 4.5, look.id)
            }
        }
    }

    func testAThemeBringsItsCatUntilOneIsPicked() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "looks-test"))
        defaults.removePersistentDomain(forName: "looks-test")
        XCTAssertEqual(ReadyLook.current(defaults)?.id, "amber")
        ReadyLook.all.first { $0.id == "cherry" }?.wear(defaults)
        XCTAssertEqual(ReadyLook.cat(defaults), "love")
        XCTAssertEqual(defaults.string(forKey: "accent.custom"), "#ff6b81")
        ReadyLook.pick(cat: "king", defaults)
        ReadyLook.all.first { $0.id == "mint" }?.wear(defaults)
        XCTAssertEqual(ReadyLook.cat(defaults), "king")
        ReadyLook.pick(cat: "wink", defaults)
        XCTAssertNil(defaults.string(forKey: "cat"))
        defaults.removePersistentDomain(forName: "looks-test")
    }

    // MARK: cats

    func testEveryCatIsDrawnHasAnIconAndEndsWhereItStarted() {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let others = icons?["CFBundleAlternateIcons"] as? [String: Any]
        for cat in Cats.names {
            if cat.id != "daynight" { XCTAssertNotNil(Cats.drawings[cat.id], cat.id) }
            if cat.id != "classic" { XCTAssertNotNil(others?["cat-\(cat.id)"], cat.id) }
            guard let drawing = Cats.drawing(cat.id) else { continue }
            XCTAssertFalse(drawing.layers.isEmpty)
            for pose in [Cats.body(cat.id, 0.9999)] + drawing.layers.map({ Cats.part($0.part, 0.9999) }) {
                XCTAssertEqual(pose.shift.width, 0, accuracy: 0.5, cat.id)
                XCTAssertEqual(pose.shift.height, 0, accuracy: 0.5, cat.id)
                XCTAssertEqual(sin(pose.turn * .pi / 180), 0, accuracy: 0.01, cat.id)
                XCTAssertEqual(pose.alpha, 1, accuracy: 0.01, cat.id)
            }
        }
    }

    // MARK: words

    func testNamesAreGuessedFromAnUpload() throws {
        XCTAssertEqual(LyricsService.withoutTail("Song prod. by X"), "Song")
        XCTAssertEqual(LyricsService.withoutTail("Free"), "Free")
        let guesses = LyricsService.guesses(try track("Artist - Song (prod. X) [free dl]", "uploader", 100))
        XCTAssertEqual(guesses.first?.artist, "Artist")
        XCTAssertEqual(guesses.first?.song, "Song")
    }

    func testOnlyFittingWordsAreTaken() throws {
        let record: [String: Any] = ["trackName": "Song", "artistName": "Artist", "duration": 100.0, "syncedLyrics": "[00:10.00]a\n[00:20.00]b"]
        let exact = LyricsService.judge(record, try track("Artist - Song", "uploader", 101), "Song", sure: true)
        XCTAssertEqual(exact?.rank, 4)
        let slowed = LyricsService.judge(record, try track("Artist - Song (slowed)", "uploader", 120), "Song", sure: true)
        XCTAssertEqual(slowed?.rank, 3)
        XCTAssertEqual(slowed?.lyrics.synced, "[00:12.00]a\n[00:24.00]b")
        let longer = LyricsService.judge(record, try track("Artist - Song", "uploader", 160), "Song", sure: true)
        XCTAssertEqual(longer?.rank, 1)
        XCTAssertEqual(longer?.lyrics.plain, "a\nb")
        XCTAssertNil(LyricsService.judge(record, try track("Other - Tune", "uploader", 160), "Tune", sure: true))
    }

    func testTimesMadeForThisLengthWin() {
        func record(_ id: Int, _ length: Double, _ last: String) -> [String: Any] {
            ["id": id, "trackName": "Song", "artistName": "Artist", "duration": length, "syncedLyrics": "[00:01.00]a\n[\(last)]b"]
        }
        let copied = record(1, 200, "03:00.00")
        let all = [copied, record(2, 230, "03:00.00"), record(3, 231, "03:00.00"), record(4, 201, "02:40.00"), record(5, 202, "02:40.00")]
        XCTAssertEqual(LyricsService.settle(all, copied, length: 200)["id"] as? Int, 4)
    }

    func testInkFollowsTheLine() {
        let lines = LyricsService.parseSynced("[00:01.00]раз два\n[00:11.00]три четыре\n[00:13.00]пять")
        let sung = LyricsService.sungFor(lines)
        XCTAssertLessThan(sung[0], 10)
        XCTAssertLessThan(sung[1], 2)
        XCTAssertEqual(lines[0].sungLetters(at: 0, span: 2), 0)
        XCTAssertEqual(lines[0].sungLetters(at: 1, span: 2), 3)
        XCTAssertEqual(lines[0].sungLetters(at: 9, span: 2), 6)
    }

    func testOwnWordsAndShiftAreKept() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/notes.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let notes = LyricsNotes(file: file)
        XCTAssertThrowsError(try notes.setOwn("a", "  \n"))
        try notes.setOwn("a", "\u{feff}[00:01.00]раз\n[00:02.00]два")
        try notes.setOwn("b", "просто слова")
        notes.move("a", by: -0.25)
        notes.move("b", by: 100)
        let again = LyricsNotes(file: file)
        XCTAssertNotNil(again.own("a")?.synced)
        XCTAssertEqual(again.own("b")?.plain, "просто слова")
        XCTAssertEqual(again.shift("a"), -0.25)
        XCTAssertEqual(again.shift("b"), 60)
        try again.setOwn("a", nil)
        XCTAssertNil(LyricsNotes(file: file).own("a"))
    }

    // MARK: beats

    func testKicksAreHeardAndASteadyToneIsNot() {
        func beats(_ sample: (Double) -> Double) -> [BeatMap.Beat] {
            var meter = BeatMap.Meter(rate: 48_000)
            let sound = (0..<48_000 * 8).map { Float(sample(Double($0) / 48_000)) }
            meter.listen(sound, sound, count: sound.count)
            return meter.beats
        }
        // 120 per minute: a 60 Hz thump that dies in 80 ms
        let kicks = beats { t in
            let into = t.truncatingRemainder(dividingBy: 0.5)
            return sin(into * 60 * 2 * .pi) * exp(-into / 0.08) * 0.6
        }
        XCTAssertTrue((13...17).contains(kicks.count), "\(kicks.count)")
        for beat in kicks {
            let into = beat.time.truncatingRemainder(dividingBy: 0.5)
            XCTAssertLessThan(min(into, 0.5 - into), 0.06)
        }
        XCTAssertLessThanOrEqual(beats { sin($0 * 60 * 2 * .pi) * 0.3 }.count, 1)
    }

    // MARK: pictures for looking at, kept by the build

    func testScreensAreDrawn() async throws {
        let defaults = UserDefaults.standard
        let keys = ["look", "cat", "appearance", "accent", "accent.custom"]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }

        let lines = LyricsService.parseSynced("[00:01.00]Первая строка уже спета\n[00:05.00]Вторая строка тоже позади\n[00:09.00]Эта строка поётся прямо сейчас, и она длинная\n[00:15.00]\n[00:18.00]Потом будет следующая\n[00:22.00]И ещё одна\n[00:26.00]Последняя")
        let words = LyricLines(lines: lines, sung: LyricsService.sungFor(lines), shift: -11, beats: BeatMap())
        for id in ["amber", "cherry", "vinyl", "mint", "daynight"] {
            let look = try XCTUnwrap(ReadyLook.all.first { $0.id == id })
            look.wear()
            try await draw(NavigationStack { HomeView() }, look, "home-\(id)")
            try await draw(words.padding(24).background(Theme.background), look, "words-\(id)")
            try await draw(NavigationStack { SettingsView(category: "Оформление") }, look, "settings-\(id)")
        }
    }

    private func draw<V: View>(_ view: V, _ look: ReadyLook, _ name: String) async throws {
        Theme.show(look.accent)
        let accent = Theme.color(look.accent)
        let host = UIHostingController(rootView: view
            .environmentObject(Player.shared)
            .environmentObject(LibraryStore.shared)
            .environmentObject(YTAccount.shared)
            .environment(\.dress, name)
            .environment(\.colorScheme, look.mode == "light" ? .light : .dark)
            .tint(accent).accentColor(accent))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = look.mode == "light" ? .light : .dark
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: 700_000_000)
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(picture.pngData())
        XCTAssertGreaterThan(png.count, 5_000, name)
        // the simulator sees the Mac's own folder; it is there only in the build
        try? png.write(to: URL(fileURLWithPath: "/tmp/hkotuner-screens/\(name).png"))
    }
}
