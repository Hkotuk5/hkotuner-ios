import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ListenerAvatar: View {
    @Environment(\.dress) private var dress
    let profile: ListenerProfile?
    let fallback: String
    let size: CGFloat

    var body: some View {
        Circle().fill(Theme.accent.opacity(0.18))
            .overlay {
                if let bytes = profile?.avatarBytes {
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
            ListenerAvatar(profile: sync.profile, fallback: name.first.map { String($0).uppercased() } ?? "♪", size: 48)
            TextField("Ник", text: $name)
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit { saveName() }
            Button("Сохранить") { saveName() }
                .buttonStyle(.borderless)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == sync.profile?.name)
        }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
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
            AvatarCropView(image: image, onSave: saveAvatar).sheetLook()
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
