import SwiftUI

struct StorageView: View {
    @ObservedObject private var downloads = Downloads.shared
    @State private var inventory: StorageInventory?
    @State private var pending: StorageGroup?
    @State private var error: String?
    @State private var revision = 0

    var body: some View {
        List {
            if let inventory {
                ForEach(StorageGroup.allCases) { group in
                    let items = inventory.items[group] ?? []
                    Section {
                        LabeledContent("Занято", value: ByteCountFormatter.string(
                            fromByteCount: items.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                        Button("Очистить", role: .destructive) { pending = group }
                            .accessibilityLabel("Очистить: " + group.rawValue)
                            .disabled(items.isEmpty || (group == .songs && !downloads.running.isEmpty))
                    } header: { Text(group.rawValue) }
                }
            } else if error == nil { ProgressView("Подсчёт памяти…") }
            if let error {
                Text(error).font(.footnote)
                Button("Обновить") { revision += 1 }
            }
        }
        .screenBackground()
        .navigationTitle("Память")
        .task(id: revision) { await refresh() }
        .onChange(of: downloads.running) { _ in revision += 1 }
        .refreshable { await refresh() }
        .alert(item: $pending) { group in
            let detail: String
            switch group {
            case .songs: detail = "Чтобы снова слушать эти песни без интернета, потребуется скачать их заново."
            case .backups: detail = "Будут удалены резервные копии hkotuner на этом iPhone."
            case .cache: detail = "При следующем прослушивании аудио загрузится заново."
            }
            return Alert(title: Text("Очистить «\(group.rawValue)»?"), message: Text(detail),
                         primaryButton: .destructive(Text("Очистить")) { clear(group) },
                         secondaryButton: .cancel(Text("Отмена")))
        }
    }

    @MainActor private func refresh() async {
        let packages = downloads.storagePackages
        let backups = LibraryStore.backupsDir
        do {
            let snapshot = try await Task.detached(priority: .utility) {
                try StorageInventory.scan(offline: AudioCache.offlineDir, packages: packages,
                                          backups: backups, temporary: FileManager.default.temporaryDirectory,
                                          cache: AudioCache.cacheDir)
            }.value
            guard !Task.isCancelled else { return }
            inventory = snapshot
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func clear(_ group: StorageGroup) {
        let files = inventory?.items[group]?.map(\.url) ?? []
        error = nil
        do {
            if group == .songs { try downloads.clearStoredSongs(files) }
            else {
                for file in files where FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
            }
        } catch { self.error = error.localizedDescription }
        revision += 1
    }
}
