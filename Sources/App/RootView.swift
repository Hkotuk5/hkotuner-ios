import SwiftUI

struct RootView: View {
    @State private var router = Router.shared
    @Namespace private var zoom

    var body: some View {
        Group {
            if DeviceSync.shared.needsAccount { StartPage() } else { tabs }
        }
        .onOpenURL { router.open($0) }
        .overlay(alignment: .top) { if !router.playerOpen { Toast() } }
        .modifier(BigPlayer(open: $router.playerOpen, source: "mini \(router.tab)", zoom: zoom))
        // while the big player is open the sheet is shown over it, not under
        .sheet(item: Binding(get: { router.playerOpen ? nil : router.sheet }, set: { if !router.playerOpen { router.sheet = $0 } })) {
            $0.page.dressed()
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { router.tab }, set: { router.select($0) })) {
            stack(.home, "Главная", "house.fill") { HomePage() }
            stack(.search, "Поиск", "magnifyingglass") { SearchPage() }
            stack(.library, "Медиатека", "square.stack.fill") { LibraryPage() }
        }
    }

    private func stack<Root: View>(_ tab: Tab, _ name: String, _ icon: String, @ViewBuilder root: () -> Root) -> some View {
        NavigationStack(path: Binding(get: { router.paths[tab] ?? [] }, set: { router.paths[tab] = $0 })) {
            root().navigationDestination(for: Route.self) { $0.page }
        }
        .overlay(alignment: .bottom) {
            if router.tab == tab { MiniPlayer().modifier(ZoomSource(id: "mini \(tab)", zoom: zoom)).ignoresSafeArea(.keyboard) }
        }
        .tabItem { Label(name, systemImage: icon) }
        .tag(tab)
    }
}

/// The mini player grows into the big one and shrinks back under the finger
/// (iOS 18 and newer); iOS 17 gets a sheet that is pulled down.
private struct BigPlayer: ViewModifier {
    @Binding var open: Bool
    let source: String
    let zoom: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.fullScreenCover(isPresented: $open) {
                PlayerScreen().dressed().navigationTransition(.zoom(sourceID: source, in: zoom))
            }
        } else {
            content.sheet(isPresented: $open) { PlayerScreen().dressed() }
        }
    }
}

private struct ZoomSource: ViewModifier {
    let id: String
    let zoom: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: id, in: zoom) { $0.clipShape(.rect(cornerRadius: MiniPlayer.radius)) }
        } else {
            content
        }
    }
}

/// the first screen of a new phone
struct StartPage: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                CatView(cat: Wardrobe.shared.cat, size: 132, loops: true)
                Text("hkotuner").font(.system(size: 42, weight: .heavy)).foregroundStyle(Theme.ink)
                Text("С аккаунтом медиатека одна на телефоне и компьютере.")
                    .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Spacer()
                if let error = DeviceSync.shared.error {
                    Text(error).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                NavigationLink(value: Route.account) {
                    Text("Войти или создать аккаунт").font(.headline).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(Press())
                Button { Haptic.tap(); DeviceSync.shared.continueAsGuest() } label: {
                    Text("Без аккаунта").font(.headline).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(Press())
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background { Theme.background.ignoresSafeArea() }
            .navigationDestination(for: Route.self) { $0.page }
        }
    }
}
