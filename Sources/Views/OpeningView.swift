import SwiftUI

/// The first second of the app: the cat comes up in the middle of the screen
/// and goes to its corner of the home page while the page shows behind it.
struct OpeningView: View {
    @Environment(\.dress) private var dress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var up = false
    @State private var away = false
    @State private var over = false

    private static let side: CGFloat = 112

    var body: some View {
        if !over && !reduceMotion {
            GeometryReader { geo in
                let home = away ? BrandCat.place : nil
                Theme.background.opacity(away ? 0 : 1)
                CatView(cat: ReadyLook.cat(), size: Self.side, cue: up ? "up" : "")
                    .scaleEffect(home.map { $0.width / Self.side } ?? (up ? 1 : 0.82))
                    .position(home.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                    // with no corner to go to (the account screen) it fades where it is
                    .opacity(up && !(away && home == nil) ? 1 : 0)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                withAnimation(.easeOut(duration: 0.3)) { up = true }
                try? await Task.sleep(nanoseconds: 550_000_000)
                withAnimation(.easeInOut(duration: 0.5)) { away = true }
                try? await Task.sleep(nanoseconds: 520_000_000)
                over = true
            }
        }
    }
}
