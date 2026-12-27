import SwiftUI

struct HomeView: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var account: YTAccount
    @StateObject private var feed = HomeFeed.shared
    @StateObject private var releases = NewReleases.shared
    @ObservedObject private var sync = DeviceSync.shared
    @AppStorage("home.order") private var homeOrder = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    shortcuts
                    ForEach(HomeSection.order(homeOrder)) { section in
                        content(for: section)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .refreshable {
                await feed.load(force: true)
                await releases.load(library.library.artists)
            }
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
            .task {
                await feed.load()
                await releases.load(library.library.artists)
            }
        }
    }

    @ViewBuilder private func content(for section: HomeSection) -> some View {
        switch section {
        case .wave:
            WaveCard().padding(.horizontal, 16)
        case .smart:
            VStack(alignment: .leading, spacing: 0) {
                MixShelf()
                SmartRow()
            }
        case .releases:
            if !releases.items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(title: "Новое у твоих исполнителей")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(releases.items) { release in
                                NavigationLink { CardDestination(card: release.card) } label: {
                                    CardTile(card: MusicCard(id: release.card.id, kind: release.card.kind, title: release.card.title,
                                                             subtitle: release.artist, thumbnail: release.card.thumbnail))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        case .recent:
            TrackShelf(title: section.title, tracks: library.library.history, more: AnyView(HistoryView()))
        case .liked:
            TrackShelf(title: section.title, tracks: library.library.liked, more: AnyView(LikedView()))
        case .feed:
            ForEach(feed.shelves) { shelf in
                TrackShelf(title: shelf.title, tracks: shelf.tracks)
                CardShelf(title: shelf.tracks.isEmpty ? shelf.title : "", cards: shelf.cards)
            }
            if feed.loading && feed.shelves.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
            } else if let error = feed.error, feed.shelves.isEmpty {
                VStack(spacing: 8) {
                    Text("Подборки YouTube Music не загрузились").font(.subheadline.weight(.semibold))
                    Text(error).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    Button("Ещё раз") { Task { await feed.load(force: true) } }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            BrandCat()
            VStack(alignment: .leading, spacing: 2) {
                Text("hkotuner").font(.caption.bold()).tracking(1).foregroundStyle(Theme.accent)
                Text(greeting)
                    .font(.title2.bold()).lineLimit(2)
                    .foregroundStyle(Theme.ink)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            NavigationLink { SettingsView() } label: {
                ListenerAvatar(profile: sync.profile, fallback: initial, size: 44)
            }
            .accessibilityLabel("Настройки и профиль")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                NavigationLink { LikedView() } label: { shortcut("Любимые", "heart.fill") }
                NavigationLink { DownloadedView() } label: { shortcut("Скачанные", "arrow.down.circle.fill") }
                NavigationLink { HistoryView() } label: { shortcut("История", "clock.fill") }
            }
            .padding(.horizontal, 16)
            .padding(.top, 24).padding(.bottom, 56)
        }
        // room for the glass shadow, which the scroll view cuts off
        .padding(.top, -24).padding(.bottom, -56)
        .buttonStyle(.plain)
    }

    private func shortcut(_ label: String, _ symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .glassCard(radius: 16)
    }

    private var name: String {
        let own = sync.profile?.name.trimmingCharacters(in: .whitespaces) ?? ""
        if !own.isEmpty { return own }
        return account.name?.split(separator: " ").first.map(String.init) ?? ""
    }

    private var initial: String {
        name.first.map { String($0).uppercased() } ?? "♪"
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part: String
        switch hour {
        case 5..<12: part = "Доброе утро"
        case 12..<18: part = "Добрый день"
        case 18..<23: part = "Добрый вечер"
        default: part = "Доброй ночи"
        }
        return name.isEmpty ? part : "\(part), \(name)"
    }

    private var subtitle: String {
        let today = StatsStore.shared.seconds(lastDays: 1)
        if today >= 60 { return "Сегодня уже \(listenedText(today)) музыки" }
        return account.isSignedIn ? "Подборки из твоего YouTube Music" : "Что включим?"
    }
}

/// the cat in the corner of the home page: plays a round on a new song and on a tap
struct BrandCat: View {
    static let size: CGFloat = 46
    /// where it stands on the screen, for the opening to land on
    static var place: CGRect?

    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player
    @State private var taps = 0

    var body: some View {
        let cat = ReadyLook.cat()
        CatView(cat: cat, size: Self.size, cue: "\(cat) \(player.current?.id ?? "") \(taps)")
            .background {
                GeometryReader { geo in
                    let place = geo.frame(in: .global)
                    Color.clear.onAppear { Self.place = place }.onChange(of: place) { Self.place = $0 }
                }
            }
            .onTapGesture { taps += 1 }
    }
}

/// the playlists the app fills by itself, as chips under the wave
struct SmartRow: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var stats = StatsStore.shared

    var body: some View {
        let hidden = Set(library.library.disliked.map(\.id))
        let frequent = stats.frequent(hidden: hidden)
        let forgotten = stats.forgotten(liked: library.library.liked, hidden: hidden)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                if frequent.count >= 5 {
                    chip("Часто слушаю", "flame.fill") { SmartPlaylistView(title: "Часто слушаю", tracks: frequent) }
                }
                if forgotten.count >= 5 {
                    chip("Давно не слышал", "clock.arrow.circlepath") { SmartPlaylistView(title: "Давно не слышал", tracks: forgotten) }
                }
                if !library.library.local.isEmpty {
                    chip("Мои файлы", "folder.fill") { LocalFilesView() }
                }
                chip("Статистика", "chart.bar.fill") { StatsView() }
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip<D: View>(_ title: String, _ icon: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Capsule().fill(Theme.surface))
        }
        .buttonStyle(.plain)
    }
}

struct SmartPlaylistView: View {
    @EnvironmentObject private var library: LibraryStore
    let title: String
    let tracks: [Track]
    @State private var saved = false

    var body: some View {
        TrackListView(title: title, tracks: tracks)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(saved ? "Сохранён" : "Сохранить") {
                        library.createPlaylist(title, tracks: tracks)
                        saved = true
                    }
                    .disabled(saved)
                }
            }
    }
}
