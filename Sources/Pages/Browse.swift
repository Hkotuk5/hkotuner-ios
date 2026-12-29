import SwiftUI

/// what a page from the internet shows before it is there
private struct Waiting: View {
    let title: String
    let error: String?
    let again: () -> Void

    var body: some View {
        if let error {
            VStack {
                EmptyNote(icon: "wifi.exclamationmark", title: title, text: error)
                Button("Ещё раз", action: again).font(.headline).frame(minHeight: 44).buttonStyle(Press()).foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity)
            .plainRow()
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 140).plainRow()
        }
    }
}

struct ArtistPageView: View {
    /// nil: looked for by the name first
    let id: String?
    let name: String
    @State private var page: ArtistPage?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let page { content(page) } else { Waiting(title: name, error: error) { Task { await load() } } }
        }
        .page(page?.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    private func load() async {
        error = nil
        do {
            var id = id
            if id == nil { id = try await YTMusic.findArtist(name)?.id }
            guard let id else { throw HKError("Такого исполнителя нет в YouTube Music") }
            page = try await YTMusic.artist(id)
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func content(_ page: ArtistPage) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            header(page)
            if !page.songs.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionTitle(title: "Популярное")
                        if let all = page.songsId {
                            NavigationLink("Все", value: Route.playlistPage(id: all, title: "Все песни: \(page.name)"))
                                .font(.headline).frame(minHeight: 44)
                        }
                    }
                    ForEach(Array(page.songs.prefix(5).enumerated()), id: \.element.id) { i, track in
                        SongRow(track: track) { Player.shared.play(page.songs, at: i) }
                    }
                }
                .padding(.horizontal, 20)
            }
            CardShelf(title: "Альбомы", cards: page.albums)
            CardShelf(title: "Синглы", cards: page.singles)
            CardShelf(title: "Похожие", cards: page.similar)
            if let about = page.description {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(title: "Об исполнителе")
                    Text(about).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(8)
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.bottom, 20)
    }

    private func header(_ page: ArtistPage) -> some View {
        let followed = LibraryStore.shared.isFollowed(page.id)
        return VStack(spacing: 14) {
            Cover(url: page.thumbnail.flatMap(URL.init(string:)), size: 190, radius: 95)
            Text(page.name).font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            if let audience = page.audience { Text(audience).font(.subheadline).foregroundStyle(Theme.muted) }
            PlayButtons(tracks: page.songs)
            Button {
                Haptic.firm()
                LibraryStore.shared.toggleFollow(FollowedArtist(id: page.id, name: page.name, thumbnail: page.thumbnail))
            } label: {
                Label(followed ? "Ты подписан" : "Подписаться", systemImage: followed ? "checkmark" : "plus")
                    .font(.headline).foregroundStyle(followed ? Theme.muted : Theme.accent).frame(minHeight: 44)
            }
            .buttonStyle(Press())
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

/// an album or a playlist of YouTube Music
struct AlbumPageView: View {
    let id: String
    let isAlbum: Bool
    let title: String
    @State private var page: AlbumPage?
    @State private var error: String?
    @State private var saved = false

    var body: some View {
        List {
            if let page {
                header(page).plainRow()
                ForEach(Array(page.tracks.enumerated()), id: \.element.id) { i, track in
                    SongRow(track: track, number: isAlbum ? i + 1 : nil) { Player.shared.play(page.tracks, at: i) }
                }
                if let next = page.more {
                    ProgressView().frame(maxWidth: .infinity).plainRow().task(id: next) { await more(next) }
                }
                if isAlbum, !page.subtitle.isEmpty { Text(page.subtitle).font(.footnote).foregroundStyle(Theme.muted).plainRow() }
            } else {
                Waiting(title: title, error: error) { Task { await load() } }
            }
        }
        .listStyle(.plain)
        .page(page?.title ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let page, !page.tracks.isEmpty {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { save(page) } label: { Image(systemName: saved ? "checkmark" : "plus") }
                        .disabled(saved).accessibilityLabel(saved ? "Сохранено" : "Сохранить в медиатеку")
                    if let link = URL(string: ShareCodec.makeLink(name: page.title, tracks: page.tracks)) {
                        ShareLink(item: link).accessibilityLabel("Поделиться")
                    }
                }
            }
        }
        .task { if page == nil { await load() } }
    }

    private func load() async {
        error = nil
        do { page = isAlbum ? try await YTMusic.album(id) : try await YTMusic.playlist(id) } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func more(_ token: String) async {
        let part = try? await YTMusic.playlistMore(token)
        guard !Task.isCancelled else { return }
        let known = Set(page?.tracks.map(\.id) ?? [])
        let fresh = part?.tracks.filter { !known.contains($0.id) } ?? []
        page?.tracks += fresh
        page?.more = fresh.isEmpty ? nil : part?.more
        if part == nil { Player.shared.message = "Остальные песни не загрузились" }
    }

    private func save(_ page: AlbumPage) {
        LibraryStore.shared.createPlaylist(page.title, tracks: page.tracks)
        saved = true
        Haptic.firm()
        Player.shared.message = "«\(page.title)» теперь в медиатеке"
    }

    private func header(_ page: AlbumPage) -> some View {
        VStack(spacing: 12) {
            Cover(url: page.thumbnail.flatMap(URL.init(string:)), size: 230, radius: 16)
                .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
            Text(page.title).font(.title2.weight(.bold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            if !page.artist.isEmpty {
                Button { Router.shared.open(.artist(id: page.artistId, name: page.artist)) } label: {
                    Text(page.artist).font(.headline).foregroundStyle(page.artistId == nil ? Theme.muted : Theme.accent)
                }
                .buttonStyle(Press())
                .disabled(page.artistId == nil)
            }
            Text([songsText(page.tracks.count), ListeningTools.duration(page.tracks)].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.muted)
            PlayButtons(tracks: page.tracks)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
    }
}
