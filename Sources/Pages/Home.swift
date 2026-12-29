import SwiftUI

struct HomePage: View {
    var body: some View {
        let feed = HomeFeed.shared, releases = NewReleases.shared, library = LibraryStore.shared
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                HomeHeader().padding(.horizontal, 20)
                WaveCard().padding(.horizontal, 16)
                MixShelf()
                TrackShelf(title: "Недавно слушали", tracks: library.history)
                CardShelf(title: "Новое у твоих исполнителей", cards: releases.items.map(\.shown))
                ForEach(feed.shelves) { shelf in
                    if !shelf.tracks.isEmpty { TrackShelf(title: shelf.title, tracks: shelf.tracks) }
                    if !shelf.cards.isEmpty { CardShelf(title: shelf.title, cards: shelf.cards) }
                }
                if feed.shelves.isEmpty {
                    if feed.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                    } else if let error = feed.error {
                        VStack(spacing: 6) {
                            EmptyNote(icon: "wifi.exclamationmark", title: "Подборки не загрузились", text: error)
                            Button("Ещё раз") { Task { await feed.load(force: true) } }.font(.headline).frame(minHeight: 44)
                        }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .page("")
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            await feed.load(force: true)
            await releases.load(library.artists)
        }
        .task {
            await feed.load()
            await releases.load(library.artists)
        }
    }
}

private extension Release {
    /// under a new album stands who made it
    var shown: MusicCard {
        var card = card
        card.subtitle = artist
        return card
    }
}

private struct HomeHeader: View {
    @State private var taps = 0

    var body: some View {
        let cat = Wardrobe.shared.cat
        HStack(spacing: 12) {
            CatView(cat: cat, size: 46, cue: "\(cat) \(Player.shared.current?.id ?? "") \(taps)")
                .onTapGesture { taps += 1; Haptic.tap() }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(greeting).font(.title2.weight(.bold)).foregroundStyle(Theme.ink)
                if let today { Text(today).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            NavigationLink(value: Route.settings) { Avatar(size: 42, empty: "gearshape.fill") }
                .buttonStyle(Press()).accessibilityLabel("Настройки и профиль")
        }
    }

    private var greeting: String {
        let part: String
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: part = "Доброе утро"
        case 12..<18: part = "Добрый день"
        case 18..<23: part = "Добрый вечер"
        default: part = "Доброй ночи"
        }
        let name = DeviceSync.shared.profile?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? part : "\(part), \(name)"
    }

    private var today: String? {
        let seconds = StatsStore.shared.seconds(lastDays: 1)
        return seconds >= 60 ? "Сегодня \(listenedText(seconds)) музыки" : nil
    }
}

struct Avatar: View {
    let size: CGFloat
    var empty = "person.fill"

    var body: some View {
        let profile = DeviceSync.shared.profile
        Circle().fill(Theme.surface)
            .overlay {
                if let data = profile?.avatarBytes, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if let letter = profile?.name.first {
                    Text(String(letter).uppercased()).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(Theme.accent)
                } else {
                    Image(systemName: empty).font(.system(size: size * 0.42)).foregroundStyle(Theme.ink)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

// MARK: the wave

/// a field of dots with two waves running through it
private struct WaveDots: View {
    let playing: Bool
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let moving = playing && visible && !reduceMotion && phase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { tick in
            let time = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 3 * .pi
            Canvas { context, size in
                let step: CGFloat = 13, cols = Int(size.width / step), rows = Int(size.height / step)
                guard cols > 1, rows > 1 else { return }
                // dots of one brightness are filled together
                var shades = [Path](repeating: Path(), count: 9)
                for col in 0..<cols {
                    let a = Double(col) / Double(cols) * 5 + time
                    let front = 0.46 + 0.21 * sin(a), back = 0.5 + 0.24 * cos(a + time)
                    let x = (size.width - CGFloat(cols) * step) / 2 + CGFloat(col) * step + 2
                    for row in 0..<rows {
                        let v = (Double(row) + 0.5) / Double(rows)
                        let power = max(0, 1 - abs(v - front) * 5) + max(0, 1 - abs(v - back) * 7) * 0.55
                        let y = (size.height - CGFloat(rows) * step) / 2 + CGFloat(row) * step + 2
                        shades[Int(min(1, power) * 8)].addEllipse(in: CGRect(x: x, y: y, width: 9, height: 9))
                    }
                }
                for (i, path) in shades.enumerated() {
                    context.fill(path, with: .color(Theme.accent.opacity(0.13 + Double(i) / 8 * (playing ? 0.77 : 0.35))))
                }
            }
        }
        .background(Color(white: 0.09))
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityHidden(true)
    }
}

private struct WaveCard: View {
    var body: some View {
        let player = Player.shared
        let on = player.isWave
        Button {
            Haptic.firm()
            if on && player.current != nil { player.toggle() } else { player.startWave() }
        } label: {
            ZStack(alignment: .bottomLeading) {
                WaveDots(playing: on && player.isPlaying)
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Моя волна").font(.largeTitle.weight(.heavy))
                        Text(caption(player)).font(.subheadline.weight(.medium)).opacity(0.85)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    PlayGlyph(playing: on && player.isPlaying, loading: on && player.isLoading)
                        .font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent).tint(Theme.onAccent)
                        .frame(width: 58, height: 58).background(Theme.accent, in: Circle())
                }
                .foregroundStyle(.white)
                .padding(18)
            }
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Моя волна")
        .accessibilityValue(caption(player))
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .topTrailing) {
            NavigationLink(value: Route.wave) {
                Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.black.opacity(0.55), in: Circle())
            }
            .buttonStyle(Press())
            .padding(14)
            .accessibilityLabel("Настроить волну")
        }
    }

    private func caption(_ player: Player) -> String {
        guard player.isWave else { return "Музыка под твой вкус" }
        return player.isLoading ? "Подбираю…" : player.current?.title ?? "Музыка под твой вкус"
    }
}

struct WavePage: View {
    @AppStorage("wave.genre") private var genre = ""
    @AppStorage("wave.mode") private var mode = "balanced"
    @AppStorage("wave.mood") private var mood = 50.0
    @AppStorage("wave.energy") private var energy = 50.0
    @AppStorage("wave.discovery") private var discovery = -1.0

    var body: some View {
        SettingsList(title: "Моя волна") {
            Section {
                Picker("Жанр", selection: $genre) {
                    Text("Любой").tag("")
                    ForEach(["Поп", "Рок", "Хип-хоп", "Электроника", "Джаз"], id: \.self) { Text($0).tag($0) }
                }
                slider("Настроение", "Грустно", "Весело", $mood)
                slider("Энергия", "Спокойно", "Драйв", $energy)
                slider("Открытия", "Знакомое", "Новое", Binding(
                    get: { discovery >= 0 ? discovery : WaveTuning.legacy(mode) }, set: { discovery = $0 }))
            }
            Button { Haptic.firm(); Player.shared.startWave() } label: {
                Label("Запустить волну", systemImage: "play.fill").font(.headline)
            }
            Button("Сбросить", role: .destructive) { genre = ""; mood = 50; energy = 50; discovery = -1; mode = "balanced" }
        }
    }

    private func slider(_ title: String, _ low: String, _ high: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Slider(value: value, in: 0...100, step: 5).accessibilityLabel(title)
            HStack { Text(low); Spacer(); Text(high) }.font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 4)
    }
}

// MARK: mixes

/// The day's mixes and what is played often or long forgotten. They are made
/// again when the library changes, not when a song is played: an open mix
/// must not shuffle under the finger.
private struct MixShelf: View {
    private struct Mix: Identifiable {
        let id: Int
        let mix: DailyMix
    }

    private struct Made: Equatable {
        let day: Int
        let liked: [Track], playlists: [Playlist], local: [Track], hidden: Set<String>
        let artists: [FollowedArtist]
        let remote: ListeningSummary
        let heard: Bool
    }

    @State private var mixes: [Mix] = []
    @State private var day = DailyMix.day(Date())
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let library = LibraryStore.shared
        // the empty view must still exist, or the task below would never run
        VStack(spacing: 0) {
            Shelf(title: "Твои миксы", items: mixes) { item in
                NavigationLink(value: Route.mix(title: item.mix.title, tracks: item.mix.tracks)) {
                    VStack(alignment: .leading, spacing: 3) {
                        MixSleeve(edition: item.id, url: item.mix.cover).padding(.bottom, 5)
                        Text(item.mix.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(item.mix.countText).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(1)
                    .frame(width: MixSleeve.side)
                }
                .buttonStyle(Press())
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: Made(day: day, liked: library.liked, playlists: library.playlists, local: library.local,
                       hidden: library.dislikedIDs, artists: library.artists,
                       remote: DeviceSync.shared.remoteListening, heard: !library.history.isEmpty)) { make() }
        .onChange(of: phase) { if phase == .active { day = DailyMix.day(Date()) } }
    }

    private func make() {
        let library = LibraryStore.shared, stats = StatsStore.shared
        var made = DailyMix.make(library: library.library, local: stats.mixStats, remote: DeviceSync.shared.remoteListening, day: day)
        let often = stats.frequent(hidden: library.dislikedIDs)
        let forgotten = stats.forgotten(liked: library.liked, hidden: library.dislikedIDs)
        if often.count >= 5 { made.append(DailyMix(title: "Часто слушаю", tracks: often)) }
        if forgotten.count >= 5 { made.append(DailyMix(title: "Давно не слышал", tracks: forgotten)) }
        mixes = made.enumerated().map { Mix(id: $0.offset, mix: $0.element) }
    }
}

/// the same sleeve as on the computer: a tint, the cover under it and a raster
private struct MixSleeve: View {
    static let side: CGFloat = 148
    let edition: Int
    let url: URL?
    private static let tints: [UInt32] = [0x2b4fa1, 0x9c3e20, 0x46369b, 0xb24013, 0x176e6d, 0x6f346a]

    var body: some View {
        let tint = Theme.color(Self.tints[edition % Self.tints.count])
        ZStack {
            RadialGradient(colors: [tint, tint.opacity(0.55), tint, tint.opacity(0.55), tint],
                           center: UnitPoint(x: 0.64, y: 0.37), startRadius: 0, endRadius: 100).background(.black)
            if let url { Cover(url: url, size: Self.side, radius: 0) }
            LinearGradient(stops: [.init(color: tint.opacity(0.13), location: 0.43), .init(color: tint.opacity(0.75), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.4), .clear, .clear], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                let step = size.width / 68
                var dots = Path()
                for x in 0..<68 {
                    dots.addEllipse(in: CGRect(x: (CGFloat(x) + 0.24) * step, y: 0.24 * step, width: 0.52 * step, height: 0.52 * step))
                }
                for _ in 0..<68 {
                    context.fill(dots, with: .color(.black.opacity(0.21)))
                    context.translateBy(x: 0, y: step)
                }
            }
            VStack(alignment: .leading) {
                Image("mixMark").renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
                Spacer()
                Text("MIX").font(.system(size: 25, weight: .heavy)).tracking(-1.3)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}
