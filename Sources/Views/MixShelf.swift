import SwiftUI

struct MixShelf: View {
    private let titles = ["Исполнитель", "Жанровый", "Для тебя", "Спокойный", "Для движения", "Ночной"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Твои миксы")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(titles.indices, id: \.self) { i in
                        NavigationLink {
                            MixTracks(title: titles[i], edition: i)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Image("mix\(i % 3)").resizable().aspectRatio(1, contentMode: .fit)
                                    .overlay(alignment: .bottomTrailing) {
                                        // The original artwork has 01–03 printed in this corner.
                                        Text(String(format: "%02d", i + 1))
                                            .font(.system(size: 21, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .frame(width: 34, height: 25)
                                            .background(Color(red: 0.08, green: 0.075, blue: 0.095),
                                                        in: RoundedRectangle(cornerRadius: 6))
                                            .padding(3)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                Text(titles[i]).font(.subheadline.weight(.semibold)).lineLimit(1)
                            }
                            .frame(width: 128, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

private struct MixTracks: View {
    @EnvironmentObject private var library: LibraryStore
    let title: String
    let edition: Int
    @State private var tracks: [Track] = []
    @State private var error: String?
    @State private var attempt = 0
    @State private var loading = true

    var body: some View {
        Group {
            if loading { ProgressView("Собираем микс…") }
            else if let error {
                VStack { Text(error); Button("Повторить") { attempt += 1 } }.padding()
            } else { SmartPlaylistView(title: title, tracks: tracks) }
        }
        .navigationTitle(title)
        .task(id: attempt) {
            loading = true
            defer { loading = false }
            do {
                let hidden = Set(library.library.disliked.map(\.id))
                let seeds = (library.library.liked + library.library.history).filter { $0.isYouTube && !hidden.contains($0.id) }
                var seed = edition == 2 ? seeds.randomElement() : nil
                if seed == nil {
                    let artist = seeds.first?.artist ?? "Ariana Grande"
                    let genre = UserDefaults.standard.string(forKey: "wave.genre") ?? ""
                    let query = [artist, genre.isEmpty ? "pop hits" : genre, "popular songs", "chill acoustic", "energetic dance", "night drive synthwave"][edition]
                    seed = try await YTMusic.search(query, limit: 12).filter { !hidden.contains($0.id) }.randomElement()
                }
                guard let seed, let id = seed.videoId else { throw HKError("Для этого микса пока нет треков") }
                var seen = hidden
                let radio = try await YTMusic.radio(videoId: id)
                tracks = ([seed] + radio).filter { seen.insert($0.id).inserted }
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
