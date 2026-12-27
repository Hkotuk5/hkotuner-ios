import SwiftUI

struct RootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var sync = DeviceSync.shared
    @State private var showNowPlaying = false
    @State private var incoming: SharedPlaylist?
    @State private var tab = 0
    @State private var promptForEmail = false
    @State private var editingAccount = false

    var body: some View {
        Group {
            if sync.needsAccount {
                NavigationStack { OnlineAccountView(startScreen: true) }
                    .transition(.opacity)
            } else {
                libraryTabs
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: sync.needsAccount)
        .onOpenURL(perform: open)
        .overlay { OpeningView() }
    }

    private var libraryTabs: some View {
        TabView(selection: $tab) {
            screen(HomeView(), "Главная", "house.fill", 0)
            screen(SearchView(), "Поиск", "magnifyingglass", 1)
            screen(LibraryView(), "Медиатека", "square.stack.fill", 2)
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView().sheetLook()
        }
        .sheet(item: $incoming) { shared in
            IncomingPlaylistView(shared: shared).sheetLook()
        }
        .overlay(alignment: .top) { Toast() }
        .task(id: sync.onlineUsername) {
            let account = TunerAccount.shared
            account.reloadSession()
            guard account.session != nil else { return }
            try? await account.refresh()
            if let mail = account.mail, mail.verified == nil { promptForEmail = true }
        }
        .alert("Почта для восстановления", isPresented: $promptForEmail) {
            Button("Настроить") { editingAccount = true }
            Button("Позже", role: .cancel) {}
        } message: {
            Text("Привяжи и подтверди почту, чтобы получить код, если забудешь пароль.")
        }
        .sheet(isPresented: $editingAccount) {
            NavigationStack {
                TunerAccountView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { editingAccount = false } }
                }
            }
            .sheetLook()
        }

    }

    private func screen<V: View>(_ content: V, _ title: String, _ icon: String, _ tag: Int) -> some View {
        content
            .modifier(UnderMiniPlayer { showNowPlaying = true })
            .tabItem { Label(title, systemImage: icon) }
            .tag(tag)
    }

    /// a shared playlist: an hkotuner:// link from the share page, or a .hkplaylist file
    private func open(_ url: URL) {
        if url.scheme?.lowercased() == "hkotuner", url.host == "pair" { return }
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                player.message = "Не удалось открыть файл"
                return
            }
            if let shared = try? ShareCodec.readFile(data) {
                incoming = shared
            } else if let added = try? library.importDesktop(data) {
                player.message = "Добавлено с компьютера: \(added.liked) любимых, \(added.playlists) плейлистов"
            } else {
                player.message = "Это не плейлист hkotuner"
            }
            return
        }
        do {
            incoming = try ShareCodec.readLink(url.absoluteString)
        } catch {
            player.message = error.localizedDescription
        }
    }
}

private struct MiniPlayerHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// how much of a screen's bottom the mini player covers
    var miniPlayerHeight: CGFloat {
        get { self[MiniPlayerHeightKey.self] }
        set { self[MiniPlayerHeightKey.self] = newValue }
    }
}

/// The mini player over a tab. An inset set out here does not reach the lists
/// opened inside the tab, so every screen is told the height and keeps its own room.
struct UnderMiniPlayer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    @State private var height: CGFloat = 0
    let open: () -> Void

    private var shown: Bool { player.current != nil || player.desktop != nil }

    func body(content: Content) -> some View {
        content
            .environment(\.miniPlayerHeight, shown ? height : 0)
            .overlay(alignment: .bottom) {
                ZStack {
                    if shown {
                        MiniPlayer(open: open)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                            .background {
                                GeometryReader { geo in
                                    Color.clear
                                        .onAppear { height = geo.size.height }
                                        .onChange(of: geo.size.height) { height = $0 }
                                }
                            }
                            .transition(.opacity.combined(with: .offset(y: 12)))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: shown)
            }
    }
}

/// the last row of a screen stops above the mini player
struct MiniPlayerRoom: ViewModifier {
    @Environment(\.miniPlayerHeight) private var height

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: height) }
    }
}

struct SheetLook: ViewModifier {
    @Environment(\.dress) private var dress

    func body(content: Content) -> some View {
        content.tint(Theme.accent).environment(\.miniPlayerHeight, 0)
    }
}

/// a message from the player at the top of the screen, gone after a while
struct Toast: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player

    var body: some View {
        if let message = player.message {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.accent)
                Text(message).font(.footnote).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                Button { player.message = nil } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(14)
            .glassCard(radius: 18)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: message) {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if player.message == message { withAnimation { player.message = nil } }
            }
        }
    }
}

/// the song that plays, floating over the bottom of every screen
struct MiniPlayer: View {
    @Environment(\.dress) private var dress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("mini.previous") private var showPrevious = false
    @AppStorage("mini.next") private var showNext = true
    @AppStorage("mini.like") private var showLike = true
    let open: () -> Void

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                Artwork(url: track.thumbnailURL, size: 46, radius: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                if showLike {
                    Button { library.toggleLike(track) } label: {
                        Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(library.isLiked(track) ? Theme.accent : Theme.ink)
                            .contentTransition(.opacity)
                            .scaleEffect(library.isLiked(track) && !reduceMotion ? 1.12 : 1)
                            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.5),
                                       value: library.isLiked(track))
                            .frame(width: 38, height: 44)
                    }
                    .accessibilityLabel(library.isLiked(track) ? "Убрать из любимых" : "В любимые")
                }
                if showPrevious {
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill").font(.body).foregroundStyle(Theme.ink).frame(width: 36, height: 44)
                    }
                    .accessibilityLabel("Предыдущий")
                }
                Button { player.toggle() } label: {
                    PlaybackGlyph(playing: player.isPlaying, loading: player.isLoading)
                        .font(.headline)
                        .foregroundStyle(Theme.onAccent).tint(Theme.onAccent)
                        .frame(width: 40, height: 40).background(Theme.accent, in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Играть")
                if showNext {
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.body).foregroundStyle(Theme.ink).frame(width: 36, height: 44)
                    }
                    .accessibilityLabel("Следующий")
                }
            }
            .buttonStyle(.plain)
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: player.length > 0 ? geo.size.width * min(1, player.position / player.length) : 0, height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 18)
            }
            .background(LinearGradient(colors: [Theme.accent.opacity(0.20), .clear], startPoint: .leading, endPoint: .trailing))
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.ink.opacity(0.10)))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                let delta = value.translation
                guard abs(delta.width) > 54, abs(delta.width) > abs(delta.height) * 2 else { return }
                if delta.width < 0 { player.next() } else { player.previous() }
            })
        } else if let desktop = player.desktop {
            Button(action: open) {
                Label(desktop.name, systemImage: "desktopcomputer")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .glassCard(radius: 20)
            }
            .buttonStyle(.plain)
        }
    }
}

/// a playlist someone sent: what is in it, and keeping or playing it
struct IncomingPlaylistView: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let shared: SharedPlaylist
    @State private var kept = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(shared.name).font(.title2.weight(.bold)).foregroundStyle(Theme.ink)
                        Text(songsText(shared.tracks.count) + (shared.missing.isEmpty ? "" : " · не нашлось \(shared.missing.count)"))
                            .font(.subheadline).foregroundStyle(Theme.muted)
                        PlayButtons(tracks: shared.tracks)
                        Button {
                            library.keep(shared)
                            kept = true
                        } label: {
                            Label(kept ? "Сохранён в библиотеке" : "Сохранить себе", systemImage: kept ? "checkmark" : "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(kept)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(Array(shared.tracks.enumerated()), id: \.element.id) { i, track in
                        TrackRow(track: track)
                            .onTapGesture { player.play(shared.tracks, at: i) }
                            .trackMenu(track)
                    }
                }
                if !shared.missing.isEmpty {
                    Section("Не нашлись в YouTube Music") {
                        ForEach(shared.missing, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.muted) }
                    }
                }
            }
            .screenBackground()
            .navigationTitle("Плейлист")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }
}
