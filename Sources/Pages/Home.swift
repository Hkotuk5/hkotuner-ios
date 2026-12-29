import SwiftUI

struct HomePage: View {
    private struct Shown: Equatable {
        let offline: Bool
        let saved: Set<String>
    }

    /// what plays without a network
    @State private var here: [Track] = []

    var body: some View {
        let feed = HomeFeed.shared, releases = NewReleases.shared, library = LibraryStore.shared, offline = Offline.shared
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                WaveHero()
                MixShelf()
                if offline.on {
                    if here.isEmpty {
                        EmptyNote(icon: "arrow.down.circle", title: "На телефоне пока нет песен",
                                  text: "Когда сеть появится, удерживай песню и нажми «Скачать».")
                    } else {
                        TrackShelf(title: "Есть на телефоне", tracks: here)
                    }
                } else {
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
            }
            .padding(.vertical, 8)
        }
        .page("")
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            guard !offline.on else { return }
            await feed.load(force: true)
            await releases.load(library.artists)
        }
        .task(id: Shown(offline: offline.on, saved: Downloads.shared.saved)) {
            guard !offline.on else { here = offline.songs(in: library.library); return }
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
        if Offline.shared.on { return "Без сети: играет то, что есть на телефоне" }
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

/// The top of the home page is the wave itself: water from edge to edge that
/// moves with whatever plays. On a pause the cat sits in it.
private struct WaveHero: View {
    @AppStorage("wave.genre") private var genre = ""
    @AppStorage("wave.mood") private var mood = 50.0
    @AppStorage("wave.energy") private var energy = 50.0

    var body: some View {
        let player = Player.shared
        let on = player.isWave && player.current != nil || player.isWave && player.isLoading
        VStack(alignment: .leading, spacing: 0) {
            HomeHeader().padding(.horizontal, 20)
            Color.clear.frame(height: 236)
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Моя волна").font(.system(size: 38, weight: .heavy)).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    NavigationLink(value: Route.wave) {
                        HStack(spacing: 6) {
                            Text(WaveTuning.words(genre: genre, mood: mood, energy: energy))
                            Image(systemName: "slider.horizontal.3").font(.footnote.weight(.bold))
                        }
                        .font(.body.weight(.medium)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(Press())
                    .accessibilityHint("Настроить волну")
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button { play(on) } label: {
                    PlayGlyph(playing: on && player.isPlaying, loading: on && player.isLoading)
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.onAccent).tint(Theme.onAccent)
                        .frame(width: 76, height: 76).background(Theme.accent, in: Circle())
                }
                .buttonStyle(Press())
                .accessibilityLabel(on && player.isPlaying ? "Моя волна: пауза" : "Включить мою волну")
            }
            .padding(.horizontal, 20)
        }
        .background(alignment: .top) {
            WaterView(cat: (x: 0.5, y: 0.6, height: 0.5), quietTop: 0.42, fadeFrom: 0.7)
                .frame(height: 400)
                // under the status bar too
                .offset(y: -68)
                .contentShape(Rectangle())
                .onTapGesture { play(on) }
        }
    }

    private func play(_ on: Bool) {
        Haptic.firm()
        let player = Player.shared
        if on { player.toggle() } else { player.startWave() }
    }
}

/// The wave is set by a finger on the water: aside for the mood, up for the drive.
struct WavePage: View {
    @AppStorage("wave.genre") private var genre = ""
    @AppStorage("wave.mode") private var mode = "balanced"
    @AppStorage("wave.mood") private var mood = 50.0
    @AppStorage("wave.energy") private var energy = 50.0
    @AppStorage("wave.discovery") private var discovery = -1.0
    @State private var finger: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            pad
            genres
            VStack(spacing: 2) {
                Slider(value: Binding(get: { discovery >= 0 ? discovery : WaveTuning.legacy(mode) }, set: { discovery = $0 }), in: 0...100, step: 5)
                    .accessibilityLabel("Новые песни")
                HStack { Text("Знакомое"); Spacer(); Text("Новое") }.font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 20)
            Button { Haptic.firm(); Player.shared.startWave() } label: {
                Label(Player.shared.isWave ? "Собрать волну заново" : "Включить волну", systemImage: "play.fill").font(.headline)
                    .foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(Press())
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .page("Моя волна")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Сбросить") { genre = ""; mood = 50; energy = 50; discovery = -1; mode = "balanced" }
        }
    }

    private var pad: some View {
        GeometryReader { geo in
            let spot = CGPoint(x: 28 + (geo.size.width - 56) * mood / 100, y: 44 + (geo.size.height - 88) * (1 - energy / 100))
            ZStack {
                WaterView(finger: finger)
                VStack { word("С драйвом"); Spacer(); word("Спокойно") }.padding(.vertical, 8)
                HStack { word("Грустно"); Spacer(); word("Весело") }.padding(.horizontal, 10)
                Circle().fill(Theme.accent).frame(width: 44, height: 44)
                    .overlay { Circle().strokeBorder(Theme.ink, lineWidth: 3) }
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    .position(spot)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                finger = drag.location
                set(&mood, (drag.location.x - 28) / (geo.size.width - 56))
                set(&energy, 1 - (drag.location.y - 44) / (geo.size.height - 88))
            }.onEnded { _ in finger = nil })
        }
        .frame(minHeight: 180, maxHeight: .infinity)
        .accessibilityRepresentation {
            VStack {
                Slider(value: $mood, in: 0...100, step: 5) { Text("Настроение: от грустного к весёлому") }
                Slider(value: $energy, in: 0...100, step: 5) { Text("Энергия: от спокойного к драйву") }
            }
        }
    }

    /// readable over the dots
    private func word(_ text: String) -> some View {
        Text(text).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.background.opacity(0.85), in: Capsule())
    }

    private func set(_ value: inout Double, _ part: CGFloat) {
        let next = (min(1, max(0, Double(part))) * 20).rounded() * 5
        guard next != value else { return }
        value = next
        if next == 50 { Haptic.select() }
    }

    private var genres: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["", "Поп", "Рок", "Хип-хоп", "Электроника", "Джаз"], id: \.self) { name in
                    let on = genre == name
                    Button { Haptic.select(); genre = name } label: {
                        Text(name.isEmpty ? "Любой жанр" : name).font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .background(on ? Theme.accent : Theme.surface, in: Capsule())
                    }
                    .buttonStyle(Press())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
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
