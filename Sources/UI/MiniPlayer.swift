import SwiftUI

/// The song over the tab bar: a tap or a pull up opens it, a swipe aside changes it.
struct MiniPlayer: View {
    static let height: CGFloat = 62
    static let radius: CGFloat = 18
    @State private var player = Player.shared
    @State private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Cover(url: track.thumbnailURL, size: 46, radius: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(track.artist).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .offset(x: pull)
                .opacity(1 - min(0.6, abs(pull) / 200))
                .id(track.id)
                .transition(.opacity)
                Button { Haptic.firm(); player.toggle() } label: {
                    PlayGlyph(playing: player.isPlaying, loading: player.isLoading).font(.system(size: 22)).frame(width: 44, height: 44)
                }
                .buttonStyle(Press())
                .accessibilityLabel(player.isPlaying ? "Пауза" : "Играть")
                IconButton(icon: "forward.fill", name: "Следующая") { player.next() }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 8)
            .frame(height: Self.height)
            .background(.regularMaterial)
            .background(Theme.surface.opacity(0.6))
            .overlay(alignment: .bottom) { Thread() }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { open() }
            .gesture(DragGesture(minimumDistance: 14)
                .onChanged { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) { pull = drag.translation.width }
                }
                .onEnded { drag in
                    let aside = drag.translation.width, up = drag.translation.height
                    if abs(up) > abs(aside) {
                        if up < -20 { open() }
                    } else if aside < -70 {
                        Haptic.firm(); player.next()
                    } else if aside > 70 {
                        Haptic.firm(); player.previous()
                    }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { pull = 0 }
                })
            .animation(.easeOut(duration: 0.2), value: track.id)
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Открыть плеер") { open() }
        }
    }

    private func open() {
        Haptic.tap()
        Router.shared.playerOpen = true
    }

    /// the only piece here that moves with the clock
    private struct Thread: View {
        var body: some View {
            let player = Player.shared
            let part = player.length > 0 ? min(1, player.position / player.length) : 0
            GeometryReader { geo in
                Rectangle().fill(Theme.accent).frame(width: geo.size.width * part)
            }
            .frame(height: 2)
            .animation(.linear(duration: 0.5), value: part)
            .accessibilityHidden(true)
        }
    }
}
