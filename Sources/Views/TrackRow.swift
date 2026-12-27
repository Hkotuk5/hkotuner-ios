import SwiftUI

struct TrackRow: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var downloads = Downloads.shared
    let track: Track
    /// an album's track number instead of the cover
    var number: Int? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let number {
                Text("\(number)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.muted)
                    .frame(width: 26)
            } else {
                Artwork(url: track.thumbnailURL, size: 48, radius: 8)
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.45))
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.callout.weight(.bold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if downloads.running.contains(track.id) {
                        if let percent = downloads.percentages[track.id] {
                            Text("↓ \(percent)%").font(.caption.monospacedDigit()).foregroundStyle(Theme.accent)
                        } else {
                            Image(systemName: "arrow.down.circle").font(.caption2).foregroundStyle(Theme.accent)
                        }
                    } else if downloads.source(for: track) != nil {
                        Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(Theme.accent)
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if library.isLiked(track) {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.accent)
            }
        }
        .contentShape(Rectangle())
        .listRowBackground(Color.clear)
    }

    private var isCurrent: Bool { player.current?.id == track.id }

    private var subtitle: String {
        [track.artist, track.durationText].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// what a long press on a song offers everywhere
struct TrackMenu: ViewModifier {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    let track: Track
    @State private var offlineTrack: Track?
    @State private var picking = false
    @State private var showArtist = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button { player.playNext(track) } label: { Label("Играть следующим", systemImage: "text.insert") }
                Button { player.addToQueue([track]) } label: { Label("В конец очереди", systemImage: "text.append") }
                Button { library.toggleLike(track) } label: {
                    library.isLiked(track)
                        ? Label("Убрать из любимых", systemImage: "heart.slash")
                        : Label("В любимые", systemImage: "heart")
                }
                DownloadAction(track: track) { offlineTrack = track }
                Button { picking = true } label: { Label("В плейлист…", systemImage: "text.badge.plus") }
                if track.isYouTube {
                    Button { player.playSingle(track) } label: {
                        Label("Похожие треки", systemImage: "dot.radiowaves.left.and.right")
                    }
                    if !track.artist.isEmpty {
                        Button { showArtist = true } label: { Label("Исполнитель", systemImage: "music.mic") }
                    }
                    if let link = URL(string: track.url) {
                        ShareLink(item: link) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                    }
                    Button(role: library.isDisliked(track) ? nil : .destructive) { library.toggleDislike(track) } label: {
                        library.isDisliked(track)
                            ? Label("Вернуть в рекомендации", systemImage: "hand.thumbsup")
                            : Label("Не нравится", systemImage: "hand.thumbsdown")
                    }
                }
            }
            .sheet(item: $offlineTrack) { OfflineSourceView(track: $0).sheetLook() }
            .sheet(isPresented: $picking) {
                PlaylistPicker(tracks: [track]).sheetLook()
            }
            .sheet(isPresented: $showArtist) {
                NavigationStack {
                    ArtistView(artistId: track.artistId, name: LyricsService.mainArtist(track.artist))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showArtist = false } }
                        }
                }
                .sheetLook()
            }
    }
}

extension View {
    func trackMenu(_ track: Track) -> some View { modifier(TrackMenu(track: track)) }
}

/// "add to playlist": the playlists, and a new one
struct PlaylistPicker: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let tracks: [Track]
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Button { naming = true } label: { Label("Новый плейлист", systemImage: "plus") }
                    .listRowBackground(Color.clear)
                ForEach(library.library.playlists) { playlist in
                    Button {
                        library.add(tracks, to: playlist.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistCover(playlist: playlist, size: 44, radius: 8)
                            VStack(alignment: .leading) {
                                Text(playlist.name).foregroundStyle(Theme.ink)
                                Text(songsText(playlist.tracks.count)).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .screenBackground()
            .navigationTitle("В плейлист")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .alert("Новый плейлист", isPresented: $naming) {
                TextField("Название", text: $name)
                Button("Создать") {
                    library.createPlaylist(name, tracks: tracks)
                    name = ""
                    dismiss()
                }
                Button("Отмена", role: .cancel) { name = "" }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
