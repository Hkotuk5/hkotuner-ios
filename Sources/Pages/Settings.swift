import SwiftUI
import UniformTypeIdentifiers

/// a page of rows in the app's own colours
struct SettingsList<Content: View>: View {
    let title: String
    var mini = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        List { Group { content() }.listRowBackground(Theme.surface) }
            .page(title, mini: mini)
    }
}

struct SettingsPage: View {
    @State private var offline = Offline.shared

    var body: some View {
        SettingsList(title: "Настройки") {
            NavigationLink(value: Route.account) {
                HStack(spacing: 14) {
                    Avatar(size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(DeviceSync.shared.profile?.name ?? "Профиль").font(.headline)
                        Text(DeviceSync.shared.onlineUsername.map { "Аккаунт \($0)" } ?? "Без аккаунта").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            Section {
                Toggle(isOn: $offline.chosen) {
                    Label { Text("Без сети") } icon: { Image(systemName: "wifi.slash").foregroundStyle(Theme.accent) }
                }
            } footer: { Text("Играет только то, что есть на телефоне, и трафик не тратится. Когда сеть пропадает, режим включается сам.") }
            Section {
                row("Оформление", "paintpalette", .look)
                row("Звук", "speaker.wave.2", .sound)
                row("Моя волна", "dot.radiowaves.left.and.right", .wave)
            }
            Section {
                row("Загрузки и память", "internaldrive", .storage)
                row("Перенос и копии", "arrow.left.arrow.right", .backup)
                row("Скрытые песни", "hand.thumbsdown", .hidden)
            }
            Section { row("О приложении", "info.circle", .about) }
        }
    }

    private func row(_ title: String, _ icon: String, _ route: Route) -> some View {
        NavigationLink(value: route) {
            Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(Theme.accent) }
        }
    }
}

// MARK: sound

struct SoundPage: View {
    @State private var audio = AudioSettings.shared
    @AppStorage("audio.quality.mobile") private var mobile = AudioQuality.economy.rawValue
    @AppStorage("audio.quality.wifi") private var wifi = AudioQuality.best.rawValue
    @AppStorage("web.mode") private var webMode = "auto"
    @AppStorage("web.site") private var webSite = "music"

    var body: some View {
        SettingsList(title: "Звук") {
            Section {
                NavigationLink(value: Route.equalizer) {
                    LabeledContent("Эквалайзер", value: audio.eqOn ? audio.presetName : "выключен")
                }
                Toggle("Одинаковая громкость песен", isOn: $audio.normalize)
            }
            Section("Качество") {
                quality("По Wi-Fi", $wifi)
                quality("По мобильной сети", $mobile)
            }
            Section {
                Picker("Играть через сайт", selection: $webMode) {
                    Text("Если нужно").tag("auto")
                    Text("Всегда").tag("always")
                    Text("Никогда").tag("off")
                }
                Picker("Сайт", selection: $webSite) {
                    Text("YouTube Music").tag("music")
                    Text("YouTube").tag("youtube")
                }
                NavigationLink("Открыть страницу YouTube", value: Route.youtubePage)
            } header: { Text("YouTube") } footer: {
                Text("Иногда YouTube просит подтвердить, что ты не бот. Тогда песня играет на его странице: открой её и пройди проверку.")
            }
        }
    }

    private func quality(_ title: String, _ choice: Binding<Int>) -> some View {
        Picker(title, selection: choice) { ForEach(AudioQuality.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
    }
}

struct YouTubePage: View {
    @State private var leaving = false

    var body: some View {
        WebPlayerScreen()
            .page("Страница YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { WebPlayer.shared.reloadHome() } label: { Image(systemName: "house") }.accessibilityLabel("На главную YouTube")
                    Button { leaving = true } label: { Image(systemName: "rectangle.portrait.and.arrow.right") }.accessibilityLabel("Выйти на странице")
                }
            }
            .onDisappear { Player.shared.pageAnswered() }
            .confirmationDialog("Выйти из аккаунта на странице YouTube?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Выйти", role: .destructive) { WebPlayer.shared.signOut() }
            }
    }
}

struct EqualizerPage: View {
    var mini = true
    @State private var audio = AudioSettings.shared

    var body: some View {
        SettingsList(title: "Эквалайзер", mini: mini) {
            Section {
                ForEach(AudioSettings.presets, id: \.id) { preset in
                    Button { Haptic.select(); audio.choose(preset.id) } label: {
                        HStack {
                            Text(preset.name).foregroundStyle(Theme.ink)
                            Spacer()
                            if audio.preset == preset.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(audio.preset == preset.id ? .isSelected : [])
                }
            } header: { Text("Готовые") } footer: {
                if Player.shared.current != nil && Player.shared.kind != .file {
                    Text("Эта песня играет потоком: эквалайзер слышно только у скачанных и уже загруженных песен.")
                }
            }
        }
        // the bands stand above the list: a finger on them moves a band, a finger on the list scrolls it
        .safeAreaInset(edge: .top, spacing: 0) { bands }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var bands: some View {
        VStack(spacing: 14) {
            Toggle("Включён", isOn: $audio.eqOn).font(.headline)
            HStack(spacing: 0) {
                ForEach(AudioSettings.bands.indices, id: \.self) { i in
                    Band(hz: AudioSettings.bands[i], gain: audio.gains[i]) { audio.setGain(i, $0) }
                }
            }
            .frame(height: 200)
            .opacity(audio.eqOn ? 1 : 0.4)
            .disabled(!audio.eqOn)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background { Theme.background }
    }

    private struct Band: View {
        let hz: Double
        let gain: Double
        let change: (Double) -> Void

        var body: some View {
            VStack(spacing: 6) {
                Text(gain == 0 ? "0" : String(format: "%+.0f", gain)).foregroundStyle(gain == 0 ? Theme.muted : Theme.accent)
                GeometryReader { geo in
                    let half = geo.size.height / 2
                    let y = half - gain / AudioSettings.gainMax * half
                    ZStack(alignment: .top) {
                        Capsule().fill(Theme.ink.opacity(0.18)).frame(width: 6)
                        Capsule().fill(Theme.accent).frame(width: 6, height: max(1, abs(y - half))).offset(y: min(y, half))
                        Circle().fill(Theme.ink).frame(width: 20, height: 20).offset(y: y - 10)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard half > 0 else { return }
                        change((half - min(max(drag.location.y, 0), half * 2)) / half * AudioSettings.gainMax)
                    })
                }
                Text(label).foregroundStyle(Theme.muted)
            }
            .font(.caption2.monospacedDigit())
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int(hz)) герц")
            .accessibilityValue("\(String(format: "%+.1f", gain)) децибел")
            .accessibilityAdjustableAction { change(gain + ($0 == .increment ? 1 : -1)) }
        }

        private var label: String { hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))" }
    }
}

// MARK: downloads and memory

struct StoragePage: View {
    @AppStorage("offlineLikes") private var offlineLikes = true
    @State private var inventory: StorageInventory?
    @State private var clearing: StorageGroup?
    @State private var job: (done: Int, total: Int)?
    @State private var note: String?

    var body: some View {
        SettingsList(title: "Загрузки и память") {
            Section {
                Toggle("Скачивать любимые", isOn: $offlineLikes)
                Button(job.map { "Скачиваю \($0.done) из \($0.total)…" } ?? "Скачать все любимые сейчас") { downloadLiked() }.disabled(job != nil)
            } footer: { Text(note ?? "Новая любимая песня сразу сохраняется на телефон.") }
            Section("Занято") {
                ForEach(StorageGroup.allCases) { group in
                    let items = inventory?.items[group] ?? []
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.rawValue)
                            Text(inventory == nil ? "Считаю…" : items.reduce(Int64(0)) { $0 + $1.bytes }.formatted(.byteCount(style: .file)))
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Очистить", role: .destructive) { clearing = group }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Очистить: \(group.rawValue)")
                            .disabled(items.isEmpty || (group == .songs && !Downloads.shared.running.isEmpty))
                    }
                }
            }
        }
        .task(id: Downloads.shared.saved) { await count() }
        .refreshable { await count() }
        .confirmationDialog(clearing.map { "Очистить «\($0.rawValue)»?" } ?? "",
                            isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }),
                            titleVisibility: .visible, presenting: clearing) { group in
            Button("Очистить", role: .destructive) { clear(group) }
        } message: { group in
            switch group {
            case .songs: Text("Чтобы слушать их без интернета, песни придётся скачать заново.")
            case .backups: Text("Копии медиатеки на этом iPhone удалятся насовсем.")
            case .cache: Text("Эти песни загрузятся заново, когда ты их включишь.")
            }
        }
    }

    private func count() async {
        let packages = Downloads.shared.storagePackages, backups = LibraryStore.backupsDir
        do {
            let found = try await Task.detached(priority: .utility) {
                try StorageInventory.scan(offline: AudioCache.offlineDir, packages: packages, backups: backups,
                                          temporary: FileManager.default.temporaryDirectory, cache: AudioCache.cacheDir)
            }.value
            if !Task.isCancelled { inventory = found }
        } catch { note = error.localizedDescription }
    }

    private func clear(_ group: StorageGroup) {
        let files = inventory?.items[group]?.map(\.url) ?? []
        do {
            if group == .songs {
                try Downloads.shared.clearStoredSongs(files)
            } else {
                for file in files where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            }
        } catch { note = error.localizedDescription }
        Task { await count() }
    }

    private func downloadLiked() {
        let downloads = Downloads.shared
        let tracks = LibraryStore.shared.liked.filter { Downloads.supports($0) && !downloads.saved.contains($0.id) }
        guard !tracks.isEmpty else { note = "Все любимые уже на телефоне"; return }
        job = (0, tracks.count)
        Task {
            var failed = 0, reason = ""
            for (i, track) in tracks.enumerated() {
                do { try await downloads.keepForLibrary(track) } catch { failed += 1; reason = error.localizedDescription }
                job = (i + 1, tracks.count)
            }
            job = nil
            note = failed == 0 ? "Готово" : "Не скачалось: \(failed). \(reason)"
        }
    }
}

struct BackupPage: View {
    @State private var choosing = false
    @State private var copy: URL?
    @State private var note: String?
    @State private var weekly = LibraryStore.shared.autoBackup

    var body: some View {
        SettingsList(title: "Перенос и копии") {
            Section {
                Button("Загрузить медиатеку из файла…") { choosing = true }
            } footer: { Text("На компьютере: Настройки → Данные → «Сохранить копию». Песни добавятся к тем, что уже есть.") }
            Section {
                if let copy {
                    ShareLink(item: copy) { Label("Отправить копию", systemImage: "square.and.arrow.up") }
                } else {
                    Button("Сохранить копию медиатеки") {
                        do { copy = try LibraryStore.shared.exportBackup() } catch { note = error.localizedDescription }
                    }
                }
                Toggle("Копия раз в неделю", isOn: $weekly).onChange(of: weekly) { LibraryStore.shared.autoBackup = weekly }
                if let last = LibraryStore.shared.lastAutoBackup {
                    LabeledContent("Последняя", value: last.formatted(date: .abbreviated, time: .omitted))
                }
            }
            if let note { Text(note).foregroundStyle(Theme.accent) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            do {
                let added = try LibraryStore.shared.importDesktop(try Router.shared.read(url))
                note = "Добавлено: \(added.liked) любимых, \(added.playlists) плейлистов"
            } catch { note = error.localizedDescription }
        }
    }
}

struct AboutPage: View {
    @State private var note: String?

    var body: some View {
        let updates = Updates.shared
        SettingsList(title: "О приложении") {
            Section {
                LabeledContent("Версия", value: Updates.current)
                if updates.hasUpdate, let latest = updates.latest, let page = updates.page {
                    Link("Вышла версия \(latest)", destination: page)
                } else {
                    Button(updates.checking ? "Проверяю…" : "Проверить обновления") {
                        Task { await updates.check(); if !updates.hasUpdate { note = "Новее версии нет" } }
                    }
                    .disabled(updates.checking)
                }
            }
            Section {
                Button("Обновить настройки YouTube") {
                    Task { note = await ClientConfigStore.shared.refresh() ? "Настройки обновлены" : "Не получилось, остались прежние" }
                }
            } footer: { Text("Помогает, если песни вдруг перестали включаться.") }
            if let note { Text(note).foregroundStyle(Theme.accent) }
        }
    }
}
