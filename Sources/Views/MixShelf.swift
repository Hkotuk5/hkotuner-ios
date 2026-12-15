import SwiftUI

struct MixShelf: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var previews: [Int: [Track]] = [:]
    private let titles = ["Исполнитель", "Жанровый", "Для тебя", "Спокойный", "Для движения", "Ночной"]
    private let hints = ["Похожие артисты", "По жанру", "Твои вкусы", "Для отдыха", "Энергичный", "После заката"]

    var body: some View {
        let hidden = Set(library.library.disliked.map(\.id))
        let seeds = (library.library.liked + library.library.history).filter { $0.isYouTube && !hidden.contains($0.id) }
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Твои миксы")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(titles.indices, id: \.self) { i in
                        let tracks = (previews[i] ?? []).filter { !hidden.contains($0.id) }
                        let seed = seeds.isEmpty ? nil : seeds[i % seeds.count]
                        let picture = tracks.first?.thumbnailURL ?? seed?.thumbnailURL
                        NavigationLink {
                            MixTracks(title: titles[i], edition: i) { previews[i] = $0 }
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                MixSleeve(edition: i, url: picture)
                                Text(titles[i]).font(.system(size: 14, weight: .semibold)).padding(.top, 8)
                                Text(tracks.isEmpty ? hints[i] : songsText(tracks.count))
                                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 2)
                            }
                            .lineLimit(1)
                            .frame(width: 144, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

private struct MixSleeve: View {
    let edition: Int
    let url: URL?
    // Same six tints, 68-dot grid and corner marks as desktop mix_art.rs.
    private static let palette = [0x2b4fa1, 0x9c3e20, 0x46369b, 0xb24013, 0x176e6d, 0x6f346a]
    private var tint: Color {
        let value = Self.palette[edition]
        return Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                     blue: Double(value & 255) / 255)
    }

    var body: some View {
        ZStack {
            RadialGradient(colors: [tint, tint.opacity(0.55), tint, tint.opacity(0.55), tint],
                           center: UnitPoint(x: 0.64, y: 0.37), startRadius: 0, endRadius: 100)
                .background(Color.black)
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill().frame(width: 144, height: 144).clipped()
                    }
                }
            }
            LinearGradient(stops: [
                .init(color: tint.opacity(0.13), location: 0.43),
                .init(color: tint.opacity(0.75), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.4), location: 0),
                .init(color: .clear, location: 0.27),
                .init(color: .clear, location: 0.57),
                .init(color: .black.opacity(0.14), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                let step = size.width / 68
                var row = Path()
                for x in 0..<68 {
                    row.addEllipse(in: CGRect(x: (CGFloat(x) + 0.24) * step, y: 0.24 * step,
                                               width: 0.52 * step, height: 0.52 * step))
                }
                for _ in 0..<68 {
                    context.fill(row, with: .color(.black.opacity(0.21)))
                    context.translateBy(x: 0, y: step)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image("mixMark").renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
                    Spacer()
                    Text(String(format: "%02d", edition + 1)).font(.system(size: 13, weight: .bold).monospacedDigit())
                }
                Spacer()
                Text("MIX").font(.system(size: 25, weight: .heavy)).tracking(-1.3)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 2)
            .padding(10)
        }
        .frame(width: 144, height: 144)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct MixTracks: View {
    @EnvironmentObject private var library: LibraryStore
    let title: String
    let edition: Int
    let onLoaded: ([Track]) -> Void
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
                onLoaded(tracks)
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
