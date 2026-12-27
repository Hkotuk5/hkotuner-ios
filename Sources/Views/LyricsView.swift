import SwiftUI

/// The words of the playing song: found, given by the listener, or none.
@MainActor
final class LyricsDesk: ObservableObject {
    @Published private(set) var loading = true
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var lines: [LyricLine] = []
    /// The last answer was "no words". While the next song's are looked for it
    /// stays as it was, so the cover does not jump there and back.
    @Published private(set) var alone = false
    private(set) var sung: [Double] = []
    private var parsed: [LyricLine] = []

    func load(_ track: Track, length: Double) async {
        loading = true
        var found = LyricsNotes.shared.own(track.id)
        if found == nil { found = await LyricsService.shared.find(track) }
        guard !Task.isCancelled else { return }
        parsed = found?.synced.map(LyricsService.parseSynced) ?? []
        if parsed.allSatisfy({ $0.words.isEmpty }) { parsed = [] }
        lyrics = parsed.isEmpty && found?.plain == nil ? nil : found
        fit(length: length)
        loading = false
        alone = lyrics == nil
    }

    func fit(length: Double) {
        lines = LyricsService.displayTimeline(parsed, duration: length)
        sung = LyricsService.sungFor(lines)
    }
}

/// Lines that fill with the accent as they are sung. The one being sung stays
/// near the middle; the others follow it one after another.
struct LyricLines: View {
    @Environment(\.dress) private var dress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    let lines: [LyricLine]
    let sung: [Double]
    let shift: Double
    let beats: BeatMap
    @State private var now: Int?
    /// the line in the middle: the sung one, unless the listener looks elsewhere
    @State private var middle: Int?
    @State private var forward = true
    @State private var opened = false
    @State private var middles: [Int: CGFloat] = [:]
    /// how far the words are pulled by hand
    @State private var pulled: CGFloat = 0
    @State private var held: CGFloat?
    @State private var touches = 0

    var body: some View {
        let playing = player.isPlaying && !player.webAd
        GeometryReader { geo in
            let rest = geo.size.height * 0.4 - (middles[middle ?? 0] ?? 0)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                    LyricRow(line: line, sung: i < sung.count ? sung[i] : 1, shift: shift, beats: beats, player: player,
                             distance: i - (now ?? -1), playing: playing, place: i == now && !playing ? player.position : 0)
                        .offset(y: rest)
                        .animation(opened && !reduceMotion ? .spring(response: 0.6, dampingFraction: 0.82).delay(delay(i)) : nil, value: middle)
                        .background {
                            GeometryReader { row in
                                Color.clear.preference(key: RowMiddles.self, value: [i: row.frame(in: .named("lyrics")).midY])
                            }
                        }
                        .onTapGesture { sing(line) }
                        .accessibilityAction { sing(line) }
                }
            }
            .padding(.horizontal, 24)
            .fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(name: "lyrics")
            .offset(y: pulled)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { drag in
                    let from = held ?? pulled
                    held = from
                    pulled = from + drag.translation.height
                    touches += 1
                }
                .onEnded { drag in
                    let to = limited((held ?? pulled) + drag.predictedEndTranslation.height)
                    held = nil
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.5)) { pulled = to }
                    touches += 1
                })
            .accessibilityScrollAction { edge in
                guard edge == .top || edge == .bottom else { return }
                pulled = limited(pulled + geo.size.height * (edge == .bottom ? -0.7 : 0.7))
                touches += 1
            }
        }
        .onPreferenceChange(RowMiddles.self) { found in middles = found }
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.8), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        // room at the sides for the letters' light
        .padding(.horizontal, -24)
        .background {
            TimelineView(.animation(minimumInterval: 0.05, paused: !playing)) { _ in
                let line = LyricsService.current(lines, at: player.lyricPosition - shift)
                Color.clear
                    .onAppear { now = line; middle = line }
                    .onChange(of: line) { reach($0) }
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            opened = true
        }
        // left alone, the words go back to the music
        .task(id: touches) {
            guard touches > 0 else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, held == nil { comeBack() }
        }
    }

    private func reach(_ line: Int?) {
        now = line
        if pulled == 0 && held == nil { settle(on: line) }
    }

    private func settle(on line: Int?) {
        forward = (line ?? -1) >= (middle ?? -1)
        middle = line
    }

    private func comeBack() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85)) { pulled = 0 }
        settle(on: now)
    }

    private func sing(_ line: LyricLine) {
        player.seek(to: max(0, line.time + shift))
        held = nil
        comeBack()
    }

    /// the nearest to where they come from go first
    private func delay(_ i: Int) -> Double {
        let at = middle ?? 0
        return Double(min(10, max(0, forward ? i - at + 4 : at + 8 - i))) * 0.028
    }

    private func limited(_ y: CGFloat) -> CGFloat {
        let at = middles[middle ?? 0] ?? 0
        return min(at - (middles[0] ?? 0), max(at - (middles[lines.count - 1] ?? 0), y))
    }
}

private struct RowMiddles: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

/// One line. `distance` is counted from the line being sung.
private struct LyricRow: View {
    @Environment(\.dress) private var dress
    let line: LyricLine
    let sung: Double
    let shift: Double
    let beats: BeatMap
    /// asked for its clock, not watched
    let player: Player
    let distance: Int
    let playing: Bool
    /// changes when the song is moved while it stands
    let place: Double

    var body: some View {
        let active = distance == 0
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !(active && playing))) { _ in
            let heard = active ? player.lyricPosition : 0
            let elapsed = heard - shift - line.time
            let kick = active ? beats.kick(at: heard) : 0
            if line.words.isEmpty {
                PauseDots(part: active ? min(1, max(0, elapsed / sung)) : 0, lit: active)
            } else {
                LyricWords(line: line, sung: active ? line.sungLetters(at: elapsed, span: sung) : distance < 0 ? .infinity : 0,
                           ink: active ? 1 : 0.5, light: active ? 0.55 + 0.25 * kick : 0, near: abs(distance) <= 1)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.words.isEmpty ? "Пауза" : line.text)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

/// a pause in the singing: three dots that fill until the next line
private struct PauseDots: View {
    @Environment(\.dress) private var dress
    let part: Double
    let lit: Bool

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { i in
                let k = min(1, max(0, part * 3 - Double(i)))
                Circle().fill(Theme.muted.opacity(lit ? 0.7 : 0.4))
                    .overlay { Circle().fill(Theme.accent).opacity(k) }
                    .shadow(color: Theme.accent.opacity(0.5 * k), radius: 7)
                    .frame(width: 10, height: 10)
            }
        }
    }
}

/// The words, laid out one by one so the ink can cross rows. `sung` counts letters.
private struct LyricWords: View {
    @Environment(\.dress) private var dress
    @ScaledMetric(relativeTo: .title2) private var gap: CGFloat = 6
    let line: LyricLine
    let sung: Double
    let ink: Double
    let light: Double
    /// lines next to the sung one keep the layers that fade
    let near: Bool

    /// the ink's edge, in letters
    private static let soft = 2.5

    var body: some View {
        let pieces = line.pieces
        let total = Double(line.letters)
        let edge = min(sung, total) / max(1, total) * (total + Self.soft) - Self.soft
        WordFlow(gap: gap) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                let size = Double(piece.text.count)
                let from = (edge - Double(piece.start)) / size
                Text(piece.text)
                    .foregroundStyle(Theme.muted.opacity(near ? 0.95 : 0.8))
                    .overlay {
                        if near || sung > 0 {
                            Text(piece.text)
                                .foregroundStyle(Theme.accent)
                                .mask { InkEdge(from: from, soft: Self.soft / size) }
                                .shadow(color: Theme.accent.opacity(light), radius: near ? 9 : 0)
                                .opacity(ink)
                        }
                    }
                    .layoutValue(key: WordFlow.Joined.self, value: piece.joined)
            }
        }
        .font(.title2.weight(.bold))
    }
}

/// opaque up to `from`, clear `soft` further, both in widths of the word
private struct InkEdge: View {
    let from: Double
    let soft: Double

    var body: some View {
        let stops = [0, min(1, max(0, from)), min(1, max(0, from + soft)), 1].map { x in
            Gradient.Stop(color: .black.opacity(min(1, max(0, 1 - (x - from) / soft))), location: x)
        }
        LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }
}

/// words in rows, like a paragraph
struct WordFlow: Layout {
    /// no space before this one: a part of a word written without spaces
    struct Joined: LayoutValueKey { static let defaultValue = false }
    var gap: CGFloat
    var leading: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = arrange(subviews, width: bounds.width).places
        for (view, at) in zip(subviews, places) {
            view.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            let space = x == 0 || view[Joined.self] ? 0 : gap
            // half a point: the same words may measure a hair wider the second time
            if x > 0, x + space + size.width > width + 0.5 {
                y += high + leading
                x = 0
                high = 0
            } else {
                x += space
            }
            places.append(CGPoint(x: x, y: y))
            x += size.width
            high = max(high, size.height)
            widest = max(widest, x)
        }
        return (places, CGSize(width: widest, height: y + high))
    }
}

/// The light the beats send out from behind the cover: each grows softer as it spreads.
struct Halo: View {
    @Environment(\.dress) private var dress
    let ages: [(age: Double, power: Double)]
    let side: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            ForEach(Array(ages.prefix(3).enumerated()), id: \.offset) { _, beat in
                let t = beat.age / BeatMap.lifetime
                let out = 1 - pow(1 - t, 3)
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.accent)
                    .padding(-side * 0.09 * out)
                    .blur(radius: side * (0.05 + 0.11 * out))
                    .opacity(0.28 * beat.power * pow(1 - t, 2) * min(1, t * 12))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
