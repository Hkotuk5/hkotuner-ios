import SwiftUI

enum Tab: Hashable { case home, search, library }

/// every page that can be opened
enum Route: Hashable {
    case artist(id: String?, name: String)
    case album(id: String, title: String)
    case playlistPage(id: String, title: String)
    case mix(title: String, tracks: [Track])
    case playlist(id: String)
    case liked, history, downloaded, files, artists, hidden, stats
    case settings, account, sound, equalizer, look, storage, wave, backup, about, youtubePage

    init(_ card: MusicCard) {
        switch card.kind {
        case .artist: self = .artist(id: card.id, name: card.title)
        case .album: self = .album(id: card.id, title: card.title)
        case .playlist: self = .playlistPage(id: card.id, title: card.title)
        }
    }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .artist(let id, let name): ArtistPageView(id: id, name: name)
        case .album(let id, let title): AlbumPageView(id: id, isAlbum: true, title: title)
        case .playlistPage(let id, let title): AlbumPageView(id: id, isAlbum: false, title: title)
        case .mix(let title, let tracks): SongList(title: title, tracks: tracks)
        case .playlist(let id): PlaylistPage(id: id)
        case .liked: LikedPage()
        case .history: HistoryPage()
        case .downloaded: DownloadedPage()
        case .files: FilesPage()
        case .artists: ArtistsPage()
        case .hidden: HiddenPage()
        case .stats: StatsPage()
        case .settings: SettingsPage()
        case .account: AccountPage()
        case .sound: SoundPage()
        case .equalizer: EqualizerPage()
        case .look: LookPage()
        case .storage: StoragePage()
        case .wave: WavePage()
        case .backup: BackupPage()
        case .about: AboutPage()
        case .youtubePage: YouTubePage()
        }
    }
}

enum Sheet: Identifiable {
    case pickPlaylist([Track])
    case pickSource(Track)
    case link(String)
    case incoming(SharedPlaylist)
    case equalizer
    case googleSignIn

    var id: String {
        switch self {
        case .pickPlaylist(let tracks): return "playlist \(tracks.first?.id ?? "") \(tracks.count)"
        case .pickSource(let track): return "source \(track.id)"
        case .link(let text): return "link \(text)"
        case .incoming(let shared): return "incoming \(shared.id)"
        case .equalizer: return "equalizer"
        case .googleSignIn: return "google"
        }
    }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .pickPlaylist(let tracks): PlaylistPicker(tracks: tracks).presentationDetents([.medium, .large])
        case .pickSource(let track): SourcePicker(track: track)
        case .link(let text): LinkSheet(link: text)
        case .incoming(let shared): IncomingSheet(shared: shared)
        case .equalizer: NavigationStack { EqualizerPage(mini: false) }.presentationDetents([.medium, .large])
        case .googleSignIn: GoogleSignIn()
        }
    }
}

/// Where the listener is: the tab, the pages open in it, the sheet and the big player.
@MainActor
@Observable
final class Router {
    static let shared = Router()

    private(set) var tab = Tab.home
    var paths: [Tab: [Route]] = [:]
    var sheet: Sheet?
    var playerOpen = false

    /// the tab that is already open goes back to its first page
    func select(_ next: Tab) {
        if next == tab { paths[tab] = [] } else { tab = next; Haptic.select() }
    }

    func open(_ route: Route) {
        playerOpen = false
        sheet = nil
        if paths[tab]?.last != route { paths[tab, default: []].append(route) }
    }

    /// a playlist by link or file, or a library from the computer
    func open(_ url: URL) {
        let player = Player.shared
        if url.scheme?.lowercased() == "hkotuner", url.host == "pair" { return }
        playerOpen = false
        do {
            guard url.isFileURL else {
                sheet = .incoming(try ShareCodec.readLink(url.absoluteString))
                return
            }
            let data = try read(url)
            if let shared = try? ShareCodec.readFile(data) {
                sheet = .incoming(shared)
            } else {
                let added = try LibraryStore.shared.importDesktop(data)
                player.message = "Добавлено: \(added.liked) любимых, \(added.playlists) плейлистов"
            }
        } catch { player.message = error.localizedDescription }
    }

    /// a file picked in «Файлы»
    func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 64 << 20 { throw HKError("Файл слишком большой") }
        return try Data(contentsOf: url)
    }
}
