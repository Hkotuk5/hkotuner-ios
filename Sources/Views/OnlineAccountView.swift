import SwiftUI

struct OnlineAccountView: View {
    @Environment(\.dress) private var dress
    private let startScreen: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var sync = DeviceSync.shared
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var registering = false
    @State private var working = false
    @State private var note: String?

    init(startScreen: Bool = false) {
        self.startScreen = startScreen
    }

    var body: some View {
        List {
            Group {
            if let current = sync.onlineUsername {
                Section {
                    LabeledContent("Аккаунт", value: current)
                    if sync.syncing {
                        ProgressView("Синхронизация…")
                    } else if let last = sync.lastSync {
                        LabeledContent("Последний обмен", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Выйти", role: .destructive) { signOut() }
                        .disabled(working)
                }
                NavigationLink("Почта для восстановления") { TunerAccountView() }
            } else {
                if startScreen {
                    Section {
                        VStack(spacing: 14) {
                            CatView(cat: ReadyLook.cat(), size: 96)
                            Text("С аккаунтом медиатека одна на телефоне и компьютере.")
                                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
                NavigationLink("Войти или зарегистрироваться") { TunerAccountView() }
                Section {
                    Button("Продолжить без входа") {
                        sync.continueAsGuest()
                        if !startScreen { dismiss() }
                    }
                        .disabled(working)
                } footer: {
                    Text("Локальная медиатека доступна без аккаунта.")
                }
            }
            if let message = note ?? sync.error {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            }
            .themedRows()
        }
        .screenBackground()
        .navigationTitle(startScreen ? "hkotuner" : "Онлайн-аккаунт")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: working)
        .onAppear {
            if let current = sync.onlineUsername { username = current }
        }
    }

    private var canSubmit: Bool {
        !working && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
            && (!registering || !confirmation.isEmpty)
    }

    private func switchForm() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { registering.toggle() }
        password = ""
        confirmation = ""
        note = nil
    }

    private func submit() {
        guard canSubmit else { return }
        if registering && password != confirmation {
            note = "Пароли не совпадают"
            return
        }
        working = true
        note = nil
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let supplied = password
        let creating = registering
        password = ""
        confirmation = ""
        Task {
            defer { working = false }
            do {
                try await sync.authenticateOnline(username: name, password: supplied, registering: creating)
                registering = false
                await sync.sync()
            } catch { note = error.localizedDescription }
        }
    }

    private func signOut() {
        working = true
        note = nil
        Task {
            defer { working = false }
            do { try await sync.signOutOnline() }
            catch { note = error.localizedDescription }
        }
    }
}
