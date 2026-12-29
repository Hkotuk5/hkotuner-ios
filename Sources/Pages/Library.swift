import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let hkPlaylist = UTType(exportedAs: "uk.hkot.hkplaylist", conformingTo: .json)
}

struct LibraryPage: View {
    @State private var naming = false
    @State private var name = ""
    @State private var pasting = false
    @State private var link = ""
    @State private var choosing = false

    var body: some View {
        let library = LibraryStore.shared
        List {
            LikedCard().plainRow()
            row("Скачанные", "arrow.down.circle.fill", Downloads.shared.saved.count, .downloaded)
            row("История", "clock.fill", nil, .history)
            row("Исполнители", "music.mic", library.artists.count, .artists)
            row("Мои файлы", "folder.fill", library.local.count, .files)
            row("Статистика", "chart.bar.fill", nil, .stats)
            HStack {
                SectionTitle(title: "Плейлисты")
                Menu {
                    Button { name = ""; naming = true } label: { Label("Новый плейлист", systemImage: "plus") }
                    Button { link = ""; pasting = true } label: { Label("По ссылке (YouTube, Spotify)", systemImage: "link") }
                    Button { choosing = true } label: { Label("Из файла", systemImage: "doc") }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Добавить плейлист")
            }
            .padding(.top, 14)
            .plainRow()
            if library.playlists.isEmpty {
                EmptyNote(icon: "music.note.list", title: "Плейлистов пока нет", text: "Создай свой или перенеси по ссылке.")
            }
            ForEach(library.playlists) { PlaylistRow(playlist: $0) }
            if let error = library.lastError { Text(error).font(.footnote).foregroundStyle(.orange).plainRow() }
        }
        .listStyle(.plain)
        .page("Медиатека")
        .toolbar {
            NavigationLink(value: Route.settings) { Image(systemName: "gearshape") }.accessibilityLabel("Настройки")
        }
        .alert("Новый плейлист", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Создать") { Router.shared.open(.playlist(id: library.createPlaylist(name))) }
        }
        .alert("Ссылка на плейлист", isPresented: $pasting) {
            TextField("https://…", text: $link)
            Button("Отмена", role: .cancel) {}
            Button("Открыть") { Router.shared.sheet = .link(link) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.hkPlaylist, .json, .data]) { result in
            if case .success(let url) = result { Router.shared.open(url) }
        }
    }

    private func row(_ title: String, _ icon: String, _ count: Int?, _ route: Route) -> some View {
        Button { Haptic.tap(); Router.shared.open(route) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 30)
                Text(title).font(.title3.weight(.medium)).foregroundStyle(Theme.ink)
                Spacer()
                if let count, count > 0 { Text("\(count)").monospacedDigit().foregroundStyle(Theme.muted) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 5)
        }
        .buttonStyle(RowPress())
        .plainRow()
    }
}

private struct LikedCard: View {
    var body: some View {
        let songs = LibraryStore.shared.liked
        Button { Haptic.tap(); Router.shared.open(.liked) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Любимые", systemImage: "heart.fill").font(.title2.weight(.bold))
                    Text(songsText(songs.count)).font(.subheadline.weight(.medium)).opacity(0.8)
                }
                Spacer()
            }
            .foregroundStyle(Theme.onAccent)
            .padding(20)
            .background(Theme.accent.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(Press())
        .overlay(alignment: .trailing) {
            if !songs.isEmpty {
                Button { Haptic.firm(); Player.shared.shuffle(songs) } label: {
                    Image(systemName: "shuffle").font(.title3.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 50, height: 50).background(.black.opacity(0.85), in: Circle())
                }
                .buttonStyle(Press())
                .padding(.trailing, 18)
                .accessibilityLabel("Любимые вперемешку")
            }
        }
    }
}

private struct PlaylistRow: View {
    let playlist: Playlist
    @State private var deleting = false

    var body: some View {
        Button { Haptic.tap(); Router.shared.open(.playlist(id: playlist.id)) } label: {
            HStack(spacing: 12) {
                PlaylistCover(playlist: playlist)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name).foregroundStyle(Theme.ink)
                    Text(songsText(playlist.tracks.count)).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(RowPress())
        .contextMenu {
            Button { Player.shared.play(playlist.tracks) } label: { Label("Слушать", systemImage: "play") }
            Button { Player.shared.addToQueue(playlist.tracks) } label: { Label("В конец очереди", systemImage: "text.append") }
            Button(role: .destructive) { deleting = true } label: { Label("Удалить", systemImage: "trash") }
        }
        .plainRow()
        .confirmationDialog("Удалить «\(playlist.name)»?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { PlaylistPage.delete(playlist.id) }
        }
    }
}

// MARK: lists of songs

struct LikedPage: View {
    var body: some View {
        let library = LibraryStore.shared
        SongList(title: "Любимые", tracks: library.liked, empty: "Нажми ♥ у песни, и она будет здесь.",
                 onDelete: { library.removeLiked(at: $0) }, onMove: { library.moveLiked(from: $0, to: $1) })
            .toolbar { if !library.liked.isEmpty { EditButton() } }
    }
}

struct HistoryPage: View {
    @State private var clearing = false

    var body: some View {
        let library = LibraryStore.shared
        SongList(title: "История", tracks: library.history, empty: "Здесь будут последние \(LibraryStore.historyLimit) песен.")
            .toolbar { if !library.history.isEmpty { Button("Очистить") { clearing = true } } }
            .confirmationDialog("Очистить историю?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) { library.clearHistory() }
            }
    }
}

struct DownloadedPage: View {
    var body: some View {
        // `saved` is read so the page follows finished downloads
        let _ = Downloads.shared.saved
        let tracks = Downloads.shared.tracks(in: LibraryStore.shared.library)
        SongList(title: "Скачанные", tracks: tracks, empty: "Удерживай песню и нажми «Скачать» — она будет играть без интернета.",
                 onDelete: { offsets in
            do { for i in offsets { try Downloads.shared.remove(tracks[i]) } } catch { Player.shared.message = error.localizedDescription }
        })
    }
}

struct FilesPage: View {
    @State private var choosing = false
    @State private var busy = false

    var body: some View {
        let library = LibraryStore.shared
        SongList(title: "Мои файлы", tracks: library.local,
                 empty: "Добавь музыку из «Файлов» или положи её в папку hkotuner → Music и обнови список.",
                 onDelete: { library.removeLocal(at: $0) })
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if busy { ProgressView() }
                    Button { add { await LocalFiles.scan() } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Обновить")
                    Button { choosing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Добавить файлы")
                }
            }
            .disabled(busy)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { add { await LocalFiles.importFiles(urls) } }
            }
    }

    private func add(_ find: @escaping () async -> [Track]) {
        busy = true
        Task {
            LibraryStore.shared.addLocal(await find())
            busy = false
        }
    }
}

struct HiddenPage: View {
    var body: some View {
        let library = LibraryStore.shared
        List {
            if library.disliked.isEmpty {
                EmptyNote(icon: "hand.thumbsdown", title: "Скрытых нет", text: "Песни с «Не нравится» не попадают в волну. Здесь их можно вернуть.")
            }
            ForEach(Array(library.disliked.enumerated()), id: \.element.id) { i, track in
                SongRow(track: track) { Player.shared.play(library.disliked, at: i) }
                    .swipeActions { Button("Вернуть") { library.toggleDislike(track) }.tint(Theme.accent) }
            }
        }
        .listStyle(.plain)
        .page("Скрытые песни")
    }
}

struct ArtistsPage: View {
    var body: some View {
        let library = LibraryStore.shared
        List {
            if library.artists.isEmpty {
                EmptyNote(icon: "music.mic", title: "Подписок пока нет", text: "Открой исполнителя и нажми «Подписаться»: его новое появится на главной.")
            }
            ForEach(library.artists) {
                CardRow(card: MusicCard(id: $0.id, kind: .artist, title: $0.name, subtitle: "", thumbnail: $0.thumbnail))
            }
            .onDelete { library.unfollow(at: $0) }
        }
        .listStyle(.plain)
        .page("Исполнители")
    }
}

// MARK: a playlist

struct PlaylistPage: View {
    let id: String
    @State private var naming = false
    @State private var name = ""
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let library = LibraryStore.shared
        let playlist = library.playlist(id)
        SongList(title: playlist?.name ?? "Плейлист", tracks: playlist?.tracks ?? [],
                 empty: "Удерживай песню и нажми «В плейлист…».",
                 onDelete: { library.removeTracks(at: $0, from: id) },
                 onMove: { library.moveTracks(in: id, from: $0, to: $1) }) {
            if let playlist { header(playlist) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let playlist {
                    if !playlist.tracks.isEmpty { EditButton() }
                    Menu { menu(playlist) } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Плейлист: ещё")
                }
            }
        }
        .photosPicker(isPresented: $choosing, selection: $photo, matching: .images)
        .task(id: photo) {
            guard let photo else { return }
            let data = try? await photo.loadTransferable(type: Data.self)
            if let data, let jpeg = squareJPEG(data, side: 600) { library.setCover(id, jpeg: jpeg) } else { Player.shared.message = "Фото не открылось" }
            self.photo = nil
        }
        .alert("Название плейлиста", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { library.renamePlaylist(id, to: name) }
        }
        .confirmationDialog("Удалить «\(playlist?.name ?? "")»?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { Self.delete(id); dismiss() }
        }
    }

    static func delete(_ id: String) {
        LibraryStore.shared.deletePlaylist(id)
        LibraryStore.shared.setCover(id, jpeg: nil)
    }

    private func header(_ playlist: Playlist) -> some View {
        VStack(spacing: 10) {
            PlaylistCover(playlist: playlist, size: 210, radius: 18).shadow(color: .black.opacity(0.3), radius: 18, y: 10)
            Text(playlist.name).font(.title2.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text([songsText(playlist.tracks.count), ListeningTools.duration(playlist.tracks)].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    @ViewBuilder private func menu(_ playlist: Playlist) -> some View {
        Button { name = playlist.name; naming = true } label: { Label("Переименовать", systemImage: "pencil") }
        Button { choosing = true } label: { Label("Сменить обложку", systemImage: "photo") }
        if !playlist.tracks.isEmpty {
            if let link = URL(string: ShareCodec.makeLink(name: playlist.name, tracks: playlist.tracks)) {
                ShareLink(item: link) { Label("Поделиться ссылкой", systemImage: "link") }
            }
            ShareLink(item: PlaylistFile(name: playlist.name, tracks: playlist.tracks), preview: SharePreview(playlist.name)) {
                Label("Поделиться файлом", systemImage: "doc")
            }
            if ShareCodec.leftBehind(playlist.tracks) > 0 { Text("Свои файлы и SoundCloud по ссылке не уходят") }
        }
        Button(role: .destructive) { deleting = true } label: { Label("Удалить", systemImage: "trash") }
    }
}

/// the file is made only when it is really being sent
private struct PlaylistFile: Transferable {
    let name: String
    let tracks: [Track]

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .hkPlaylist) { SentTransferredFile(try ShareCodec.makeFile(name: $0.name, tracks: $0.tracks)) }
    }
}

/// the middle of a photo as a small JPEG
func squareJPEG(_ data: Data, side: CGFloat) -> Data? {
    guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
    let scale = side / min(image.size.width, image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.85) { _ in
        image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    }
}
