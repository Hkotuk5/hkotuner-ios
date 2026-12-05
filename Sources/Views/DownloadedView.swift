import SwiftUI

struct DownloadAction: View {
    @EnvironmentObject private var player: Player
    @ObservedObject private var downloads = Downloads.shared
    let track: Track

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
                            player.message = block.localizedDescription
                        } catch {
                            player.message = "Не удалось скачать: \(error.localizedDescription)"
                        }
                    }
                } label: { Label("Скачать", systemImage: "arrow.down.circle") }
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
