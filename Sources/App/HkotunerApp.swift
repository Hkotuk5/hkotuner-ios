import SwiftUI

@main
struct HkotunerApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase

    init() { _ = Offline.shared }

    var body: some Scene {
        WindowGroup {
            RootView()
                .dressed()
                .task { await start() }
                .task(id: Activity(active: phase == .active, account: DeviceSync.shared.onlineUsername, offline: Offline.shared.on)) { await sync() }
                .task(id: Wardrobe.shared.fromCover ? Player.shared.current?.thumbnailURL : nil) { await takeAccent() }
                .onChange(of: phase) { changed(to: phase) }
        }
        .backgroundTask(.appRefresh(DeviceSync.refreshID)) {
            await DeviceSync.shared.schedule()
            await DeviceSync.shared.sync()
        }
    }

    private struct Activity: Equatable {
        let active: Bool
        let account: String?
        /// the network is back: what was heard without it goes to the account
        let offline: Bool
    }

    private func start() async {
        let library = LibraryStore.shared, sync = DeviceSync.shared
        library.onSharedChange = { sync.onlineChanged() }
        StatsStore.shared.onChange = { sync.onlineChanged() }
        Task.detached(priority: .userInitiated) { await EmbeddedAudioResolver.warm() }
        library.autoBackupIfDue()
        await ClientConfigStore.shared.refresh()
        await Updates.shared.checkIfDue()
    }

    private func sync() async {
        let sync = DeviceSync.shared
        guard phase == .active, !Offline.shared.on, sync.onlineUsername != nil else { return }
        sync.schedule()
        await sync.sync()
        await sync.followOnlineEvents()
    }

    private func takeAccent() async {
        let wardrobe = Wardrobe.shared
        guard wardrobe.fromCover, let url = Player.shared.current?.thumbnailURL else { return }
        let found = await Theme.accentFromArtwork(url)
        if !Task.isCancelled { wardrobe.coverAccent = found }
    }

    private func changed(to phase: ScenePhase) {
        switch phase {
        case .background:
            Player.shared.saveSession()
            StatsStore.shared.flush()
            LibraryStore.shared.flush()
        case .active:
            LibraryStore.shared.reloadIfLocked()
            StatsStore.shared.reloadIfLocked()
            Player.shared.refreshPage()
        default: break
        }
    }
}
