import SwiftUI

struct SearchPage: View {
    private enum Place: String, CaseIterable {
        case songs = "Песни", artists = "Артисты", albums = "Альбомы", playlists = "Плейлисты"
        case soundCloud = "SoundCloud", saved = "Медиатека"
    }

    private enum Found {
        case nothing, searching
        case tracks([Track])
        case cards([MusicCard])
        case failed(String)
    }

    /// what the results belong to: a new one cancels the old search
    private struct Wanted: Equatable {
        var text: String
        var place: Place
    }

    @State private var query = ""
    @State private var place = Place.songs
    @State private var wanted: Wanted?
    @State private var found = Found.nothing
    @AppStorage("recentSearches") private var recentRaw = ""

    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        List {
            if Offline.shared.on {
                Label("Без сети: ищу среди своих песен", systemImage: "wifi.slash").font(.subheadline).foregroundStyle(Theme.muted).plainRow()
            } else {
                places.listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0)).plainRow()
            }
            if Offline.shared.on {
                saved
            } else if let stream = Track.audioStream(from: query) {
                action("Включить аудиопоток", "play.circle.fill", stream.artist) { Player.shared.playSingle(stream) }
            } else if !query.isEmpty, LinkImport.kind(of: query) != nil {
                action("Открыть плейлист по ссылке", "link", "YouTube, Spotify или hkotuner") { Router.shared.sheet = .link(query) }
            } else if place == .saved {
                saved
            } else {
                results
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .page("Поиск")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Песня, исполнитель или ссылка")
        .autocorrectionDisabled()
        .onSubmit(of: .search) { submit(query) }
        .onChange(of: query) { if query.isEmpty { wanted = nil } }
        .onChange(of: place) { if wanted != nil { wanted?.place = place } else if !query.isEmpty { submit(query) } }
        .task(id: wanted) { await search() }
    }

    private var places: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Place.allCases, id: \.self) { choice in
                    let on = place == choice
                    Button { Haptic.select(); place = choice } label: {
                        Text(choice.rawValue).font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                            .padding(.horizontal, 15).frame(minHeight: 40)
                            .background(on ? Theme.accent : Theme.surface, in: Capsule())
                    }
                    .buttonStyle(Press())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func action(_ title: String, _ icon: String, _ note: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptic.firm(); run() } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(Theme.ink)
                    Text(note).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(RowPress()).plainRow()
    }

    @ViewBuilder private var results: some View {
        switch found {
        case .nothing: recentRows
        case .searching: ProgressView().id(UUID()).frame(maxWidth: .infinity).padding(.vertical, 60).plainRow()
        case .failed(let error): EmptyNote(icon: "wifi.exclamationmark", title: "Не получилось найти", text: error)
        case .tracks(let tracks):
            if tracks.isEmpty { none }
            ForEach(tracks) { track in SongRow(track: track) { Player.shared.playSingle(track) } }
        case .cards(let cards):
            let composed = place == .artists ? composerTracks : []
            if cards.isEmpty && composed.isEmpty { none }
            ForEach(cards) { CardRow(card: $0) }
            ForEach(composed) { track in SongRow(track: track) { Player.shared.playSingle(track) } }
        }
    }

    private var none: some View { EmptyNote(icon: "magnifyingglass", title: "Ничего не нашлось") }

    @ViewBuilder private var recentRows: some View {
        if recent.isEmpty {
            EmptyNote(icon: "magnifyingglass", title: "Найди что угодно", text: "Песню, исполнителя, альбом или вставь ссылку на плейлист.")
        } else {
            HStack {
                Text("Недавние").font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Button("Очистить") { recentRaw = "" }.font(.subheadline).frame(minHeight: 44).buttonStyle(Press()).foregroundStyle(Theme.accent)
            }
            .plainRow()
            ForEach(recent, id: \.self) { text in
                Button { Haptic.tap(); query = text; submit(text) } label: {
                    Label(text, systemImage: "clock").foregroundStyle(Theme.ink).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
                .buttonStyle(RowPress()).plainRow()
            }
            .onDelete { offsets in
                var list = recent
                list.remove(atOffsets: offsets)
                recentRaw = list.joined(separator: "\n")
            }
        }
    }

    @ViewBuilder private var saved: some View {
        let library = LibraryStore.shared.library
        let hits = ListeningTools.matches(query, in: library, downloads: Downloads.shared.tracks(in: library))
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            EmptyNote(icon: "music.note.list", title: "Поиск по медиатеке", text: "Работает без интернета: песня, исполнитель, альбом или композитор.")
        } else if hits.isEmpty {
            none
        }
        ForEach(Array(hits.enumerated()), id: \.element.id) { i, track in
            SongRow(track: track) { Player.shared.play(hits, at: i) }
        }
    }

    /// songs of the library written by the one who is looked for
    private var composerTracks: [Track] {
        guard let text = wanted?.text else { return [] }
        let library = LibraryStore.shared
        return ListeningTools.unique(library.local + library.liked + library.history + library.playlists.flatMap(\.tracks))
            .filter { $0.composer?.localizedCaseInsensitiveContains(text) == true }
    }

    private func submit(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, place != .saved, !Offline.shared.on else { return }
        if let stream = Track.audioStream(from: text) { return Player.shared.playSingle(stream) }
        if LinkImport.kind(of: text) != nil { Router.shared.sheet = .link(text); return }
        let others = recent.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        recentRaw = ([text] + others).prefix(12).joined(separator: "\n")
        // the same words after a failure are asked again
        if case .failed = found, wanted == Wanted(text: text, place: place) { Task { await search() } }
        wanted = Wanted(text: text, place: place)
    }

    private func search() async {
        guard let wanted, wanted.place != .saved else { found = .nothing; return }
        found = .searching
        do {
            let answer: Found
            switch wanted.place {
            case .songs: answer = .tracks(try await YTMusic.search(wanted.text))
            case .artists: answer = .cards(try await YTMusic.searchArtists(wanted.text))
            case .albums: answer = .cards(try await YTMusic.searchAlbums(wanted.text))
            case .playlists: answer = .cards(try await YTMusic.searchPlaylists(wanted.text))
            case .soundCloud: answer = .tracks(try await EmbeddedAudioResolver.searchSoundCloud(wanted.text))
            case .saved: return
            }
            if !Task.isCancelled { found = answer }
        } catch {
            if !Task.isCancelled { found = .failed(error.localizedDescription) }
        }
    }
}

/// an artist, album or playlist in a list
struct CardRow: View {
    let card: MusicCard

    var body: some View {
        Button { Haptic.tap(); Router.shared.open(Route(card)) } label: {
            HStack(spacing: 12) {
                Cover(url: card.thumbnailURL, size: 56, radius: card.kind == .artist ? 28 : 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).foregroundStyle(Theme.ink)
                    if !card.subtitle.isEmpty { Text(card.subtitle).font(.subheadline).foregroundStyle(Theme.muted) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
        .buttonStyle(RowPress())
        .plainRow()
    }
}
