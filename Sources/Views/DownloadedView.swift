import SwiftUI
import UniformTypeIdentifiers

struct DownloadAction: View {
    @EnvironmentObject private var player: Player
    @ObservedObject private var downloads = Downloads.shared
    let track: Track
    let chooseSource: () -> Void

    var body: some View {
        if Downloads.supports(track) {
            if downloads.running.contains(track.id) {
                Label("Скачивается…", systemImage: "hourglass")
            } else if downloads.source(for: track) != nil {
                Button(role: .destructive) {
                    do { try downloads.remove(track) } catch { player.message = error.localizedDescription }
                } label: { Label("Удалить скачанное", systemImage: "trash") }
            } else {
                Button {
                    if track.isYouTube, track.videoId.flatMap(AudioCache.localFile) == nil {
                        chooseSource()
                        return
                    }
                    Task {
                        do {
                            try await downloads.keep(track)
                            if downloads.source(for: track) != nil { player.message = "Скачано: \(track.title)" }
                        } catch is CancellationError {
                        } catch let block as YouTubeDownloadBlock {
                            if track.isYouTube { chooseSource() } else { player.message = block.localizedDescription }
                        } catch {
                            if track.isYouTube { chooseSource() } else { player.message = "Не удалось скачать: \(error.localizedDescription)" }
                        }
                    }
                } label: { Label("Скачать", systemImage: "arrow.down.circle") }
            }
        }
    }
}

struct OfflineSourceView: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var recordings: [Track] = []
    @State private var query = ""
    @State private var search = ""
    @State private var request = UUID()
    @State private var searching = true
    @State private var importing = false
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { importing = true } label: { Label("Выбрать аудиофайл", systemImage: "folder") }
                } header: { Text(track.title) } footer: {
                    Text("Выбранная запись будет играть без интернета из этой же песни в медиатеке.")
                }
                Section("Запись на SoundCloud") {
                    TextField("Исполнитель и название", text: $query)
                        .submitLabel(.search).onSubmit { search = query; request = UUID() }
                    Button("Найти") { search = query; request = UUID() }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                    if searching { ProgressView("Ищем записи…") }
                    if !searching && recordings.isEmpty && message == nil { Text("Записей не найдено") }
                    ForEach(recordings) { recording in
                        Button {
                            save { try await Downloads.shared.keep(track, recording: recording) }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(recording.title)
                                Text([recording.artist, recording.durationText].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if saving { ProgressView("Сохраняем на iPhone…") }
                if let message { Text(message).font(.footnote) }
            }
            .disabled(saving)
            .navigationTitle("Скачать песню")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Закрыть") { dismiss() }.disabled(saving) }
            .onAppear {
                if search.isEmpty { query = [track.artist, track.title].joined(separator: " "); search = query; request = UUID() }
            }
            .task(id: request) {
                guard !search.isEmpty else { return }
                searching = true
                message = nil
                recordings = []
                do {
                    let found = try await EmbeddedAudioResolver.searchSoundCloud(search)
                    try Task.checkCancellation()
                    recordings = found
                } catch {
                    if Task.isCancelled { return }
                    message = "Поиск недоступен. Можно выбрать файл или повторить поиск."
                }
                searching = false
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .mpeg4Movie]) { result in
                switch result {
                case .success(let url): save { try await Downloads.shared.keep(track, file: url) }
                case .failure(let error): if (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func save(_ action: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        message = nil
        Task { @MainActor in
            defer { saving = false }
            do { try await action(); dismiss() }
            catch { message = error.localizedDescription }
        }
    }
}

struct DownloadedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: Player
    @ObservedObject private var downloads = Downloads.shared

    var body: some View {
        let tracks = downloads.tracks(in: library.library)
        TrackListView(title: "Скачанные", tracks: tracks, empty: "Выбери «Скачать» в меню песни, чтобы слушать её без интернета.", onDelete: { offsets in
            do {
                for offset in offsets { try downloads.remove(tracks[offset]) }
            } catch {
                player.message = error.localizedDescription
            }
        })
    }
}
