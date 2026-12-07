import SwiftUI
import UniformTypeIdentifiers

struct OfflineAudioRequest: Identifiable {
    let track: Track
    var reason: String? = nil

    var id: String { track.id }
}

struct DownloadAction: View {
    @EnvironmentObject private var player: Player
    @ObservedObject private var downloads = Downloads.shared
    let track: Track
    @Binding var alternate: OfflineAudioRequest?

    @ViewBuilder
    var body: some View {
        if Downloads.supports(track) {
            if downloads.cancelling.contains(track.id) {
                Label("Отменяется…", systemImage: "hourglass")
            } else if downloads.activeTracks.contains(where: { $0.id == track.id }) {
                Button { downloads.cancel(track) } label: {
                    Label("Отменить скачивание", systemImage: "xmark.circle")
                }
            } else if downloads.source(for: track) != nil {
                Button(role: .destructive) {
                    do { try downloads.remove(track) } catch { player.message = error.localizedDescription }
                } label: { Label("Удалить скачанное", systemImage: "trash") }
            } else {
                Button {
                    Task {
                        do {
                            try await downloads.keep(track)
                            if downloads.source(for: track) != nil { player.message = "Скачано: \(track.title)" }
                        } catch is CancellationError {
                        } catch let block as YouTubeDownloadBlock {
                            alternate = OfflineAudioRequest(track: track, reason: block.localizedDescription)
                        } catch {
                            if track.isYouTube {
                                alternate = OfflineAudioRequest(track: track, reason: "Не удалось скачать: \(error.localizedDescription)")
                            } else {
                                player.message = "Не удалось скачать: \(error.localizedDescription)"
                            }
                        }
                    }
                } label: { Label("Скачать", systemImage: "arrow.down.circle") }
                if track.isYouTube || track.isSoundCloud {
                    Button { alternate = OfflineAudioRequest(track: track) } label: {
                        Label("Другой источник для офлайна…", systemImage: "link.badge.plus")
                    }
                }
            }
        }
    }
}

struct OfflineAudioView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: Player
    @State private var lookup: UUID?
    @State private var recordings: [Track] = []
    @State private var searching = false
    @State private var choosingFile = false
    @State private var link = ""
    @State private var error: String?
    @State private var transfer: Task<Void, Never>?
    let request: OfflineAudioRequest

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(request.track.title)
                    if let reason = request.reason {
                        Text(reason).foregroundStyle(.secondary)
                    }
                }
                Section("Другая запись") {
                    Button("Найти в SoundCloud") { lookup = UUID() }
                        .disabled(searching)
                    if searching { ProgressView("Ищу по названию и исполнителю…") }
                    ForEach(recordings) { recording in
                        Button {
                            save { try await Downloads.shared.keepRecording(recording, for: request.track) }
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(recording.title)
                                    Text(recording.artist).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "arrow.down.circle") }
                        }
                    }
                }
                .disabled(transfer != nil)
                .task(id: lookup) {
                    guard lookup != nil else { return }
                    searching = true
                    error = nil
                    defer { searching = false }
                    do {
                        let found = try await EmbeddedAudioResolver.searchSoundCloud(request.track.artist + " " + request.track.title)
                        try Task.checkCancellation()
                        recordings = Array(found.prefix(8))
                        if recordings.isEmpty { error = "В SoundCloud ничего не найдено." }
                    } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                    }
                }
                Section {
                    Button { choosingFile = true } label: {
                        Label("Выбрать аудиофайл", systemImage: "folder")
                    }
                    TextField("https://…/song.mp3", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Прямая HTTPS-ссылка на аудиофайл")
                    Button("Скачать по ссылке") {
                        let address = link
                        save { try await Downloads.shared.keepFromLink(address, for: request.track) }
                    }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Выбери свой файл или укажи прямую ссылку на аудио. Песня останется в тех же плейлистах.")
                }
                .disabled(transfer != nil)
                if transfer != nil {
                    ProgressView("Сохраняется…")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Сохранить для офлайна")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(transfer == nil ? "Закрыть" : "Отменить") {
                        if let transfer { transfer.cancel() } else { dismiss() }
                    }
                }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.audio]) { result in
                switch result {
                case .success(let file):
                    save { try await Downloads.shared.keepFile(file, for: request.track) }
                case .failure(let failure):
                    error = failure.localizedDescription
                }
            }
        }
        .interactiveDismissDisabled(transfer != nil)
    }

    private func save(_ operation: @escaping @MainActor () async throws -> Void) {
        error = nil
        transfer = Task { @MainActor in
            defer { transfer = nil }
            do {
                try await operation()
                player.message = "Доступно офлайн: \(request.track.title)"
                dismiss()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct DownloadedView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: Player
    @ObservedObject private var downloads = Downloads.shared

    var body: some View {
        let tracks = downloads.tracks(in: library.library)
        TrackListView(
            title: "Скачанные", tracks: tracks,
            empty: downloads.activeTracks.isEmpty
                ? "Выбери «Скачать» в меню песни, чтобы слушать её без интернета."
                : "Песни появятся здесь после скачивания.",
            onDelete: { offsets in
                do {
                    for offset in offsets { try downloads.remove(tracks[offset]) }
                } catch {
                    player.message = error.localizedDescription
                }
            },
            header: downloads.activeTracks.isEmpty ? nil : AnyView(activeDownloads)
        )
    }

    private var activeDownloads: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(downloads.activeTracks) { track in
                let cancelling = downloads.cancelling.contains(track.id)
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading) {
                        Text(track.title).lineLimit(1)
                        Text(cancelling ? "Отменяется…" : "Скачивается…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { downloads.cancel(track) } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(cancelling)
                    .accessibilityLabel("Отменить скачивание: \(track.title)")
                }
            }
        }
    }
}
