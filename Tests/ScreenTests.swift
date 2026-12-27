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
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }

        try wear("amber")
        try await shoot(LibraryView())
        try await shoot(NavigationStack { StatsView() })
        try await shoot(NavigationStack { LikedView() })
        try await shoot(OnlineAccountView(startScreen: true), bar: true)
        try sheet("1-empty")

        let tracks = try songs()
        defer {
            player.pause()
            player.clearUpcoming()
            StatsStore.shared.reset()
            library.clearHistory()
            library.library.playlists.forEach { library.deletePlaylist($0.id) }
            tracks.prefix(8).forEach { if library.isLiked($0) { library.toggleLike($0) } }
            try? FileManager.default.removeItem(at: LocalFiles.musicDir.appendingPathComponent(Self.sound))
        }
        fill(tracks)
        DeviceSync.shared.continueAsGuest()
        player.autoContinue = false
        player.play(tracks)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertTrue(player.throughEngine, player.message ?? "")
        player.seek(to: 11.5)

        for id in ["cherry", "mint"] {
            try wear(id)
            try await shoot(RootView(), wait: 2.4)
            try await shoot(LibraryView())
            try await shoot(SearchView())
            try await shoot(LikedView(), bar: true)
            try await shoot(PlaylistView(playlistId: try XCTUnwrap(library.library.playlists.first).id), bar: true, wait: 3)
            try sheet("2-tabs-\(id)")

            player.seek(to: 10.5)
            try await shoot(NowPlayingView())
            try await shoot(NowPlayingView(pane: .lyrics), wait: 1.6)
            try await shoot(NowPlayingView(pane: .queue))
            player.jump(to: 1)
            try await Task.sleep(nanoseconds: 800_000_000)
            try await shoot(NowPlayingView(pane: .lyrics), wait: 2.5)
            player.jump(to: 0)
            try await Task.sleep(nanoseconds: 800_000_000)
            try sheet("3-player-\(id)")

            try await shoot(SettingsView(), bar: true)
            try await shoot(SettingsView(category: "Звук и плеер"), bar: true)
            try await shoot(EqualizerView(), bar: true)
            try await shoot(SettingsView(category: "Профиль и аккаунты"), bar: true)
            try await shoot(SettingsView(category: "Данные и приложение"), bar: true)
            try sheet("4-settings-\(id)")

            try await shoot(StatsView(), bar: true)
            try await shoot(WaveOptionsView(), bar: true)
            try await shoot(StorageView(), bar: true)
            try await shoot(TunerAccountView(), bar: true)
            try await shoot(YearRecapView(), bar: true)
            try sheet("5-more-\(id)")
        }

        for id in ["daynight", "sakura", "ink"] {
            try wear(id)
            try await shoot(HomeView())
            try await shoot(NowPlayingView())
            try await shoot(NowPlayingView(pane: .lyrics), wait: 1.6)
            try await shoot(SettingsView(category: "Оформление"), bar: true)
            try sheet("6-theme-\(id)")
        }

        // a list opened inside a tab, at its end; then the player as the sheet it is in the app
        for id in ["ink", "mint"] {
            try wear(id)
            try await shoot(TabView {
                NavigationStack(path: .constant([1])) {
                    Color.clear.navigationDestination(for: Int.self) { _ in LikedView() }
                }
                .modifier(UnderMiniPlayer {})
                .tabItem { Label("Медиатека", systemImage: "square.stack.fill") }
            }, Self.small, wait: 1.5) { window in
                let list = try XCTUnwrap(self.find(UICollectionView.self, in: window))
                let bar = try XCTUnwrap(self.find(UITabBar.self, in: window))
                XCTAssertGreaterThan(list.adjustedContentInset.bottom, bar.bounds.height + 40, "the mini player covers the last song")
                list.contentOffset.y = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
            }
            try await shoot(Color.clear.sheet(isPresented: .constant(true)) { NowPlayingView().sheetLook() }, wait: 1.5)
            try await shoot(Color.clear.sheet(isPresented: .constant(true)) {
                NavigationStack { EqualizerView() }.sheetLook()
            }, wait: 1.5)
        }
        try sheet("9-over-the-tabs")

        try wear("vinyl")
        try await shoot(RootView(), Self.small, wait: 2.4)
        try await shoot(NowPlayingView(), Self.small)
        try await shoot(NowPlayingView(pane: .lyrics), Self.small, wait: 1.6)
        try await shoot(NowPlayingView(pane: .queue), Self.small)
        try await shoot(LibraryView(), Self.small)
        try sheet("7-small")
        try await shoot(RootView(), type: .accessibility1, wait: 2.4)
        try await shoot(NowPlayingView(), type: .accessibility1)
        try await shoot(NowPlayingView(pane: .lyrics), type: .accessibility1, wait: 1.6)
        try await shoot(LibraryView(), type: .accessibility1)
        try await shoot(SettingsView(category: "Оформление"), type: .accessibility1, bar: true)
        try sheet("8-large-type")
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

    private func wear(_ id: String) throws { try XCTUnwrap(ReadyLook.all.first { $0.id == id }).wear() }

    private func shoot<V: View>(_ view: V, _ size: CGSize = ScreenTests.phone, type: DynamicTypeSize = .large,
                                bar: Bool = false, wait: Double = 0.7,
                                then: ((UIWindow) throws -> Void)? = nil) async throws {
        let look = try XCTUnwrap(ReadyLook.current())
        Theme.show(look.accent)
        let accent = Theme.color(look.accent)
        let light = look.mode == "light"
        let page = bar ? AnyView(NavigationStack { view }) : AnyView(view)
        let host = UIHostingController(rootView: page
            .environmentObject(player)
            .environmentObject(library)
            .environmentObject(YTAccount.shared)
            .environment(\.dress, "\(look.id) \(shots.count)")
            .environment(\.colorScheme, light ? .light : .dark)
            .environment(\.dynamicTypeSize, type)
            .tint(accent).accentColor(accent))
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

    private func find<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        (view as? V) ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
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
