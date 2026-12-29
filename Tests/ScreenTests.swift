import AVFoundation
import SwiftUI
import XCTest
@testable import hkotuner

/// Draws the screens and lays them side by side, for looking at after a build:
/// the sheets go to /tmp/hkotuner-screens on the Mac.
@MainActor
final class ScreenTests: XCTestCase {
    private static let phone = CGSize(width: 402, height: 874)
    private static let small = CGSize(width: 375, height: 667)
    private var shots: [UIImage] = []
    private let player = Player.shared
    private let library = LibraryStore.shared

    func testScreensAreDrawn() async throws {
        let defaults = UserDefaults.standard
        let keys = ["look", "cat", "appearance", "accent", "accent.custom", "recentSearches", "sync.continueAsGuest"]
        let before = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) }
            Wardrobe.shared.reload()
        }

        let router = Router.shared
        defer { router.paths = [:] }
        try wear("amber")
        try await shoot(LibraryPage(), bar: true)
        try await shoot(StatsPage(), bar: true)
        try await shoot(LikedPage(), bar: true)
        try await shoot(StartPage())
        try sheet("1-empty")

        let tracks = try songs()
        defer {
            player.pause()
            player.clearUpcoming()
            StatsStore.shared.reset()
            library.clearHistory()
            library.playlists.forEach { library.deletePlaylist($0.id) }
            tracks.prefix(8).forEach { if library.isLiked($0) { library.toggleLike($0) } }
            try? FileManager.default.removeItem(at: LocalFiles.musicDir.appendingPathComponent(Self.sound))
        }
        fill(tracks)
        DeviceSync.shared.continueAsGuest()
        player.autoContinue = false
        player.play(tracks)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(player.kind, .file, player.message ?? "")
        XCTAssertTrue(player.isPlaying)
        player.seek(to: 11.5)
        let playlist = try XCTUnwrap(library.playlists.first).id

        for id in ["cherry", "mint"] {
            try wear(id)
            try await shoot(RootView(), wait: 2)
            for tab in [Tab.search, .library, .home] {
                router.select(tab)
                if tab != .home { try await shoot(RootView(), wait: 1.2) }
            }
            try await shoot(LikedPage(), bar: true)
            try await shoot(PlaylistPage(id: playlist), bar: true, wait: 1.5)
            try sheet("2-tabs-\(id)")

            player.seek(to: 10.5)
            try await shoot(PlayerScreen())
            try await shoot(PlayerScreen(words: true), wait: 1.6)
            try await shoot(PlayerScreen(queue: true))
            player.jump(to: 1)
            try await Task.sleep(for: .seconds(0.8))
            try await shoot(PlayerScreen(words: true), wait: 2.5)
            player.jump(to: 0)
            try await Task.sleep(for: .seconds(0.8))
            try sheet("3-player-\(id)")

            try await shoot(SettingsPage(), bar: true)
            try await shoot(SoundPage(), bar: true)
            try await shoot(EqualizerPage(), bar: true)
            try await shoot(AccountPage(), bar: true)
            try await shoot(BackupPage(), bar: true)
            try sheet("4-settings-\(id)")

            try await shoot(StatsPage(), bar: true)
            try await shoot(WavePage(), bar: true)
            try await shoot(StoragePage(), bar: true)
            try await shoot(PlaylistPicker(tracks: [tracks[0]]))
            try await shoot(AboutPage(), bar: true)
            try sheet("5-more-\(id)")
        }

        for id in ["daynight", "sakura", "ink"] {
            try wear(id)
            try await shoot(RootView(), wait: 1.2)
            try await shoot(PlayerScreen())
            try await shoot(PlayerScreen(words: true), wait: 1.6)
            try await shoot(LookPage(), bar: true)
            try sheet("6-theme-\(id)")
        }

        // a list opened inside a tab, at its end: the last song stands above the mini player
        try wear("vinyl")
        router.select(.library)
        router.open(.liked)
        try await shoot(RootView(), Self.small, wait: 1.5) { window in
            let list = try XCTUnwrap(self.all(UICollectionView.self, in: window).last)
            let bar = try XCTUnwrap(self.all(UITabBar.self, in: window).first)
            XCTAssertGreaterThan(list.adjustedContentInset.bottom, bar.bounds.height + 40, "the mini player covers the last song")
            list.contentOffset.y = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
        }
        router.paths = [:]
        router.select(.home)
        try await shoot(RootView(), Self.small, wait: 1.5)
        try await shoot(PlayerScreen(), Self.small)
        try await shoot(PlayerScreen(words: true), Self.small, wait: 1.6)
        try await shoot(PlayerScreen(queue: true), Self.small)
        try sheet("7-small")
        try await shoot(RootView(), type: .accessibility1, wait: 1.5)
        try await shoot(PlayerScreen(), type: .accessibility1)
        try await shoot(PlayerScreen(words: true), type: .accessibility1, wait: 1.6)
        try await shoot(LibraryPage(), type: .accessibility1, bar: true)
        try await shoot(LookPage(), type: .accessibility1, bar: true)
        try sheet("8-large-type")

        // the wave on a pause, without a network, and in a light look
        try wear("amber")
        player.pause()
        try await shoot(RootView(), wait: 4)
        Offline.shared.chosen = true
        defer { Offline.shared.chosen = false }
        try await shoot(RootView(), wait: 1.5)
        router.select(.search)
        try await shoot(RootView(), wait: 1.2)
        router.select(.home)
        Offline.shared.chosen = false
        try await shoot(WavePage(), Self.small, bar: true)
        try await shoot(EqualizerPage(), Self.small, bar: true)
        try sheet("9-wave")
    }

    // MARK: something to show

    private static let sound = "screens.wav"

    /// twenty seconds of a 60 Hz kick twice a second
    private func songs() throws -> [Track] {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let frames = AVAudioFrameCount(44_100 * 60)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<2 {
            let data = try XCTUnwrap(buffer.floatChannelData)[channel]
            for i in 0..<Int(frames) {
                let into = (Double(i) / 44_100).truncatingRemainder(dividingBy: 0.5)
                data[i] = Float(sin(into * 60 * 2 * .pi) * exp(-into / 0.08) * 0.3)
            }
        }
        let url = LocalFiles.musicDir.appendingPathComponent(Self.sound)
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)

        let names: [(String, String, UIColor, UIColor)] = [
            ("Последний трамвай", "Северный порт", .systemIndigo, .systemOrange),
            ("Инструментал без слов", "Тихая комната", .systemTeal, .systemGreen),
            ("Очень длинное название песни, которое не помещается", "Группа с длинным именем и друзья", .systemRed, .systemYellow),
            ("Снег на крышах", "Ночной эфир", .systemBlue, .white),
            ("Кассета", "Дворик", .systemPink, .systemPurple),
            ("Paper Boats", "Low Tide", .systemBrown, .systemMint),
            ("Маяк", "Северный порт", .black, .systemCyan),
            ("Домой", "Ночной эфир", .systemGray, .systemOrange),
            ("Половина луны", "Дворик", .systemPurple, .systemBlue),
        ]
        return try names.enumerated().map { i, name in
            let side = CGRect(x: 0, y: 0, width: 400, height: 400)
            let cover = UIGraphicsImageRenderer(bounds: side).jpegData(withCompressionQuality: 0.9) { context in
                name.2.setFill()
                context.fill(side)
                name.3.setFill()
                UIBezierPath(ovalIn: CGRect(x: 40 + i * 18, y: 70, width: 240, height: 240)).fill()
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("cover-\(i).jpg")
            try cover.write(to: file)
            return Track(id: "local:screen-\(i)", source: "local", title: name.0, artist: name.1, album: "Тест", duration: 60,
                         thumbnail: file.absoluteString, url: Self.sound, artistId: nil, composer: nil)
        }
    }

    private func fill(_ tracks: [Track]) {
        tracks.prefix(8).forEach { library.toggleLike($0) }
        tracks.reversed().forEach { library.pushHistory($0) }
        library.createPlaylist("На вечер", tracks: Array(tracks.prefix(6)))
        library.createPlaylist("В дорогу и ещё немного длинное название", tracks: Array(tracks.suffix(4)))
        for (i, track) in tracks.enumerated() {
            StatsStore.shared.listen(track, seconds: Double(900 - i * 90))
            for _ in 0...(9 - i) { StatsStore.shared.countPlay(track) }
        }
        UserDefaults.standard.set("северный порт\nночной эфир\nlow tide", forKey: "recentSearches")
        try? LyricsNotes.shared.setOwn(tracks[0].id, """
        [00:01.00]Последний трамвай уходит в туман
        [00:05.00]Мы держим билеты, как будто обман
        [00:09.00]Но город не спит и горят фонари до самого края зари
        [00:15.00]
        [00:22.00]Постой, не спеши
        [00:26.00]Ещё полчаса тишины
        [00:31.00]И мы никому не должны
        [00:36.00]Последний трамвай
        """)
    }

    // MARK: drawing

    private func wear(_ id: String) throws { Wardrobe.shared.wear(try XCTUnwrap(ReadyLook.all.first { $0.id == id })) }

    private func shoot<V: View>(_ view: V, _ size: CGSize = ScreenTests.phone, type: DynamicTypeSize = .large,
                                bar: Bool = false, wait: Double = 0.7,
                                then: ((UIWindow) throws -> Void)? = nil) async throws {
        let light = Wardrobe.shared.scheme == .light
        let page = bar ? AnyView(NavigationStack { view }) : AnyView(view)
        let host = UIHostingController(rootView: page.dressed().environment(\.dynamicTypeSize, type).environment(\.scenePhase, .active))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = light ? .light : .dark
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        if let then {
            try then(window)
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        shots.append(UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
    }

    private func all<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        [view as? V].compactMap { $0 } + view.subviews.flatMap { all(type, in: $0) }
    }

    private func sheet(_ name: String) throws {
        let gap: CGFloat = 12
        let size = CGSize(width: shots.reduce(gap) { $0 + $1.size.width + gap }, height: (shots.map(\.size.height).max() ?? 0) + gap * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            var x = gap
            for shot in shots {
                shot.draw(at: CGPoint(x: x, y: gap))
                x += shot.size.width + gap
            }
        }
        shots = []
        XCTAssertGreaterThan(png.count, 20_000, name)
        // the simulator sees the Mac's own folder; it is there only in the build
        try? png.write(to: URL(fileURLWithPath: "/tmp/hkotuner-screens/\(name).png"))
    }
}
