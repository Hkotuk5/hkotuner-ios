import SwiftUI

struct PlaylistPicker: View {
    let tracks: [Track]
    @State private var naming = false
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let library = LibraryStore.shared
        NavigationStack {
            List {
                Button { name = ""; naming = true } label: {
                    Label("Новый плейлист", systemImage: "plus").font(.headline).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(RowPress()).plainRow()
                ForEach(library.playlists) { playlist in
                    Button { library.add(tracks, to: playlist.id); done(playlist.name) } label: {
                        HStack(spacing: 12) {
                            PlaylistCover(playlist: playlist, size: 48, radius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).foregroundStyle(Theme.ink)
                                Text(songsText(playlist.tracks.count)).font(.subheadline).foregroundStyle(Theme.muted)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(RowPress()).plainRow()
                }
            }
            .listStyle(.plain)
            .page("В плейлист", mini: false)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .alert("Новый плейлист", isPresented: $naming) {
                TextField("Название", text: $name)
                Button("Отмена", role: .cancel) {}
                Button("Создать") {
                    let id = library.createPlaylist(name, tracks: tracks)
                    done(library.playlist(id)?.name ?? name)
                }
            }
        }
    }

    private func done(_ name: String) {
        Haptic.firm()
        Player.shared.message = "Добавлено в «\(name)»"
        dismiss()
    }
}

/// a playlist somebody sent
struct IncomingSheet: View {
    let shared: SharedPlaylist
    @State private var kept = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SongList(title: "", tracks: shared.tracks) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(shared.name).font(.title.weight(.bold)).foregroundStyle(Theme.ink)
                    Text(songsText(shared.tracks.count) + (shared.missing.isEmpty ? "" : ", не нашлось: \(shared.missing.count)"))
                        .foregroundStyle(Theme.muted)
                    if !shared.missing.isEmpty {
                        DisclosureGroup("Чего нет в YouTube Music") {
                            Text(shared.missing.joined(separator: "\n")).font(.footnote).foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.subheadline)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(kept ? "Сохранён" : "Сохранить") { LibraryStore.shared.keep(shared); kept = true; Haptic.firm() }
                        .disabled(kept || shared.tracks.isEmpty)
                }
            }
        }
    }
}

/// a link is read, its songs are found, and then it is a playlist like any other
struct LinkSheet: View {
    let link: String
    @State private var shared: SharedPlaylist?
    @State private var progress = (done: 0, total: 0)
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let shared {
            IncomingSheet(shared: shared)
        } else {
            NavigationStack {
                VStack(spacing: 16) {
                    if let error {
                        EmptyNote(icon: "exclamationmark.triangle", title: "Не получилось", text: error)
                    } else {
                        ProgressView()
                        Text(text).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .page("Плейлист по ссылке", mini: false)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            }
            .task {
                do { shared = try await LinkImport.load(link) { progress = ($0, $1) } } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
        }
    }

    private var text: String {
        if progress.total > 0 { return "Ищу песни: \(progress.done) из \(progress.total)" }
        return progress.done > 0 ? "Читаю плейлист: \(songsText(progress.done))" : "Читаю ссылку…"
    }
}

/// When YouTube does not give a song for keeping: another recording of it from
/// SoundCloud, or a file. It then plays under the same song.
struct SourcePicker: View {
    let track: Track
    @State private var query = ""
    @State private var asked = ""
    @State private var recordings: [Track]?
    @State private var error: String?
    @State private var choosing = false
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsList(title: "Скачать песню", mini: false) {
                Section {
                    Button { choosing = true } label: { Label("Выбрать аудиофайл", systemImage: "folder") }
                } footer: {
                    Text("Выбранная запись будет играть без интернета вместо этой песни.")
                }
                Section("SoundCloud") {
                    TextField("Исполнитель и название", text: $query).submitLabel(.search).onSubmit { asked = query }
                    if let error {
                        Text(error).foregroundStyle(Theme.muted)
                        Button("Ещё раз") { Task { await search() } }
                    } else if let recordings {
                        if recordings.isEmpty { Text("Записей не нашлось").foregroundStyle(Theme.muted) }
                        ForEach(recordings) { recording in
                            Button { save { try await Downloads.shared.keep(track, recording: recording) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(recording.title).foregroundStyle(Theme.ink)
                                    Text([recording.artist, recording.durationText].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
            .disabled(saving)
            .overlay { if saving { ProgressView("Сохраняю…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(saving) } }
            .task { if asked.isEmpty { query = "\(track.artist) \(track.title)"; asked = query } }
            .task(id: asked) { await search() }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio, .mpeg4Movie]) { result in
                if case .success(let url) = result { save { try await Downloads.shared.keep(track, file: url) } }
            }
            .interactiveDismissDisabled(saving)
        }
    }

    private func search() async {
        guard !asked.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        recordings = nil
        error = nil
        do {
            let found = try await EmbeddedAudioResolver.searchSoundCloud(asked)
            if !Task.isCancelled { recordings = found }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func save(_ work: @escaping @MainActor () async throws -> Void) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await work()
                Player.shared.message = "Скачано: \(track.title)"
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
