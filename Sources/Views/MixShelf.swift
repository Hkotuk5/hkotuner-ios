import SwiftUI
import Combine

struct MixShelf: View {
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var sync = DeviceSync.shared
    @Environment(\.scenePhase) private var phase
    @State private var cards: [DailyMix] = []
    @State private var cachedDay: Int?

    // Keep an open mix stable when playback updates listening history.
    private func refresh(_ data: Library, _ remote: ListeningSummary) {
        let today = DailyMix.day(Date())
        cachedDay = today
        cards = DailyMix.make(library: data, local: StatsStore.shared.mixStats, remote: remote, day: today)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !cards.isEmpty {
                SectionTitle(title: "Твои миксы")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(cards.indices, id: \.self) { i in
                            let mix = cards[i]
                            NavigationLink {
                                SmartPlaylistView(title: mix.title, tracks: mix.tracks)
                            } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    MixSleeve(edition: i, url: mix.cover)
                                    Text(mix.title).font(.system(size: 14, weight: .semibold)).padding(.top, 8)
                                    Text(mix.countText)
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
        .padding(.bottom, cards.isEmpty ? 0 : 20)
        .onAppear { refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.liked) { _ in refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.playlists) { _ in refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.local) { _ in refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.disliked) { _ in refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.artists) { _ in refresh(library.library, sync.remoteListening) }
        .onChange(of: library.library.history) { history in
            if cards.isEmpty || history.isEmpty { refresh(library.library, sync.remoteListening) }
        }
        .onChange(of: sync.remoteListening) { value in refresh(library.library, value) }
        .onChange(of: phase) { phase in
            if phase == .active && cachedDay != DailyMix.day(Date()) { refresh(library.library, sync.remoteListening) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refresh(library.library, sync.remoteListening)
        }
    }
}

private struct MixSleeve: View {
    let edition: Int
    let url: URL?
    // Same six tints, 68-dot grid and corner marks as desktop mix_art.rs.
    private static let palette = [0x2b4fa1, 0x9c3e20, 0x46369b, 0xb24013, 0x176e6d, 0x6f346a]
    private var tint: Color {
        let value = Self.palette[edition % Self.palette.count]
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
