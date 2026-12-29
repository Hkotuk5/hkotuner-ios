import SwiftUI

@main
struct HkotunerApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase

    init() { _ = AudioQuality.monitor }

    var body: some Scene {
        WindowGroup {
            RootView()
                .dressed()
                .task { await start() }
                .task(id: Activity(active: phase == .active, account: DeviceSync.shared.onlineUsername)) { await sync() }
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
    }

    private func start() async {
        let library = LibraryStore.shared, sync = DeviceSync.shared
        library.onSharedChange = { sync.onlineChanged() }
        StatsStore.shared.onChange = { sync.onlineChanged() }
        library.autoBackupIfDue()
        await ClientConfigStore.shared.refresh()
        await Updates.shared.checkIfDue()
    }

    private func sync() async {
        let sync = DeviceSync.shared
        guard phase == .active, sync.onlineUsername != nil else { return }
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
