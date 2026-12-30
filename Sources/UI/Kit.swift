import SwiftUI

// The few pieces every screen is made of.

enum Haptic {
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    @MainActor static func select() { UISelectionFeedbackGenerator().selectionChanged() }
}

/// buttons and tiles give way under the finger
struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// rows light up under the finger
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.ink.opacity(configuration.isPressed ? 0.09 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -6)
            }
            .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.3), value: configuration.isPressed)
    }
}

struct IconButton: View {
    let icon: String
    let name: String
    var size: CGFloat = 19
    let action: () -> Void

    var body: some View {
        Button { Haptic.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: size, weight: .semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(Press())
        .accessibilityLabel(name)
    }
}

/// play or pause; the sign morphs and never moves the button
struct PlayGlyph: View {
    let playing: Bool
    let loading: Bool

    var body: some View {
        Image(systemName: playing ? "pause.fill" : "play.fill")
            .contentTransition(.symbolEffect(.replace))
            .opacity(loading ? 0 : 1)
            .overlay { if loading { ProgressView() } }
            .animation(.easeOut(duration: 0.2), value: loading)
    }
}

struct EmptyNote: View {
    let icon: String
    let title: String
    var text = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Theme.accent)
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            if !text.isEmpty { Text(text).font(.subheadline).foregroundStyle(Theme.muted) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .padding(.horizontal, 24)
        .plainRow()
    }
}

struct SectionTitle: View {
    let title: String

    var body: some View {
        Text(title).font(.title2.weight(.bold)).foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// «Слушать» and «Вперемешку»
struct PlayButtons: View {
    let tracks: [Track]

    var body: some View {
        HStack(spacing: 12) {
            button("Слушать", "play.fill", Theme.accent, Theme.onAccent) { Player.shared.play(tracks) }
            button("Вперемешку", "shuffle", Theme.surface, Theme.ink) { Player.shared.shuffle(tracks) }
        }
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.5 : 1)
    }

    private func button(_ title: String, _ icon: String, _ ground: Color, _ ink: Color, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.firm(); action() } label: {
            Label(title, systemImage: icon)
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(Press())
    }
}

/// one short line over any screen; goes away by itself
struct Toast: View {
    @State private var player = Player.shared

    var body: some View {
        ZStack {
            if let text = player.message {
                VStack(alignment: .leading, spacing: 10) {
                    Text(text)
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(7)
                    if player.pageAsks == text {
                        Button("Открыть страницу YouTube") { player.message = nil; Router.shared.open(.youtubePage) }
                            .font(.subheadline.weight(.semibold)).tint(Theme.accent).frame(minHeight: 32)
                    }
                }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                    .padding(.horizontal, 16)
                    .onTapGesture { player.message = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        AccessibilityNotification.Announcement(text).post()
                        try? await Task.sleep(for: .seconds(max(player.pageAsks == text ? 15 : 4, Double(text.count) / 14)))
                        if !Task.isCancelled { player.message = nil }
                    }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.message)
    }
}

private struct Page: ViewModifier {
    let title: String
    let mini: Bool

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            // the last row stops above the mini player
            .safeAreaPadding(.bottom, mini && Player.shared.current != nil ? MiniPlayer.height + 12 : 0)
            .background { Theme.background.ignoresSafeArea() }
            .navigationTitle(title)
    }
}

extension View {
    /// the ground, the title and the room for the mini player
    func page(_ title: String, mini: Bool = true) -> some View { modifier(Page(title: title, mini: mini)) }

    /// a list row without the list's own ground and line
    func plainRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    /// what a sheet does not get from the screen under it
    func dressed() -> some View { tint(Theme.accent).preferredColorScheme(Wardrobe.shared.scheme) }
}

/// "1 ч 20 мин", "12 мин"
func listenedText(_ seconds: Double) -> String {
    let minutes = Int(seconds / 60)
    return minutes >= 60 ? "\(minutes / 60) ч \(minutes % 60) мин" : "\(minutes) мин"
}

/// "1 песня", "3 песни", "12 песен"
func songsText(_ n: Int) -> String {
    let word: String
    switch (n % 100, n % 10) {
    case (11...14, _): word = "песен"
    case (_, 1): word = "песня"
    case (_, 2...4): word = "песни"
    default: word = "песен"
    }
    return "\(n) \(word)"
}
