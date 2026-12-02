import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ListenerAvatar: View {
    let profile: ListenerProfile?
    let fallback: String
    let size: CGFloat
    var discordAvatar: Data? = nil

    var body: some View {
        Circle().fill(Theme.accent.opacity(0.18))
            .overlay {
                if let bytes = discordAvatar ?? profile?.avatarBytes {
                    MotionImage(data: bytes)
                } else {
                    Text(fallback).font(.headline.weight(.bold)).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}

struct ListenerProfileSettings: View {
    @ObservedObject private var sync = DeviceSync.shared
    @State private var name = ""
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    @State private var cropImage: AvatarCropImage?
    @State private var note: String?

    var body: some View {
        HStack(spacing: 14) {
            ListenerAvatar(profile: sync.profile, fallback: name.first.map { String($0).uppercased() } ?? "♪",
                           size: 48, discordAvatar: sync.discordAvatar)
            TextField("Ник", text: $name)
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit { saveName() }
            Button("Сохранить") { saveName() }
                .buttonStyle(.borderless)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == sync.profile?.name)
        }
            .onAppear { name = sync.profile?.name ?? "" }
            .onChange(of: sync.profile?.name) { name = $0 ?? "" }
        PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
            Label("Выбрать аватар…", systemImage: "photo")
        }
        .task(id: photo) {
            guard let selection = photo else { return }
            do {
                let data = try await selection.loadTransferable(type: Data.self)
                guard !Task.isCancelled, selection == photo else { return }
                guard let data else { throw HKError("Не удалось загрузить фото") }
                cropImage = try AvatarCropImage(data: data)
                note = nil
            } catch {
                guard !Task.isCancelled, selection == photo else { return }
                note = error.localizedDescription
            }
            photo = nil
        }
        .sheet(item: $cropImage) { image in
            AvatarCropView(image: image, onSave: saveAvatar)
        }

        Button { choosing = true } label: { Label("Аватар из файла…", systemImage: "folder") }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
                do {
                    cropImage = try AvatarCropImage(url: result.get())
                    photo = nil
                    note = nil
                } catch { note = error.localizedDescription }
            }
        if sync.profile?.avatar != nil {
            Button("Убрать аватар", role: .destructive) {
                do {
                    try saveAvatar(nil)
                    photo = nil
                } catch { note = error.localizedDescription }
            }
        }
        if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
    }

    private func saveAvatar(_ avatar: String?) throws {
        let entered = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = entered.isEmpty ? (sync.profile?.name ?? sync.onlineUsername ?? "Слушатель") : entered
        try sync.saveProfile(name: nickname, avatar: avatar)
        note = nil
    }

    private func saveName() {
        do {
            try sync.saveProfile(name: name, avatar: sync.profile?.avatar)
            note = nil
        } catch { note = error.localizedDescription }
    }
}

struct DeviceSettingsView: View {
    @ObservedObject private var sync = DeviceSync.shared
    @State private var code = ""
    @State private var address = ""
    @State private var note: String?

    var body: some View {
        List {
            Section {
                if sync.paired {
                    if let last = sync.lastSync {
                        LabeledContent("Последний обмен", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button(sync.syncing ? "Синхронизация…" : "Синхронизировать сейчас") {
                        Task { await sync.sync() }
                    }
                    .disabled(sync.syncing)
                    Button("Отключить на iPhone", role: .destructive) {
                        do { try sync.unpair(); note = nil } catch { note = error.localizedDescription }
                    }
                } else {
                    SecureField("Ключ с компьютера", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Подключить компьютер") {
                        do {
                            try sync.pair(code)
                            code = ""
                            note = nil
                            Task { await sync.sync() }
                        } catch { note = error.localizedDescription }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let message = note ?? sync.error {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                if sync.paired {
                    Text("Когда hkotuner открыт на ПК, приложения обмениваются любимыми песнями, плейлистами, профилем и годовыми итогами по Wi-Fi.")
                } else {
                    Text("На ПК открой настройки профиля и покажи QR-код или скопируй ключ. Затем подключи iPhone к той же сети.")
                }
            }
            if sync.paired {
                Section {
                    TextField("Адрес ПК", text: $address, prompt: Text("192.168.1.20:48627"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done)
                        .onSubmit { saveAddress() }
                    if address != (sync.desktopAddress?.text ?? "") {
                        Button("Сохранить адрес") { saveAddress() }
                    }
                } footer: {
                    Text("Адрес указан в настройках профиля hkotuner на ПК. При смене адреса приложение попробует найти ПК автоматически.")
                }
            }
        }
        .navigationTitle("Синхронизация")
        .onAppear { address = sync.desktopAddress?.text ?? "" }
        .onChange(of: sync.desktopAddress) { address = $0?.text ?? "" }
    }

    private func saveAddress() {
        do {
            try sync.saveDesktopAddress(address)
            address = sync.desktopAddress?.text ?? ""
            note = nil
            Task { await sync.sync() }
        } catch { note = error.localizedDescription }
    }
}
