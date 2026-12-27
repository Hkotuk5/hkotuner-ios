import SwiftUI

struct StorageView: View {
    @Environment(\.dress) private var dress
    @ObservedObject private var downloads = Downloads.shared
    @State private var inventory: StorageInventory?
    @State private var pending: StorageGroup?
    @State private var error: String?
    @State private var revision = 0
    @State private var chooseCompression = false

    var body: some View {
        List {
            Group {
            if let inventory {
                ForEach(StorageGroup.allCases) { group in
                    let items = inventory.items[group] ?? []
                    let bytes: Int64 = items.reduce(0) { $0 + $1.bytes }
                    Section {
                        LabeledContent("Занято", value: bytes == 0
                            ? "0 Б" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        if group == .songs {
                            Button("Сжать скачанные песни…") { chooseCompression = true }
                                .disabled(items.isEmpty || downloads.compressing || !downloads.running.isEmpty)
                            if let status = downloads.compressionStatus {
                                Text(status).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button("Очистить", role: .destructive) { pending = group }
                            .accessibilityLabel("Очистить: " + group.rawValue)
                            .disabled(items.isEmpty || (group == .songs && (!downloads.running.isEmpty || downloads.compressing)))
                    } header: { Text(group.rawValue) }
                }
            } else if error == nil { ProgressView("Подсчёт памяти…") }
            if let error {
                Text(error).font(.footnote)
                Button("Обновить") { revision += 1 }
            }
            }
            .themedRows()
        }
        .screenBackground()
        .navigationTitle("Память")
        .task(id: revision) { await refresh() }
        .onChange(of: downloads.running) { _ in revision += 1 }
        .onChange(of: downloads.compressing) { if !$0 { revision += 1 } }
        .refreshable { await refresh() }
        .confirmationDialog("Сжать скачанные песни?", isPresented: $chooseCompression, titleVisibility: .visible) {
            ForEach([128, 64], id: \.self) { kbps in
                Button("AAC · \(kbps) кбит/с") {
                    let files = inventory?.items[.songs]?.map(\.url) ?? []
                    Task { await downloads.compressStoredSongs(files, kbps: kbps) }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("iPhone заменит файлы меньшими копиями. 128 кбит/с лучше сохраняет звук, 64 кбит/с экономит больше места. Пакеты HLS будут пропущены.")
        }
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
