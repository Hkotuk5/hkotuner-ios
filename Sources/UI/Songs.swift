import SwiftUI

/// one song in any list: a tap plays it, a long press shows what can be done
struct SongRow: View {
    let track: Track
    /// an album's track number instead of the cover
    var number: Int? = nil
    /// the queue is dragged with a long press, so it goes without the menu
    var menu = true
    var detail: String? = nil
    let play: () -> Void
    @State private var player = Player.shared

    private var isCurrent: Bool { player.current?.id == track.id }
    private var away: Bool { !Offline.shared.canPlay(track) }

    var body: some View {
        Button {
            Haptic.tap()
            if isCurrent { player.toggle() } else if away { player.message = "Нет сети, а этой песни нет на телефоне" } else { play() }
        } label: { label.opacity(away ? 0.4 : 1) }
        .buttonStyle(RowPress())
        .contextMenu { if menu { SongMenu(track: track) } }
        .swipeActions(edge: .leading) {
            Button { player.playNext(track); Haptic.firm(); player.message = "Следующей: \(track.title)" } label: {
                Label("Следующей", systemImage: "text.insert")
            }
            .tint(Theme.accent)
        }
        .plainRow()
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var label: some View {
        HStack(spacing: 12) {
            if let number {
                Text("\(number)").font(.subheadline.monospacedDigit())
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.muted).frame(width: 28)
            } else {
                Cover(url: track.thumbnailURL, size: 50, radius: 8).overlay {
                    if isCurrent {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.5))
                            Image(systemName: "waveform").font(.body.weight(.bold)).foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).foregroundStyle(isCurrent ? Theme.accent : Theme.ink).lineLimit(1)
                HStack(spacing: 4) {
                    DownloadMark(id: track.id)
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let detail { Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted) }
        }
    }

    private var subtitle: String { [track.artist, track.durationText].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// apart from the row, so a moving percentage redraws nothing else
private struct DownloadMark: View {
    let id: String

    var body: some View {
        let downloads = Downloads.shared
        if downloads.running.contains(id) {
            if let percent = downloads.percentages[id] {
                Text("↓ \(percent)%").font(.caption.monospacedDigit()).foregroundStyle(Theme.accent)
            } else {
                ProgressView().controlSize(.mini)
            }
        } else if downloads.saved.contains(id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Theme.accent).accessibilityLabel("Скачано")
        }
    }
}

struct SongMenu: View {
    let track: Track

    var body: some View {
        let library = LibraryStore.shared, player = Player.shared
        Button { player.playNext(track) } label: { Label("Играть следующей", systemImage: "text.insert") }
        Button { player.addToQueue([track]) } label: { Label("В конец очереди", systemImage: "text.append") }
        Button { library.toggleLike(track); Haptic.firm() } label: {
            library.isLiked(track) ? Label("Убрать из любимых", systemImage: "heart.slash") : Label("В любимые", systemImage: "heart")
        }
        SongMoreMenu(track: track)
    }
}

/// what the big player's menu shares with the menu of a row
struct SongMoreMenu: View {
    let track: Track

    var body: some View {
        let library = LibraryStore.shared, downloads = Downloads.shared, router = Router.shared
        Button { router.sheet = .pickPlaylist([track]) } label: { Label("В плейлист…", systemImage: "text.badge.plus") }
        if Downloads.supports(track) {
            if downloads.running.contains(track.id) {
                Label("Скачивается…", systemImage: "hourglass")
            } else if downloads.saved.contains(track.id) {
                Button(role: .destructive) { remove() } label: { Label("Удалить скачанное", systemImage: "trash") }
            } else {
                Button { download() } label: { Label("Скачать", systemImage: "arrow.down.circle") }
                if track.isYouTube {
                    Button { router.sheet = .pickSource(track) } label: { Label("Скачать из другого источника…", systemImage: "folder") }
                }
            }
        }
        if track.isYouTube {
            if !track.artist.isEmpty {
                Button { router.open(.artist(id: track.artistId, name: LyricsService.mainArtist(track.artist))) } label: {
                    Label("Исполнитель", systemImage: "music.mic")
                }
            }
            Button { Player.shared.playSingle(track) } label: { Label("Похожие песни", systemImage: "dot.radiowaves.left.and.right") }
            if let link = URL(string: track.url) {
                ShareLink(item: link) { Label("Поделиться", systemImage: "square.and.arrow.up") }
            }
            let hidden = library.isDisliked(track)
            Button(role: hidden ? nil : .destructive) {
                library.toggleDislike(track)
                if !hidden, Player.shared.current?.id == track.id { Player.shared.next() }
            } label: {
                hidden ? Label("Вернуть в рекомендации", systemImage: "hand.thumbsup") : Label("Не нравится", systemImage: "hand.thumbsdown")
            }
        }
    }

    private func download() {
        let player = Player.shared
        Task {
            do {
                try await Downloads.shared.keep(track, playing: player.playingAddress(for: track))
                if Downloads.shared.saved.contains(track.id) { player.message = "Скачано: \(track.title)" }
            } catch is CancellationError {
            } catch let error as AgeCheckError {
                player.message = "\(error.localizedDescription). Выбери другую запись."
                Router.shared.sheet = .pickSource(track)
            } catch { player.message = error.localizedDescription }
        }
    }

    private func remove() {
        do { try Downloads.shared.remove(track) } catch { Player.shared.message = error.localizedDescription }
    }
}

/// a page of songs: the likes, the history, a playlist, a mix
struct SongList<Header: View>: View {
    let title: String
    let tracks: [Track]
    var empty = "Здесь пока нет песен"
    var onDelete: ((IndexSet) -> Void)?
    var onMove: ((IndexSet, Int) -> Void)?
    @ViewBuilder var header: () -> Header

    var body: some View {
        List {
            header().plainRow()
            if tracks.isEmpty {
                EmptyNote(icon: "music.note", title: "Пока пусто", text: empty)
            } else {
                PlayButtons(tracks: tracks).plainRow().padding(.bottom, 6)
            }
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                SongRow(track: track) { Player.shared.play(tracks, at: i) }
            }
            .onDelete(perform: onDelete)
            .onMove(perform: onMove)
        }
        .listStyle(.plain)
        .page(title)
    }
}

extension SongList where Header == EmptyView {
    init(title: String, tracks: [Track], empty: String = "Здесь пока нет песен",
         onDelete: ((IndexSet) -> Void)? = nil, onMove: ((IndexSet, Int) -> Void)? = nil) {
        self.init(title: title, tracks: tracks, empty: empty, onDelete: onDelete, onMove: onMove) { EmptyView() }
    }
}

/// a row of covers that scrolls sideways
struct Shelf<Item: Identifiable, Tile: View>: View {
    let title: String
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: title).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) { ForEach(items) { tile($0) } }
                        .scrollTargetLayout()
                        .padding(.horizontal, 20)
                }
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

struct Tile: View {
    let title: String
    let subtitle: String
    let url: URL?
    var round = false
    var side: CGFloat = 148

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 3) {
            Cover(url: url, size: side, radius: round ? side / 2 : 12).padding(.bottom, 5)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .lineLimit(1)
        .frame(width: side)
    }
}

/// albums, playlists and artists on a shelf
struct CardShelf: View {
    let title: String
    let cards: [MusicCard]

    var body: some View {
        Shelf(title: title, items: cards) { card in
            NavigationLink(value: Route(card)) {
                Tile(title: card.title, subtitle: card.subtitle, url: card.thumbnailURL, round: card.kind == .artist)
            }
            .buttonStyle(Press())
        }
    }
}

struct TrackShelf: View {
    let title: String
    let tracks: [Track]

    var body: some View {
        let shown = Array(tracks.prefix(20))
        Shelf(title: title, items: shown) { track in
            Button {
                Haptic.tap()
                Player.shared.play(shown, at: shown.firstIndex(of: track) ?? 0)
            } label: { Tile(title: track.title, subtitle: track.artist, url: track.thumbnailURL) }
            .buttonStyle(Press())
            .contextMenu { SongMenu(track: track) }
        }
    }
}
